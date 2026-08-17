package com.lifescale.backend.admin.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.entity.BetaCodeUse;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.entity.UserEmail;
import com.lifescale.backend.account.entity.UserPhone;
import com.lifescale.backend.account.mapper.BetaCodeUseMapper;
import com.lifescale.backend.account.mapper.UserEmailMapper;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.account.mapper.UserPhoneMapper;
import com.lifescale.backend.account.service.SessionService;
import com.lifescale.backend.account.util.EmailNormalizer;
import com.lifescale.backend.account.util.PasswordPolicy;
import com.lifescale.backend.account.util.PhoneNormalizer;
import com.lifescale.backend.account.util.UserCodeGenerator;
import com.lifescale.backend.admin.dto.req.AdminUserCreateRequest;
import com.lifescale.backend.admin.dto.req.AdminUserUpdateRequest;
import com.lifescale.backend.admin.dto.resp.AdminUserSummary;
import com.lifescale.backend.admin.dto.resp.AdminUserDetail;
import com.lifescale.backend.admin.dto.resp.AdminSyncDeviceSummary;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.PasswordService;
import com.lifescale.backend.sync.entity.SyncVault;
import com.lifescale.backend.sync.entity.SyncDeviceState;
import com.lifescale.backend.sync.service.SyncDeviceStateService;
import com.lifescale.backend.sync.service.SyncVaultService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;

/**
 * 中台用户查询与状态管理（R-141 禁用/启用/解锁）。
 *
 * 规则落地：
 * - R141-1：按 UUID/邮箱/手机号查询；
 * - R141-2：用户摘要不含正文/文件入口（毕业条件 6）；
 * - R141-3：禁用立即撤销该用户全部刷新会话（复用 R-133 撤销能力）、阻止新登录，本地文件不受影响；
 * - R141-4：启用后可重新登录但旧会话不自动恢复；
 * - R141-5：解锁临时锁定账号；
 * - R141-6：状态操作版本校验防并发覆盖（CAS on status）；
 * - R141-7：操作记录管理员/目标/原因/前后状态/时间（admin_audit）；
 * - R141-8：最后一个有效超管不能被中台自助禁用（管理员禁用保护，本服务针对用户禁用；管理员自身禁用在管理员管理扩展中）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class AdminUserService {

    private static final String STATUS_ACTIVE = "ACTIVE";
    private static final String STATUS_LOCKED = "LOCKED";
    private static final String STATUS_DISABLED = "DISABLED";

    private final UserMapper userMapper;
    private final BetaCodeUseMapper betaCodeUseMapper;
    private final UserEmailMapper userEmailMapper;
    private final UserPhoneMapper userPhoneMapper;
    private final SessionService sessionService;
    private final AdminAuditRecorder adminAuditRecorder;
    private final PasswordService passwordService;
    private final SyncVaultService vaultService;
    private final SyncDeviceStateService deviceStateService;

    /**
     * 查询用户（按用户码/邮箱/手机号；均不带条件时返回最近注册的用户列表）。
     *
     * @return 匹配的用户摘要列表（无正文入口字段）。
     */
    public List<AdminUserSummary> searchUsers(String userCode, String email, String phone) {
        // 优先按邮箱/手机号定位 user_id，再查 user；或直接按 user_code 查 user
        List<User> users = new ArrayList<>();
        if (userCode != null && !userCode.isBlank()) {
            User u = userMapper.selectOne(new QueryWrapper<User>().eq("user_code", userCode));
            if (u != null) {
                users.add(u);
            }
        } else if (email != null && !email.isBlank()) {
            UserEmail ue = userEmailMapper.selectOne(
                    new QueryWrapper<UserEmail>().eq("normalized_email", normalizeEmail(email)));
            if (ue != null) {
                User u = userMapper.selectById(ue.getUserId());
                if (u != null) {
                    users.add(u);
                }
            }
        } else if (phone != null && !phone.isBlank()) {
            UserPhone up = userPhoneMapper.selectOne(
                    new QueryWrapper<UserPhone>().eq("phone_e164", normalizePhone(phone)));
            if (up != null) {
                User u = userMapper.selectById(up.getUserId());
                if (u != null) {
                    users.add(u);
                }
            }
        } else {
            // 无条件：返回全部用户（管理后台列表默认视图，分页由前端处理），按创建时间倒序
            users = userMapper.selectList(new QueryWrapper<User>().orderByDesc("gmt_create"));
        }
        List<AdminUserSummary> result = new ArrayList<>();
        // 批量关联云同步仓库配额（R-156：用户管理直接展示/设置额度，未开启同步的账号为 null）
        Map<Long, SyncVault> vaultByUser = new HashMap<>();
        Map<Long, Long> enabledDevicesByUser = new HashMap<>();
        if (!users.isEmpty()) {
            List<Long> userIds = users.stream().map(User::getId).collect(Collectors.toList());
            vaultByUser = vaultService.findByUserIds(
                            userIds)
                    .stream()
                    .collect(Collectors.toMap(SyncVault::getUserId, v -> v));
            enabledDevicesByUser = deviceStateService.findByUserIds(userIds).stream()
                    .filter(state -> Boolean.TRUE.equals(state.getEnabled()))
                    .collect(Collectors.groupingBy(SyncDeviceState::getUserId, Collectors.counting()));
        }
        for (User u : users) {
            AdminUserSummary summary = toSummary(u);
            attachVaultQuota(summary, vaultByUser.get(u.getId()),
                    enabledDevicesByUser.getOrDefault(u.getId(), 0L));
            result.add(summary);
        }
        return result;
    }

    /** 用户详情按需查询设备，避免列表接口为每一行传输设备明细。 */
    public AdminUserDetail getUserDetail(Long userId) {
        User user = loadUser(userId);
        SyncVault vault = vaultService.findByUserId(userId);
        List<SyncDeviceState> devices = deviceStateService.findByUserId(userId);
        AdminUserSummary summary = toSummary(user);
        attachVaultQuota(summary, vault,
                devices.stream().filter(item -> Boolean.TRUE.equals(item.getEnabled())).count());
        List<AdminSyncDeviceSummary> deviceViews = devices.stream()
                .map(item -> AdminSyncDeviceSummary.builder()
                        .deviceId(item.getDeviceId())
                        .platform(item.getPlatform())
                        .enabled(Boolean.TRUE.equals(item.getEnabled()))
                        .enabledAt(toEpochMillis(item.getEnabledAt()))
                        .disabledAt(toEpochMillis(item.getDisabledAt()))
                        .lastSeenAt(toEpochMillis(item.getLastSeenAt()))
                        .build())
                .toList();
        return AdminUserDetail.builder().user(summary).syncDevices(deviceViews).build();
    }

    /**
     * 给用户摘要附加云同步仓库配额信息（无仓库则为 null，前端显示"—"）。
     */
    private void attachVaultQuota(AdminUserSummary summary, SyncVault vault, long enabledDeviceCount) {
        summary.setSyncAccountState(vaultService.accountState(vault));
        summary.setSyncEnabledDeviceCount(enabledDeviceCount);
        summary.setQuotaUsed(vault == null || vault.getQuotaUsed() == null ? 0L : vault.getQuotaUsed());
        summary.setQuotaLimit(vaultService.effectiveQuotaLimitOrDefault(vault));
        if (vault == null) {
            return;
        }
        summary.setVaultId(vault.getVaultId());
        summary.setVaultStatus(vault.getStatus());
        summary.setQuotaOverride(vault.getQuotaOverride());
    }

    /**
     * 禁用用户（R141-3）。
     *
     * CAS：仅当当前状态=ACTIVE 或 LOCKED 时改为 DISABLED（已禁用重复禁用视为幂等）。
     * 禁用立即撤销该用户全部刷新会话（复用 R-133），本地文件不受影响。
     */
    @Transactional(rollbackFor = Exception.class)
    public void disableUser(Long adminId, Long userId, String reason, String clientIp) {
        User user = loadUser(userId);
        String before = user.getStatus();
        if (STATUS_DISABLED.equals(before)) {
            // 幂等：已禁用
            adminAuditRecorder.record(adminId, "DISABLE_USER", user.getUserCode(), reason, "SUCCESS", clientIp);
            return;
        }
        // CAS：ACTIVE→DISABLED 或 LOCKED→DISABLED
        int updated = userMapper.casUpdateStatus(userId, STATUS_DISABLED, before, 0);
        if (updated == 0) {
            // 并发：状态已被改变，提示刷新
            throw new BusinessException(ResultCode.CONFLICT_STATE, "该用户状态已被其他操作改变，请刷新后重试");
        }
        // 禁用立即撤销该用户全部会话（传入不存在的 exceptJti 以撤销全部）
        sessionService.revokeOthersExcept(userId, "__disable_all__", "admin-disable-user", clientIp);
        adminAuditRecorder.record(adminId, "DISABLE_USER", user.getUserCode(),
                reason + " | " + before + "->" + STATUS_DISABLED, "SUCCESS", clientIp);
    }

    /**
     * 启用用户（R141-4）。
     *
     * CAS：仅当当前状态=DISABLED 时改为 ACTIVE；旧会话不自动恢复。
     */
    @Transactional(rollbackFor = Exception.class)
    public void enableUser(Long adminId, Long userId, String reason, String clientIp) {
        User user = loadUser(userId);
        String before = user.getStatus();
        if (STATUS_ACTIVE.equals(before)) {
            adminAuditRecorder.record(adminId, "ENABLE_USER", user.getUserCode(), reason, "SUCCESS", clientIp);
            return;
        }
        int updated = userMapper.casUpdateStatus(userId, STATUS_ACTIVE, before, 1);
        if (updated == 0) {
            throw new BusinessException(ResultCode.CONFLICT_STATE, "该用户状态已被其他操作改变，请刷新后重试");
        }
        adminAuditRecorder.record(adminId, "ENABLE_USER", user.getUserCode(),
                reason + " | " + before + "->" + STATUS_ACTIVE, "SUCCESS", clientIp);
    }

    /**
     * 解锁临时锁定账号（R141-5）。
     */
    @Transactional(rollbackFor = Exception.class)
    public void unlockUser(Long adminId, Long userId, String reason, String clientIp) {
        User user = loadUser(userId);
        int updated = userMapper.unlockUser(userId);
        if (updated == 0) {
            // 非锁定状态：幂等成功
            adminAuditRecorder.record(adminId, "UNLOCK_USER", user.getUserCode(), reason, "SUCCESS", clientIp);
            return;
        }
        adminAuditRecorder.record(adminId, "UNLOCK_USER", user.getUserCode(),
                reason + " | LOCKED->ACTIVE", "SUCCESS", clientIp);
    }

    /**
     * 创建用户（中台手动建号，跳过验证码/内测码）。
     *
     * 资料校验 + 邮箱/手机号唯一性校验 + 生成 userCode + bcrypt 密码 + 写三表（user/user_email/user_phone），
     * 全部在同一事务。中台建号邮箱默认已验证（管理员录入）。
     * ⚠️ 毕业条件 6：仅身份账号字段，不含正文/文件。
     */
    @Transactional(rollbackFor = Exception.class)
    public AdminUserSummary createUser(Long adminId, AdminUserCreateRequest req, String clientIp) {
        // 资料校验（与注册一致）
        if (!EmailNormalizer.isValid(req.getEmail())) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "邮箱格式不正确");
        }
        if (!PhoneNormalizer.isValid(req.getPhone())) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "手机号格式不正确");
        }
        if (!PasswordPolicy.isValid(req.getPassword())) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "密码需为8~20字符且至少含字母和数字");
        }

        // 唯一性校验
        String normalizedEmail = EmailNormalizer.normalize(req.getEmail());
        Long emailCount = userEmailMapper.selectCount(
                new QueryWrapper<UserEmail>().eq("normalized_email", normalizedEmail));
        if (emailCount != null && emailCount > 0) {
            throw new BusinessException(ResultCode.EMAIL_ALREADY_USED);
        }
        String phoneE164 = PhoneNormalizer.toE164(req.getPhone());
        Long phoneCount = userPhoneMapper.selectCount(
                new QueryWrapper<UserPhone>().eq("phone_e164", phoneE164));
        if (phoneCount != null && phoneCount > 0) {
            throw new BusinessException(ResultCode.PHONE_ALREADY_USED);
        }

        // 建号
        User user = new User();
        user.setUserCode(generateUniqueUserCode());
        user.setStatus(STATUS_ACTIVE);
        user.setNickname(req.getNickname() != null && !req.getNickname().isBlank()
                ? req.getNickname().trim() : "LifeScale用户");
        user.setPasswordHash(passwordService.encode(req.getPassword()));
        user.setPasswordModifiedAt(LocalDateTime.now());
        user.setLoginFailCount(0);
        userMapper.insert(user);

        // 主邮箱（管理员录入，视为已验证）
        UserEmail userEmail = new UserEmail();
        userEmail.setUserId(user.getId());
        userEmail.setNormalizedEmail(normalizedEmail);
        userEmail.setDisplayEmail(req.getEmail().trim());
        userEmail.setIsVerified(1);
        userEmail.setVerifiedAt(LocalDateTime.now());
        userEmail.setIsPrimary(1);
        userEmailMapper.insert(userEmail);

        // 主手机号（短信归属未验证，但号码立即可作为登录别名）
        UserPhone userPhone = new UserPhone();
        userPhone.setUserId(user.getId());
        userPhone.setPhoneE164(phoneE164);
        userPhone.setDisplayPhone(PhoneNormalizer.toDisplay(phoneE164));
        userPhone.setIsVerified(0);
        userPhone.setIsPrimary(1);
        userPhoneMapper.insert(userPhone);

        adminAuditRecorder.record(adminId, "CREATE_USER", user.getUserCode(),
                "中台建号 email=" + req.getEmail(), "SUCCESS", clientIp);
        return toSummary(user);
    }

    /**
     * 编辑用户（改昵称/手机号/重置密码，不改邮箱）。
     *
     * 所有字段选填：仅传入的字段会被更新。手机号变更需重新规范化 + 唯一性校验。
     */
    @Transactional(rollbackFor = Exception.class)
    public AdminUserSummary updateUser(Long adminId, Long userId, AdminUserUpdateRequest req, String clientIp) {
        User user = loadUser(userId);
        StringBuilder detail = new StringBuilder();

        if (req.getNickname() != null) {
            user.setNickname(req.getNickname().isBlank() ? null : req.getNickname().trim());
            detail.append("nickname ");
        }
        if (req.getPhone() != null && !req.getPhone().isBlank()) {
            if (!PhoneNormalizer.isValid(req.getPhone())) {
                throw new BusinessException(ResultCode.INVALID_PARAM, "手机号格式不正确");
            }
            String phoneE164 = PhoneNormalizer.toE164(req.getPhone());
            // 唯一性校验：排除当前用户自己的手机号
            Long phoneCount = userPhoneMapper.selectCount(
                    new QueryWrapper<UserPhone>().eq("phone_e164", phoneE164).ne("user_id", userId));
            if (phoneCount != null && phoneCount > 0) {
                throw new BusinessException(ResultCode.PHONE_ALREADY_USED);
            }
            // 更新主手机号记录
            UserPhone userPhone = userPhoneMapper.selectOne(
                    new QueryWrapper<UserPhone>().eq("user_id", userId).eq("is_primary", 1));
            if (userPhone != null) {
                userPhone.setPhoneE164(phoneE164);
                userPhone.setDisplayPhone(PhoneNormalizer.toDisplay(phoneE164));
                userPhoneMapper.updateById(userPhone);
            }
            detail.append("phone ");
        }
        if (req.getNewPassword() != null && !req.getNewPassword().isBlank()) {
            if (!PasswordPolicy.isValid(req.getNewPassword())) {
                throw new BusinessException(ResultCode.INVALID_PARAM, "密码需为8~20字符且至少含字母和数字");
            }
            user.setPasswordHash(passwordService.encode(req.getNewPassword()));
            user.setPasswordModifiedAt(LocalDateTime.now());
            detail.append("password ");
        }

        userMapper.updateById(user);
        adminAuditRecorder.record(adminId, "UPDATE_USER", user.getUserCode(),
                detail.length() > 0 ? "编辑 " + detail : "编辑", "SUCCESS", clientIp);
        return toSummary(user);
    }

    /**
     * 删除用户（逻辑删除：is_deleted=1）。
     *
     * 删除后立即撤销该用户全部会话，阻止新登录。本地文件不受影响（毕业条件 6）。
     *
     * 邮箱/手机号处理（关键）：先给规范化值加 .deleted-{userId} 后缀再逻辑删除，
     * 释放 uk_normalized_email / uk_phone_e164 唯一索引，使该邮箱/手机号可被新用户重新注册。
     * 这是「软删除 + 唯一索引」冲突的业界标准解法（MySQL 不支持部分索引，故用释放值的方式）。
     * 记录本身保留（is_deleted=1）供追溯；审计链路（admin_audit 里的 userCode）不受影响。
     */
    @Transactional(rollbackFor = Exception.class)
    public void deleteUser(Long adminId, Long userId, String reason, String clientIp) {
        User user = loadUser(userId);
        String userCode = user.getUserCode();
        String releasedSuffix = ".deleted-" + userId;

        // 先释放邮箱唯一索引值（加后缀，display_email 不改保留原始值），再逻辑删除
        List<UserEmail> emails = userEmailMapper.selectList(
                new QueryWrapper<UserEmail>().eq("user_id", userId));
        for (UserEmail ue : emails) {
            ue.setNormalizedEmail(ue.getNormalizedEmail() + releasedSuffix);
            userEmailMapper.updateById(ue);
        }
        userEmailMapper.delete(new QueryWrapper<UserEmail>().eq("user_id", userId));

        // 手机号同样加后缀释放唯一索引（display_phone 不改保留原始值），再逻辑删除
        // phone_e164 已在 V4 迁移扩到 VARCHAR(40)，足够容纳后缀
        List<UserPhone> phones = userPhoneMapper.selectList(
                new QueryWrapper<UserPhone>().eq("user_id", userId));
        for (UserPhone up : phones) {
            up.setPhoneE164(up.getPhoneE164() + releasedSuffix);
            userPhoneMapper.updateById(up);
        }
        userPhoneMapper.delete(new QueryWrapper<UserPhone>().eq("user_id", userId));

        // 逻辑删除主表（@TableLogic 自动设 is_deleted=1）
        userMapper.deleteById(userId);
        // 撤销全部会话
        sessionService.revokeOthersExcept(userId, "__delete_all__", "admin-delete-user", clientIp);
        adminAuditRecorder.record(adminId, "DELETE_USER", userCode, reason, "SUCCESS", clientIp);
    }

    /**
     * 生成不重复的对外用户码（8 位纯字母数字）。
     *
     * 先生成再查重，配合数据库 uk_user_code 唯一索引兜底；极端冲突时重试，最多 5 次。
     */
    private String generateUniqueUserCode() {
        for (int i = 0; i < 5; i++) {
            String code = UserCodeGenerator.generate();
            Long count = userMapper.selectCount(new QueryWrapper<User>().eq("user_code", code));
            if (count == null || count == 0) {
                return code;
            }
            log.warn("用户码冲突，重试 code={} attempt={}", code, i + 1);
        }
        throw new BusinessException(ResultCode.INTERNAL_ERROR, "用户码生成失败，请重试");
    }

    /**
     * 查询使用指定内测码注册的用户列表（按占用时间正序）。
     *
     * 通过 beta_code_use 关联表反查 user，返回用户摘要（含 userCode）。
     * 关键：含已删除用户（审计场景必须能追溯"曾经谁用过此码"），
     * 因此用 selectByIdIncludeDeleted 绕过 @TableLogic 的 is_deleted 过滤。
     * ⚠️ 毕业条件 6：仅身份与状态字段，不含正文/文件。
     */
    public List<AdminUserSummary> listUsersByBetaCodeId(Long betaCodeId) {
        List<BetaCodeUse> uses = betaCodeUseMapper.selectList(
                new QueryWrapper<BetaCodeUse>().eq("beta_code_id", betaCodeId).orderByAsc("gmt_create"));
        List<AdminUserSummary> result = new ArrayList<>();
        for (BetaCodeUse use : uses) {
            // 含已删除用户：关联关系（beta_code_use.user_id）不随用户删除丢失
            User u = userMapper.selectByIdIncludeDeleted(use.getUserId());
            if (u != null) {
                AdminUserSummary summary = toSummary(u);
                // 已删除用户：状态统一标记为 DELETED（原 status 可能仍是 ACTIVE/DISABLED，但行已逻辑删除）
                if (u.getIsDeleted() != null && u.getIsDeleted() == 1) {
                    summary.setStatus("DELETED");
                }
                result.add(summary);
            }
        }
        return result;
    }

    private User loadUser(Long userId) {
        User user = userMapper.selectById(userId);
        if (user == null) {
            throw new BusinessException(ResultCode.USER_NOT_FOUND);
        }
        return user;
    }

    private AdminUserSummary toSummary(User u) {
        // selectPrimaryIncludeDeleted 含已删除记录（ORDER BY is_deleted ASC 优先未删除的），
        // 取 display_email/display_phone 原始值（删除时只给规范化值加后缀，展示值不变）
        UserEmail email = userEmailMapper.selectPrimaryIncludeDeleted(u.getId());
        UserPhone phone = userPhoneMapper.selectPrimaryIncludeDeleted(u.getId());
        return AdminUserSummary.builder()
                .id(u.getId())
                .userCode(u.getUserCode())
                .email(email != null ? email.getDisplayEmail() : null)
                .phone(phone != null ? phone.getDisplayPhone() : null)
                .phoneVerified(phone != null && Integer.valueOf(1).equals(phone.getIsVerified()))
                .nickname(u.getNickname())
                .status(u.getStatus())
                .gmtCreate(u.getGmtCreate() != null ? u.getGmtCreate().atZone(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli() : null)
                .build();
    }

    private static Long toEpochMillis(LocalDateTime value) {
        return value == null ? null
                : value.atZone(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli();
    }

    private static String normalizeEmail(String raw) {
        if (raw == null) {
            return null;
        }
        String trimmed = raw.trim();
        int at = trimmed.indexOf('@');
        if (at < 0) {
            return trimmed;
        }
        return trimmed.substring(0, at) + trimmed.substring(at).toLowerCase();
    }

    private static String normalizePhone(String raw) {
        if (raw == null) {
            return null;
        }
        String digits = raw.replaceAll("[\\s-]", "");
        String core;
        if (digits.startsWith("+86")) {
            core = digits.substring(3);
        } else if (digits.startsWith("0086")) {
            core = digits.substring(4);
        } else {
            core = digits;
        }
        return core.matches("1[3-9]\\d{9}") ? "+86" + core : digits;
    }
}

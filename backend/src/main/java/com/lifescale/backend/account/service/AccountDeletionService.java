package com.lifescale.backend.account.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.entity.UserEmail;
import com.lifescale.backend.account.entity.UserPhone;
import com.lifescale.backend.account.mapper.UserEmailMapper;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.account.mapper.UserPhoneMapper;
import com.lifescale.backend.audit.service.AuditEventType;
import com.lifescale.backend.audit.service.AuditService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

import java.util.List;

/**
 * 账号注销与云端数据清除服务（v0.4.1 新增，R-154）。
 *
 * 流程：撤销全部设备会话（复用 v0.3 SessionService）→ 异步清除云端仓库数据（复用
 * SyncVaultService.clearVaultData）→ 写审计。本地文件不删除（本地优先不变）。
 *
 * 清除范围：文件对象、版本历史、tombstone、冲突记录与同步元数据（clearVaultData 已覆盖）。
 * 清除为异步可重试；清除完成前云端仓库不可再被该账号访问。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class AccountDeletionService {

    private final SessionService sessionService;
    private final AccountCloudPurgeService cloudPurgeService;
    private final AuditService auditService;
    private final UserMapper userMapper;
    private final UserEmailMapper userEmailMapper;
    private final UserPhoneMapper userPhoneMapper;
    private final com.lifescale.backend.sync.service.SyncVaultService syncVaultService;

    /**
     * 请求账号注销（R-154，AC-D8-9-1/2/3）。
     *
     * @param userId  当前用户 ID
     * @param jti     当前会话 jti（撤销全部会话时排除自己，最后由 controller 退出当前会话）
     * @param clientIp 客户端 IP（审计）
     */
    @Transactional(rollbackFor = Exception.class)
    public void requestDeletion(Long userId, String jti, String clientIp) {
        // 1. 撤销全部设备会话（除当前会话外先撤销，当前会话由 controller logout 收尾）
        int revoked = sessionService.revokeOthersExcept(userId, jti, "account-deletion", clientIp);
        log.info("账号注销：已撤销 {} 个其他设备会话，userId={}", revoked, userId);

        // 2. 先持久标记任务。只有账号删除事务提交成功后才启动异步清理；失败由调度器续跑。
        syncVaultService.markDeletionPending(userId);
        if (TransactionSynchronizationManager.isSynchronizationActive()) {
            TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
                @Override
                public void afterCommit() {
                    cloudPurgeService.purgeAsync(userId, clientIp);
                }
            });
        } else {
            cloudPurgeService.purgeAsync(userId, clientIp);
        }

        // 3. 释放邮箱/手机号唯一索引并逻辑删除账号身份；审计与内测码使用记录仍可追溯。
        String releasedSuffix = ".deleted-" + userId;
        List<UserEmail> emails = userEmailMapper.selectList(
                new QueryWrapper<UserEmail>().eq("user_id", userId));
        for (UserEmail email : emails) {
            email.setNormalizedEmail(email.getNormalizedEmail() + releasedSuffix);
            userEmailMapper.updateById(email);
        }
        userEmailMapper.delete(new QueryWrapper<UserEmail>().eq("user_id", userId));
        List<UserPhone> phones = userPhoneMapper.selectList(
                new QueryWrapper<UserPhone>().eq("user_id", userId));
        for (UserPhone phone : phones) {
            phone.setPhoneE164(phone.getPhoneE164() + releasedSuffix);
            userPhoneMapper.updateById(phone);
        }
        userPhoneMapper.delete(new QueryWrapper<UserPhone>().eq("user_id", userId));
        userMapper.deleteById(userId);

        auditService.record(AuditEventType.DISABLE, userId, null, clientIp, true,
                "account-deletion requested, revokedSessions=" + revoked);
    }

}

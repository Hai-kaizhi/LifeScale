package com.lifescale.backend.common.response;

import lombok.Getter;

/**
 * 业务结果码。
 *
 * 设计原则（RINF205-2 / java-springboot 规范 §5）：
 * - HTTP 状态码语义化（由 GlobalExceptionHandler 映射），成功类 / 客户端错误类 / 服务端错误类；
 * - code 携带业务错误标识，便于前端按 code 处理；
 * - 成功统一 0（成功时 HTTP 状态码 200/201）。
 */
@Getter
public enum ResultCode {

    SUCCESS(0, "成功"),

    // ===== 客户端错误 4xx =====
    INVALID_PARAM(40001, "请求参数不合法"),
    PARAM_FIELD_ERROR(40002, "字段校验失败"),

    UNAUTHORIZED(40101, "未登录或登录已过期"),
    TOKEN_INVALID(40102, "访问令牌无效"),
    TOKEN_EXPIRED(40103, "访问令牌已过期"),

    FORBIDDEN(40301, "无权限访问"),

    RESOURCE_NOT_FOUND(40401, "资源不存在"),

    EMAIL_ALREADY_REGISTERED(40901, "该邮箱已注册"),
    BETA_CODE_INVALID(40902, "内测码无效或已不可用"),
    VERIFICATION_CODE_INVALID(40903, "邮箱验证失败，验证码可能已过期，请重新获取"),
    RATE_LIMITED(40904, "验证码发送过频，请稍后再试"),
    EMAIL_SEND_FAILED(40905, "验证邮件发送失败，请稍后重试"),
    CONFLICT_STATE(40906, "资源状态冲突"),

    // ===== v0.3.1 登录/会话/密码 业务错误（R-132~R-136） =====
    /** R132-2：首版不接受手机号登录 */
    PHONE_LOGIN_NOT_SUPPORTED(40907, "首版请使用邮箱登录"),
    /** R132-4：账号临时锁定 */
    LOGIN_LOCKED(40908, "账号已锁定，请稍后重试"),
    /** R132-5：账号被禁用 */
    ACCOUNT_DISABLED(40909, "账号已禁用，请联系管理员"),
    /** R135-5/R136-2：新密码不能与当前密码相同 */
    PASSWORD_SAME_AS_CURRENT(40910, "新密码不能与当前密码相同"),
    /** R135-1：重置令牌无效/过期/已用 */
    RESET_TOKEN_INVALID(40911, "重置链接已失效，请重新申请"),
    /** R136-1：修改密码时原密码错误 */
    OLD_PASSWORD_WRONG(40912, "原密码错误，密码未修改"),

    // ===== v0.3.2 中台管理业务错误（R-140~R-143） =====
    /** R-141：用户不存在 */
    USER_NOT_FOUND(40913, "未找到该用户"),
    /** R-142：内测码不存在 */
    BETA_CODE_NOT_FOUND(40914, "未找到该内测码"),
    /** R-141：最后一个有效超管不能被禁用 */
    LAST_ADMIN_DISABLE(40915, "不能禁用最后一个有效超级管理员"),
    /** R-140：管理员账号或密码错误 */
    ADMIN_LOGIN_FAILED(40916, "账号或密码错误"),
    /** R-140：管理员账号已锁定 */
    ADMIN_LOCKED(40917, "账号已锁定，请 30 分钟后重试"),
    /** R-140：管理员二次验证码错误 */
    ADMIN_TWO_FACTOR_INVALID(40918, "二次验证码错误，请重新输入"),
    /** R-141：新邮箱已被占用（资料修改） */
    EMAIL_ALREADY_USED(40919, "该邮箱已被占用"),
    /** 手机号已被其他账号绑定（注册或资料修改） */
    PHONE_ALREADY_USED(40920, "该手机号已绑定其他账号"),

    // ===== v0.4.0 云同步业务错误（R-INF-209 / R-144） =====
    /** 仓库尚未就绪（首次分析前未初始化） */
    VAULT_NOT_READY(40921, "云同步尚未开启"),
    /** 云端配额已满（停止上传新内容，本地编辑不受阻） */
    QUOTA_EXCEEDED(40922, "云端配额已满，上传已暂停"),
    /** 上传内容指纹与服务端校验不一致（拒绝保存） */
    CONTENT_HASH_MISMATCH(40923, "文件内容校验失败，已取消上传"),
    /** 并发修改冲突（baseVersion 不匹配，需客户端裁决，R-148~R-150） */
    CONFLICT_DETECTED(40924, "检测到并发修改，已进入冲突处理"),

    // ===== 服务端错误 5xx =====
    INTERNAL_ERROR(50001, "服务器内部错误，请稍后重试"),
    SERVICE_UNAVAILABLE(50301, "服务暂不可用"),
    /** 首次分析失败（本地或云端清单读取异常） */
    ANALYSIS_FAILED(50302, "同步分析失败，请稍后重试"),
    /** 对象存储暂不可用（降级：元数据查询可用，对象存取报错） */
    STORAGE_UNAVAILABLE(50303, "云端存储暂不可用，请稍后重试");

    /**
     * 业务码：0 表示成功，非 0 表示业务错误标识。
     */
    private final int code;

    private final String message;

    ResultCode(int code, String message) {
        this.code = code;
        this.message = message;
    }
}

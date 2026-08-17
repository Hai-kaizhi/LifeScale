package com.lifescale.backend.common.mail;

/**
 * 邮件发送接口。
 *
 * 验证码邮件发送的抽象接口，供 SMTP 实现（QQ 邮箱）与控制台降级实现切换。
 * 发送内容（如验证码）不应被实现类记录到日志（java-springboot 规范 §3）。
 */
public interface MailSender {

    /**
     * 发送验证码邮件。
     *
     * @param toEmail 收件邮箱
     * @param code    验证码明文（仅用于邮件内容，不记录日志）
     */
    void sendVerificationCode(String toEmail, String code);

    /**
     * 发送密码重置邮件（R-135 忘记密码）。
     *
     * @param toEmail     收件邮箱
     * @param resetToken  一次性重置令牌明文（仅用于邮件内容/链接，不记录日志）
     */
    void sendPasswordResetEmail(String toEmail, String resetToken);
}

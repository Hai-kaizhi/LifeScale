package com.lifescale.backend.common.mail;

import com.lifescale.backend.common.config.LifeScaleProperties;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.autoconfigure.condition.ConditionalOnExpression;
import org.springframework.mail.SimpleMailMessage;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.stereotype.Component;

/**
 * SMTP 邮件实现（QQ 邮箱）。
 *
 * 仅在 spring.mail.host 配置为非空时启用；未配置或为空时由 {@link ConsoleMailSender} 降级。
 * 用 ConditionalOnExpression 而非 ConditionalOnProperty：后者对空字符串 "" 仍判定为已配置，
 * 导致 dev 环境（host 默认空）误装配 SmtpMailSender 而非降级。
 */
@Slf4j
@Component
@ConditionalOnExpression("'${spring.mail.host:}' != '' and '${spring.mail.host:}' != null")
public class SmtpMailSender implements MailSender {

    private final JavaMailSender mailSender;

    private final LifeScaleProperties properties;

    @Value("${spring.mail.username:}")
    private String fromUser;

    @Autowired
    public SmtpMailSender(JavaMailSender mailSender, LifeScaleProperties properties) {
        this.mailSender = mailSender;
        this.properties = properties;
    }

    @Override
    public void sendVerificationCode(String toEmail, String code) {
        try {
            SimpleMailMessage message = new SimpleMailMessage();
            message.setFrom(fromUser);
            message.setTo(toEmail);
            message.setSubject("【LifeScale】邮箱验证码");
            message.setText(buildContent(code));
            mailSender.send(message);
            // 关键动作打日志（java-springboot 规范 §3）：记录发送动作与收件人，不记录验证码明文
            log.info("验证码邮件已发送 to={}", maskEmail(toEmail));
        } catch (Exception e) {
            log.error("验证码邮件发送失败 to={}", maskEmail(toEmail), e);
            throw new RuntimeException("邮件发送失败", e);
        }
    }

    @Override
    public void sendPasswordResetEmail(String toEmail, String resetToken) {
        try {
            SimpleMailMessage message = new SimpleMailMessage();
            message.setFrom(fromUser);
            message.setTo(toEmail);
            message.setSubject("【LifeScale】密码重置");
            message.setText(buildResetContent(resetToken));
            mailSender.send(message);
            // 记录发送动作与收件人，不记录重置令牌明文（java-springboot 规范 §3）
            log.info("密码重置邮件已发送 to={}", maskEmail(toEmail));
        } catch (Exception e) {
            log.error("密码重置邮件发送失败 to={}", maskEmail(toEmail), e);
            throw new RuntimeException("邮件发送失败", e);
        }
    }

    private String buildContent(String code) {
        return "您好，\n\n"
                + "您的 LifeScale 邮箱验证码为：" + code + "\n\n"
                + "验证码 10 分钟内有效，请勿向他人泄露。\n"
                + "如非本人操作，请忽略此邮件。\n\n"
                + "—— LifeScale 团队";
    }

    private String buildResetContent(String resetToken) {
        return "您好，\n\n"
                + "您正在重置 LifeScale 账号密码。请使用以下重置令牌完成重置：\n\n"
                + resetToken + "\n\n"
                + "该令牌 10 分钟内有效，且只能使用一次。\n"
                + "重置成功后，除当前设备外的其他设备需要重新登录。\n"
                + "如非本人操作，请忽略此邮件，您的密码不会被更改。\n\n"
                + "—— LifeScale 团队";
    }

    private String maskEmail(String email) {
        if (email == null) {
            return "null";
        }
        int at = email.indexOf('@');
        if (at <= 1) {
            return email;
        }
        return email.charAt(0) + "***" + email.substring(at);
    }
}

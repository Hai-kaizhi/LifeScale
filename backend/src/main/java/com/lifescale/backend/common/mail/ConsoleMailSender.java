package com.lifescale.backend.common.mail;

import com.lifescale.backend.common.config.LifeScaleProperties;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.autoconfigure.condition.ConditionalOnExpression;
import org.springframework.stereotype.Component;

/**
 * 控制台降级邮件实现。
 *
 * 当未配置 SMTP（spring.mail.host 为空）时启用，将验证码打印到控制台日志，
 * 便于本地开发调试。生产环境必须配置 SMTP，禁用降级（devops 规范 §5）。
 *
 * 与 SmtpMailSender 用互斥的显式表达式条件（而非 ConditionalOnMissingBean）：
 * 后者在两个 @Component 同时扫描时存在 bean 注册顺序竞态，会导致两者都被跳过。
 *
 * 安全说明：开发环境打印验证码到日志仅为本地调试；生产环境日志保留期不应包含验证码
 * （生产走 SMTP 实现，验证码不进日志）。
 */
@Slf4j
@Component
@ConditionalOnExpression("'${spring.mail.host:}' == '' or '${spring.mail.host:}' == null")
public class ConsoleMailSender implements MailSender {

    private final LifeScaleProperties properties;

    @Autowired
    public ConsoleMailSender(LifeScaleProperties properties) {
        this.properties = properties;
        log.warn("未配置 SMTP(spring.mail.host)，邮件发送降级为控制台打印。仅限开发环境，生产请配置 QQ 邮箱 SMTP。");
    }

    @Override
    public void sendVerificationCode(String toEmail, String code) {
        log.info("========== 验证码邮件（控制台降级）==========");
        log.info("收件人：{}", toEmail);
        log.info("验证码：{} （10 分钟内有效）", code);
        log.info("发件人：{}", properties.getMail().getFrom());
        log.info("============================================");
    }

    @Override
    public void sendPasswordResetEmail(String toEmail, String resetToken) {
        log.info("========== 密码重置邮件（控制台降级）==========");
        log.info("收件人：{}", toEmail);
        log.info("重置令牌：{} （10 分钟内有效，仅一次）", resetToken);
        log.info("发件人：{}", properties.getMail().getFrom());
        log.info("================================================");
    }
}

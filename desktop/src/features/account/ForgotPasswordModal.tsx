import {
  App as AntdApp,
  Button as AntdButton,
  Form,
  Input,
  Modal,
} from "antd";
import { useState } from "react";
import type { AccountPort } from "../../domain/ports";
import { mapResetPasswordErrorMessage } from "./accountMessages";
import styles from "./RegisterPage.module.css";

interface RequestValues {
  email: string;
}

interface ConfirmValues {
  resetToken: string;
  newPassword: string;
  confirmNewPassword: string;
}

interface ForgotPasswordModalProps {
  open: boolean;
  onClose: () => void;
  accountPort?: AccountPort | undefined;
}

/**
 * 忘记密码弹窗（R-135 邮箱重置）。
 *
 * 两步：① 输入邮箱请求重置邮件（防账号枚举：无论邮箱是否存在显示相同"已发送"）；
 *       ② 凭邮件中的一次性重置令牌设置新密码（10 分钟有效，单次使用）。
 */
export function ForgotPasswordModal({
  open,
  onClose,
  accountPort,
}: ForgotPasswordModalProps): JSX.Element {
  const { message } = AntdApp.useApp();
  const [step, setStep] = useState<"request" | "confirm">("request");
  const [requestForm] = Form.useForm<RequestValues>();
  const [confirmForm] = Form.useForm<ConfirmValues>();
  const [submitting, setSubmitting] = useState(false);

  function close(): void {
    setStep("request");
    requestForm.resetFields();
    confirmForm.resetFields();
    onClose();
  }

  async function handleRequest(): Promise<void> {
    if (!accountPort) {
      message.warning("账号服务未接入，暂不可重置密码");
      return;
    }
    const values = await requestForm.validateFields();
    setSubmitting(true);
    const result = await accountPort.requestPasswordReset({
      email: values.email,
    });
    setSubmitting(false);
    if (!result.ok) {
      message.error(
        mapResetPasswordErrorMessage(result.error.code, result.error.message),
      );
      return;
    }
    // 防账号枚举：统一文案（无论邮箱是否存在后端都返回相同结果）
    message.info(result.value.message);
    setStep("confirm");
  }

  async function handleConfirm(): Promise<void> {
    if (!accountPort) {
      message.warning("账号服务未接入");
      return;
    }
    const values = await confirmForm.validateFields();
    setSubmitting(true);
    const result = await accountPort.confirmPasswordReset({
      resetToken: values.resetToken.trim(),
      newPassword: values.newPassword,
    });
    setSubmitting(false);
    if (!result.ok) {
      message.error(
        mapResetPasswordErrorMessage(result.error.code, result.error.message),
      );
      return;
    }
    message.success("密码已重置，请使用新密码登录");
    close();
  }

  return (
    <Modal
      className={styles.authModal ?? ""}
      cancelButtonProps={{ style: { display: "none" } }}
      footer={null}
      onCancel={close}
      open={open}
      title="找回密码"
      width={460}
      destroyOnHidden
    >
      {step === "request" ? (
        <Form<RequestValues>
          form={requestForm}
          layout="vertical"
          onFinish={() => {
            void handleRequest();
          }}
          preserve={false}
          requiredMark
        >
          <div className={styles.registerHeading}>
            <h1>通过注册邮箱找回密码</h1>
            <span>即使你使用手机号登录，也需要通过已验证的注册邮箱恢复密码。</span>
          </div>
          <Form.Item
            label="注册邮箱"
            name="email"
            rules={[
              { required: true, message: "请输入邮箱" },
              { type: "email", message: "邮箱格式不正确" },
            ]}
          >
            <Input
              autoComplete="email"
              maxLength={128}
              placeholder="name@example.com"
            />
          </Form.Item>
          <Form.Item style={{ marginBottom: 0 }}>
            <AntdButton
              block
              htmlType="submit"
              loading={submitting}
              type="primary"
            >
              发送重置邮件
            </AntdButton>
          </Form.Item>
        </Form>
      ) : (
        <Form<ConfirmValues>
          form={confirmForm}
          layout="vertical"
          onFinish={() => {
            void handleConfirm();
          }}
          preserve={false}
          requiredMark
        >
          <Form.Item
            label="重置令牌"
            name="resetToken"
            rules={[{ required: true, message: "请输入邮件中的重置令牌" }]}
            extra="请查收邮件，复制 10 分钟内有效的一次性重置令牌"
          >
            <Input.Password maxLength={128} placeholder="邮件中的重置令牌" />
          </Form.Item>
          <Form.Item
            label="新密码"
            name="newPassword"
            rules={[
              { required: true, message: "请输入新密码" },
              {
                validator: (_, value: string) =>
                  value && value.length >= 8 && value.length <= 20 && /[A-Za-z]/.test(value) && /\d/.test(value)
                    ? Promise.resolve()
                    : Promise.reject(new Error("密码需 8-20 字符且含字母和数字")),
              },
            ]}
          >
            <Input.Password maxLength={20} placeholder="8-20 字符，含字母和数字" />
          </Form.Item>
          <Form.Item
            label="确认新密码"
            name="confirmNewPassword"
            dependencies={["newPassword"]}
            rules={[
              { required: true, message: "请再次输入新密码" },
              ({ getFieldValue }) => ({
                validator: (_, value: string) =>
                  !value || getFieldValue("newPassword") === value
                    ? Promise.resolve()
                    : Promise.reject(new Error("两次输入的新密码不一致")),
              }),
            ]}
          >
            <Input.Password maxLength={20} placeholder="再次输入新密码" />
          </Form.Item>
          <Form.Item style={{ marginBottom: 0 }}>
            <AntdButton
              block
              htmlType="submit"
              loading={submitting}
              type="primary"
            >
              重置密码
            </AntdButton>
          </Form.Item>
        </Form>
      )}
    </Modal>
  );
}

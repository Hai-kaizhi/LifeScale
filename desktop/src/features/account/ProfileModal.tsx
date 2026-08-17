import { App as AntdApp, Button as AntdButton, Form, Input, Modal, Steps } from "antd";
import { useEffect, useState } from "react";
import type { AccountPort } from "../../domain/ports";
import { getAccessToken, saveSession, getCurrentUser } from "./sessionStore";
import { mapProfileErrorMessage } from "./accountMessages";

interface ProfileModalProps {
  open: boolean;
  onClose: () => void;
  accountPort?: AccountPort | undefined;
}

interface NicknameValues {
  nickname: string;
}

interface EmailValues {
  newEmail: string;
  code: string;
}

interface PhoneValues {
  phone: string;
}

/**
 * 个人资料弹窗（R-137/R-138）。
 *
 * 三段：昵称修改、邮箱修改（两步验证）、手机号修改（未验证）。
 * 修改成功后更新 sessionStore 中的用户资料。
 */
export function ProfileModal({
  open,
  onClose,
  accountPort,
}: ProfileModalProps): JSX.Element {
  const { message } = AntdApp.useApp();
  const [section, setSection] = useState<"menu" | "nickname" | "email" | "phone">("menu");
  const [nicknameForm] = Form.useForm<NicknameValues>();
  const [emailForm] = Form.useForm<EmailValues>();
  const [phoneForm] = Form.useForm<PhoneValues>();
  const [emailStep, setEmailStep] = useState<0 | 1>(0);
  const [submitting, setSubmitting] = useState(false);
  const [emailResendIn, setEmailResendIn] = useState(0);

  // 邮箱变更验证码重发倒计时（60s）
  useEffect(() => {
    if (emailResendIn <= 0) return undefined;
    const timer = window.setTimeout(() => {
      setEmailResendIn((remaining) => Math.max(0, remaining - 1));
    }, 1000);
    return () => {
      window.clearTimeout(timer);
    };
  }, [emailResendIn]);

  const currentUser = getCurrentUser();

  function close(): void {
    setSection("menu");
    setEmailStep(0);
    nicknameForm.resetFields();
    emailForm.resetFields();
    phoneForm.resetFields();
    onClose();
  }

  async function handleNickname(): Promise<void> {
    if (!accountPort) {
      message.warning("账号服务未接入");
      return;
    }
    const token = getAccessToken();
    if (!token) {
      message.warning("请先登录");
      return;
    }
    const values = await nicknameForm.validateFields();
    setSubmitting(true);
    const result = await accountPort.updateProfile(token, { nickname: values.nickname });
    setSubmitting(false);
    if (!result.ok) {
      message.error(mapProfileErrorMessage(result.error.code, result.error.message));
      return;
    }
    // 更新 sessionStore 中的用户资料
    const refresh = getCurrentUser();
    if (refresh) {
      saveSession({
        accessToken: token,
        refreshToken: window.localStorage.getItem("lifescale_user_refresh_token") ?? "",
        user: { ...refresh, nickname: result.value.nickname },
      });
    }
    message.success("昵称已更新");
    close();
  }

  async function handleEmailRequest(): Promise<void> {
    if (!accountPort) return;
    const token = getAccessToken();
    if (!token) {
      message.warning("请先登录");
      return;
    }
    const values = await emailForm.validateFields(["newEmail"]);
    setSubmitting(true);
    const result = await accountPort.requestEmailChange(token, { newEmail: values.newEmail });
    setSubmitting(false);
    if (!result.ok) {
      message.error(result.error.message || "发送失败");
      return;
    }
    message.success("已向新邮箱发送验证码，10 分钟内有效");
    setEmailResendIn(60);
    setEmailStep(1);
  }

  async function handleEmailConfirm(): Promise<void> {
    if (!accountPort) return;
    const token = getAccessToken();
    if (!token) {
      message.warning("请先登录");
      return;
    }
    const values = await emailForm.validateFields();
    setSubmitting(true);
    const result = await accountPort.confirmEmailChange(token, {
      newEmail: values.newEmail,
      code: values.code,
    });
    setSubmitting(false);
    if (!result.ok) {
      message.error(result.error.message || "验证失败，原邮箱保持有效");
      return;
    }
    const refresh = getCurrentUser();
    if (refresh) {
      saveSession({
        accessToken: token,
        refreshToken: window.localStorage.getItem("lifescale_user_refresh_token") ?? "",
        user: { ...refresh, email: result.value.email },
      });
    }
    message.success("新邮箱已验证并成为登录标识");
    close();
  }

  async function handlePhone(): Promise<void> {
    if (!accountPort) return;
    const token = getAccessToken();
    if (!token) {
      message.warning("请先登录");
      return;
    }
    const values = await phoneForm.validateFields();
    setSubmitting(true);
    const result = await accountPort.updatePhone(token, { phone: values.phone });
    setSubmitting(false);
    if (!result.ok) {
      message.error(mapProfileErrorMessage(result.error.code, result.error.message));
      return;
    }
    const refresh = getCurrentUser();
    if (refresh) {
      saveSession({
        accessToken: token,
        refreshToken: window.localStorage.getItem("lifescale_user_refresh_token") ?? "",
        user: { ...refresh, phone: result.value.phone, phoneVerified: false },
      });
    }
    message.success("手机号已更新，可用于手机号 + 密码登录");
    close();
  }

  return (
    <Modal
      cancelButtonProps={{ style: { display: "none" } }}
      footer={null}
      onCancel={close}
      open={open}
      title="个人资料"
      width={480}
      destroyOnHidden
    >
      {section === "menu" ? (
        <div style={{ display: "flex", flexDirection: "column", gap: 12 }}>
          <div>
            <strong>当前邮箱：</strong>{currentUser?.email ?? "—"}
          </div>
          <div>
            <strong>手机号：</strong>{currentUser?.phone ?? "—"}
            <span style={{ color: "#81766a", marginLeft: 8 }}>未完成短信验证，可使用密码登录</span>
          </div>
          <AntdButton onClick={() => { setSection("nickname"); }}>修改昵称</AntdButton>
          <AntdButton onClick={() => { setSection("email"); setEmailStep(0); }}>修改邮箱</AntdButton>
          <AntdButton onClick={() => { setSection("phone"); }}>修改手机号</AntdButton>
        </div>
      ) : section === "nickname" ? (
        <Form<NicknameValues>
          form={nicknameForm}
          layout="vertical"
          onFinish={() => { void handleNickname(); }}
          initialValues={{ nickname: currentUser?.nickname ?? "" }}
          preserve={false}
        >
          <Form.Item
            label="新昵称"
            name="nickname"
            rules={[
              { required: true, message: "请输入昵称" },
              { min: 1, max: 40, message: "昵称需 1-40 字符" },
            ]}
          >
            <Input maxLength={40} placeholder="1-40 字符" />
          </Form.Item>
          <Form.Item style={{ marginBottom: 0 }}>
            <AntdButton block htmlType="submit" loading={submitting} type="primary">保存</AntdButton>
          </Form.Item>
        </Form>
      ) : section === "email" ? (
        <>
          <Steps
            size="small"
            current={emailStep}
            items={[{ title: "新邮箱" }, { title: "验证码" }]}
            style={{ marginBottom: 16 }}
          />
          <Form<EmailValues> form={emailForm} layout="vertical" preserve={false}>
            {emailStep === 0 ? (
              <>
                <Form.Item
                  label="新邮箱"
                  name="newEmail"
                  rules={[
                    { required: true, message: "请输入新邮箱" },
                    { type: "email", message: "邮箱格式不正确" },
                  ]}
                >
                  <Input placeholder="name@example.com" />
                </Form.Item>
                <Form.Item style={{ marginBottom: 0 }}>
                  <AntdButton block loading={submitting} type="primary" onClick={() => { void handleEmailRequest(); }}>
                    发送验证码
                  </AntdButton>
                </Form.Item>
              </>
            ) : (
              <>
                <Form.Item
                  label="验证码"
                  name="code"
                  rules={[
                    { required: true, message: "请输入验证码" },
                    { len: 6, message: "验证码为 6 位" },
                  ]}
                >
                  <Input
                    maxLength={6}
                    placeholder="6 位验证码"
                    suffix={
                      <AntdButton
                        size="small"
                        disabled={emailResendIn > 0 || submitting}
                        loading={submitting}
                        onClick={() => { void handleEmailRequest(); }}
                        type="primary"
                      >
                        {emailResendIn > 0 ? `${emailResendIn}s 后重发` : "重新发送"}
                      </AntdButton>
                    }
                  />
                </Form.Item>
                <Form.Item style={{ marginBottom: 0 }}>
                  <AntdButton block loading={submitting} type="primary" onClick={() => { void handleEmailConfirm(); }}>
                    确认修改
                  </AntdButton>
                </Form.Item>
              </>
            )}
          </Form>
        </>
      ) : (
        <Form<PhoneValues> form={phoneForm} layout="vertical" onFinish={() => { void handlePhone(); }} preserve={false}>
          <Form.Item
            label="新手机号"
            name="phone"
            rules={[{ required: true, message: "请输入手机号" }]}
          >
            <Input placeholder="可用于手机号 + 密码登录" />
          </Form.Item>
          <p style={{ color: "#81766a", fontSize: 12, marginTop: -8 }}>
            暂不支持短信验证码登录；修改后旧手机号将不能再登录。
          </p>
          <Form.Item style={{ marginBottom: 0 }}>
            <AntdButton block htmlType="submit" loading={submitting} type="primary">保存</AntdButton>
          </Form.Item>
        </Form>
      )}
    </Modal>
  );
}

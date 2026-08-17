import { Alert, Button as AntdButton, Form, Input, Modal, App as AntdApp } from "antd";
import { useCallback, useEffect, useState } from "react";
import styles from "./RegisterPage.module.css";
import { RegisterPage } from "./RegisterPage";
import type { AccountPort } from "../../domain/ports";
import type { RegisterResponse } from "../../domain/model";
import { mapLoginErrorMessage } from "./accountMessages";
import { saveSession } from "./sessionStore";

interface LoginValues {
  identifier: string;
  password: string;
}

export type AuthMode = "login" | "register";

interface AccountAuthModalProps {
  open: boolean;
  onClose: () => void;
  initialMode?: AuthMode;
  onForgotPassword?: () => void;
  /**
   * 账号端口（真实后端适配）；未注入时仅用于本地演示模式。
   */
  accountPort?: AccountPort | undefined;
}

/**
 * 账号登录/注册弹窗（R-130 注册 + R-132 登录桌面端入口）。
 *
 * 交互：
 * - 默认显示登录表单（邮箱或手机号 + 密码 + 登录按钮）；
 * - 底部「没有账号？去注册」切换到注册流程（内嵌 RegisterPage）；
 * - 注册流程底部「已有账号？去登录」切回登录；
 * - 登录/注册成功后自动关闭弹窗。
 *
 * 登录使用统一 `/auth/login` identifier 契约，成功后持久化真实令牌。
 */
export function AccountAuthModal({
  open,
  onClose,
  initialMode = "login",
  onForgotPassword,
  accountPort,
}: AccountAuthModalProps): JSX.Element {
  const { message } = AntdApp.useApp();
  const [mode, setMode] = useState<AuthMode>(initialMode);
  const [loginForm] = Form.useForm<LoginValues>();
  const [submittingLogin, setSubmittingLogin] = useState(false);
  const [loginError, setLoginError] = useState<string | null>(null);

  useEffect(() => {
    if (open) {
      setMode(initialMode);
      setLoginError(null);
    }
  }, [initialMode, open]);

  const close = useCallback((): void => {
    setMode("login");
    setLoginError(null);
    loginForm.resetFields();
    onClose();
  }, [loginForm, onClose]);

  async function handleLogin(): Promise<void> {
    const values = await loginForm.validateFields();
    setLoginError(null);
    // 未注入真实端口（mock 模式）→ 保留 mock 行为，保证本地无后端可用
    if (!accountPort) {
      window.localStorage.setItem(
        "lifescale_user_access_token",
        `mock-user-${Date.now()}`,
      );
      message.success("登录成功（本地演示模式）");
      close();
      return;
    }
    setSubmittingLogin(true);
    const result = await accountPort.login({
      identifier: values.identifier.trim(),
      password: values.password,
      platform: "DESKTOP",
    });
    setSubmittingLogin(false);
    if (!result.ok) {
      const msg = mapLoginErrorMessage(result.error.code, result.error.message);
      setLoginError(msg);
      message.error(msg);
      return;
    }
    // 持久化真实令牌 + 用户资料（替换 v0.3.0 mock 假令牌）
    saveSession({
      accessToken: result.value.accessToken,
      refreshToken: result.value.refreshToken,
      user: result.value.user,
    });
    message.success("登录成功");
    close();
  }

  function handleRegisterSuccess(resp: RegisterResponse): void {
    // 注册接口已返回登录令牌，直接持久化实现"注册即登录"，无需再手动登录
    saveSession({
      accessToken: resp.accessToken,
      refreshToken: resp.refreshToken,
      user: resp.user,
    });
    message.success("注册成功，已自动登录");
    window.setTimeout(() => {
      close();
    }, 1200);
  }

  return (
    <Modal
      className={styles.authModal ?? ""}
      cancelButtonProps={{ style: { display: "none" } }}
      centered
      footer={null}
      onCancel={close}
      open={open}
      title={null}
      width={500}
      destroyOnHidden
    >
      <div className={styles.authBrand}>
        <span className={styles.authBrandMark}>L</span>
        <div>
          <strong>{mode === "login" ? "欢迎回来" : "创建 LifeScale 账号"}</strong>
          <small>账号服务与本地仓库彼此独立，本地记录始终属于你。</small>
        </div>
      </div>
      {mode === "login" ? (
        <>
          {loginError ? (
            <Alert className={styles.authError ?? ""} title={loginError} showIcon type="error" />
          ) : null}
          <Form<LoginValues>
            form={loginForm}
            layout="vertical"
            onFinish={() => {
              void handleLogin();
            }}
            requiredMark
            preserve={false}
          >
            <Form.Item
              label="邮箱或手机号"
              name="identifier"
              rules={[
                { required: true, message: "请输入邮箱或手机号" },
                {
                  validator: (_rule, value: string | undefined) => {
                    const input = value?.trim() ?? "";
                    const emailOk = /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(input);
                    const phoneOk = /^(?:(?:\+|00)?86)?1[3-9]\d{9}$/.test(input.replace(/[\s-]/g, ""));
                    return input.length === 0 || emailOk || phoneOk
                      ? Promise.resolve()
                      : Promise.reject(new Error("请输入正确的邮箱或手机号"));
                  },
                },
              ]}
            >
              <Input
                autoComplete="username"
                maxLength={128}
                placeholder="name@example.com / 13812345678"
              />
            </Form.Item>
            <Form.Item
              label="密码"
              name="password"
              rules={[{ required: true, message: "请输入密码" }]}
            >
              <Input.Password
                autoComplete="current-password"
                maxLength={64}
                placeholder="请输入密码"
              />
            </Form.Item>
            <div className={styles.formUtilityRow}>
              <span>手机号暂不支持验证码登录</span>
              <button
                onClick={() => {
                  if (onForgotPassword) {
                    loginForm.resetFields();
                    setLoginError(null);
                    onForgotPassword();
                  }
                }}
                type="button"
              >
                忘记密码？
              </button>
            </div>
            <Form.Item style={{ marginBottom: 0 }}>
              <AntdButton
                block
                htmlType="submit"
                loading={submittingLogin}
                type="primary"
              >
                登录
              </AntdButton>
            </Form.Item>
          </Form>
          <div className={styles.secondaryAction}>
            没有账号？
            <button
              onClick={() => {
                setMode("register");
                setLoginError(null);
              }}
              type="button"
            >
              去注册
            </button>
          </div>
        </>
      ) : (
        <>
          <RegisterPage onSuccess={handleRegisterSuccess} />
          <div className={styles.secondaryAction}>
            已有账号？
            <button
              onClick={() => {
                setMode("login");
                setLoginError(null);
              }}
              type="button"
            >
              去登录
            </button>
          </div>
        </>
      )}
    </Modal>
  );
}

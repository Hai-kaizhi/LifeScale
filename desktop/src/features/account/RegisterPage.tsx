import { Button as AntdButton, Form, Input } from "antd";
import { useCallback, useEffect, useMemo, useState } from "react";
import { useServices } from "../../app/ServicesContext";
import type { AccountError, RegisterResponse } from "../../domain/model";
import styles from "./RegisterPage.module.css";

const PLATFORM_TAG = "DESKTOP";
const CODE_RESEND_SECONDS = 60;

interface RegisterFormValues {
  email: string;
  phone: string;
  password: string;
  betaCode: string;
}

interface CodeFormValues {
  code: string;
}

interface RegisterPageProps {
  /** 注册成功后回调（由父组件关闭弹窗 / 进入登录态）。 */
  onSuccess?: (result: RegisterResponse) => void;
}

/** Numeric backend code → user-facing Chinese message. */
function describeAccountError(error: AccountError): string {
  switch (error.code) {
    case 40002:
      return "提交的信息有误，请检查邮箱、手机号与密码格式。";
    case 40901:
      return "该邮箱已注册，请直接登录。";
    case 40902:
      return "内测码无效或已不可用。";
    case 40903:
      return "邮箱验证失败，验证码可能已过期，请重新获取。";
    case 40904:
      return "验证码发送过频，请稍后再试。";
    case 40905:
      return "验证邮件发送失败，请稍后重试。";
    case 40920:
      return "该手机号已绑定其他账号。";
    default:
      return error.message.length > 0
        ? error.message
        : "操作未完成，请稍后重试。";
  }
}

/** Crude strength signal for the password helper text (no enforcement). */
function passwordStrengthLabel(password: string | undefined): {
  text: string;
  strength: "weak" | "medium" | "strong";
} {
  const value = password ?? "";
  if (value.length === 0) {
    return { text: "8–20 位，需同时包含字母与数字。", strength: "weak" };
  }
  const hasLetter = /[a-zA-Z]/.test(value);
  const hasDigit = /\d/.test(value);
  const longEnough = value.length >= 8;
  if (!longEnough || !hasLetter || !hasDigit) {
    return { text: "密码需 8–20 位且同时包含字母与数字。", strength: "weak" };
  }
  if (value.length >= 16) {
    return { text: "密码强度：高。", strength: "strong" };
  }
  return { text: "密码强度：中，建议更长或加入符号。", strength: "medium" };
}

/**
 * R-130 desktop registration flow. Two-step antd Form:
 *   1. fill email / phone / password / beta code → [发送验证码];
 *   2. enter 6-digit email code → [注册].
 *
 * 纯流程内容（无页面外壳/导航），可内嵌在 Modal 中。注册成功后调用 onSuccess
 * 回调，由父组件决定后续（关闭弹窗 / 进入登录态）。未配置账号服务时显示降级提示。
 */
export function RegisterPage({ onSuccess }: RegisterPageProps): JSX.Element {
  const services = useServices();
  const account = services.account;

  const [form] = Form.useForm<RegisterFormValues>();
  const [codeForm] = Form.useForm<CodeFormValues>();

  const [step, setStep] = useState<"form" | "code">("form");
  const [submittingCode, setSubmittingCode] = useState(false);
  const [submittingRegister, setSubmittingRegister] = useState(false);
  const [formError, setFormError] = useState<string | null>(null);
  const [registeredEmail, setRegisteredEmail] = useState<string>("");
  const [resendIn, setResendIn] = useState(0);
  const [result, setResult] = useState<RegisterResponse | null>(null);
  const [stepOneValues, setStepOneValues] =
    useState<RegisterFormValues | null>(null);

  useEffect(() => {
    if (resendIn <= 0) {
      return undefined;
    }
    const timer = window.setTimeout(() => {
      setResendIn((remaining) => Math.max(0, remaining - 1));
    }, 1000);
    return () => {
      window.clearTimeout(timer);
    };
  }, [resendIn]);

  const passwordValue = Form.useWatch("password", form);
  const passwordHint = useMemo(
    () => passwordStrengthLabel(passwordValue),
    [passwordValue],
  );

  const canSendCode = account !== undefined && !submittingCode;

  const handleSuccess = useCallback(
    (resp: RegisterResponse) => {
      setResult(resp);
      if (onSuccess !== undefined) {
        onSuccess(resp);
      }
    },
    [onSuccess],
  );

  async function handleSendCode(values: RegisterFormValues): Promise<void> {
    if (account === undefined) {
      setFormError("当前未配置账号服务，无法发送验证码。");
      return;
    }
    setSubmittingCode(true);
    setFormError(null);
    const email = values.email.trim();
    const phone = values.phone.trim();
    const betaCode = values.betaCode.trim();
    const outcome = await account.sendRegisterCode({
      email,
      phone,
      password: values.password,
      betaCode,
    });
    setSubmittingCode(false);
    if (!outcome.ok) {
      setFormError(describeAccountError(outcome.error));
      return;
    }
    setStepOneValues({ email, phone, password: values.password, betaCode });
    setRegisteredEmail(email);
    setResendIn(CODE_RESEND_SECONDS);
    setStep("code");
  }

  async function handleResendCode(): Promise<void> {
    if (account === undefined || resendIn > 0 || submittingCode) {
      return;
    }
    if (stepOneValues === null) {
      setFormError("请先回到第一步补全信息再重新发送验证码。");
      return;
    }
    setSubmittingCode(true);
    setFormError(null);
    const outcome = await account.sendRegisterCode({
      email: stepOneValues.email,
      phone: stepOneValues.phone,
      password: stepOneValues.password,
      betaCode: stepOneValues.betaCode,
    });
    setSubmittingCode(false);
    if (!outcome.ok) {
      setFormError(describeAccountError(outcome.error));
      return;
    }
    setResendIn(CODE_RESEND_SECONDS);
  }

  async function handleRegister(values: CodeFormValues): Promise<void> {
    if (account === undefined) {
      setFormError("当前未配置账号服务，无法完成注册。");
      return;
    }
    if (stepOneValues === null) {
      setFormError("请先回到第一步补全信息后再完成注册。");
      return;
    }
    setSubmittingRegister(true);
    setFormError(null);
    const outcome = await account.register({
      email: stepOneValues.email,
      phone: stepOneValues.phone,
      password: stepOneValues.password,
      betaCode: stepOneValues.betaCode,
      code: values.code.trim(),
      platform: PLATFORM_TAG,
    });
    setSubmittingRegister(false);
    if (!outcome.ok) {
      setFormError(describeAccountError(outcome.error));
      return;
    }
    handleSuccess(outcome.value);
  }

  function backToForm(): void {
    setStep("form");
    setFormError(null);
    setStepOneValues(null);
    codeForm.resetFields();
  }

  if (account === undefined) {
    return (
      <div className={styles.registerHeading}>
        <h1>注册 LifeScale 账号</h1>
        <span>
          当前运行环境未启用账号服务。本地记录不依赖账号，可继续使用本地文档库。
        </span>
      </div>
    );
  }

  if (result !== null) {
    return (
      <div className={styles.successPanel}>
        <h2>注册成功</h2>
        <span>已为你建立登录态，注册后可在多设备登录；本地记录不依赖账号。</span>
        <h3>欢迎，{result.user.nickname}</h3>
        <p>
          邮箱 {result.user.email} 已验证；手机号
          <span className={styles.unverifiedTag}>尚未短信验证</span>
          ，可直接用于手机号 + 密码登录，暂不支持验证码登录。
        </p>
        <dl className={styles.userMeta}>
          <dt>用户ID</dt>
          <dd>{result.user.userCode}</dd>
          <dt>邮箱</dt>
          <dd>{result.user.email}</dd>
          <dt>手机号</dt>
          <dd>{result.user.phone}</dd>
          <dt>状态</dt>
          <dd>{result.user.status}</dd>
        </dl>
      </div>
    );
  }

  return (
    <>
      <div className={styles.registerHeading}>
        <p>账号</p>
        <h1>注册 LifeScale 账号</h1>
        <span>注册后可在多设备登录；本地记录不依赖账号。</span>
      </div>

      {formError !== null ? (
        <div
          aria-live="assertive"
          role="alert"
          style={{
            marginBottom: 16,
            padding: "10px 12px",
            border: "1px solid var(--color-error)",
            borderRadius: 8,
            background: "var(--color-error-soft)",
            color: "var(--color-error-strong)",
            fontSize: 13,
          }}
        >
          {formError}
        </div>
      ) : null}

      {step === "form" ? (
        <Form<RegisterFormValues>
          form={form}
          layout="vertical"
          onFinish={(values) => {
            void handleSendCode(values);
          }}
          requiredMark
        >
          <Form.Item
            label="邮箱"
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
          <Form.Item
            label="手机号"
            name="phone"
            rules={[
              { required: true, message: "请输入手机号" },
              {
                pattern: /^\d{6,15}$/,
                message: "请输入有效的手机号（仅数字）",
              },
            ]}
          >
            <Input
              autoComplete="tel"
              maxLength={20}
              placeholder="可用于手机号 + 密码登录"
            />
          </Form.Item>
          <Form.Item
            extra={
              <span
                className={`${styles.passwordHint} ${
                  passwordHint.strength === "strong"
                    ? styles.isStrong
                    : passwordHint.strength === "weak"
                      ? styles.isWeak
                      : ""
                }`}
              >
                {passwordHint.text}
              </span>
            }
            label="密码"
            name="password"
            rules={[
              { required: true, message: "请输入密码" },
              { min: 8, message: "密码至少 8 位" },
              { max: 20, message: "密码不能超过 20 位" },
              {
                validator: (_rule, value: string) => {
                  if (value.length === 0) {
                    return Promise.resolve();
                  }
                  if (!/[a-zA-Z]/.test(value) || !/\d/.test(value)) {
                    return Promise.reject(
                      new Error("密码需同时包含字母与数字"),
                    );
                  }
                  return Promise.resolve();
                },
              },
            ]}
          >
            <Input.Password
              autoComplete="new-password"
              maxLength={20}
              placeholder="8–20 位，字母与数字组合"
            />
          </Form.Item>
          <Form.Item
            label="内测码"
            name="betaCode"
            rules={[{ required: true, message: "请输入内测码" }]}
          >
            <Input maxLength={64} placeholder="内测期间所需的邀请码" />
          </Form.Item>
          <Form.Item style={{ marginBottom: 0 }}>
            <AntdButton
              block
              disabled={!canSendCode}
              htmlType="submit"
              loading={submittingCode}
              type="primary"
            >
              发送验证码
            </AntdButton>
          </Form.Item>
        </Form>
      ) : (
        <>
          <div className={styles.codeNotice}>
            <strong>已向 {registeredEmail} 发送验证邮件</strong>
            <span>验证邮件 10 分钟内有效，请将邮件中的 6 位验证码填入下方。</span>
          </div>
          <Form<CodeFormValues>
            form={codeForm}
            layout="vertical"
            onFinish={(values) => {
              void handleRegister(values);
            }}
            requiredMark
          >
            <Form.Item
              label="邮箱验证码"
              name="code"
              rules={[
                { required: true, message: "请输入验证码" },
                {
                  pattern: /^\d{6}$/,
                  message: "请输入 6 位数字验证码",
                },
              ]}
            >
              <Input
                inputMode="numeric"
                maxLength={6}
                placeholder="6 位数字验证码"
                suffix={
                  <AntdButton
                    size="small"
                    disabled={resendIn > 0 || submittingCode}
                    loading={submittingCode}
                    onClick={() => {
                      void handleResendCode();
                    }}
                    type="primary"
                  >
                    {resendIn > 0 ? `${resendIn}s 后重发` : "重新发送"}
                  </AntdButton>
                }
              />
            </Form.Item>
            <div className={styles.formActions}>
              <AntdButton
                block
                disabled={submittingRegister}
                htmlType="submit"
                loading={submittingRegister}
                type="primary"
              >
                注册
              </AntdButton>
              <AntdButton block onClick={backToForm} type="link">
                返回修改信息
              </AntdButton>
            </div>
          </Form>
        </>
      )}
    </>
  );
}

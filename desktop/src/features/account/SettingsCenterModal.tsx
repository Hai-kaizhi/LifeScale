import {
  App as AntdApp,
  Alert,
  Button,
  Empty,
  Form,
  Input,
  Modal,
  Popconfirm,
  Tag,
} from "antd";
import {
  ArrowLeft,
  Check,
  Cloud,
  Database,
  Globe2,
  MonitorSmartphone,
  LockKeyhole,
  LogOut,
  Pencil,
  RefreshCw,
  Settings,
  Smartphone,
  Trash2,
  UserRound,
  X,
} from "lucide-react";
import { useCallback, useEffect, useState, type ReactNode } from "react";
import dayjs from "dayjs";
import type { AccountPort, FileWatchPort, SyncLocalPort, SyncPort } from "../../domain/ports";
import type { SessionItem, UserinfoResponse, Vault } from "../../domain/model";
import type { AuthMode } from "./AccountAuthModal";
import { mapChangePasswordErrorMessage, mapProfileErrorMessage } from "./accountMessages";
import { SyncPane } from "../sync/SyncPane";
import {
  clearSession,
  getAccessToken,
  getCurrentUser,
  saveSession,
} from "./sessionStore";
import styles from "./SettingsCenterModal.module.css";

type SettingsPane = "overview" | "profile" | "security" | "sessions" | "vault" | "sync";
type SubView = "view" | "change-password";

interface SettingsCenterModalProps {
  open: boolean;
  accountAvailable: boolean;
  loggedIn: boolean;
  user: UserinfoResponse | null;
  vault: Vault;
  accountPort?: AccountPort | undefined;
  syncPort?: SyncPort | undefined;
  syncLocal?: SyncLocalPort | undefined;
  watchPort?: FileWatchPort | undefined;
  initialPane?: SettingsPane;
  onClose: () => void;
  onOpenAuth: (mode: AuthMode) => void;
  onChangeVault: () => void;
  onLogout: () => void;
}

const NAV_ITEMS: ReadonlyArray<{
  id: SettingsPane;
  label: string;
  icon: typeof Settings;
}> = [
  { id: "overview", label: "账号概览", icon: Settings },
  { id: "profile", label: "个人资料", icon: UserRound },
  { id: "security", label: "账号安全", icon: LockKeyhole },
  { id: "sessions", label: "登录设备", icon: MonitorSmartphone },
  { id: "vault", label: "本地仓库", icon: Database },
  { id: "sync", label: "云同步", icon: Cloud },
];

function PaneHeading({ children, description }: { children: ReactNode; description: string }): JSX.Element {
  return (
    <header className={styles.paneHeading}>
      <h2>{children}</h2>
      <p>{description}</p>
    </header>
  );
}

function GuestAccountPane({
  accountAvailable,
  onOpenAuth,
}: {
  accountAvailable: boolean;
  onOpenAuth: (mode: AuthMode) => void;
}): JSX.Element {
  return (
    <div className={styles.guestCard}>
      <span className={styles.largeAvatar}><UserRound aria-hidden="true" /></span>
      <div>
        <h3>{accountAvailable ? "登录后管理你的 LifeScale 账号" : "当前为本地模式"}</h3>
        <p>
          {accountAvailable
            ? "登录用于账号资料与设备管理；本地仓库和记录不依赖账号。"
            : "当前运行环境未配置账号服务，本地仓库仍可完整使用。"}
        </p>
      </div>
      {accountAvailable ? (
        <div className={styles.inlineActions}>
          <Button onClick={() => { onOpenAuth("login"); }} type="primary">登录</Button>
          <Button onClick={() => { onOpenAuth("register"); }}>创建账号</Button>
        </div>
      ) : null}
    </div>
  );
}

function sessionPlatform(item: SessionItem): { icon: ReactNode; label: string } {
  switch (item.platform?.toUpperCase()) {
    case "ANDROID":
      return { icon: <Smartphone aria-hidden="true" />, label: "Android 设备" };
    case "WEB":
      return { icon: <Globe2 aria-hidden="true" />, label: "网页端" };
    case "DESKTOP":
      return { icon: <MonitorSmartphone aria-hidden="true" />, label: "Windows 桌面端" };
    default:
      return { icon: <MonitorSmartphone aria-hidden="true" />, label: "未知设备" };
  }
}

function sessionName(item: SessionItem): string {
  const { label } = sessionPlatform(item);
  if (!item.deviceId) {
    return item.platform ? `${label} · 旧版记录` : "旧版未知设备";
  }
  const suffix = item.deviceId.replaceAll("-", "").slice(-6).toUpperCase();
  return suffix.length > 0 ? `${label} · ${suffix}` : label;
}

function formatSessionTime(value: string | null): string {
  if (!value) return "—";
  const parsed = dayjs(value);
  return parsed.isValid() ? parsed.format("YYYY-MM-DD HH:mm") : "—";
}

function sessionStatus(status: string): { color: string; label: string } {
  switch (status) {
    case "ACTIVE": return { color: "green", label: "有效" };
    case "REVOKED": return { color: "red", label: "已退出" };
    case "EXPIRED": return { color: "default", label: "已过期" };
    default: return { color: "default", label: status || "未知" };
  }
}

interface NicknameValues {
  nickname: string;
}
interface ChangeValues {
  oldPassword: string;
  newPassword: string;
  confirmNewPassword: string;
}

export function SettingsCenterModal({
  accountAvailable,
  loggedIn,
  accountPort,
  syncPort,
  syncLocal,
  watchPort,
  initialPane,
  onChangeVault,
  onClose,
  onLogout,
  onOpenAuth,
  open,
  user,
  vault,
}: SettingsCenterModalProps): JSX.Element {
  const { message } = AntdApp.useApp();
  const [pane, setPane] = useState<SettingsPane>("overview");
  const [subView, setSubView] = useState<SubView>("view");

  // 个人资料编辑：昵称 / 手机号 表单
  const [nicknameForm] = Form.useForm<NicknameValues>();
  const nicknameDraft: string | undefined = Form.useWatch("nickname", nicknameForm);
  const [profileSubmitting, setProfileSubmitting] = useState(false);
  const [editingNickname, setEditingNickname] = useState(false);

  // 修改密码表单
  const [pwdForm] = Form.useForm<ChangeValues>();
  const [pwdSubmitting, setPwdSubmitting] = useState(false);
  const [deletingAccount, setDeletingAccount] = useState(false);

  // 登录设备列表
  const [sessions, setSessions] = useState<SessionItem[]>([]);
  const [sessionsLoading, setSessionsLoading] = useState(false);
  const [sessionsError, setSessionsError] = useState<string | null>(null);

  useEffect(() => {
    if (open) {
      setPane(initialPane ?? "overview");
      setSubView("view");
      setEditingNickname(false);
    }
  }, [open, initialPane]);

  // 切换 pane 时重置子视图
  const goPane = useCallback((p: SettingsPane): void => {
    setPane(p);
    setSubView("view");
    setEditingNickname(false);
  }, []);

  // ===== 个人资料编辑 =====
  async function handleNicknameSave(): Promise<void> {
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
    setProfileSubmitting(true);
    const nickname = values.nickname.trim();
    const result = await accountPort.updateProfile(token, { nickname });
    setProfileSubmitting(false);
    if (!result.ok) {
      message.error(mapProfileErrorMessage(result.error.code, result.error.message));
      return;
    }
    const refresh = getCurrentUser();
    if (refresh) {
      saveSession({
        accessToken: token,
        refreshToken: window.localStorage.getItem("lifescale_user_refresh_token") ?? "",
        user: { ...refresh, nickname: result.value.nickname },
      });
    }
    message.success("昵称已更新");
    nicknameForm.setFieldsValue({ nickname: result.value.nickname });
    setEditingNickname(false);
  }

  // ===== 修改密码 =====
  async function handleChangePassword(): Promise<void> {
    if (!accountPort) {
      message.warning("账号服务未接入");
      return;
    }
    const accessToken = getAccessToken();
    if (!accessToken) {
      message.warning("请先登录后再修改密码");
      return;
    }
    const values = await pwdForm.validateFields();
    setPwdSubmitting(true);
    const result = await accountPort.changePassword(accessToken, {
      oldPassword: values.oldPassword,
      newPassword: values.newPassword,
    });
    setPwdSubmitting(false);
    if (!result.ok) {
      if (result.error.code === 40101) {
        clearSession();
      }
      message.error(mapChangePasswordErrorMessage(result.error.code, result.error.message));
      return;
    }
    message.success("密码修改成功，其他设备需重新登录");
    pwdForm.resetFields();
    setSubView("view");
  }

  async function handleDeleteAccount(): Promise<void> {
    const token = getAccessToken();
    if (!accountPort || !token) return;
    setDeletingAccount(true);
    const result = await accountPort.deleteAccount(token);
    setDeletingAccount(false);
    if (!result.ok) {
      message.error(result.error.message || "账号注销失败，请稍后重试");
      return;
    }
    if (syncLocal) {
      // 队列与本地文件保留，只关闭同步请求能力。
      await syncLocal.setState(vault.id, { enabled: false, vaultId: "", cursor: "" });
    }
    message.success("账号已注销，云端数据正在清理，本机文件已保留");
    onLogout();
  }

  // ===== 登录设备列表 =====
  const loadSessions = useCallback(async (): Promise<void> => {
    if (!accountPort) {
      message.warning("账号服务未接入");
      return;
    }
    const token = getAccessToken();
    if (!token) {
      message.warning("请先登录");
      return;
    }
    setSessionsLoading(true);
    setSessionsError(null);
    const result = await accountPort.listSessions(token);
    setSessionsLoading(false);
    if (!result.ok) {
      setSessions([]);
      setSessionsError(result.error.message || "登录设备加载失败，请稍后重试。");
      return;
    }
    setSessions(result.value);
  }, [accountPort, message]);

  // 切换到 sessions pane 时自动加载
  useEffect(() => {
    if (open && pane === "sessions" && loggedIn && accountPort) {
      void loadSessions();
    }
  }, [open, pane, loggedIn, accountPort, loadSessions]);

  async function handleRevokeSession(jti: string): Promise<void> {
    if (!accountPort) return;
    const token = getAccessToken();
    if (!token) return;
    const result = await accountPort.revokeSession(token, jti);
    if (!result.ok) {
      message.error(result.error.message || "撤销失败");
      return;
    }
    message.success("已撤销该设备登录状态");
    await loadSessions();
  }

  async function handleRevokeOtherSessions(): Promise<void> {
    if (!accountPort) return;
    const token = getAccessToken();
    if (!token) return;
    const result = await accountPort.revokeOtherSessions(token);
    if (!result.ok) {
      message.error(result.error.message || "撤销失败");
      return;
    }
    message.success(`已撤销 ${result.value} 个其他设备会话`);
    await loadSessions();
  }

  let content: ReactNode;
  if (pane === "vault") {
    content = (
      <>
        <PaneHeading description="仓库保存在你的设备上，账号状态不会影响本地数据。">本地仓库</PaneHeading>
        <section className={styles.vaultCard}>
          <div className={styles.vaultIcon}><Database aria-hidden="true" /></div>
          <div>
            <small>当前仓库</small>
            <strong>{vault.name}</strong>
            <span title={vault.path}>{vault.path}</span>
          </div>
          <Button onClick={onChangeVault}>更换本地仓库</Button>
        </section>
      </>
    );
  } else if (pane === "sync") {
    content = (
      <SyncPane
        loggedIn={loggedIn}
        accountAvailable={accountAvailable}
        vaultId={vault.id}
        syncPort={syncPort}
        syncLocal={syncLocal}
        watchPort={watchPort}
        accessToken={getAccessToken()}
        onRequireLogin={() => { onOpenAuth("login"); }}
      />
    );
  } else if (!loggedIn || user === null) {
    content = (
      <>
        <PaneHeading description="账号与本地仓库相互独立。">{pane === "overview" ? "账号概览" : "需要登录"}</PaneHeading>
        <GuestAccountPane accountAvailable={accountAvailable} onOpenAuth={onOpenAuth} />
      </>
    );
  } else if (pane === "profile") {
    content = (
      <>
        <PaneHeading description="查看账号资料，并在当前位置修改昵称。">个人资料</PaneHeading>
        <section className={styles.detailCard}>
          <div className={styles.profileRow}>
            <span className={styles.profileLabel}>昵称</span>
            {editingNickname ? (
              <Form<NicknameValues>
                className={styles.nicknameForm}
                form={nicknameForm}
                onFinish={() => { void handleNicknameSave(); }}
              >
                <Form.Item
                  name="nickname"
                  rules={[
                    { required: true, whitespace: true, message: "请输入昵称" },
                    { max: 40, message: "昵称不能超过 40 个字符" },
                    {
                      validator: (_, value?: string) =>
                        value?.trim().length
                          ? Promise.resolve()
                          : Promise.reject(new Error("请输入昵称")),
                    },
                  ]}
                >
                  <Input aria-label="新昵称" autoFocus maxLength={40} />
                </Form.Item>
                <Button
                  aria-label="保存昵称"
                  disabled={!nicknameDraft || nicknameDraft.trim() === (user.nickname || "").trim()}
                  htmlType="submit"
                  icon={<Check aria-hidden="true" size={16} />}
                  loading={profileSubmitting}
                  type="primary"
                />
                <Button
                  aria-label="取消编辑昵称"
                  disabled={profileSubmitting}
                  icon={<X aria-hidden="true" size={16} />}
                  onClick={() => { setEditingNickname(false); nicknameForm.resetFields(); }}
                />
              </Form>
            ) : (
              <>
                <span className={styles.profileValue}>{user.nickname || "未设置"}</span>
                <Button
                  aria-label="编辑昵称"
                  icon={<Pencil aria-hidden="true" size={15} />}
                  onClick={() => {
                    nicknameForm.setFieldsValue({ nickname: user.nickname || "" });
                    setEditingNickname(true);
                  }}
                  type="text"
                />
              </>
            )}
          </div>
          <div className={styles.profileRow}>
            <span className={styles.profileLabel}>邮箱</span>
            <span className={styles.profileValue}>{user.email}</span>
            <Tag color="green">已验证</Tag>
          </div>
          <div className={styles.profileRow}>
            <span className={styles.profileLabel}>手机号</span>
            <span className={styles.profileValue}>{user.phone || "未设置"}</span>
            <Tag color={user.phoneVerified ? "green" : "default"}>
              {user.phoneVerified ? "已验证" : "未验证"}
            </Tag>
          </div>
        </section>
      </>
    );
  } else if (pane === "security") {
    if (subView === "change-password") {
      content = (
        <>
          <button className={styles.backBtn} onClick={() => { setSubView("view"); }} type="button">
            <ArrowLeft aria-hidden="true" size={16} /><span>返回账号安全</span>
          </button>
          <PaneHeading description="密码修改后，其他设备会被要求重新登录。">修改密码</PaneHeading>
          <section className={styles.detailCard}>
            <Form<ChangeValues>
              form={pwdForm}
              layout="vertical"
              onFinish={() => { void handleChangePassword(); }}
              preserve={false}
            >
              <Form.Item label="原密码" name="oldPassword" rules={[{ required: true, message: "请输入原密码" }]}>
                <Input.Password maxLength={20} placeholder="请输入当前密码" />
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
                <Button block htmlType="submit" loading={pwdSubmitting} type="primary">确认修改</Button>
              </Form.Item>
            </Form>
          </section>
        </>
      );
    } else {
      content = (
        <>
          <PaneHeading description="密码修改后，其他设备会被要求重新登录。">账号安全</PaneHeading>
          <div className={styles.actionList}>
            <button onClick={() => { setSubView("change-password"); }} type="button">
              <LockKeyhole aria-hidden="true" /><span><strong>修改密码</strong><small>验证当前密码后设置新密码</small></span>
            </button>
            <Popconfirm
              title="确定退出当前账号？"
              description="退出后本地仓库仍可使用，下次需重新登录。"
              okText="退出"
              cancelText="取消"
              okButtonProps={{ danger: true }}
              onConfirm={onLogout}
            >
              <button className={styles.dangerAction} type="button">
                <LogOut aria-hidden="true" /><span><strong>退出当前账号</strong><small>退出后本地仓库仍可使用</small></span>
              </button>
            </Popconfirm>
            <Popconfirm
              title="永久注销 LifeScale 账号？"
              description="全部设备将立即退出；云端文件、版本历史、冲突和删除标记将被清除。本机仓库与本地回收站会保留。此操作不可撤销。"
              okText="确认永久注销"
              cancelText="取消"
              okButtonProps={{ danger: true, loading: deletingAccount }}
              onConfirm={() => { return handleDeleteAccount(); }}
            >
              <button className={styles.dangerAction} disabled={deletingAccount} type="button">
                <Trash2 aria-hidden="true" /><span><strong>注销账号</strong><small>清除云端账号数据，本机文件保留</small></span>
              </button>
            </Popconfirm>
          </div>
        </>
      );
    }
  } else if (pane === "sessions") {
    const activeOtherCount = sessions.filter((item) => item.status === "ACTIVE" && !item.isCurrent).length;
    content = (
      <>
        <PaneHeading description="查看当前及其他设备，并撤销不再使用的会话。">登录设备</PaneHeading>
        <div className={styles.sessionToolbar}>
          <Button icon={<RefreshCw size={14} />} onClick={() => { void loadSessions(); }} loading={sessionsLoading}>刷新</Button>
          <Popconfirm
            title="撤销全部其他设备？"
            description="其他设备下次刷新时将被要求重新登录"
            onConfirm={() => { void handleRevokeOtherSessions(); }}
          >
            <Button danger disabled={activeOtherCount === 0}>退出全部其他设备</Button>
          </Popconfirm>
        </div>
        {sessionsError ? (
          <Alert
            action={<Button onClick={() => { void loadSessions(); }} size="small">重试</Button>}
            title="登录设备加载失败"
            description={sessionsError}
            showIcon
            type="error"
          />
        ) : (
          <div className={styles.sessionList ?? ""} aria-busy={sessionsLoading}>
            {sessionsLoading ? (
              <div className={styles.sessionEmpty}>正在加载登录设备…</div>
            ) : sessions.length === 0 ? (
              <Empty image={Empty.PRESENTED_IMAGE_SIMPLE} description="暂无登录设备记录" />
            ) : sessions.map((item) => {
              const platform = sessionPlatform(item);
              const status = sessionStatus(item.status);
              const actions: ReactNode[] = [
                item.isCurrent
                  ? <Tag color="blue" key="current">本设备 · 当前</Tag>
                  : <Tag color={status.color} key="status">{status.label}</Tag>,
              ];
              if (!item.isCurrent && item.status === "ACTIVE") {
                actions.push(
                  <Popconfirm
                    key="revoke"
                    title="退出该设备？"
                    description="该设备下次连接账号服务时需要重新登录。"
                    onConfirm={() => { void handleRevokeSession(item.jti); }}
                  >
                    <Button size="small" danger>退出此设备</Button>
                  </Popconfirm>,
                );
              }
              return (
                <div className={styles.sessionItem} key={item.jti}>
                  <span className={styles.sessionIcon}>{platform.icon}</span>
                  <div className={styles.sessionMeta}>
                    <span className={styles.sessionTitle}>{sessionName(item)}</span>
                    <span className={styles.sessionTimes}>
                      <span>登录时间 {formatSessionTime(item.gmtCreate)}</span>
                      <span>最近活动 {formatSessionTime(item.gmtActive)}</span>
                    </span>
                  </div>
                  {actions.length > 0 ? (
                    <div className={styles.sessionActions}>
                      {actions.map((action, index) => (
                        <span key={`${item.jti}:${index}`}>{action}</span>
                      ))}
                    </div>
                  ) : null}
                </div>
              );
            })}
          </div>
        )}
      </>
    );
  } else {
    content = (
      <>
        <PaneHeading description="在这里统一管理账号、安全与本地仓库。">账号概览</PaneHeading>
        <section className={styles.accountHero}>
          <span className={styles.largeAvatar}>{(user.nickname || user.email).slice(0, 1).toUpperCase()}</span>
          <div><h3>{user.nickname || "LifeScale 用户"}</h3><p>{user.email}</p><small>{user.phone || "未设置手机号"}</small></div>
          <Button onClick={() => { goPane("profile"); }}>查看资料</Button>
        </section>
        <div className={styles.summaryGrid}>
          <button onClick={() => { goPane("security"); }} type="button"><LockKeyhole aria-hidden="true" /><strong>账号安全</strong><span>修改密码与退出登录</span></button>
          <button onClick={() => { goPane("sessions"); }} type="button"><MonitorSmartphone aria-hidden="true" /><strong>登录设备</strong><span>查看和撤销设备会话</span></button>
          <button onClick={() => { goPane("vault"); }} type="button"><Database aria-hidden="true" /><strong>本地仓库</strong><span>{vault.name}</span></button>
        </div>
      </>
    );
  }

  return (
    <Modal
      className={styles.settingsModal ?? ""}
      centered
      destroyOnHidden
      footer={null}
      onCancel={onClose}
      open={open}
      styles={{
        body: { height: "100%" },
        container: {
          height: "min(600px, calc(100vh - 48px))",
          overflow: "hidden",
          padding: 0,
        },
      }}
      title={<span className={styles.modalAccessibleTitle}>设置中心</span>}
      width={760}
    >
      <div className={styles.layout}>
        <nav aria-label="设置分类">
          <h1 className={styles.sidebarTitle}>设置中心</h1>
          {NAV_ITEMS.map(({ icon: Icon, id, label }) => (
            <button aria-current={pane === id ? "page" : undefined} key={id} onClick={() => { goPane(id); }} type="button">
              <Icon aria-hidden="true" /><span>{label}</span>
            </button>
          ))}
        </nav>
        <main>{content}</main>
      </div>
    </Modal>
  );
}

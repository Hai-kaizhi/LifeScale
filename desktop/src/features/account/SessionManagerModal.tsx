import { App as AntdApp, Button as AntdButton, List, Modal, Popconfirm, Tag } from "antd";
import { useCallback, useState } from "react";
import type { AccountPort } from "../../domain/ports";
import type { SessionItem } from "../../domain/model";
import { getAccessToken } from "./sessionStore";

interface SessionManagerModalProps {
  open: boolean;
  onClose: () => void;
  accountPort?: AccountPort | undefined;
}

/**
 * 登录设备管理弹窗（R-139 会话列表与多端撤销）。
 *
 * 列出本人当前及其他登录会话；当前会话单独标记（通过退出 R-134 结束，不在此撤销）；
 * 撤销其他会话需二次确认；目标已过期撤销幂等成功。
 */
export function SessionManagerModal({
  open,
  onClose,
  accountPort,
}: SessionManagerModalProps): JSX.Element {
  const { message } = AntdApp.useApp();
  const [sessions, setSessions] = useState<SessionItem[]>([]);
  const [loading, setLoading] = useState(false);

  const load = useCallback(async (): Promise<void> => {
    if (!accountPort) {
      message.warning("账号服务未接入");
      return;
    }
    const token = getAccessToken();
    if (!token) {
      message.warning("请先登录");
      return;
    }
    setLoading(true);
    const result = await accountPort.listSessions(token);
    setLoading(false);
    if (!result.ok) {
      message.error(result.error.message || "加载失败");
      return;
    }
    setSessions(result.value);
  }, [accountPort, message]);

  const handleRevoke = useCallback(
    async (jti: string): Promise<void> => {
      if (!accountPort) return;
      const token = getAccessToken();
      if (!token) return;
      const result = await accountPort.revokeSession(token, jti);
      if (!result.ok) {
        message.error(result.error.message || "撤销失败");
        return;
      }
      message.success("已撤销该设备登录状态");
      await load();
    },
    [accountPort, message, load],
  );

  const handleRevokeOthers = useCallback(async (): Promise<void> => {
    if (!accountPort) return;
    const token = getAccessToken();
    if (!token) return;
    const result = await accountPort.revokeOtherSessions(token);
    if (!result.ok) {
      message.error(result.error.message || "撤销失败");
      return;
    }
    message.success(`已撤销 ${result.value} 个其他设备会话`);
    await load();
  }, [accountPort, message, load]);

  return (
    <Modal
      cancelButtonProps={{ style: { display: "none" } }}
      footer={null}
      onCancel={onClose}
      open={open}
      title="登录设备管理"
      width={520}
      destroyOnHidden
    >
      <div style={{ display: "flex", justifyContent: "space-between", marginBottom: 12 }}>
        <AntdButton onClick={() => { void load(); }} loading={loading}>刷新</AntdButton>
        <Popconfirm
          title="撤销全部其他设备？"
          description="其他设备下次刷新时将被要求重新登录"
          onConfirm={() => { void handleRevokeOthers(); }}
        >
          <AntdButton danger>撤销全部其他设备</AntdButton>
        </Popconfirm>
      </div>
      <List<SessionItem>
        dataSource={sessions}
        loading={loading}
        locale={{ emptyText: "点击刷新查看登录设备" }}
        renderItem={(item) => (
          <List.Item
            actions={
              item.isCurrent
                ? [<Tag color="blue" key="current">本设备 · 当前</Tag>]
                : [
                    <Popconfirm
                      key="revoke"
                      title="撤销该设备登录状态？"
                      onConfirm={() => { void handleRevoke(item.jti); }}
                    >
                      <AntdButton size="small" danger>撤销</AntdButton>
                    </Popconfirm>,
                  ]
            }
          >
            <List.Item.Meta
              title={`${item.deviceId ?? "未知设备"} · ${item.platform ?? ""}`}
              description={`最近活动：${item.gmtActive ?? "—"} · IP：${item.clientIp ?? "—"} · 状态：${item.status}`}
            />
          </List.Item>
        )}
      />
    </Modal>
  );
}

import { Alert, App, Button, Drawer, Empty, Spin, Table, Tag } from "antd";
import { RotateCcw } from "lucide-react";
import { useCallback, useEffect, useState } from "react";
import type { SyncLocalPort, SyncPort } from "../../domain/ports";
import type { SyncFileBaseline, VersionEntry } from "../../domain/model";
import { getAccessToken } from "../account/sessionStore";

export default function VersionHistoryDialog({
  open, vaultId, path, syncPort, syncLocal, onClose, onApplied,
}: {
  open: boolean;
  vaultId: string;
  path: string;
  syncPort: SyncPort;
  syncLocal: SyncLocalPort;
  onClose: () => void;
  onApplied: () => void | Promise<void>;
}): JSX.Element {
  const { modal, message } = App.useApp();
  const [baseline, setBaseline] = useState<SyncFileBaseline | null>(null);
  const [versions, setVersions] = useState<VersionEntry[]>([]);
  const [loading, setLoading] = useState(false);
  const [restoring, setRestoring] = useState<number | null>(null);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async (): Promise<void> => {
    const token = getAccessToken();
    if (!token) {
      setError("登录已失效，请重新登录后查看版本历史。");
      return;
    }
    setLoading(true);
    setError(null);
    const mapping = await syncLocal.getBaseline(vaultId, path);
    if (!mapping.ok || !mapping.value) {
      setBaseline(null);
      setError("此文件尚未建立云端对象映射，请先完成一次同步。");
      setLoading(false);
      return;
    }
    setBaseline(mapping.value);
    const result = await syncPort.listVersions(token, mapping.value.objectId);
    if (result.ok) setVersions(result.value.versions);
    else setError(result.error.message);
    setLoading(false);
  }, [syncLocal, syncPort, vaultId, path]);

  useEffect(() => { if (open) void load(); }, [open, load]);

  const confirmRestore = (version: VersionEntry): void => {
    modal.confirm({
      title: "恢复这个历史版本？",
      content: `将恢复 ${formatTime(version.gmtCreate)} 的版本（${formatBytes(version.size)}），并覆盖当前文件。当前内容会按设备来源规则保留为历史版本。`,
      okText: "恢复并覆盖",
      cancelText: "取消",
      onOk: async () => {
        const token = getAccessToken();
        if (!token || !baseline) return;
        setRestoring(version.versionNo);
        setError(null);
        const rolled = await syncPort.rollback(token, baseline.objectId, {
          targetVersionNo: version.versionNo,
          mutationId: `rollback:${crypto.randomUUID()}`,
        });
        if (!rolled.ok) {
          setError(rolled.error.message);
          setRestoring(null);
          return;
        }
        const content = await syncPort.downloadContent(token, baseline.objectId, rolled.value.versionNo);
        if (!content.ok) {
          setError(`云端已完成回滚，但本机下载失败：${content.error.message}`);
          setRestoring(null);
          return;
        }
        const payload: Parameters<SyncLocalPort["applyRemoteChange"]>[1] = {
          kind: "UPSERT", path, contentBytes: new Uint8Array(content.value),
          mutationId: `remote:ROLLBACK:${baseline.objectId}:${rolled.value.versionNo}`,
        };
        if (rolled.value.contentHash) payload.contentHash = rolled.value.contentHash;
        const applied = await syncLocal.applyRemoteChange(vaultId, payload);
        if (!applied.ok) {
          setError("回滚已提交，但本机原子写入失败；当前本地文件保持不变，请立即同步重试。");
          setRestoring(null);
          return;
        }
        await syncLocal.upsertBaseline(vaultId, {
          normalizedPath: path,
          objectId: baseline.objectId,
          serverVersion: rolled.value.versionNo,
          baselineHash: rolled.value.contentHash,
          lastSourceDeviceId: "",
        });
        await onApplied();
        message.success("历史版本已恢复");
        setRestoring(null);
        await load();
      },
    });
  };

  return (
    <Drawer open={open} onClose={onClose} title="版本历史" width={760} destroyOnHidden>
      <div style={{ marginBottom: 16 }}>
        <strong>{path.split("/").at(-1)}</strong>
        <div style={{ color: "var(--color-text-secondary)", marginTop: 4 }}>
          仅展示当前版本和最近 90 天因设备来源切换形成的历史版本
        </div>
      </div>
      {error ? (
        <Alert type="error" showIcon title={error} action={<Button size="small" onClick={() => void load()}>重试</Button>} />
      ) : null}
      {loading ? <div style={{ padding: 48, textAlign: "center" }}><Spin /></div> : (
        versions.length === 0 ? <Empty description="暂无历史版本" /> : (
          <Table
            rowKey="versionNo"
            pagination={false}
            dataSource={versions}
            columns={[
              { title: "时间", dataIndex: "gmtCreate", render: (value: string) => formatTime(value) },
              { title: "大小", dataIndex: "size", width: 110, render: (value: number) => formatBytes(value) },
              {
                title: "版本", width: 130,
                render: (_value: unknown, row: VersionEntry) => row.current ? <Tag>当前版本</Tag> : "历史版本",
              },
              {
                title: "", width: 80, align: "right",
                render: (_value: unknown, row: VersionEntry) => row.current ? null : (
                  <Button
                    type="text"
                    aria-label={`恢复 ${formatTime(row.gmtCreate)} 的版本`}
                    icon={<RotateCcw size={16} />}
                    loading={restoring === row.versionNo}
                    onClick={() => confirmRestore(row)}
                  />
                ),
              },
            ]}
          />
        )
      )}
      {!loading && versions.length === 1 ? (
        <div style={{ textAlign: "center", color: "var(--color-text-secondary)", padding: 24 }}>暂无历史版本</div>
      ) : null}
    </Drawer>
  );
}

function formatTime(value: string): string {
  return new Intl.DateTimeFormat("zh-CN", {
    year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit",
  }).format(new Date(value));
}

function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
}

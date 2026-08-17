import { Alert, App as AntdApp, Button, Modal, Progress, Result, Tag } from "antd";
import { CheckCircle2, Cloud, CloudOff, Power, RefreshCw } from "lucide-react";
import { useCallback, useEffect, useState } from "react";
import type { FileWatchPort, SyncLocalPort, SyncPort } from "../../domain/ports";
import type { AnalysisResponse, LocalManifestEntry, SyncRunStatus, SyncState } from "../../domain/model";
import { CloudFilesSection } from "./CloudFilesSection";
import { DisableSyncModal } from "./DisableSyncModal";
import { FirstSyncWizard } from "./FirstSyncWizard";
import { useSyncRunner } from "./SyncRunnerContext";
import type { SyncPathKind } from "./syncMessages";
import styles from "./SyncPane.module.css";

export interface SyncPaneProps {
  loggedIn: boolean;
  accountAvailable: boolean;
  vaultId: string;
  syncPort?: SyncPort | undefined;
  syncLocal?: SyncLocalPort | undefined;
  watchPort?: FileWatchPort | undefined;
  accessToken: string | null;
  onRequireLogin: () => void;
}

type UploadState =
  | { kind: "idle" }
  | { kind: "scanning" }
  | { kind: "wizard"; entries: LocalManifestEntry[] }
  | { kind: "running"; done: number; total: number; label: string }
  | { kind: "done"; path: SyncPathKind }
  | { kind: "error"; message: string };

const DEFAULT_SYNC_STATE: SyncState = { enabled: false, vaultId: "", cursor: "" };
const DEFAULT_RUN_STATUS: SyncRunStatus = {
  phase: "idle",
  pendingCount: 0,
  conflictCount: 0,
  lastSyncRev: 0,
  lastSyncAt: null,
  lastError: null,
  quotaUsed: 0,
  quotaLimit: 0,
};

const PHASE_TEXT: Record<SyncRunStatus["phase"], string> = {
  idle: "已同步",
  syncing: "同步中",
  "waiting-network": "等待网络",
  "error-retryable": "可重试错误",
  "conflict-pending": "冲突待处理",
  paused: "已暂停",
};

export function SyncPane({
  loggedIn,
  accountAvailable,
  vaultId,
  syncPort,
  syncLocal,
  accessToken,
  onRequireLogin,
}: SyncPaneProps): JSX.Element {
  const { message } = AntdApp.useApp();
  const ctx = useSyncRunner();
  const syncState = ctx?.syncState ?? DEFAULT_SYNC_STATE;
  const cloudStatus = ctx?.cloudStatus ?? null;
  const stateRefreshing = ctx?.stateRefreshing ?? false;
  const stateError = ctx?.stateError ?? null;
  const runStatus = ctx?.runStatus ?? DEFAULT_RUN_STATUS;
  const [upload, setUpload] = useState<UploadState>({ kind: "idle" });
  const [disableOpen, setDisableOpen] = useState(false);
  const [nowSyncing, setNowSyncing] = useState(false);

  const loadState = useCallback(async (): Promise<void> => {
    await ctx?.reloadState();
  }, [ctx]);

  // 设置中心的同步页可能在后端升级前已经打开过；每次重新进入都主动与云端对账。
  useEffect(() => {
    void loadState();
  }, [loadState]);

  const handleEnable = useCallback(async (): Promise<void> => {
    if (!loggedIn) {
      onRequireLogin();
      return;
    }
    if (!syncLocal || !syncPort) {
      return;
    }
    setUpload({ kind: "scanning" });
    const manifest = await syncLocal.scanLocalManifest(vaultId);
    if (!manifest.ok) {
      setUpload({ kind: "error", message: manifest.error.message });
      return;
    }
    setUpload({ kind: "wizard", entries: manifest.value });
  }, [loggedIn, syncLocal, syncPort, vaultId, onRequireLogin]);

  const handleConfirm = useCallback(
    async (path: SyncPathKind, analysis: AnalysisResponse): Promise<void> => {
      if (!syncLocal || !syncPort || !accessToken) {
        setUpload({ kind: "error", message: "同步未就绪，请稍后重试。" });
        return;
      }
      void analysis;

      const initial = await executeInitialSync({
        path,
        syncLocal,
        syncPort,
        accessToken,
        vaultId,
        onProgress: (done, total, label) => setUpload({ kind: "running", done, total, label }),
      });
      if (!initial.ok) {
        setUpload({ kind: "error", message: initial.message });
        return;
      }

      // 全部上传完成（或非上传路径）：建立基线
      setUpload({
        kind: "running",
        done: 0,
        total: 1,
        label: path === "RESTORE" ? "正在从云端恢复…" : "正在建立云端基线…",
      });
      const baseline = await syncPort.commitBaseline(accessToken, {
        path,
        mutationId: `baseline:${vaultId}:${Date.now()}`,
      });
      if (!baseline.ok) {
        setUpload({ kind: "error", message: "同步未完成，本地仓库未受影响。" });
        return;
      }
      // 拉取真实 cursor（后端 commitBaseline 已把 cursor 设为当前 headRev）
      const realCursor = String(initial.headRev);
      const next: SyncState = {
        enabled: true,
        vaultId,
        cursor: realCursor,
      };
      await syncLocal.setState(vaultId, next);
      await ctx?.reloadState();
      setUpload({ kind: "done", path });
    },
    [syncLocal, syncPort, accessToken, vaultId, ctx],
  );

  // 关闭云同步成功后：清空本地队列与状态，回到未开启。
  // 再次开启时会重新走首次分析（最安全，不静默丢数据）。
  const handleDisabled = useCallback(
    async (cleared: boolean): Promise<void> => {
      if (syncLocal) {
        await syncLocal.clearQueue(vaultId);
        await syncLocal.setState(vaultId, { enabled: false, vaultId: "", cursor: "" });
      }
      await ctx?.reloadState();
      setDisableOpen(false);
      message.success(cleared ? "云同步已关闭，云端数据已清除" : "云同步已关闭，云端数据已保留");
    },
    [syncLocal, vaultId, message, ctx],
  );

  if (!loggedIn || !accountAvailable) {
    return (
      <>
        <PaneHeading description="云同步用于在桌面与手机间同步文件，并支持新设备恢复。">
          云同步
        </PaneHeading>
        <section className={styles.stateCard}>
          <div className={styles.stateIcon}><CloudOff aria-hidden="true" /></div>
          <div>
            <strong>{accountAvailable ? "登录后开启云同步" : "当前为本地模式"}</strong>
            <p>
              {accountAvailable
                ? "云同步需要登录 LifeScale 账号；本地记录不依赖账号。"
                : "当前运行环境未配置账号服务，本地仓库仍可完整使用。"}
            </p>
          </div>
          {accountAvailable ? (
            <Button type="primary" onClick={onRequireLogin}>登录</Button>
          ) : null}
        </section>
      </>
    );
  }

  const serverEnabled = cloudStatus?.currentDeviceEnabled === true;
  const effectiveEnabled = syncState.enabled || serverEnabled;
  const repairingLocalState = serverEnabled && !syncState.enabled;

  return (
    <>
      <PaneHeading description="在桌面与手机间同步文件，新设备登录后即可恢复。">
        云同步
      </PaneHeading>

      <section className={styles.stateCard}>
        <div className={styles.stateIcon}>
          {effectiveEnabled ? <CheckCircle2 aria-hidden="true" /> : <Cloud aria-hidden="true" />}
        </div>
        <div className={styles.stateMain}>
          <div className={styles.stateTitleRow}>
            <strong>{syncState.enabled
              ? "云同步已开启"
              : serverEnabled
                ? "云同步已开启，正在恢复本设备状态"
              : cloudStatus?.accountState === "CLOUD_READY"
                ? "云端已有同步数据，本设备未开启"
                : "云同步未开启"}</strong>
            {syncState.enabled ? (
              <Tag color={phaseColor(runStatus.phase)} className={styles.statusTag ?? ""}>
                {nowSyncing ? "正在同步…" : PHASE_TEXT[runStatus.phase]}
              </Tag>
            ) : serverEnabled ? (
              <Tag color={stateError ? "error" : "processing"} className={styles.statusTag ?? ""}>
                {stateError ? "恢复失败" : "恢复中"}
              </Tag>
            ) : (
              <Tag className={styles.statusTag ?? ""}>
                {cloudStatus?.accountState === "CLOUD_READY" ? "本设备未启用" : "从未启用"}
              </Tag>
            )}
          </div>
          {syncState.enabled ? (
            <div className={styles.stateMeta}>
              <span>{formatSyncTime(runStatus.lastSyncAt)}</span>
              {runStatus.pendingCount > 0 ? (
                <span>· 待上传 {runStatus.pendingCount} 项</span>
              ) : null}
              {runStatus.conflictCount > 0 ? (
                <Button type="link" size="small" onClick={() => ctx?.showConflict()}>
                  冲突 {runStatus.conflictCount} 项，立即处理
                </Button>
              ) : null}
              {runStatus.lastError ? (
                <span>· 错误：{runStatus.lastError}</span>
              ) : null}
            </div>
          ) : repairingLocalState ? (
            <p>{stateError ?? "正在从云端清单修复本设备的对象映射与同步基线，本地文件不会被删除。"}</p>
          ) : (
            <p>{cloudStatus?.accountState === "CLOUD_READY"
              ? `账号云端仓库已建立${cloudStatus.enabledDeviceCount > 0 ? `，另有 ${cloudStatus.enabledDeviceCount} 台设备正在使用` : ""}。开启本设备后会先安全比较本地与云端文件。`
              : "开启后将先分析本地与云端状态，再由你选择处理方式。"}</p>
          )}
          {syncState.enabled && runStatus.quotaLimit > 0 ? (
            <Progress
              percent={Math.min(100, Math.round((runStatus.quotaUsed / runStatus.quotaLimit) * 100))}
              size="small"
              format={() => `${formatBytes(runStatus.quotaUsed)} / ${formatBytes(runStatus.quotaLimit)}`}
              className={styles.quotaBar ?? ""}
            />
          ) : null}
        </div>
        {repairingLocalState ? (
          <Button
            type="primary"
            icon={<RefreshCw aria-hidden="true" size={16} />}
            loading={stateRefreshing}
            disabled={!syncPort || !syncLocal}
            onClick={() => { void loadState(); }}
          >
            重新恢复
          </Button>
        ) : !syncState.enabled ? (
          <Button
            type="primary"
            icon={<Cloud aria-hidden="true" size={16} />}
            disabled={!syncPort || !syncLocal}
            onClick={() => { void handleEnable(); }}
          >
            开启同步
          </Button>
        ) : (
          <div className={styles.enabledActions}>
            <Button
              type="primary"
              icon={<RefreshCw aria-hidden="true" size={14} />}
              loading={nowSyncing}
              onClick={async () => {
                if (nowSyncing) return;
                setNowSyncing(true);
                try {
                  const ok = await ctx?.runOnce() ?? false;
                  message.success(ok ? "同步完成，已是最新" : "同步未完成，请稍后重试");
                } catch {
                  message.error("同步失败，请稍后重试");
                } finally {
                  setNowSyncing(false);
                }
              }}
            >
              立即同步
            </Button>
            <Button
              danger
              icon={<Power aria-hidden="true" size={14} />}
              disabled={!syncPort}
              onClick={() => { setDisableOpen(true); }}
            >
              关闭同步
            </Button>
          </div>
        )}
      </section>

      {/* 云端文件区：仅已开启时展示（与移动端一致），清单来自 GET /sync/manifest */}
      {syncState.enabled ? (
        <CloudFilesSection accessToken={accessToken} syncPort={syncPort} />
      ) : null}

      {stateError && !repairingLocalState ? (
        <Alert
          className={styles.inlineNotice ?? ""}
          showIcon
          type="error"
          message="同步状态获取失败"
          description={stateError}
          action={<Button size="small" loading={stateRefreshing} onClick={() => { void loadState(); }}>重试</Button>}
        />
      ) : null}

      {/* 失败提示：内联 Alert（紧凑，可关闭后重试） */}
      {upload.kind === "error" ? (
        <Alert
          className={styles.inlineNotice ?? ""}
          showIcon
          type="error"
          message="同步开启失败"
          description={upload.message}
          action={<Button size="small" onClick={() => { setUpload({ kind: "idle" }); }}>关闭</Button>}
        />
      ) : null}

      {/* 执行中：独立居中 Modal（遮罩，阻断重复操作） */}
      {upload.kind === "running" ? (
        <Modal
          centered
          closable={false}
          footer={null}
          mask={{ closable: false }}
          open
          title="正在同步"
          width={420}
        >
          <div className={styles.runningBody}>
            <p className={styles.runningLabel}>{upload.label}</p>
            <Progress percent={upload.total > 0 ? Math.round((upload.done / upload.total) * 100) : 0} />
          </div>
        </Modal>
      ) : null}

      {/* 成功反馈：独立居中 Modal（Result 风格，关闭后回到已开启状态卡） */}
      {upload.kind === "done" ? (
        <Modal
          centered
          closable={false}
          footer={null}
          mask={{ closable: false }}
          open
          width={420}
          onCancel={() => { setUpload({ kind: "idle" }); }}
        >
          <Result
            status="success"
            icon={<CheckCircle2 aria-hidden="true" />}
            title="同步已开启"
            subTitle={
              upload.path === "RESTORE"
                ? "已从云端恢复并建立基线，本机文件已纳入同步。"
                : "云端基线已建立，本机文件已纳入同步。增量同步将在后续版本自动进行。"
            }
            extra={[
              <Button
                key="done"
                type="primary"
                onClick={() => { setUpload({ kind: "idle" }); }}
              >
                完成
              </Button>,
            ]}
          />
        </Modal>
      ) : null}

      {/* 关闭云同步确认弹窗 */}
      {disableOpen ? (
        <DisableSyncModal
          open
          syncPort={syncPort}
          accessToken={accessToken}
          onClose={() => { setDisableOpen(false); }}
          onDisabled={(cleared) => { return handleDisabled(cleared); }}
        />
      ) : null}

      {/* 首次分析引导向导 */}
      {upload.kind === "wizard" ? (
        <FirstSyncWizard
          open
          syncPort={syncPort}
          accessToken={accessToken}
          localEntries={upload.entries}
          onClose={() => { setUpload({ kind: "idle" }); }}
          onConfirm={(path, analysis) => { return handleConfirm(path, analysis); }}
          onRelogin={() => {
            setUpload({ kind: "idle" });
            onRequireLogin();
          }}
        />
      ) : null}
    </>
  );
}

async function executeInitialSync(args: {
  path: SyncPathKind;
  syncLocal: SyncLocalPort;
  syncPort: SyncPort;
  accessToken: string;
  vaultId: string;
  onProgress: (done: number, total: number, label: string) => void;
}): Promise<{ ok: true; headRev: number } | { ok: false; message: string }> {
  const { path, syncLocal, syncPort, accessToken, vaultId, onProgress } = args;
  const [localResult, remoteResult] = await Promise.all([
    syncLocal.scanLocalManifest(vaultId),
    syncPort.getManifest(accessToken),
  ]);
  if (!localResult.ok) return { ok: false, message: "无法扫描本机仓库，本机文件未被修改。" };
  if (!remoteResult.ok) return { ok: false, message: `无法读取云端清单：${remoteResult.error.message}` };

  const localByPath = new Map(localResult.value.map((entry) => [entry.path, entry]));
  const remoteByPath = new Map(remoteResult.value.files.map((entry) => [entry.path, entry]));
  const total = Math.max(1, localByPath.size + remoteByPath.size + remoteResult.value.directories.length);
  let done = 0;
  const progress = (label: string): void => onProgress(done, total, label);

  const applyRemote = async (remote: (typeof remoteResult.value.files)[number]): Promise<string | null> => {
    const downloaded = await syncPort.downloadContent(accessToken, remote.objectId, remote.versionNo);
    if (!downloaded.ok) return `下载失败（${remote.path}）：${downloaded.error.message}`;
    const applied = await syncLocal.applyRemoteChange(vaultId, {
      kind: "UPSERT",
      path: remote.path,
      contentBytes: new Uint8Array(downloaded.value),
      contentHash: remote.contentHash,
      mutationId: `remote:RESTORE:${remote.objectId}:${remote.versionNo}`,
    });
    if (!applied.ok) return `文件校验或原子写入失败（${remote.path}），原文件保持不变。`;
    await syncLocal.upsertBaseline(vaultId, {
      normalizedPath: remote.path,
      objectId: remote.objectId,
      serverVersion: remote.versionNo,
      baselineHash: remote.contentHash,
      lastSourceDeviceId: remote.sourceDeviceId ?? "",
    });
    done += 1;
    return null;
  };

  const uploadLocal = async (local: LocalManifestEntry, remote?: (typeof remoteResult.value.files)[number]): Promise<string | null> => {
    const bytes = await syncLocal.readFileBytes(vaultId, local.path);
    if (!bytes.ok) return `文件暂时无法稳定读取（${local.path}），请关闭占用它的程序后重试。`;
    const objectId = remote?.objectId ?? `obj_${crypto.randomUUID().replaceAll("-", "")}`;
    const mutationId = `initial:${path}:${crypto.randomUUID()}`;
    const uploaded = await syncPort.uploadFile(accessToken, local,
      bytes.value.buffer.slice(0) as ArrayBuffer, {
        objectId,
        baseVersion: remote?.versionNo ?? 0,
        mutationId,
      });
    if (!uploaded.ok) return `上传失败（${local.path}）：${uploaded.error.message}`;
    await syncLocal.upsertBaseline(vaultId, {
      normalizedPath: local.path,
      objectId: uploaded.value.objectId,
      serverVersion: uploaded.value.versionNo,
      baselineHash: uploaded.value.contentHash ?? local.contentHash,
      lastSourceDeviceId: "",
    });
    done += 1;
    return null;
  };

  if (path === "UPLOAD") {
    progress("正在用本机仓库建立云端当前版本…");
    for (const local of localResult.value) {
      const error = await uploadLocal(local, remoteByPath.get(local.path));
      if (error) return { ok: false, message: error };
      progress("正在上传文件到云端…");
    }
    // 明确选择“以本机为准”时，云端独有文件生成 tombstone，不计入当前配额。
    for (const remote of remoteResult.value.files) {
      if (localByPath.has(remote.path)) continue;
      const deleted = await syncPort.deleteObject(accessToken, remote.objectId, {
        mutationId: `initial-delete:${crypto.randomUUID()}`,
        path: remote.path,
      });
      if (!deleted.ok) return { ok: false, message: `清理云端旧文件失败（${remote.path}）：${deleted.error.message}` };
      done += 1;
    }
  } else if (path === "RESTORE") {
    progress("正在从云端恢复并校验文件…");
    for (const remote of remoteResult.value.files) {
      const local = localByPath.get(remote.path);
      if (local?.contentHash === remote.contentHash) {
        await syncLocal.upsertBaseline(vaultId, {
          normalizedPath: remote.path,
          objectId: remote.objectId,
          serverVersion: remote.versionNo,
          baselineHash: remote.contentHash,
          lastSourceDeviceId: remote.sourceDeviceId ?? "",
        });
        done += 1;
      } else {
        const error = await applyRemote(remote);
        if (error) return { ok: false, message: error };
      }
      progress("正在从云端恢复并校验文件…");
    }
    // 云端没有的本机文件移入本地回收站，绝不直接删除。
    for (const local of localResult.value) {
      if (remoteByPath.has(local.path)) continue;
      const removed = await syncLocal.applyRemoteChange(vaultId, {
        kind: "DELETE", path: local.path, mutationId: `remote:RESTORE_DELETE:${crypto.randomUUID()}`,
      });
      if (!removed.ok) return { ok: false, message: `无法安全收起本机旧文件（${local.path}）。` };
      done += 1;
    }
  } else {
    progress("正在合并本机与云端文件…");
    for (const remote of remoteResult.value.files) {
      const local = localByPath.get(remote.path);
      if (!local) {
        const error = await applyRemote(remote);
        if (error) return { ok: false, message: error };
      } else if (local.contentHash === remote.contentHash) {
        await syncLocal.upsertBaseline(vaultId, {
          normalizedPath: remote.path,
          objectId: remote.objectId,
          serverVersion: remote.versionNo,
          baselineHash: remote.contentHash,
          lastSourceDeviceId: remote.sourceDeviceId ?? "",
        });
        done += 1;
      } else {
        // 双方不同：baseVersion=0 让服务端安全保存本机候选并生成待处理冲突。
        const bytes = await syncLocal.readFileBytes(vaultId, local.path);
        if (!bytes.ok) return { ok: false, message: `无法读取冲突候选（${local.path}）。` };
        const mutationId = `initial-conflict:${crypto.randomUUID()}`;
        await syncLocal.enqueueChange(vaultId, {
          mutationId, path: local.path, operation: "UPLOAD", contentHash: local.contentHash,
          size: local.size, status: "PENDING", objectId: remote.objectId, baseVersion: 0,
          baselineHash: remote.contentHash,
        });
        const conflict = await syncPort.uploadFile(accessToken, local,
          bytes.value.buffer.slice(0) as ArrayBuffer,
          { objectId: remote.objectId, baseVersion: 0, mutationId });
        if (conflict.ok || conflict.error.code !== 40924) {
          if (!conflict.ok) return { ok: false, message: `冲突候选保全失败（${local.path}）：${conflict.error.message}` };
        } else {
          await syncLocal.markConflict(vaultId, mutationId, conflict.error.message);
        }
        await syncLocal.upsertBaseline(vaultId, {
          normalizedPath: remote.path, objectId: remote.objectId, serverVersion: remote.versionNo,
          baselineHash: remote.contentHash, lastSourceDeviceId: remote.sourceDeviceId ?? "",
        });
        done += 1;
      }
      progress("正在合并本机与云端文件…");
    }
    for (const local of localResult.value) {
      if (remoteByPath.has(local.path)) continue;
      const error = await uploadLocal(local);
      if (error) return { ok: false, message: error };
      progress("正在合并本机与云端文件…");
    }
  }

  for (const directory of remoteResult.value.directories) {
    const applied = await syncLocal.applyRemoteChange(vaultId, {
      kind: "DIR_UPSERT", path: directory, mutationId: `remote:RESTORE_DIR:${directory}`,
    });
    if (!applied.ok) return { ok: false, message: `空目录恢复失败（${directory}）。` };
    done += 1;
  }
  return { ok: true, headRev: remoteResult.value.headRev };
}

function formatBytes(bytes: number): string {
  if (bytes <= 0) return "0 B";
  const units = ["B", "KB", "MB", "GB"];
  let idx = 0;
  let val = bytes;
  while (val >= 1024 && idx < units.length - 1) {
    val /= 1024;
    idx++;
  }
  return `${val.toFixed(idx === 0 ? 0 : 1)} ${units[idx]}`;
}

function phaseColor(phase: SyncRunStatus["phase"]): string {
  if (phase === "error-retryable") return "orange";
  if (phase === "conflict-pending") return "red";
  if (phase === "waiting-network") return "blue";
  return "green";
}

function formatSyncTime(lastSyncAt: number | null): string {
  if (lastSyncAt == null) return "尚未同步";
  const diff = Date.now() - lastSyncAt;
  if (diff < 60_000) return "刚刚同步";
  if (diff < 3_600_000) return `${Math.floor(diff / 60_000)} 分钟前同步`;
  const d = new Date(lastSyncAt);
  return `最近同步 ${d.getHours().toString().padStart(2, "0")}:${d.getMinutes().toString().padStart(2, "0")}`;
}

function PaneHeading({ children, description }: { children: React.ReactNode; description: string }): JSX.Element {
  return (
    <header className={styles.paneHeading}>
      <h2>{children}</h2>
      <p>{description}</p>
    </header>
  );
}

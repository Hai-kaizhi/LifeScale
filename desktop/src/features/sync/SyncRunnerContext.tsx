import { Alert, Button, Modal } from "antd";
import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from "react";
import type { FileWatchPort, SyncLocalPort, SyncPort } from "../../domain/ports";
import type { ConflictEntry, ConflictResolutionAction, SyncCloudStatus, SyncRunStatus, SyncState } from "../../domain/model";
import { getAccessToken, getCurrentUser, subscribeSession } from "../account/sessionStore";
import { fnv1a64Hex, SyncRunner } from "./SyncRunner";

interface SyncRunnerContextValue {
  runStatus: SyncRunStatus;
  syncState: SyncState;
  cloudStatus: SyncCloudStatus | null;
  stateRefreshing: boolean;
  stateError: string | null;
  conflicts: ConflictEntry[];
  runOnce: () => Promise<boolean>;
  reloadState: () => Promise<void>;
  refreshConflicts: () => Promise<void>;
  showConflict: (path?: string) => void;
}

const SyncRunnerContext = createContext<SyncRunnerContextValue | null>(null);

export interface SyncRunnerProviderProps {
  vaultId: string;
  syncPort?: SyncPort | undefined;
  syncLocal?: SyncLocalPort | undefined;
  watchPort?: FileWatchPort | undefined;
  children: ReactNode;
}

const EMPTY_STATUS: SyncRunStatus = {
  phase: "idle", pendingCount: 0, conflictCount: 0, lastSyncRev: 0,
  lastSyncAt: null, lastError: null, quotaUsed: 0, quotaLimit: 0,
};
const EMPTY_SYNC_STATE: SyncState = { enabled: false, vaultId: "", cursor: "" };

export function SyncRunnerProvider({
  vaultId, syncPort, syncLocal, watchPort, children,
}: SyncRunnerProviderProps): JSX.Element {
  const runnerRef = useRef<SyncRunner | null>(null);
  const reloadInFlightRef = useRef<Promise<void> | null>(null);
  const seenInForeground = useRef(new Set<number>());
  const [runStatus, setRunStatus] = useState<SyncRunStatus>(EMPTY_STATUS);
  const [syncState, setSyncState] = useState<SyncState>(EMPTY_SYNC_STATE);
  const [cloudStatus, setCloudStatus] = useState<SyncCloudStatus | null>(null);
  const [stateRefreshing, setStateRefreshing] = useState(false);
  const [stateError, setStateError] = useState<string | null>(null);
  const [accountKey, setAccountKey] = useState(() => {
    const code = getCurrentUser()?.userCode?.trim() ?? "";
    return code ? `user-code:${code}` : "";
  });
  const [conflicts, setConflicts] = useState<ConflictEntry[]>([]);
  const [activeConflict, setActiveConflict] = useState<ConflictEntry | null>(null);
  const [resolving, setResolving] = useState(false);
  const [resolveError, setResolveError] = useState<string | null>(null);

  const reloadState = useCallback((): Promise<void> => {
    if (reloadInFlightRef.current) return reloadInFlightRef.current;
    if (!syncLocal) return Promise.resolve();
    const task = (async (): Promise<void> => {
      setStateRefreshing(true);
      setStateError(null);
      try {
        if (!accountKey) {
          setSyncState(EMPTY_SYNC_STATE);
          setCloudStatus(null);
          return;
        }
        const scoped = await syncLocal.setAccountScope?.(accountKey);
        if (scoped && !scoped.ok) {
          setSyncState(EMPTY_SYNC_STATE);
          setStateError(scoped.error.message);
          return;
        }
        const token = getAccessToken();
        const [localResult, remoteResult] = await Promise.all([
          syncLocal.getState(vaultId),
          token && syncPort ? syncPort.getStatus(token) : Promise.resolve(null),
        ]);
        if (!localResult.ok) {
          setStateError(localResult.error.message);
          return;
        }
        let nextState = localResult.value;
        if (remoteResult?.ok) {
          setCloudStatus(remoteResult.value);
          const remote = remoteResult.value;
          if ((remote.accountState === "CLEARED" || remote.accountState === "DELETION_PENDING")
              && nextState.enabled) {
            nextState = EMPTY_SYNC_STATE;
            await syncLocal.setState(vaultId, nextState);
          } else if (remote.currentDeviceEnabled && !nextState.enabled && token && syncPort) {
            const repaired = await repairScopedSyncCache(syncLocal, syncPort, token, vaultId);
            if (repaired) {
              nextState = repaired;
            } else {
              setStateError("云端显示本设备已开启，但本地同步状态恢复失败，请重试。");
            }
          } else if (!remote.currentDeviceEnabled && nextState.enabled) {
            nextState = EMPTY_SYNC_STATE;
            await syncLocal.setState(vaultId, nextState);
          }
        } else if (remoteResult && !remoteResult.ok) {
          setStateError(remoteResult.error.message);
        }
        setSyncState(nextState);
      } finally {
        setStateRefreshing(false);
      }
    })();
    reloadInFlightRef.current = task;
    void task.finally(() => {
      if (reloadInFlightRef.current === task) reloadInFlightRef.current = null;
    });
    return task;
  }, [syncLocal, syncPort, vaultId, accountKey]);

  const refreshConflicts = useCallback(async (): Promise<void> => {
    const token = getAccessToken();
    if (!syncPort || !syncState.enabled || !token) {
      setConflicts([]);
      return;
    }
    const result = await syncPort.listConflicts(token);
    if (result.ok) setConflicts(result.value.conflicts);
  }, [syncPort, syncState.enabled]);

  useEffect(() => { void reloadState(); }, [reloadState]);

  useEffect(() => subscribeSession((session) => {
    runnerRef.current?.stop();
    runnerRef.current = null;
    setRunStatus(EMPTY_STATUS);
    setSyncState(EMPTY_SYNC_STATE);
    setCloudStatus(null);
    setStateError(null);
    const code = session?.user.userCode?.trim() ?? "";
    setAccountKey(code ? `user-code:${code}` : "");
  }), []);

  useEffect(() => {
    const token = getAccessToken();
    if (!syncState.enabled || !syncPort || !syncLocal || !token) {
      runnerRef.current?.stop();
      runnerRef.current = null;
      return;
    }
    if (!runnerRef.current) {
      const dependencies: ConstructorParameters<typeof SyncRunner>[0] = {
        syncPort, syncLocal,
        getAccessToken,
        getVaultId: () => vaultId,
      };
      if (watchPort) dependencies.watch = watchPort;
      const runner = new SyncRunner(dependencies);
      runner.subscribe(setRunStatus);
      runner.start();
      runnerRef.current = runner;
    }
  }, [syncState.enabled, syncPort, syncLocal, watchPort, vaultId, accountKey]);

  useEffect(() => () => {
    runnerRef.current?.stop();
    runnerRef.current = null;
  }, []);

  useEffect(() => {
    if (syncState.enabled) void refreshConflicts();
  }, [syncState.enabled, runStatus.conflictCount, refreshConflicts]);

  // 新冲突在当前前台会话仅自动弹一次；切到后台后开始新的前台会话。
  useEffect(() => {
    const onVisibility = (): void => {
      if (document.visibilityState === "hidden") {
        seenInForeground.current.clear();
      } else {
        void refreshConflicts();
      }
    };
    document.addEventListener("visibilitychange", onVisibility);
    return () => document.removeEventListener("visibilitychange", onVisibility);
  }, [refreshConflicts]);

  useEffect(() => {
    if (activeConflict || document.visibilityState === "hidden") return;
    const unseen = conflicts.find((conflict) => !seenInForeground.current.has(conflict.id));
    if (unseen) {
      seenInForeground.current.add(unseen.id);
      setResolveError(null);
      setActiveConflict(unseen);
    }
  }, [conflicts, activeConflict]);

  const runOnce = useCallback(async (): Promise<boolean> => {
    const result = (await runnerRef.current?.runOnce()) ?? false;
    await refreshConflicts();
    return result;
  }, [refreshConflicts]);

  // 后端短暂不可用或版本升级后，不要求用户重启桌面端；回到窗口即重新对账，
  // 并立即触发一次同步循环（R1），避免其他端的新变更要等下一个 60s 轮询。
  useEffect(() => {
    let lastForegroundRun = 0;
    const refreshOnForeground = (): void => {
      if (document.visibilityState !== "visible") return;
      void reloadState();
      const now = Date.now();
      // 30s 节流：避免高频 focus/visibilitychange 反复触发同步
      if (now - lastForegroundRun >= 30_000) {
        lastForegroundRun = now;
        void runOnce();
      }
    };
    window.addEventListener("focus", refreshOnForeground);
    document.addEventListener("visibilitychange", refreshOnForeground);
    return () => {
      window.removeEventListener("focus", refreshOnForeground);
      document.removeEventListener("visibilitychange", refreshOnForeground);
    };
  }, [reloadState, runOnce]);

  const showConflict = useCallback((path?: string): void => {
    const conflict = path ? conflicts.find((item) => item.path === path) : conflicts[0];
    if (conflict) {
      seenInForeground.current.add(conflict.id);
      setResolveError(null);
      setActiveConflict(conflict);
    }
  }, [conflicts]);

  const resolve = useCallback(async (action: ConflictResolutionAction): Promise<void> => {
    const conflict = activeConflict;
    const token = getAccessToken();
    if (!conflict || !token || !syncPort || !syncLocal) return;
    setResolving(true);
    setResolveError(null);
    const result = await syncPort.resolveConflict(token, conflict.id, action);
    if (!result.ok) {
      setResolveError(result.error.message);
      setResolving(false);
      return;
    }
    try {
      if (action === "ACCEPT_DELETE") {
        await syncLocal.applyRemoteChange(vaultId, {
          kind: "DELETE", path: conflict.path, mutationId: `remote:RESOLVE_DELETE:${conflict.id}`,
        });
        await syncLocal.removeBaseline(vaultId, conflict.path);
      } else if (conflict.conflictType !== "PATH") {
        const downloaded = await syncPort.downloadContent(token, result.value.objectId,
          result.value.versionNo ?? undefined);
        if (!downloaded.ok) throw new Error(downloaded.error.message);
        const bytes = new Uint8Array(downloaded.value);
        const payload: Parameters<SyncLocalPort["applyRemoteChange"]>[1] = {
          kind: "UPSERT", path: result.value.path, contentBytes: bytes,
          mutationId: `remote:RESOLVE:${conflict.id}:${result.value.versionNo ?? 0}`,
        };
        if (result.value.contentHash) payload.contentHash = result.value.contentHash;
        const applied = await syncLocal.applyRemoteChange(vaultId, payload);
        if (!applied.ok) throw new Error(applied.error.message);
        await syncLocal.upsertBaseline(vaultId, {
          normalizedPath: result.value.path,
          objectId: result.value.objectId,
          serverVersion: result.value.versionNo ?? 0,
          baselineHash: result.value.contentHash ?? "",
          lastSourceDeviceId: "",
        });
        if (action === "SAVE_AS" && conflict.objectId && conflict.remoteVersion) {
          const original = await syncPort.downloadContent(token, conflict.objectId, conflict.remoteVersion);
          if (!original.ok) throw new Error(original.error.message);
          const originalBytes = new Uint8Array(original.value);
          const originalHash = fnv1a64Hex(originalBytes);
          const originalApplied = await syncLocal.applyRemoteChange(vaultId, {
            kind: "UPSERT",
            path: conflict.path,
            contentBytes: originalBytes,
            contentHash: originalHash,
            mutationId: `remote:RESOLVE_ORIGINAL:${conflict.id}:${conflict.remoteVersion}`,
          });
          if (!originalApplied.ok) throw new Error(originalApplied.error.message);
          await syncLocal.upsertBaseline(vaultId, {
            normalizedPath: conflict.path,
            objectId: conflict.objectId,
            serverVersion: conflict.remoteVersion,
            baselineHash: originalHash,
            lastSourceDeviceId: "",
          });
        }
      }
      setConflicts((items) => items.filter((item) => item.id !== conflict.id));
      setActiveConflict(null);
      await runOnce();
    } catch (error) {
      setResolveError(error instanceof Error ? error.message : "裁决成功，但本机刷新失败，请立即同步重试。");
    } finally {
      setResolving(false);
    }
  }, [activeConflict, syncPort, syncLocal, vaultId, runOnce]);

  const value = useMemo<SyncRunnerContextValue>(() => ({
    runStatus, syncState, cloudStatus, stateRefreshing, stateError,
    conflicts, runOnce, reloadState, refreshConflicts, showConflict,
  }), [runStatus, syncState, cloudStatus, stateRefreshing, stateError,
    conflicts, runOnce, reloadState, refreshConflicts, showConflict]);

  return (
    <SyncRunnerContext.Provider value={value}>
      {children}
      <ConflictDialog
        conflict={activeConflict}
        loading={resolving}
        error={resolveError}
        onCancel={() => setActiveConflict(null)}
        onResolve={(action) => { void resolve(action); }}
      />
    </SyncRunnerContext.Provider>
  );
}

/**
 * 派生 sync.db 丢失或按账号拆分后，用云端 manifest 重建稳定 objectId/基线。
 * 云端缺失文件安全下载；同路径内容不同只建立远端基线，随后 SyncRunner 会登记冲突，
 * 不会用任何一侧静默覆盖另一侧。
 */
export async function repairScopedSyncCache(
  syncLocal: SyncLocalPort,
  syncPort: SyncPort,
  token: string,
  localVaultId: string,
): Promise<SyncState | null> {
  const [manifestResult, localResult] = await Promise.all([
    syncPort.getManifest(token),
    syncLocal.scanLocalManifest(localVaultId),
  ]);
  if (!manifestResult.ok || !localResult.ok) return null;
  const localByPath = new Map(localResult.value.map((entry) => [entry.path, entry]));

  for (const remote of manifestResult.value.files) {
    const local = localByPath.get(remote.path);
    if (!local) {
      const downloaded = await syncPort.downloadContent(token, remote.objectId, remote.versionNo);
      if (!downloaded.ok) return null;
      const applied = await syncLocal.applyRemoteChange(localVaultId, {
        kind: "UPSERT",
        path: remote.path,
        contentBytes: new Uint8Array(downloaded.value),
        contentHash: remote.contentHash,
        mutationId: `remote:CACHE_REPAIR:${remote.objectId}:${remote.versionNo}`,
      });
      if (!applied.ok) return null;
    }
    const baseline = await syncLocal.upsertBaseline(localVaultId, {
      normalizedPath: remote.path,
      objectId: remote.objectId,
      serverVersion: remote.versionNo,
      baselineHash: remote.contentHash,
      lastSourceDeviceId: remote.sourceDeviceId ?? "",
    });
    if (!baseline.ok) return null;
  }
  for (const path of manifestResult.value.directories) {
    const applied = await syncLocal.applyRemoteChange(localVaultId, {
      kind: "DIR_UPSERT", path, mutationId: `remote:CACHE_REPAIR_DIR:${path}`,
    });
    if (!applied.ok) return null;
  }
  const state: SyncState = {
    enabled: true,
    vaultId: localVaultId,
    cursor: String(manifestResult.value.headRev),
  };
  const saved = await syncLocal.setState(localVaultId, state);
  return saved.ok ? state : null;
}

function ConflictDialog({ conflict, loading, error, onCancel, onResolve }: {
  conflict: ConflictEntry | null;
  loading: boolean;
  error: string | null;
  onCancel: () => void;
  onResolve: (action: ConflictResolutionAction) => void;
}): JSX.Element {
  const deleteEdit = conflict?.conflictType === "DELETE_EDIT";
  const pathConflict = conflict?.conflictType === "PATH";
  return (
    <Modal
      open={conflict !== null}
      title={deleteEdit ? "删除与编辑冲突" : pathConflict ? "文件路径冲突" : "文件冲突"}
      footer={null}
      closable={!loading}
      mask={{ closable: false }}
      onCancel={onCancel}
      destroyOnHidden
    >
      <p>
        {deleteEdit
          ? "此文件在另一设备被删除、在本设备被修改。"
          : pathConflict
            ? "目标路径已有文件。为避免覆盖，双方内容都将保留。"
            : "文件冲突。有人正在编辑该文档，覆盖保存将导致他人编辑内容成为历史版本。"}
      </p>
      <p style={{ color: "var(--color-text-secondary)" }}>{conflict?.path}</p>
      {error ? <Alert type="error" showIcon title={error} /> : null}
      <div style={{ display: "flex", justifyContent: "flex-end", gap: 8, marginTop: 20 }}>
        <Button disabled={loading} onClick={onCancel}>取消</Button>
        {deleteEdit ? (
          <>
            <Button danger loading={loading} onClick={() => onResolve("ACCEPT_DELETE")}>确认删除</Button>
            <Button type="primary" loading={loading} onClick={() => onResolve("KEEP_EDITED")}>保留编辑内容</Button>
          </>
        ) : pathConflict ? (
          <Button type="primary" loading={loading} onClick={() => onResolve("SAVE_AS")}>使用安全路径保留双方</Button>
        ) : (
          <>
            <Button loading={loading} onClick={() => onResolve("SAVE_AS")}>另存为</Button>
            <Button type="primary" danger loading={loading} onClick={() => onResolve("OVERWRITE")}>覆盖保存</Button>
          </>
        )}
      </div>
    </Modal>
  );
}

export function useSyncRunner(): SyncRunnerContextValue | null {
  return useContext(SyncRunnerContext);
}

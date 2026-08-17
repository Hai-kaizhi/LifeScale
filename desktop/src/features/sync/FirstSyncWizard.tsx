import { Alert, Button, Modal, Spin } from "antd";
import {
  CloudUpload,
  CloudDownload,
  GitMerge,
  Info,
  LogIn,
  ShieldCheck,
  type LucideIcon,
} from "lucide-react";
import { useCallback, useEffect, useState } from "react";
import type { SyncPort } from "../../domain/ports";
import type {
  AnalysisResponse,
  ConflictItem,
  LocalManifestEntry,
  SyncError,
} from "../../domain/model";
import { clearSession } from "../account/sessionStore";
import { SYNC_PATH_META, mapSyncErrorMessage, type SyncPathKind } from "./syncMessages";
import styles from "./FirstSyncWizard.module.css";

/**
 * 首次同步引导向导（类 Notion/iCloud 引导式）。
 *
 * 流程：① 数据处理说明同意 → ② 分析中 → ③ 三选项卡片选择 → ④ 确认执行。
 * 三选项由后端 analysis 的 options/suggestedPath 派生；推荐项高亮。
 * 底部固定安全声明：如实表述"服务端可读取并恢复你的数据"（不宣称零知识/E2EE）。
 */
export interface FirstSyncWizardProps {
  open: boolean;
  syncPort?: SyncPort | undefined;
  accessToken: string | null;
  localEntries: LocalManifestEntry[];
  onClose: () => void;
  onConfirm: (
    path: SyncPathKind,
    analysis: AnalysisResponse,
  ) => void | Promise<void>;
  /** 身份失效时的重新登录入口（clearSession + 弹出登录框），由 SyncPane 提供 */
  onRelogin?: () => void;
}

type Stage = "consent" | "analyzing" | "options" | "executing" | "error";

const PATH_ICONS: Record<SyncPathKind, LucideIcon> = {
  UPLOAD: CloudUpload,
  RESTORE: CloudDownload,
  MERGE: GitMerge,
};

export function FirstSyncWizard({
  open,
  syncPort,
  accessToken,
  localEntries,
  onClose,
  onConfirm,
  onRelogin,
}: FirstSyncWizardProps): JSX.Element {
  const [stage, setStage] = useState<Stage>("consent");
  const [analysis, setAnalysis] = useState<AnalysisResponse | null>(null);
  const [selected, setSelected] = useState<SyncPathKind | null>(null);
  const [error, setError] = useState<{ code: number; message: string } | null>(null);

  useEffect(() => {
    if (open) {
      setStage("consent");
      setAnalysis(null);
      setSelected(null);
      setError(null);
    }
  }, [open]);

  const runAnalysis = useCallback(async (): Promise<void> => {
    if (!syncPort || !accessToken) {
      setError({ code: 40101, message: "请先登录后再开启云同步。" });
      return;
    }
    setStage("analyzing");
    setError(null);
    const result = await syncPort.analyze(accessToken, localEntries);
    if (!result.ok) {
      setError({
        code: result.error.code,
        message: mapSyncErrorMessage(result.error.code, result.error.message),
      });
      setStage("error");
      return;
    }
    setAnalysis(result.value);
    if (result.value.suggestedPath === "ALREADY_SYNCED") {
      // 双方均为空：直接进入已同步（无需选择）
      setSelected(null);
    } else {
      setSelected(result.value.suggestedPath as SyncPathKind);
    }
    setStage("options");
  }, [syncPort, accessToken, localEntries]);

  const handleConfirm = useCallback(async (): Promise<void> => {
    if (!analysis || !selected) {
      return;
    }
    setStage("executing");
    try {
      await onConfirm(selected, analysis);
    } catch (e) {
      setError({
        code: 0,
        message: e instanceof Error ? e.message : "同步未完成，请稍后重试。",
      });
      setStage("error");
    }
  }, [analysis, selected, onConfirm]);

  const summary = analysis?.summary;
  const fileCount = localEntries.length;

  // 身份失效类错误（401）：提供"重新登录"而非无意义的"重试"
  const AUTH_ERROR_CODES = new Set([40101, 40102, 40103]);
  const isAuthError = error !== null && AUTH_ERROR_CODES.has(error.code);

  const handleRelogin = useCallback((): void => {
    clearSession();
    if (onRelogin) {
      onRelogin();
    } else {
      onClose();
    }
  }, [onClose, onRelogin]);

  return (
    <Modal
      centered
      destroyOnHidden
      footer={null}
      onCancel={onClose}
      open={open}
      title={<span className={styles.heroTitle}>开启云同步</span>}
      width={560}
      mask={{ closable: stage !== "executing" }}
      closable={stage !== "executing"}
    >
      <div className={styles.wizard}>
        <header className={styles.hero}>
          <span className={styles.heroIcon}>
            <ShieldCheck aria-hidden="true" />
          </span>
          <h2 className={styles.heroTitle}>把你的记录安全同步到云端</h2>
          <p className={styles.heroSubtitle}>
            在桌面与手机间连续使用同一套文件，新设备登录后即可恢复。
          </p>
        </header>

        {stage === "consent" ? (
          <>
            <div className={styles.safetyNotice}>
              <Info aria-hidden="true" />
              <span>
                开启后，本机仓库的文件（Markdown、图片、附件等）将通过加密传输保存到云端。
                <strong>服务端具备读取和恢复数据的能力</strong>，以便跨设备恢复；本地记录始终优先可用，
                关闭同步不影响本机文件。
              </span>
            </div>
            <div className={styles.actions}>
              <Button onClick={onClose}>取消</Button>
              <Button type="primary" disabled={!syncPort} onClick={() => { void runAnalysis(); }}>
                同意并开始分析
              </Button>
            </div>
          </>
        ) : null}

        {stage === "analyzing" ? (
          <div className={styles.analyzing}>
            <Spin size="large" />
            <p className={styles.analyzingText}>
              正在分析本地与云端状态，分析期间不会上传任何文件正文……
            </p>
          </div>
        ) : null}

        {stage === "error" ? (
          <div className={styles.errorStage}>
            <Alert
              showIcon
              type="error"
              title={isAuthError ? "登录已失效" : "同步开启失败"}
              description={error?.message ?? "发生未知错误，请稍后重试。"}
            />
            <div className={styles.actions}>
              <Button onClick={onClose}>关闭</Button>
              {isAuthError ? (
                <Button
                  type="primary"
                  icon={<LogIn aria-hidden="true" size={15} />}
                  onClick={handleRelogin}
                >
                  重新登录
                </Button>
              ) : (
                <Button
                  type="primary"
                  onClick={() => { setError(null); setStage("consent"); }}
                >
                  重试
                </Button>
              )}
            </div>
          </div>
        ) : null}

        {stage === "options" || stage === "executing" ? (
          summary ? (
            <>
              <section className={styles.statsRow}>
                <Stat label="本地文件" value={summary.localCount} />
                <Stat label="云端文件" value={summary.remoteCount} />
                <Stat label="内容相同" value={summary.same} />
                <Stat label="冲突" value={summary.conflict} danger={summary.conflict > 0} />
              </section>

              {summary.conflict > 0 ? (
                <Alert
                  showIcon
                  type="warning"
                  title={`${summary.conflict} 个文件双方内容不同`}
                  description={
                    <>
                      这些文件不会被自动覆盖，将保留双方版本并标记为冲突待处理。
                      <ConflictList conflicts={analysis.conflicts} />
                    </>
                  }
                />
              ) : null}

              <div className={styles.options}>
                {(["UPLOAD", "RESTORE", "MERGE"] as const).map((kind) => {
                  const meta = SYNC_PATH_META[kind];
                  const enabled = analysis.options[kind.toLowerCase() as "upload" | "restore" | "merge"];
                  const Icon = PATH_ICONS[kind];
                  const isRecommended = analysis.suggestedPath === kind;
                  const count = pathCount(kind, summary);
                  return (
                    <button
                      key={kind}
                      className={`${styles.optionCard} ${selected === kind ? styles.selected : ""}`}
                      disabled={!enabled || stage === "executing"}
                      onClick={() => { setSelected(kind); }}
                      type="button"
                    >
                      <span className={styles.optionIcon}>
                        <Icon aria-hidden="true" />
                      </span>
                      <span className={styles.optionBody}>
                        <span className={styles.optionTitle}>
                          {meta.label}
                          {isRecommended ? <span className={styles.recommendTag}>推荐</span> : null}
                        </span>
                        <span className={styles.optionImpact}>{meta.impact}</span>
                      </span>
                      <span className={styles.optionTrailing}>
                        {count !== null ? (<><span className={styles.count}>{count}</span>个文件</>) : null}
                      </span>
                    </button>
                  );
                })}
              </div>

              <div className={styles.safetyNotice}>
                <Info aria-hidden="true" />
                <span>
                  {selected === "UPLOAD"
                    ? "将用本机文件覆盖云端，云端原有内容会被本机版本取代。"
                    : selected === "RESTORE"
                      ? "将用云端文件覆盖本机，本机原有内容会被云端版本取代。"
                      : selected === "MERGE"
                        ? "保留双方内容，相同文件跳过，仅本地或仅云端的文件互相补齐，冲突文件保留双方。"
                        : "请选择一种处理方式。"}
                </span>
              </div>

              <div className={styles.actions}>
                <Button disabled={stage === "executing"} onClick={onClose}>取消</Button>
                <Button
                  type="primary"
                  loading={stage === "executing"}
                  disabled={selected === null}
                  onClick={() => { void handleConfirm(); }}
                >
                  {selected === "UPLOAD"
                    ? `上传 ${fileCount} 个文件`
                    : selected === "RESTORE"
                      ? `恢复 ${summary.remoteCount} 个文件`
                      : selected === "MERGE"
                        ? "开始合并"
                        : "确认"}
                </Button>
              </div>
            </>
          ) : null
        ) : null}
      </div>
    </Modal>
  );
}

function Stat({ label, value, danger }: { label: string; value: number; danger?: boolean }): JSX.Element {
  return (
    <div className={styles.stat}>
      <span className={`${styles.statValue} ${danger ? styles.conflict : ""}`}>{value}</span>
      <span className={styles.statLabel}>{label}</span>
    </div>
  );
}

function ConflictList({ conflicts }: { conflicts: ConflictItem[] }): JSX.Element {
  const preview = conflicts.slice(0, 3);
  return (
    <div style={{ marginTop: 8 }}>
      {preview.map((c) => (
        <div key={c.path} style={{ fontSize: 12, color: "var(--color-text-secondary)" }}>
          · {c.path}
        </div>
      ))}
      {conflicts.length > preview.length ? (
        <div style={{ fontSize: 12, color: "var(--color-text-secondary)" }}>
          …等共 {conflicts.length} 个
        </div>
      ) : null}
    </div>
  );
}

function pathCount(kind: SyncPathKind, summary: NonNullable<AnalysisResponse["summary"]>): number | null {
  switch (kind) {
    case "UPLOAD":
      return summary.localOnly + summary.same + summary.conflict;
    case "RESTORE":
      return summary.remoteOnly + summary.same + summary.conflict;
    case "MERGE":
      return summary.localOnly + summary.remoteOnly + summary.conflict;
    default:
      return null;
  }
}

// 兼容未使用的 SyncError 导入（保留类型供未来扩展）
export type { SyncError };

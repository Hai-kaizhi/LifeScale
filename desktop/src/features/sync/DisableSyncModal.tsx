import { Alert, Button, Checkbox, Modal, Radio } from "antd";
import { CloudOff, Trash2 } from "lucide-react";
import { useCallback, useEffect, useState } from "react";
import type { SyncPort } from "../../domain/ports";
import type { SyncError } from "../../domain/model";
import { mapSyncErrorMessage } from "./syncMessages";
import styles from "./DisableSyncModal.module.css";

type ClearChoice = "pause" | "clear";

export interface DisableSyncModalProps {
  open: boolean;
  syncPort?: SyncPort | undefined;
  accessToken: string | null;
  onClose: () => void;
  onDisabled: (cleared: boolean) => void | Promise<void>;
}

/**
 * 关闭云同步确认弹窗（R-144 关闭闭环）。
 *
 * 两选项：
 * - pause：仅停止同步，云端数据保留，再次开启可恢复；
 * - clear：停止并清除云端数据（不可恢复），需二次勾选确认。
 *
 * 本地文件始终不受影响（本地优先不变量）。
 */
export function DisableSyncModal({
  open,
  syncPort,
  accessToken,
  onClose,
  onDisabled,
}: DisableSyncModalProps): JSX.Element {
  const [choice, setChoice] = useState<ClearChoice>("pause");
  const [confirmed, setConfirmed] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (open) {
      setChoice("pause");
      setConfirmed(false);
      setSubmitting(false);
      setError(null);
    }
  }, [open]);

  const handleSubmit = useCallback(async (): Promise<void> => {
    if (!syncPort || !accessToken) {
      setError("同步服务未接入，请稍后重试。");
      return;
    }
    if (choice === "clear" && !confirmed) {
      return;
    }
    setSubmitting(true);
    setError(null);
    const result = await syncPort.disableSync(accessToken, { clearCloud: choice === "clear" });
    if (!result.ok) {
      setSubmitting(false);
      setError(mapSyncErrorMessage(result.error.code, result.error.message));
      return;
    }
    setSubmitting(false);
    await onDisabled(result.value.cleared);
  }, [syncPort, accessToken, choice, confirmed, onDisabled]);

  const isClear = choice === "clear";

  return (
    <Modal
      centered
      destroyOnHidden
      footer={null}
      onCancel={onClose}
      open={open}
      title="关闭云同步"
      width={480}
      mask={{ closable: !submitting }}
      closable={!submitting}
    >
      <p style={{ margin: "0 0 14px", color: "var(--color-text-secondary)", fontSize: 13, lineHeight: 1.6 }}>
        关闭后本地文件不受影响。请选择云端数据的处理方式：
      </p>

      <div className={styles.optionList}>
        <button
          type="button"
          className={`${styles.optionCard} ${choice === "pause" ? styles.selected : ""}`}
          onClick={() => { setChoice("pause"); }}
        >
          <span className={styles.optionRadio}>
            <Radio checked={choice === "pause"} onChange={() => { setChoice("pause"); }} />
          </span>
          <span className={styles.optionBody}>
            <span className={styles.optionTitle}>
              <CloudOff aria-hidden="true" size={15} style={{ verticalAlign: -2, marginRight: 6 }} />
              仅停止同步
            </span>
            <span className={styles.optionDesc}>云端数据保留，再次开启时可恢复或继续同步。</span>
          </span>
        </button>

        <button
          type="button"
          className={`${styles.optionCard} ${styles.danger} ${isClear ? styles.selected : ""}`}
          onClick={() => { setChoice("clear"); }}
        >
          <span className={styles.optionRadio}>
            <Radio checked={isClear} onChange={() => { setChoice("clear"); }} />
          </span>
          <span className={styles.optionBody}>
            <span className={styles.optionTitle}>
              <Trash2 aria-hidden="true" size={15} style={{ verticalAlign: -2, marginRight: 6 }} />
              停止并清除云端数据
            </span>
            <span className={styles.optionDesc}>云端文件将被清除且不可恢复，本机文件不受影响。</span>
          </span>
        </button>
      </div>

      <div className={`${styles.impactBox} ${isClear ? styles.danger : ""}`}>
        {isClear ? (
          <>
            <div className={styles.impactText}>
              <strong>清除后：</strong>云端全部文件、版本历史与删除标记将被删除，且不可恢复。
              再次开启云同步时，将作为全新仓库重新上传本机文件。
            </div>
            <div className={styles.confirmCheck}>
              <Checkbox
                checked={confirmed}
                onChange={(e) => { setConfirmed(e.target.checked); }}
              >
                我确认清除云端全部数据，且理解此操作不可恢复
              </Checkbox>
            </div>
          </>
        ) : (
          <div className={styles.impactText}>
            <strong>停止后：</strong>本机不再向云端上传，云端已同步的数据保留。
            再次开启云同步时，将重新分析本地与云端状态后由你选择处理方式。
          </div>
        )}
      </div>

      {error !== null ? (
        <Alert
          style={{ marginTop: 14 }}
          showIcon
          type="error"
          message="关闭失败"
          description={error}
        />
      ) : null}

      <div className={styles.actions}>
        <Button disabled={submitting} onClick={onClose}>取消</Button>
        <Button
          danger={isClear}
          type={isClear ? "default" : "primary"}
          loading={submitting}
          disabled={isClear && !confirmed}
          onClick={() => { void handleSubmit(); }}
        >
          {isClear ? "确认清除并关闭" : "停止同步"}
        </Button>
      </div>
    </Modal>
  );
}

// 兼容未使用的 SyncError 导入（保留类型供未来扩展）
export type { SyncError };

import { useMemo, useState } from "react";
import { Button, Checkbox, Modal } from "antd";
import { CalendarClock, RotateCcw } from "lucide-react";
import type { PlanFile, PlanPeriod, RolloverPreview } from "../../domain/model";
import { useServices } from "../../app/ServicesContext";
import { planReviewBodyOf, removeLine, upsertPlanReview, type PlanChecklistItem } from "./planFormat";
import styles from "./period.module.css";

/**
 * 周视图工具区（R-163）：复盘（周报实际 vs 周计划目标并排 + 复盘写入计划文件）
 * 与未完成项滚动到下周（预览确认两段式）。
 */
export default function WeekTools({
  vaultId,
  period,
  anchor,
  file,
  items,
  onRequestSave,
  onMessage,
}: {
  vaultId: string;
  period: PlanPeriod;
  anchor: string;
  file: PlanFile;
  items: PlanChecklistItem[];
  onRequestSave: (source: string) => void;
  onMessage: (message: string | null) => void;
}): JSX.Element {
  const services = useServices();
  const [reviewOpen, setReviewOpen] = useState(false);
  const [reviewBody, setReviewBody] = useState("");
  const [reportSource, setReportSource] = useState<string | null>(null);
  const [reportLoading, setReportLoading] = useState(false);
  const [rolloverOpen, setRolloverOpen] = useState(false);
  const [selected, setSelected] = useState<ReadonlySet<number>>(new Set());
  const [preview, setPreview] = useState<RolloverPreview | null>(null);
  const [rolling, setRolling] = useState(false);

  const unfinished = useMemo(
    () => items.filter((item) => !item.checked),
    [items],
  );

  const openReview = async (): Promise<void> => {
    setReviewOpen(true);
    setReviewBody(planReviewBodyOf(file.document.source));
    setReportSource(null);
    setReportLoading(true);
    const generated = await services.calendarReview.generateReport({
      vaultId,
      kind: "week",
      anchorDate: anchor,
      overwrite: false,
    });
    if (!generated.ok) {
      // 无正式记录等原因生成失败：对照区降级提示，复盘写入不阻断（R163 异常表）。
      setReportLoading(false);
      return;
    }
    const opened = await services.documents.open(vaultId, generated.value.report);
    setReportLoading(false);
    setReportSource(opened.ok ? opened.value.source : null);
  };

  const saveReview = (): void => {
    if (reviewBody.trim() === "") {
      onMessage("复盘内容不能为空");
      return;
    }
    onRequestSave(upsertPlanReview(file.document.source, reviewBody));
    onMessage("复盘已保存");
    setReviewOpen(false);
  };

  const openRollover = (): void => {
    setSelected(new Set(unfinished.map((item) => item.lineNumber)));
    setPreview(null);
    setRolloverOpen(true);
  };

  const runPreview = async (): Promise<void> => {
    const result = await services.plan.previewRollover({
      vaultId,
      sourcePeriod: period,
      selectedLineNumbers: [...selected],
    });
    if (result.ok) {
      setPreview(result.value);
    } else {
      onMessage(result.error.message);
    }
  };

  const runCommit = async (): Promise<void> => {
    if (preview === null) return;
    setRolling(true);
    const result = await services.plan.commitRollover({
      vaultId,
      sourcePeriod: period,
      selectedLineNumbers: [...selected],
      expectedSourceFingerprint: preview.sourceFingerprint,
      expectedTargetFingerprint: preview.targetFingerprint,
      mutationId: crypto.randomUUID(),
    });
    setRolling(false);
    setRolloverOpen(false);
    if (!result.ok) {
      onMessage(result.error.message);
      return;
    }
    if (result.value.kind === "saved") {
      // 移动语义：所选行离开本周（复制到下周后从本周清单移除；
      // 重复项下周已存在，同样从本周移除）。降序删除避免行号位移。
      let source = file.document.source;
      const sorted = [...selected].sort((a, b) => b - a);
      for (const lineNumber of sorted) {
        const next = removeLine(source, lineNumber);
        if (next === null) break;
        source = next;
      }
      if (source !== file.document.source) {
        onRequestSave(source);
      }
      const duplicateNote =
        result.value.duplicateCount > 0
          ? `，已跳过重复 ${result.value.duplicateCount} 项`
          : "";
      onMessage(`已滚动 ${result.value.appendedCount} 项到${result.value.target.document.period.key}${duplicateNote}`);
    } else {
      onMessage(result.value.message);
    }
  };

  return (
    <div className={styles.weekTools}>
      <button
        className={styles.weekToolButton}
        onClick={() => void openReview()}
        type="button"
      >
        <RotateCcw aria-hidden="true" size={15} />
        复盘
      </button>
      <button
        className={`${styles.weekToolButton} ${styles.weekToolButtonPrimary}`}
        onClick={openRollover}
        type="button"
      >
        <CalendarClock aria-hidden="true" size={15} />
        滚动到下周
      </button>

      <Modal
        cancelText="取消"
        footer={[
          <Button key="cancel" onClick={() => setReviewOpen(false)}>
            取消
          </Button>,
          <Button key="save" onClick={saveReview} type="primary">
            保存复盘
          </Button>,
        ]}
        onCancel={() => setReviewOpen(false)}
        open={reviewOpen}
        title="周复盘 · 实际与目标对照"
        width={720}
      >
        <div className={styles.reviewCompare}>
          <section className={styles.reviewColumn}>
            <h4>周报 · 实际</h4>
            {reportLoading ? (
              <p className={styles.reviewHint}>周报生成中…</p>
            ) : reportSource == null ? (
              <p className={styles.reviewHint}>本周还没有可生成的周报（暂无正式记录）。</p>
            ) : (
              <pre className={styles.reviewPre}>{reportSource}</pre>
            )}
          </section>
          <section className={styles.reviewColumn}>
            <h4>周计划 · 目标</h4>
            {items.length === 0 ? (
              <p className={styles.reviewHint}>本周计划暂无条目。</p>
            ) : (
              <ul className={styles.reviewPlanList}>
                {items.map((item) => (
                  <li className={item.checked ? styles.reviewPlanDone : undefined} key={item.lineNumber}>
                    {item.checked ? "☑" : "☐"} {item.text}
                  </li>
                ))}
              </ul>
            )}
          </section>
        </div>
        <textarea
          className={styles.reviewInput}
          onChange={(event) => setReviewBody(event.target.value)}
          placeholder="这一周过得怎么样？收获了什么，下周想怎么调整？"
          rows={5}
          value={reviewBody}
        />
      </Modal>

      <Modal
        cancelText={preview == null ? "取消" : "返回重选"}
        footer={
          preview == null
            ? [
                <Button key="cancel" onClick={() => setRolloverOpen(false)}>
                  取消
                </Button>,
                <Button
                  disabled={selected.size === 0}
                  key="preview"
                  onClick={() => void runPreview()}
                  type="primary"
                >
                  预览滚动
                </Button>,
              ]
            : [
                <Button key="back" onClick={() => setPreview(null)}>
                  返回重选
                </Button>,
                <Button
                  danger
                  key="commit"
                  loading={rolling}
                  onClick={() => void runCommit()}
                  type="primary"
                >
                  确认滚动
                </Button>,
              ]
        }
        onCancel={() => setRolloverOpen(false)}
        open={rolloverOpen}
        title="滚动未完成项到下周"
      >
        {unfinished.length === 0 ? (
          <p className={styles.reviewHint}>本周全部完成，无可滚动项。</p>
        ) : preview == null ? (
          <div className={styles.rolloverPick}>
            <p className={styles.reviewHint}>勾选要带到下周的未完成项：</p>
            {unfinished.map((item) => (
              <label className={styles.rolloverItem} key={item.lineNumber}>
                <Checkbox
                  checked={selected.has(item.lineNumber)}
                  onChange={(event) => {
                    setSelected((previous) => {
                      const next = new Set(previous);
                      if (event.target.checked) {
                        next.add(item.lineNumber);
                      } else {
                        next.delete(item.lineNumber);
                      }
                      return next;
                    });
                  }}
                />
                <span>{item.text}</span>
              </label>
            ))}
          </div>
        ) : (
          <div className={styles.rolloverPreview}>
            <p>
              将滚动到 <strong>{preview.targetPeriod.key}</strong>
            </p>
            {preview.appended.length > 0 ? (
              <ul className={styles.reviewPlanList}>
                {preview.appended.map((text) => (
                  <li key={text}>＋ {text}</li>
                ))}
              </ul>
            ) : (
              <p className={styles.reviewHint}>没有需要滚动的新项目（所选条目均已存在）。</p>
            )}
            {preview.duplicates.length > 0 ? (
              <p className={styles.reviewHint}>
                下周计划已包含 {preview.duplicates.length} 项相同条目，将跳过重复项。
              </p>
            ) : null}
          </div>
        )}
      </Modal>
    </div>
  );
}

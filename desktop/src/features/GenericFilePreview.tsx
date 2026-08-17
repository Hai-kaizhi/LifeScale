import { ArrowLeft, ExternalLink, History, LoaderCircle, ShieldAlert } from "lucide-react";
import { lazy, Suspense, useEffect, useMemo, useState } from "react";
import { useServices } from "../app/ServicesContext";
import type { LocalFileInfo } from "../domain/model";
import { Button, Notice } from "../shared/ui";
import { useSyncRunner } from "./sync/SyncRunnerContext";
import styles from "./v011.module.css";

const VersionHistoryDialog = lazy(() => import("./sync/VersionHistoryDialog"));

export function GenericFilePreview({ vaultId, path, onBack }: {
  vaultId: string;
  path: string;
  onBack: () => void;
}): JSX.Element {
  const { sync, syncLocal } = useServices();
  const syncContext = useSyncRunner();
  const [info, setInfo] = useState<LocalFileInfo | null>(null);
  const [bytes, setBytes] = useState<Uint8Array | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [historyOpen, setHistoryOpen] = useState(false);
  const kind = classify(path);

  useEffect(() => {
    let active = true;
    setError(null);
    setInfo(null);
    setBytes(null);
    if (!syncLocal) {
      setError("当前运行环境不支持文件预览。");
      return () => { active = false; };
    }
    void Promise.all([
      syncLocal.getFileInfo(vaultId, path),
      kind === "attachment" ? Promise.resolve(null) : syncLocal.readFileBytes(vaultId, path),
    ]).then(([metadata, content]) => {
      if (!active) return;
      if (!metadata.ok) {
        setError(metadata.error.message);
        return;
      }
      if (content !== null && !content.ok) {
        setError(content.error.message);
        return;
      }
      setInfo(metadata.value);
      setBytes(content?.value ?? null);
    });
    return () => { active = false; };
  }, [syncLocal, vaultId, path, kind]);

  const imageUrl = useMemo(() => {
    if (kind !== "image" || bytes === null) return null;
    return URL.createObjectURL(new Blob([Uint8Array.from(bytes).buffer], { type: mediaType(path) }));
  }, [bytes, kind, path]);
  useEffect(() => () => { if (imageUrl) URL.revokeObjectURL(imageUrl); }, [imageUrl]);

  const name = path.split("/").at(-1) ?? path;
  const hasConflict = syncContext?.conflicts.some((item) => item.path === path) === true;
  const showHistory = syncContext?.syncState.enabled === true && sync && syncLocal;
  return (
    <section className={styles.documentWorkspace}>
      <header className={styles.documentHeader}>
        <Button aria-label="返回" onClick={onBack} variant="ghost"><ArrowLeft aria-hidden="true" /></Button>
        <strong>{name}</strong>
        <div style={{ marginLeft: "auto", display: "flex", gap: 8 }}>
          {hasConflict ? (
            <Button onClick={() => syncContext?.showConflict(path)} variant="danger">
              <ShieldAlert aria-hidden="true" /> 处理冲突
            </Button>
          ) : null}
          {showHistory ? (
            <Button onClick={() => setHistoryOpen(true)} variant="ghost">
              <History aria-hidden="true" /> 历史版本
            </Button>
          ) : null}
        </div>
      </header>
      <div style={{ padding: 24, overflow: "auto", flex: 1 }}>
        {error ? <Notice tone="error">{error}</Notice> : info === null ? (
          <LoaderCircle aria-label="正在加载预览" className={styles.spin} />
        ) : kind === "image" && imageUrl ? (
          <img alt={name} src={imageUrl} style={{ display: "block", maxWidth: "100%", maxHeight: "70vh", margin: "0 auto" }} />
        ) : kind === "text" && bytes ? (
          <pre style={{ whiteSpace: "pre-wrap", overflowWrap: "anywhere" }}>{new TextDecoder().decode(bytes)}</pre>
        ) : (
          <div style={{ maxWidth: 560, margin: "40px auto", display: "grid", gap: 14 }}>
            <h2>{name}</h2>
            <div>类型：{mediaType(path)}</div>
            <div>大小：{formatBytes(info.size)}</div>
            <div>修改时间：{info.modifiedAt ? new Date(info.modifiedAt).toLocaleString() : "未知"}</div>
            <Button onClick={() => { void syncLocal?.openInSystem(vaultId, path); }} variant="primary">
              <ExternalLink aria-hidden="true" /> 在系统中打开
            </Button>
          </div>
        )}
      </div>
      {showHistory ? (
        <Suspense fallback={null}>
          <VersionHistoryDialog open={historyOpen} vaultId={vaultId} path={path}
            syncPort={sync} syncLocal={syncLocal} onClose={() => setHistoryOpen(false)} onApplied={() => undefined} />
        </Suspense>
      ) : null}
    </section>
  );
}

function classify(path: string): "text" | "image" | "attachment" {
  const ext = path.split(".").at(-1)?.toLowerCase() ?? "";
  if (["txt", "json", "csv", "log", "xml", "yaml", "yml"].includes(ext)) return "text";
  if (["png", "jpg", "jpeg", "gif", "webp", "bmp"].includes(ext)) return "image";
  return "attachment";
}

function mediaType(path: string): string {
  const ext = path.split(".").at(-1)?.toLowerCase() ?? "";
  return ({ png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", gif: "image/gif",
    webp: "image/webp", txt: "text/plain", json: "application/json", pdf: "application/pdf" } as Record<string, string>)[ext]
    ?? "application/octet-stream";
}

function formatBytes(size: number): string {
  if (size < 1024) return `${size} B`;
  if (size < 1024 * 1024) return `${(size / 1024).toFixed(1)} KB`;
  return `${(size / 1024 / 1024).toFixed(1)} MB`;
}

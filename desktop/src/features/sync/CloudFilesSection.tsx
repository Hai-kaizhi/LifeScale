import { Alert, App as AntdApp, Button } from "antd";
import { ChevronDown, ChevronRight, CloudOff, FileText, Folder, LoaderCircle, RefreshCw } from "lucide-react";
import { useCallback, useEffect, useState } from "react";
import type { SyncPort } from "../../domain/ports";
import type { SyncManifest } from "../../domain/model";
import {
  buildCloudTree,
  cloudRelativeTime,
  flattenCloudTree,
  formatBytes,
} from "./cloudTree";
import styles from "./CloudFilesSection.module.css";

/**
 * 云端文件区（v0.4.1+）：展示云端清单（GET /sync/manifest）。
 * 内嵌在 SyncPane 的"立即同步/关闭同步"下方；四态：加载/失败/空/树。
 * 排序与信息格式与移动端云端文件区保持一致（目录在前、名称 · 大小 · 修改时间）。
 */
interface CloudFilesSectionProps {
  syncPort?: SyncPort | undefined;
  accessToken: string | null;
}

export function CloudFilesSection({ syncPort, accessToken }: CloudFilesSectionProps): JSX.Element {
  const { message } = AntdApp.useApp();
  const [manifest, setManifest] = useState<SyncManifest | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [expanded, setExpanded] = useState<Set<string>>(new Set());

  const load = useCallback(async (): Promise<void> => {
    if (!syncPort || !accessToken) return;
    setLoading(true);
    setError(null);
    try {
      const result = await syncPort.getManifest(accessToken);
      if (!result.ok) {
        setError(result.error.message || "云端文件读取失败，请检查网络后重试");
        return;
      }
      setManifest(result.value);
      // 默认全部折叠，用户按需展开（避免一进来内容过多过长）
      setExpanded(new Set());
    } catch {
      setError("云端文件读取失败，请检查网络后重试");
    } finally {
      setLoading(false);
    }
  }, [syncPort, accessToken]);

  useEffect(() => {
    void load();
  }, [load]);

  const tree = manifest === null ? [] : buildCloudTree(manifest);
  const fileCount = manifest?.files.length ?? 0;
  const totalSize = manifest?.files.reduce((sum, f) => sum + f.size, 0) ?? 0;
  const rows = flattenCloudTree(tree, expanded);

  const toggleDir = (path: string): void => {
    setExpanded((current) => {
      const next = new Set(current);
      if (next.has(path)) {
        next.delete(path);
      } else {
        next.add(path);
      }
      return next;
    });
  };

  let body: JSX.Element;
  if (loading) {
    body = (
      <div className={styles.cloudState}>
        <LoaderCircle aria-hidden="true" className={styles.cloudSpin} size={18} />
        <span>正在读取云端文件…</span>
      </div>
    );
  } else if (error) {
    body = (
      <Alert
        className={styles.cloudError ?? ""}
        showIcon
        type="warning"
        message={error}
        action={<Button size="small" onClick={() => { void load(); }}>重试</Button>}
      />
    );
  } else if (fileCount === 0) {
    body = (
      <div className={styles.cloudState}>
        <CloudOff aria-hidden="true" size={30} />
        <strong>云端还没有文件</strong>
        <span>开启云同步后，知识库文件会自动备份到这里</span>
      </div>
    );
  } else {
    body = (
      <div className={styles.cloudTree} role="tree" aria-label="云端文件">
        {rows.map(({ node, depth }) => (
          <div
            aria-level={depth + 1}
            aria-expanded={node.kind === "folder" ? expanded.has(node.path) : undefined}
            className={styles.cloudRow}
            key={node.path}
            role="treeitem"
            style={{ "--cloud-depth": depth } as React.CSSProperties}
          >
            {node.kind === "folder" ? (
              <button
                aria-label={expanded.has(node.path) ? `收起 ${node.name}` : `展开 ${node.name}`}
                className={styles.cloudRowMain}
                onClick={() => toggleDir(node.path)}
                title={node.path}
                type="button"
              >
                <span className={styles.cloudChevron}>
                  {expanded.has(node.path)
                    ? <ChevronDown aria-hidden="true" size={14} />
                    : <ChevronRight aria-hidden="true" size={14} />}
                </span>
                <Folder aria-hidden="true" className={styles.cloudFolderIcon} size={15} />
                <span className={styles.cloudName}>{node.name}</span>
              </button>
            ) : (
              <div className={styles.cloudRowMain} title={node.path}>
                <span className={styles.cloudLeafIndent} />
                <FileText aria-hidden="true" className={styles.cloudFileIcon} size={15} />
                <span className={styles.cloudName}>{node.name}</span>
                <span className={styles.cloudMeta}>
                  {formatBytes(node.file?.size ?? 0)}
                  {cloudRelativeTime(node.file?.updatedAt ?? null)
                    ? ` · ${cloudRelativeTime(node.file?.updatedAt ?? null)}`
                    : ""}
                </span>
              </div>
            )}
          </div>
        ))}
      </div>
    );
  }

  return (
    <section className={styles.cloudFiles} aria-label="云端文件">
      <header className={styles.cloudHeader}>
        <strong>云端文件</strong>
        <span className={styles.cloudSummary}>
          {fileCount > 0 ? `${fileCount} 个文件 · ${formatBytes(totalSize)}` : ""}
        </span>
        <button
          aria-label="刷新云端文件"
          className={styles.cloudRefresh}
          disabled={loading}
          onClick={() => {
            void load();
            void message.info("已刷新云端文件清单");
          }}
          title="刷新云端文件"
          type="button"
        >
          <RefreshCw aria-hidden="true" size={14} />
        </button>
      </header>
      {body}
    </section>
  );
}

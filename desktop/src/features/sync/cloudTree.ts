import type { ManifestFileEntry, SyncManifest } from "../../domain/model";

/**
 * 云端清单树（v0.4.1+ 云端文件区）。
 *
 * 后端 manifest 是扁平结构（files + directories），这里按 `/` 分段建树：
 * 目录集合 = 显式目录 ∪ 文件路径父目录；排序规则与移动端一致——
 * 目录在前、名称字母序（先建目录节点，再追加文件节点）。
 */
export interface CloudTreeNode {
  kind: "folder" | "file";
  name: string;
  /** 完整相对路径（目录如 notes/项目A，文件如 notes/a.md） */
  path: string;
  children?: CloudTreeNode[];
  file?: ManifestFileEntry;
}

export interface FlatCloudRow {
  node: CloudTreeNode;
  depth: number;
}

function normalize(path: string): string {
  return path.replaceAll("\\", "/").replace(/\/+$/, "");
}

function parentOf(path: string): string {
  const idx = normalize(path).lastIndexOf("/");
  return idx <= 0 ? "" : normalize(path).substring(0, idx);
}

function lastSegment(path: string): string {
  const normalized = normalize(path);
  const idx = normalized.lastIndexOf("/");
  return idx < 0 ? normalized : normalized.substring(idx + 1);
}

export function buildCloudTree(manifest: SyncManifest): CloudTreeNode[] {
  const root: CloudTreeNode[] = [];
  const dirMap = new Map<string, CloudTreeNode>();

  const dirs = new Set<string>();
  for (const d of manifest.directories) {
    let current = normalize(d);
    while (current) {
      dirs.add(current);
      current = parentOf(current);
    }
  }
  for (const f of manifest.files) {
    let current = parentOf(f.path);
    while (current) {
      dirs.add(current);
      current = parentOf(current);
    }
  }
  for (const d of [...dirs].sort()) {
    const node: CloudTreeNode = { kind: "folder", name: lastSegment(d), path: d, children: [] };
    dirMap.set(d, node);
    const parent = parentOf(d);
    if (parent && dirMap.has(parent)) {
      dirMap.get(parent)!.children!.push(node);
    } else {
      root.push(node);
    }
  }
  for (const f of [...manifest.files].sort((a, b) => a.path.localeCompare(b.path))) {
    const node: CloudTreeNode = { kind: "file", name: lastSegment(f.path), path: f.path, file: f };
    const parent = parentOf(f.path);
    if (parent && dirMap.has(parent)) {
      dirMap.get(parent)!.children!.push(node);
    } else {
      root.push(node);
    }
  }
  return root;
}

/** 全部目录路径（用于默认展开状态）。 */
export function allDirPaths(nodes: CloudTreeNode[]): string[] {
  const out: string[] = [];
  const walk = (items: CloudTreeNode[]): void => {
    for (const item of items) {
      if (item.kind === "folder") {
        out.push(item.path);
        walk(item.children ?? []);
      }
    }
  };
  walk(nodes);
  return out;
}

/** 按展开集合拍平为行（文件夹在前字母序由 buildCloudTree 保证）。 */
export function flattenCloudTree(
  nodes: CloudTreeNode[],
  expanded: Set<string>,
): FlatCloudRow[] {
  const out: FlatCloudRow[] = [];
  const walk = (items: CloudTreeNode[], depth: number): void => {
    for (const item of items) {
      out.push({ node: item, depth });
      if (item.kind === "folder" && expanded.has(item.path)) {
        walk(item.children ?? [], depth + 1);
      }
    }
  };
  walk(nodes, 0);
  return out;
}

/** 字节格式化（与移动端 formatBytes 一致：B / KB(1位) / MB(1位)）。 */
export function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
}

/** 相对时间（与移动端规则一致：刚刚/X分钟前/X小时前/X天前/日期）。 */
export function cloudRelativeTime(iso: string | null): string {
  if (!iso) return "";
  const time = new Date(iso);
  if (Number.isNaN(time.getTime())) return "";
  const minutes = Math.floor((Date.now() - time.getTime()) / 60_000);
  if (minutes < 1) return "刚刚";
  if (minutes < 60) return `${minutes}分钟前`;
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return `${hours}小时前`;
  const days = Math.floor(hours / 24);
  if (days < 30) return `${days}天前`;
  const y = time.getFullYear();
  const m = String(time.getMonth() + 1).padStart(2, "0");
  const d = String(time.getDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

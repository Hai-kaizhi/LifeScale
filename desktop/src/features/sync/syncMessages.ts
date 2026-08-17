/**
 * 云同步域错误码 → 中文友好文案（v0.4.0）。
 *
 * 对齐 PRD（小版本）v0.4.0 异常表的中文文案。
 * 未列出的码用后端 message 或兜底文案。
 */

/** 首次分析 / 同步场景错误码映射（R-144 / R-INF-209）。 */
export function mapSyncErrorMessage(code: number, fallback: string): string {
  switch (code) {
    case 40101:
    case 40102:
    case 40103:
      return "账号登录已失效，请重新登录后开启同步";
    case 40922:
      return "云端配额已满，上传已暂停";
    case 40923:
      return "文件内容校验失败，已取消上传";
    case 50302:
      return "同步分析失败，请稍后重试";
    case 50303:
      return "云端存储暂不可用，请稍后重试";
    case 0:
      return "无法连接到 LifeScale 服务，请检查网络后重试";
    default:
      return fallback.length > 0 ? fallback : "同步未完成，请稍后重试";
  }
}

/** 三选项的中文标签与影响说明（类 Notion/iCloud 引导式文案）。 */
export const SYNC_PATH_META = {
  UPLOAD: {
    label: "上传本机仓库",
    icon: "upload",
    impact: "将本机全部文件上传至云端，建立云端基线。",
  },
  RESTORE: {
    label: "从云端恢复",
    icon: "download",
    impact: "将云端全部文件下载到本机，校验后启用仓库。",
  },
  MERGE: {
    label: "合并双方内容",
    icon: "merge",
    impact: "保留双方内容，相同文件跳过，冲突文件不自动覆盖。",
  },
} as const;

export type SyncPathKind = keyof typeof SYNC_PATH_META;

import type { AppServices } from "../domain/ports";
import { createMockServices } from "../mock/mockServices";
import { MockSyncPort } from "../mock/mockSyncPort";
import { LocalClockPort } from "../native/LocalClockPort";
import { TauriBootstrapPort } from "../native/TauriBootstrapPort";
import { TauriCalendarReviewPort } from "../native/TauriCalendarReviewPort";
import { TauriDailyRecordPort } from "../native/TauriDailyRecordPort";
import { TauriCardPort } from "../native/TauriCardPort";
import { TauriFileWatchPort } from "../native/TauriFileWatchPort";
import { TauriKnowledgePort } from "../native/TauriKnowledgePort";
import { TauriMarkdownDocumentPort } from "../native/TauriMarkdownDocumentPort";
import { TauriPlanPort } from "../native/TauriPlanPort";
import { TauriSearchPort } from "../native/TauriSearchPort";
import { TauriSyncPort } from "../native/TauriSyncPort";
import { TauriVaultPort } from "../native/TauriVaultPort";
import { HttpAccountPort } from "../native/HttpAccountPort";
import { HttpSyncPort } from "../native/HttpSyncPort";
import { getInstallDeviceId } from "../native/TauriDeviceIdentity";
import { isTauriRuntime } from "../native/nativeBridge";
import {
  clearSession,
  getSession,
  updateTokens,
} from "../features/account/sessionStore";

/**
 * Composition root. Builds the full service bag and decides which adapter each
 * port uses:
 *
 * - Browser dev (`pnpm dev`, no Tauri shell) → all nine ports are Mock.
 * - Tauri shell without `?mockScenario=` → production adapters for all nine
 *   ports. This is the production path: real SQLite work-state, real Markdown
 *   files for daily cards / knowledge notes / reports, real file watcher.
 * - Tauri shell WITH `?mockScenario=<id>` → all Mock, so demos and dev
 *   scenarios keep working inside the real shell without touching the disk.
 *
 * The page call sites never change: they only see the `AppServices` interface.
 */
export function createAppServices(): AppServices {
  const services = createMockServices();
  if (!isTauriRuntime() || hasExplicitMockScenario()) {
    console.info(
      "[LifeScale] 运行在演示(Mock)模式：数据仅写入浏览器 localStorage，不会落盘。" +
        "请通过 start.bat 启动桌面端以使用真实本地存储。",
    );
    return {
      ...services,
      sync: new MockSyncPort(),
    };
  }
  console.info(
    "[LifeScale] 运行在真实本地存储模式：工作态写入 <vault>/.lifescale/workstate.db，" +
      "正式卡片写入 <vault>/我的记录/每日卡片/，报告写入 <vault>/我的记录/周报/ 与 <vault>/我的记录/月报/，" +
      "知识库即为 <vault>/ 文档库根目录。",
  );
  return {
    ...services,
    bootstrap: new TauriBootstrapPort(),
    vault: new TauriVaultPort(),
    card: new TauriCardPort(),
    dailyRecords: new TauriDailyRecordPort(),
    watch: new TauriFileWatchPort(),
    clock: new LocalClockPort(),
    knowledge: new TauriKnowledgePort(),
    documents: new TauriMarkdownDocumentPort(),
    calendarReview: new TauriCalendarReviewPort(),
    plan: new TauriPlanPort(),
    search: new TauriSearchPort(),
    account: new HttpAccountPort({
      getDeviceId: getInstallDeviceId,
      sessionStore: { clearSession, getSession, updateTokens },
    }),
    // v0.4.0 云同步：本地走 Tauri 命令（队列/清单扫描），远端走 HTTP（复用账号令牌刷新机制）
    syncLocal: new TauriSyncPort(),
    sync: new HttpSyncPort({
      sessionStore: { clearSession, getSession, updateTokens },
    }),
  };
}

function hasExplicitMockScenario(): boolean {
  return new URLSearchParams(window.location.search).has("mockScenario");
}

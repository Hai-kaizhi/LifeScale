import {
  useCallback,
  useEffect,
  useRef,
  useState,
  type KeyboardEvent as ReactKeyboardEvent,
} from "react";
import {
  CalendarCheck2,
  FileText,
  LoaderCircle,
  Search,
  Sparkles,
  X,
} from "lucide-react";
import { useNavigate } from "react-router-dom";
import { useServices } from "../app/ServicesContext";
import {
  SEARCH_CONTENT_TYPE_LABELS,
  type OpenOriginalOutcome,
  type SearchContentType,
  type SearchHit,
  type SearchIndexPhase,
  type SearchIndexStatus,
} from "../domain/model";
import { Button, Notice } from "../shared/ui";
import styles from "./searchPalette.module.css";

const DEBOUNCE_MS = 200;
const MAX_RESULTS = 50;

interface SearchPaletteProps {
  open: boolean;
  onClose: () => void;
}

type NoticeState =
  | { kind: "none" }
  | { kind: "info"; message: string }
  | { kind: "warning"; message: string };

/**
 * Global full-text search command palette (Obsidian-style). Opened via
 * Cmd/Ctrl+K from anywhere; debounced keyword query against the local index;
 * keyboard navigable; clicking a result opens the original at the match.
 *
 * Gating by index phase (R-024-13/14/15): building-without-prior-index and
 * unavailable block queries; partial/rebuilding query with a notice.
 */
export function SearchPalette({
  open,
  onClose,
}: SearchPaletteProps): JSX.Element | null {
  const services = useServices();
  const navigate = useNavigate();
  const [keyword, setKeyword] = useState("");
  const [hits, setHits] = useState<SearchHit[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [status, setStatus] = useState<SearchIndexStatus | null>(null);
  const [notice, setNotice] = useState<NoticeState>({ kind: "none" });
  const [selected, setSelected] = useState(0);
  const [opening, setOpening] = useState<string | null>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const requestIdRef = useRef(0);

  // Reset transient state each time the palette opens.
  useEffect(() => {
    if (!open) {
      return undefined;
    }
    setKeyword("");
    setHits([]);
    setError(null);
    setNotice({ kind: "none" });
    setSelected(0);
    // Defer focus so the input mounts visibly before we focus it (avoids an
    // early focus race on some platforms).
    const timer = window.setTimeout(() => {
      inputRef.current?.focus();
      inputRef.current?.select();
    }, 0);
    return () => {
      window.clearTimeout(timer);
    };
  }, [open]);

  // Fetch index status when opening, and subscribe to live updates.
  useEffect(() => {
    if (!open) {
      return undefined;
    }
    const controller = new AbortController();
    void (async () => {
      const result = await fetchCurrentVaultStatus(services);
      if (!controller.signal.aborted) {
        setStatus(result);
      }
    })();
    const unsubscribe = services.search.subscribe((event) => {
      setStatus(event);
    });
    return () => {
      controller.abort();
      unsubscribe();
    };
  }, [open, services]);

  // Debounced query.
  useEffect(() => {
    if (!open) {
      return undefined;
    }
    const trimmed = keyword.trim();
    if (trimmed.length === 0) {
      setHits([]);
      setLoading(false);
      setError(null);
      setNotice({ kind: "none" });
      return undefined;
    }
    const phase = status?.phase;
    // R-024-13: building (no prior index) or unavailable blocks the query.
    if (phase === "building" || phase === "unavailable") {
      setHits([]);
      setLoading(false);
      return undefined;
    }
    const requestId = requestIdRef.current + 1;
    requestIdRef.current = requestId;
    setLoading(true);
    const timer = window.setTimeout(() => {
      void runQuery(services, trimmed).then((outcome) => {
        if (requestIdRef.current !== requestId) {
          return;
        }
        setLoading(false);
        if (outcome.kind === "error") {
          setError(outcome.message);
          setHits([]);
          return;
        }
        setError(null);
        setHits(outcome.hits);
        setSelected(0);
        setNotice(noticeForPhase(phase));
      });
    }, DEBOUNCE_MS);
    return () => {
      window.clearTimeout(timer);
    };
  }, [keyword, open, services, status]);

  const closePalette = useCallback(() => {
    setKeyword("");
    setHits([]);
    setError(null);
    setNotice({ kind: "none" });
    onClose();
  }, [onClose]);

  // Esc to close + global hotkey guard while open.
  useEffect(() => {
    if (!open) {
      return undefined;
    }
    function handleKeyDown(event: globalThis.KeyboardEvent): void {
      if (event.key === "Escape") {
        event.preventDefault();
        closePalette();
      }
    }
    document.addEventListener("keydown", handleKeyDown);
    return () => {
      document.removeEventListener("keydown", handleKeyDown);
    };
  }, [closePalette, open]);

  const openResult = useCallback(
    async (hit: SearchHit): Promise<void> => {
      const vaultId = await currentVaultId(services);
      if (vaultId === null) {
        return;
      }
      setOpening(hit.relativePath);
      const matchSnippet = hit.snippet
        .filter((fragment) => fragment.highlighted)
        .map((fragment) => fragment.text)
        .join("");
      const result = await services.search.openOriginal({
        vaultId,
        relativePath: hit.relativePath,
        ...(matchSnippet.length > 0 ? { matchSnippet } : {}),
      });
      setOpening(null);
      if (!result.ok) {
        setError(result.error.message);
        return;
      }
      handleOpenOutcome(
        result.value,
        hit.relativePath,
        navigate,
        closePalette,
        (message) => {
          setNotice({ kind: "info", message });
        },
        (message) => {
          setNotice({ kind: "warning", message });
        },
        () => {
          // Re-run the current query to refresh results after a stale-item drop.
          const trimmed = keyword.trim();
          if (trimmed.length > 0) {
            setKeyword((current) => `${current} `);
            setKeyword(trimmed);
          }
        },
      );
    },
    [closePalette, keyword, navigate, services],
  );

  const handleKeyDown = useCallback(
    (event: ReactKeyboardEvent<HTMLDivElement>): void => {
      if (event.key === "ArrowDown") {
        event.preventDefault();
        setSelected((current) => Math.min(current + 1, Math.max(hits.length - 1, 0)));
      } else if (event.key === "ArrowUp") {
        event.preventDefault();
        setSelected((current) => Math.max(current - 1, 0));
      } else if (event.key === "Enter") {
        event.preventDefault();
        const hit = hits[selected];
        if (hit !== undefined) {
          void openResult(hit);
        }
      }
    },
    [hits, openResult, selected],
  );

  const phase = status?.phase ?? null;
  const queryBlocked = phase === "building" || phase === "unavailable";

  if (!open) {
    return null;
  }

  return (
    <div
      className={styles.backdrop}
      onClick={(event) => {
        if (event.target === event.currentTarget) {
          closePalette();
        }
      }}
      role="presentation"
    >
      <div
        aria-label="全局搜索"
        className={styles.palette}
        onKeyDown={handleKeyDown}
        role="dialog"
      >
        <div className={styles.searchBar}>
          <Search aria-hidden="true" className={styles.searchIcon} />
          <input
            aria-label="搜索关键词"
            autoComplete="off"
            className={styles.input}
            disabled={queryBlocked}
            onChange={(event) => {
              setKeyword(event.target.value);
            }}
            placeholder={placeholderForPhase(phase)}
            ref={inputRef}
            spellCheck={false}
            type="text"
            value={keyword}
          />
          {loading ? (
            <LoaderCircle aria-hidden="true" className={styles.spin} />
          ) : null}
          {keyword.length > 0 && !queryBlocked ? (
            <button
              aria-label="清除"
              className={styles.clearButton}
              onClick={() => {
                setKeyword("");
                inputRef.current?.focus();
              }}
              type="button"
            >
              <X aria-hidden="true" />
            </button>
          ) : null}
        </div>

        {phase === "building" ? (
          <StatusHint
            icon={<LoaderCircle aria-hidden="true" className={styles.spin} />}
            text={
              status?.totalCount !== undefined
                ? `正在建立搜索索引（已发现 ${status.totalCount} 篇），请稍后再试`
                : "正在建立搜索索引，请稍后再试"
            }
          />
        ) : null}
        {phase === "unavailable" ? (
          <UnavailablePanel
            message={status?.message ?? null}
            onRebuild={async () => {
              const vaultId = await currentVaultId(services);
              if (vaultId === null) {
                return;
              }
              void services.search.rebuildIndex(vaultId);
            }}
          />
        ) : null}
        {phase === "rebuilding" && keyword.trim().length > 0 ? (
          <div className={styles.phaseNotice}>
            <Notice tone="warning">索引正在更新，当前结果可能不是最新</Notice>
          </div>
        ) : null}
        {phase === "partial" && keyword.trim().length > 0 ? (
          <div className={styles.phaseNotice}>
            <Notice tone="warning">部分文件未加入索引，搜索结果可能不完整</Notice>
          </div>
        ) : null}

        {error !== null ? (
          <div className={styles.phaseNotice}>
            <Notice tone="error">{error}</Notice>
          </div>
        ) : null}
        {notice.kind !== "none" ? (
          <div className={styles.phaseNotice}>
            <Notice tone={notice.kind === "warning" ? "warning" : "info"}>
              {notice.message}
            </Notice>
          </div>
        ) : null}

        {!queryBlocked && keyword.trim().length === 0 ? (
          <div className={styles.hint}>
            输入关键词，跨每日卡片、知识库笔记、周报与月报搜索。
          </div>
        ) : null}

        {!queryBlocked &&
        keyword.trim().length > 0 &&
        !loading &&
        hits.length === 0 &&
        error === null ? (
          <EmptyResults keyword={keyword.trim()} />
        ) : null}

        {hits.length > 0 ? (
          <ul className={styles.resultList} role="listbox">
            {hits.map((hit, index) => (
              <li key={hit.relativePath} role="presentation">
                <button
                  aria-selected={index === selected}
                  className={`${styles.resultItem} ${
                    index === selected ? styles.resultItemSelected : ""
                  }`}
                  disabled={opening === hit.relativePath}
                  onClick={() => {
                    void openResult(hit);
                  }}
                  onMouseEnter={() => {
                    setSelected(index);
                  }}
                  role="option"
                  type="button"
                >
                  <span className={styles.resultIcon}>
                    {opening === hit.relativePath ? (
                      <LoaderCircle aria-hidden="true" className={styles.spin} />
                    ) : (
                      contentTypeIcon(hit.contentType)
                    )}
                  </span>
                  <span className={styles.resultBody}>
                    <span className={styles.resultTitle}>{hit.title}</span>
                    {hit.snippet.length > 0 ? (
                      <span className={styles.resultSnippet}>
                        {hit.snippet.map((fragment, fragmentIndex) =>
                          fragment.highlighted ? (
                            <mark key={fragmentIndex}>{fragment.text}</mark>
                          ) : (
                            <span key={fragmentIndex}>{fragment.text}</span>
                          ),
                        )}
                      </span>
                    ) : null}
                    <span className={styles.resultMeta}>
                      <span className={styles.resultSource}>{hit.sourceLabel}</span>
                      <span className={styles.resultMetaDot}>·</span>
                      <span className={styles.resultTypeLabel}>
                        {hit.contentTypeLabel}
                      </span>
                    </span>
                  </span>
                </button>
              </li>
            ))}
          </ul>
        ) : null}

        <div className={styles.footer}>
          <span>
            <kbd>↑</kbd>
            <kbd>↓</kbd> 选择
          </span>
          <span>
            <kbd>Enter</kbd> 打开原文
          </span>
          <span>
            <kbd>Esc</kbd> 关闭
          </span>
          {hits.length > 0 ? (
            <span className={styles.resultCount}>共 {hits.length} 条结果</span>
          ) : null}
        </div>
      </div>
    </div>
  );
}

/** Global hotkey hook: Cmd/Ctrl+K toggles the palette. */
export function useSearchPaletteHotkey(onOpen: () => void): void {
  useEffect(() => {
    function handleKeyDown(event: globalThis.KeyboardEvent): void {
      const isToggle =
        (event.metaKey || event.ctrlKey) && (event.key === "k" || event.key === "K");
      if (isToggle) {
        event.preventDefault();
        onOpen();
      }
    }
    window.addEventListener("keydown", handleKeyDown);
    return () => {
      window.removeEventListener("keydown", handleKeyDown);
    };
  }, [onOpen]);
}

// ---------------------------------------------------------------------------
// helpers
// ---------------------------------------------------------------------------

function placeholderForPhase(phase: SearchIndexPhase | null): string {
  if (phase === "building") {
    return "正在建立搜索索引…";
  }
  if (phase === "unavailable") {
    return "搜索索引暂不可用";
  }
  return "输入关键词搜索…";
}

function contentTypeIcon(contentType: SearchContentType): JSX.Element {
  switch (contentType) {
    case "daily_card":
      return <CalendarCheck2 aria-hidden="true" />;
    case "weekly_report":
    case "monthly_report":
      return <Sparkles aria-hidden="true" />;
    default:
      return <FileText aria-hidden="true" />;
  }
}

function noticeForPhase(phase: SearchIndexPhase | undefined): NoticeState {
  if (phase === "rebuilding") {
    return { kind: "warning", message: "索引正在更新，当前结果可能不是最新" };
  }
  if (phase === "partial") {
    return { kind: "warning", message: "部分文件未加入索引，搜索结果可能不完整" };
  }
  return { kind: "none" };
}

async function fetchCurrentVaultStatus(
  services: ReturnType<typeof useServices>,
): Promise<SearchIndexStatus | null> {
  const vaultId = await currentVaultId(services);
  if (vaultId === null) {
    return null;
  }
  const result = await services.search.getStatus(vaultId);
  return result.ok ? result.value : null;
}

async function currentVaultId(
  services: ReturnType<typeof useServices>,
): Promise<string | null> {
  const result = await services.vault.getCurrent();
  return result.ok && result.value !== null ? result.value.id : null;
}

type QueryOutcome =
  | { kind: "ok"; hits: SearchHit[] }
  | { kind: "error"; message: string };

async function runQuery(
  services: ReturnType<typeof useServices>,
  keyword: string,
): Promise<QueryOutcome> {
  const vaultId = await currentVaultId(services);
  if (vaultId === null) {
    return { kind: "error", message: "未打开文档库" };
  }
  const result = await services.search.search({
    vaultId,
    keyword,
    limit: MAX_RESULTS,
  });
  if (!result.ok) {
    return { kind: "error", message: result.error.message };
  }
  return { kind: "ok", hits: result.value };
}

function handleOpenOutcome(
  outcome: OpenOriginalOutcome,
  _relativePath: string,
  navigate: ReturnType<typeof useNavigate>,
  closePalette: () => void,
  showInfo: (message: string) => void,
  showWarning: (message: string) => void,
  refresh: () => void,
): void {
  switch (outcome.kind) {
    case "opened":
    case "updated": {
      // R-024-10/11: open the original (exact or latest). Either way the
      // document is opened and navigated to, so close the palette — keeping it
      // open after a successful open would trap the user in the search overlay
      // (Obsidian/Notion both close on selection).
      navigate(buildOpenRoute(outcome.relativePath, outcome.contentType));
      if (outcome.kind === "updated") {
        // R-024-11: surface the "content updated" hint before closing so the
        // user understands they landed on the latest version, not the exact
        // match. The target document carries the actual content.
        showInfo("内容已更新，已打开最新版本");
      }
      closePalette();
      return;
    }
    case "missing": {
      // R-024-12: source gone → drop stale entry, refresh, notice. Keep the
      // palette open so the user sees the refreshed result list.
      showWarning("原文已不存在，搜索结果已刷新");
      refresh();
      return;
    }
    default: {
      // exhaustiveness
      return;
    }
  }
}

/**
 * Build the navigation route for a search result, mirroring
 * `WorkbenchPage.openDocument`: knowledge notes open in the knowledge editor,
 * everything else (daily cards, weekly/monthly reports) opens in the document
 * editor at `/history/report`. All four types open the actual Markdown file —
 * daily cards are not special-cased to a workspace jump, because the document
 * editor fully supports opening and saving them (saves route through the
 * structured-import flow).
 */
function buildOpenRoute(relativePath: string, contentType: SearchContentType): string {
  const encoded = encodeURIComponent(relativePath);
  if (contentType === "knowledge_note") {
    return `/knowledge?path=${encoded}`;
  }
  return `/history/report?path=${encoded}`;
}

function StatusHint({
  icon,
  text,
}: {
  icon: JSX.Element;
  text: string;
}): JSX.Element {
  return (
    <div className={styles.statusHint}>
      {icon}
      <span>{text}</span>
    </div>
  );
}

function UnavailablePanel({
  message,
  onRebuild,
}: {
  message: string | null;
  onRebuild: () => Promise<void>;
}): JSX.Element {
  return (
    <div className={styles.unavailable}>
      <div className={styles.unavailableBody}>
        <strong>搜索索引暂不可用</strong>
        <span>
          {message ?? "可以重新建立索引以恢复搜索能力；该操作不会修改任何正式文档。"}
        </span>
      </div>
      <Button
        onClick={() => {
          void onRebuild();
        }}
        variant="secondary"
      >
        重新建立索引
      </Button>
    </div>
  );
}

function EmptyResults({ keyword }: { keyword: string }): JSX.Element {
  return (
    <div className={styles.empty}>
      <Search aria-hidden="true" />
      <strong>未找到相关内容</strong>
      <span>没有与 “{keyword}” 匹配的每日卡片、笔记、周报或月报。</span>
    </div>
  );
}

// Keep the labels reference alive for tree-shaking awareness in tests.
export const SEARCH_LABELS = SEARCH_CONTENT_TYPE_LABELS;

import {
  ArrowLeft,
  CheckCircle2,
  ChevronRight,
  CircleAlert,
  Clock3,
  FolderArchive,
  FolderOpen,
  FolderPlus,
  LoaderCircle,
  Trash2,
} from "lucide-react";
import {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import { useNavigate } from "react-router-dom";
import { useServices } from "../app/ServicesContext";
import type { CapabilityError } from "../domain/errors";
import type { VaultHistoryItem } from "../domain/model";
import type { FolderSelection } from "../domain/ports";
import { validateVaultName } from "../domain/validation";
import { Button, ErrorBanner, Modal } from "../shared/ui";
import { BrandPanel } from "./BrandPanel";
import styles from "./pages.module.css";

type WelcomeView = "home" | "library" | "create";
type BusyAction =
  | "select-create"
  | "select-open"
  | "create"
  | "history"
  | "remove"
  | null;

const LAST_OPENED_FORMATTER = new Intl.DateTimeFormat("zh-CN", {
  year: "numeric",
  month: "2-digit",
  day: "2-digit",
  hour: "2-digit",
  minute: "2-digit",
});

function joinWindowsPath(parent: string, child: string): string {
  const separator = parent.endsWith("\\") || parent.endsWith("/") ? "" : "\\";
  return `${parent}${separator}${child}`;
}

function formatLastOpened(timestamp: number): string {
  return LAST_OPENED_FORMATTER.format(new Date(timestamp));
}

function availabilityLabel(item: VaultHistoryItem): string {
  if (item.availability === "missing") {
    return "位置不可用";
  }
  if (item.availability === "unreadable") {
    return "暂时无法读取";
  }
  return "可用";
}

interface VaultHistoryListProps {
  items: VaultHistoryItem[];
  currentVaultId: string | null;
  busy: BusyAction;
  busyId: string | null;
  allowRemove: boolean;
  onActivate: (item: VaultHistoryItem) => void;
  onRequestRemove: (item: VaultHistoryItem) => void;
}

function VaultHistoryList({
  allowRemove,
  busy,
  busyId,
  currentVaultId,
  items,
  onActivate,
  onRequestRemove,
}: VaultHistoryListProps): JSX.Element {
  return (
    <div className={styles.recentList}>
      {items.map((item) => {
        const available = item.availability === "available";
        const isCurrent = currentVaultId === item.id;
        return (
          <div className={styles.recentRow} key={item.id}>
            <button
              className={styles.recentOpen}
              disabled={!available || busy !== null}
              onClick={() => {
                onActivate(item);
              }}
              type="button"
            >
              <FolderArchive aria-hidden="true" />
              <span className={styles.recentText}>
                <span className={styles.vaultNameLine}>
                  <strong>{item.name}</strong>
                  {isCurrent ? <em className={styles.currentBadge}>当前仓库</em> : null}
                </span>
                <span title={item.path}>{item.path}</span>
                <span className={styles.historyMeta}>
                  <span>
                    <Clock3 aria-hidden="true" />
                    最近打开：{formatLastOpened(item.lastOpenedAt)}
                  </span>
                  <span
                    className={
                      available
                        ? styles.availabilityAvailable
                        : styles.availabilityUnavailable
                    }
                  >
                    {available ? (
                      <CheckCircle2 aria-hidden="true" />
                    ) : (
                      <CircleAlert aria-hidden="true" />
                    )}
                    {availabilityLabel(item)}
                  </span>
                </span>
              </span>
              {busy === "history" && busyId === item.id ? (
                <LoaderCircle aria-hidden="true" className={styles.spin} />
              ) : (
                <ChevronRight aria-hidden="true" />
              )}
            </button>
            {allowRemove ? (
              <button
                aria-label={`从列表移除 ${item.name}`}
                className={styles.removeHistory}
                disabled={busy !== null}
                onClick={() => {
                  onRequestRemove(item);
                }}
                type="button"
              >
                {busy === "remove" && busyId === item.id ? (
                  <LoaderCircle aria-hidden="true" className={styles.spin} />
                ) : (
                  <Trash2 aria-hidden="true" />
                )}
              </button>
            ) : null}
          </div>
        );
      })}
    </div>
  );
}

export function StartupPage(): JSX.Element {
  const { vault } = useServices();
  const navigate = useNavigate();
  const createTriggerRef = useRef<HTMLButtonElement>(null);
  const [view, setView] = useState<WelcomeView>("home");
  const [name, setName] = useState("");
  const [selection, setSelection] = useState<FolderSelection | null>(null);
  const [history, setHistory] = useState<VaultHistoryItem[]>([]);
  const [currentVaultId, setCurrentVaultId] = useState<string | null>(null);
  const [historyLoading, setHistoryLoading] = useState(true);
  const [busy, setBusy] = useState<BusyAction>(null);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [error, setError] = useState<CapabilityError | null>(null);
  const [pendingRemoval, setPendingRemoval] =
    useState<VaultHistoryItem | null>(null);

  const loadHistory = useCallback(async (): Promise<void> => {
    setHistoryLoading(true);
    const [historyResult, currentResult] = await Promise.all([
      vault.listHistory(),
      vault.getCurrent(),
    ]);
    setHistoryLoading(false);
    if (!historyResult.ok) {
      setError(historyResult.error);
      return;
    }
    if (!currentResult.ok) {
      setError(currentResult.error);
      return;
    }
    setHistory(historyResult.value);
    setCurrentVaultId(currentResult.value?.id ?? null);
  }, [vault]);

  useEffect(() => {
    void loadHistory();
  }, [loadHistory]);

  useEffect(() => {
    if (view === "home") {
      return undefined;
    }
    function handleEscape(event: KeyboardEvent): void {
      if (
        event.key === "Escape" &&
        busy === null &&
        pendingRemoval === null
      ) {
        setView("home");
        setSelection(null);
        setError(null);
        window.setTimeout(() => createTriggerRef.current?.focus(), 0);
      }
    }
    document.addEventListener("keydown", handleEscape);
    return () => {
      document.removeEventListener("keydown", handleEscape);
    };
  }, [busy, pendingRemoval, view]);

  const nameValidation = useMemo(() => validateVaultName(name), [name]);
  const recent = useMemo(() => history.slice(0, 5), [history]);
  const finalPath =
    selection === null || !nameValidation.ok
      ? null
      : joinWindowsPath(selection.path, nameValidation.value);

  function showHome(): void {
    setView("home");
    setSelection(null);
    setError(null);
    window.setTimeout(() => createTriggerRef.current?.focus(), 0);
  }

  function showLibrary(): void {
    setView("library");
    setSelection(null);
    setError(null);
  }

  function showCreate(): void {
    setView("create");
    setName("");
    setSelection(null);
    setError(null);
  }

  async function selectCreateParent(): Promise<void> {
    if (busy !== null) {
      return;
    }
    setBusy("select-create");
    setError(null);
    const result = await vault.selectDirectory("create-parent");
    setBusy(null);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    if (result.value !== null) {
      setSelection(result.value);
    }
  }

  async function beginOpen(): Promise<void> {
    if (busy !== null) {
      return;
    }
    setBusy("select-open");
    setError(null);
    const selectionResult = await vault.selectDirectory("open-existing");
    if (!selectionResult.ok) {
      setBusy(null);
      setError(selectionResult.error);
      return;
    }
    if (selectionResult.value === null) {
      setBusy(null);
      return;
    }
    const result = await vault.open(selectionResult.value.token);
    setBusy(null);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    navigate("/today");
  }

  async function createVault(): Promise<void> {
    if (busy !== null || selection === null || !nameValidation.ok) {
      return;
    }
    setBusy("create");
    setError(null);
    const result = await vault.create({
      name: nameValidation.value,
      selectionToken: selection.token,
    });
    setBusy(null);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    navigate("/today");
  }

  async function activateHistory(item: VaultHistoryItem): Promise<void> {
    if (busy !== null || item.availability !== "available") {
      return;
    }
    setBusy("history");
    setBusyId(item.id);
    setError(null);
    const result = await vault.activateHistory(item.id);
    setBusy(null);
    setBusyId(null);
    if (!result.ok) {
      setError(result.error);
      void loadHistory();
      return;
    }
    navigate("/today");
  }

  async function removeHistory(): Promise<void> {
    if (busy !== null || pendingRemoval === null) {
      return;
    }
    const id = pendingRemoval.id;
    setBusy("remove");
    setBusyId(id);
    setError(null);
    const result = await vault.removeHistory(id);
    setBusy(null);
    setBusyId(null);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setHistory((items) => items.filter((item) => item.id !== id));
    setCurrentVaultId((currentId) => (currentId === id ? null : currentId));
    setPendingRemoval(null);
  }

  return (
    <div className={styles.welcomeShell}>
      <BrandPanel
        activeItem={view === "library" ? "library" : "start"}
        onStart={showHome}
        onVaults={showLibrary}
      />
      <main className={styles.welcomeMain}>
        {view === "home" ? (
          <div className={styles.homeContent}>
            <header className={styles.welcomeHeader}>
              <div>
                <h1>欢迎使用 LifeScale</h1>
                <p>把每天，留在自己的时间里</p>
              </div>
            </header>

            {error !== null ? <ErrorBanner error={error} /> : null}

            <section aria-label="仓库操作" className={styles.actionCards}>
              <article
                className={`${styles.actionCard} ${styles.actionCardPrimary}`}
              >
                <div className={styles.actionIcon}>
                  <FolderPlus aria-hidden="true" />
                </div>
                <h2>新建仓库</h2>
                <p>在你选择的位置创建一个新的 LifeScale 仓库。</p>
                <Button
                  className={styles.actionButton}
                  onClick={showCreate}
                  ref={createTriggerRef}
                  variant="primary"
                >
                  新建仓库
                </Button>
              </article>

              <article className={styles.actionCard}>
                <div
                  className={`${styles.actionIcon} ${styles.actionIconNeutral}`}
                >
                  <FolderOpen aria-hidden="true" />
                </div>
                <h2>打开本地仓库</h2>
                <p>打开已有的 LifeScale 本地仓库。</p>
                <Button
                  className={styles.actionButton}
                  loading={busy === "select-open"}
                  onClick={() => {
                    void beginOpen();
                  }}
                  variant="secondary"
                >
                  打开本地仓库
                </Button>
              </article>
            </section>

            <section className={styles.recentSection}>
              <h2>最近的仓库</h2>
              {historyLoading ? (
                <div className={`${styles.recentList} ${styles.recentEmpty}`}>
                  <LoaderCircle aria-hidden="true" className={styles.spin} />
                  <span>正在读取最近仓库…</span>
                </div>
              ) : recent.length === 0 ? (
                <div className={`${styles.recentList} ${styles.recentEmpty}`}>
                  <FolderArchive aria-hidden="true" />
                  <div>
                    <strong>还没有最近仓库</strong>
                    <span>新建或打开后，会在这里留下本地记录。</span>
                  </div>
                </div>
              ) : (
                <VaultHistoryList
                  allowRemove={false}
                  busy={busy}
                  busyId={busyId}
                  currentVaultId={currentVaultId}
                  items={recent}
                  onActivate={(item) => {
                    void activateHistory(item);
                  }}
                  onRequestRemove={setPendingRemoval}
                />
              )}
            </section>
          </div>
        ) : view === "library" ? (
          <section className={styles.libraryContent}>
            <header className={styles.libraryHeader}>
              <div>
                <p>本地记录</p>
                <h1>本地文档库</h1>
                <span>选择曾经打开过的仓库，或管理本机上的历史记录。</span>
              </div>
            </header>

            {error !== null ? <ErrorBanner error={error} /> : null}

            {historyLoading ? (
              <div className={`${styles.recentList} ${styles.recentEmpty}`}>
                <LoaderCircle aria-hidden="true" className={styles.spin} />
                <span>正在读取历史仓库…</span>
              </div>
            ) : history.length === 0 ? (
              <div className={styles.libraryEmpty}>
                <FolderArchive aria-hidden="true" />
                <h2>还没有历史仓库</h2>
                <p>新建或打开本地文件夹后，会在这里保留选择记录。</p>
                <div className={styles.libraryActions}>
                  <Button onClick={showCreate} variant="primary">
                    新建仓库
                  </Button>
                  <Button
                    loading={busy === "select-open"}
                    onClick={() => {
                      void beginOpen();
                    }}
                    variant="secondary"
                  >
                    打开本地仓库
                  </Button>
                </div>
              </div>
            ) : (
              <VaultHistoryList
                allowRemove
                busy={busy}
                busyId={busyId}
                currentVaultId={currentVaultId}
                items={history}
                onActivate={(item) => {
                  void activateHistory(item);
                }}
                onRequestRemove={setPendingRemoval}
              />
            )}
          </section>
        ) : (
          <section className={styles.formPage}>
            <button className={styles.backButton} onClick={showHome} type="button">
              <ArrowLeft aria-hidden="true" />
              返回
            </button>
            <div className={styles.formHeading}>
              <p>新建本地仓库</p>
              <h1>为新的仓库选择名字和位置</h1>
              <span>选择父目录后，LifeScale 会创建对应的仓库文件夹。</span>
            </div>

            {error !== null ? <ErrorBanner error={error} /> : null}

            <div className={styles.vaultForm}>
              <label className={styles.field}>
                <span>仓库名称</span>
                <small>用于创建新的文件夹，最多 64 个字符</small>
                <input
                  autoFocus
                  disabled={busy !== null}
                  maxLength={64}
                  onChange={(event) => {
                    setName(event.target.value);
                  }}
                  placeholder="例如：我的 LifeScale"
                  value={name}
                />
                {name.length > 0 && !nameValidation.ok ? (
                  <em role="alert">{nameValidation.message}</em>
                ) : null}
              </label>

              <div className={styles.locationField}>
                <div>
                  <strong>仓库位置</strong>
                  <small>请选择新仓库文件夹的存放位置</small>
                </div>
                <div className={styles.locationPicker}>
                  <code>
                    {selection?.path ?? "尚未选择存放位置"}
                  </code>
                  <Button
                    loading={busy === "select-create"}
                    onClick={() => {
                      void selectCreateParent();
                    }}
                    variant="secondary"
                  >
                    浏览
                  </Button>
                </div>
              </div>

              <div className={styles.previewBox}>
                <span>最终仓库路径</span>
                <code>{finalPath ?? "填写名称并选择位置后显示"}</code>
              </div>

              <div className={styles.formActions}>
                <Button disabled={busy !== null} onClick={showHome} variant="ghost">
                  取消
                </Button>
                <Button
                  disabled={
                    selection === null ||
                    !nameValidation.ok
                  }
                  loading={busy === "create"}
                  onClick={() => {
                    void createVault();
                  }}
                  variant="primary"
                >
                  创建并进入今日
                </Button>
              </div>
            </div>
          </section>
        )}
      </main>

      <Modal
        description="此操作只会移除 LifeScale 保存的历史记录，不会删除磁盘上的仓库文件夹。"
        onClose={() => {
          if (busy === null) {
            setPendingRemoval(null);
          }
        }}
        open={pendingRemoval !== null}
        title={`从列表移除“${pendingRemoval?.name ?? ""}”？`}
      >
        <div className={styles.removeConfirmation}>
          <p>移除后，你仍可通过“打开本地仓库”重新选择这个文件夹。</p>
          <div>
            <Button
              disabled={busy !== null}
              onClick={() => {
                setPendingRemoval(null);
              }}
              variant="ghost"
            >
              取消
            </Button>
            <Button
              loading={busy === "remove"}
              onClick={() => {
                void removeHistory();
              }}
              variant="danger"
            >
              从列表移除
            </Button>
          </div>
        </div>
      </Modal>
    </div>
  );
}

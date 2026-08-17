import { Archive, FileText, Home, ShieldCheck } from "lucide-react";
import styles from "./pages.module.css";

interface BrandPanelProps {
  activeItem: "start" | "library";
  onStart: () => void;
  onVaults: () => void;
}

export function BrandPanel({
  activeItem,
  onStart,
  onVaults,
}: BrandPanelProps): JSX.Element {
  return (
    <aside className={styles.welcomeSidebar}>
      <div>
        <div className={styles.sidebarBrandBlock}>
          <div className={styles.brandMark}>
            <FileText aria-hidden="true" />
          </div>
          <strong>LifeScale</strong>
        </div>
        <nav aria-label="欢迎页导航" className={styles.welcomeNav}>
          <button
            aria-current={activeItem === "start" ? "page" : undefined}
            className={activeItem === "start" ? styles.welcomeNavActive : undefined}
            onClick={onStart}
            type="button"
          >
            <Home aria-hidden="true" />
            开始
          </button>
          <button
            aria-current={activeItem === "library" ? "page" : undefined}
            className={
              activeItem === "library" ? styles.welcomeNavActive : undefined
            }
            onClick={onVaults}
            type="button"
          >
            <Archive aria-hidden="true" />
            本地文档库
          </button>
        </nav>
      </div>
      <div className={styles.storageStatus}>
        <span>
          <ShieldCheck aria-hidden="true" />
          本地仓库能力正常
        </span>
        <small>仓库文件夹真实读写</small>
      </div>
    </aside>
  );
}

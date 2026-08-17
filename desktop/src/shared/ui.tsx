import {
  forwardRef,
  useEffect,
  useId,
  useRef,
  type ButtonHTMLAttributes,
  type PropsWithChildren,
  type ReactNode,
} from "react";
import {
  AlertCircle,
  CheckCircle2,
  CircleAlert,
  Info,
  LoaderCircle,
  X,
} from "lucide-react";
import type { CapabilityError } from "../domain/errors";
import styles from "./ui.module.css";

interface ButtonProps extends ButtonHTMLAttributes<HTMLButtonElement> {
  variant?: "primary" | "secondary" | "ghost" | "danger";
  loading?: boolean;
}

export const Button = forwardRef<HTMLButtonElement, ButtonProps>(
  function Button(
    {
      children,
      className = "",
      disabled,
      loading = false,
      type = "button",
      variant = "secondary",
      ...props
    },
    ref,
  ): JSX.Element {
    return (
      <button
        className={`${styles.button} ${styles[variant]} ${className}`}
        disabled={disabled === true || loading}
        ref={ref}
        type={type}
        {...props}
      >
        {loading ? (
          <LoaderCircle aria-hidden="true" className={styles.spin} />
        ) : null}
        {children}
      </button>
    );
  },
);

interface CardProps extends PropsWithChildren {
  title?: string | undefined;
  description?: string | undefined;
  action?: ReactNode | undefined;
  className?: string | undefined;
}

export function Card({
  action,
  children,
  className = "",
  description,
  title,
}: CardProps): JSX.Element {
  return (
    <section className={`${styles.card} ${className}`}>
      {title !== undefined ? (
        <header className={styles.cardHeader}>
          <div>
            <h2>{title}</h2>
            {description !== undefined ? <p>{description}</p> : null}
          </div>
          {action}
        </header>
      ) : null}
      {children}
    </section>
  );
}

interface ErrorBannerProps {
  error: CapabilityError;
  onRetry?: (() => void) | undefined;
  onSecondary?: (() => void) | undefined;
  secondaryLabel?: string | undefined;
}

export function ErrorBanner({
  error,
  onRetry,
  onSecondary,
  secondaryLabel,
}: ErrorBannerProps): JSX.Element {
  return (
    <div aria-live="assertive" className={styles.errorBanner} role="alert">
      <AlertCircle aria-hidden="true" />
      <div className={styles.bannerContent}>
        <strong>{error.title}</strong>
        <span>{error.message}</span>
        <small>{error.nextAction}</small>
      </div>
      <div className={styles.bannerActions}>
        {onSecondary !== undefined && secondaryLabel !== undefined ? (
          <Button onClick={onSecondary} variant="ghost">
            {secondaryLabel}
          </Button>
        ) : null}
        {error.retryable && onRetry !== undefined ? (
          <Button onClick={onRetry} variant="secondary">
            重试
          </Button>
        ) : null}
      </div>
    </div>
  );
}

export type NoticeTone = "success" | "warning" | "error" | "info";

interface NoticeProps {
  tone?: NoticeTone;
  children: ReactNode;
  className?: string;
}

const NOTICE_ICONS: Record<NoticeTone, typeof Info> = {
  success: CheckCircle2,
  warning: CircleAlert,
  error: AlertCircle,
  info: Info,
};

export function Notice({
  children,
  className = "",
  tone = "info",
}: NoticeProps): JSX.Element {
  const Icon = NOTICE_ICONS[tone];
  return (
    <div
      aria-live={tone === "error" ? "assertive" : "polite"}
      className={`${styles.notice} ${styles[`notice_${tone}`]} ${className}`}
      role={tone === "error" ? "alert" : "status"}
    >
      <Icon aria-hidden="true" />
      <span>{children}</span>
    </div>
  );
}

interface ModalProps extends PropsWithChildren {
  open: boolean;
  title: string;
  description?: string;
  onClose: () => void;
  width?: "compact" | "normal" | "wide";
  blocking?: boolean;
}

const FOCUSABLE_SELECTOR =
  'button:not([disabled]), input:not([disabled]), textarea:not([disabled]), select:not([disabled]), [href], [tabindex]:not([tabindex="-1"])';

export function Modal({
  blocking = false,
  children,
  description,
  onClose,
  open,
  title,
  width = "normal",
}: ModalProps): JSX.Element | null {
  const titleId = useId();
  const descriptionId = useId();
  const containerRef = useRef<HTMLDivElement>(null);
  // Keep the latest `onClose`/`blocking` available to the keyboard handler
  // without re-subscribing on every render. Reading them via refs (and keeping
  // them out of the effects' deps) is what fixes IME composition: previously
  // the focus effect listed `onClose` in its deps, every caller passed an
  // inline arrow, and each keystroke (setValue → re-render) re-ran the effect,
  // re-focusing the input mid-composition and cancelling the IME candidate
  // window.
  const onCloseRef = useRef(onClose);
  onCloseRef.current = onClose;
  const blockingRef = useRef(blocking);
  blockingRef.current = blocking;

  // Focus the first focusable element only on the closed→open transition,
  // never on subsequent re-renders (which would cancel IME composition).
  useEffect(() => {
    if (!open) {
      return undefined;
    }
    const container = containerRef.current;
    const firstFocusable = container?.querySelector<HTMLElement>(
      FOCUSABLE_SELECTOR,
    );
    firstFocusable?.focus();
    return undefined;
  }, [open]);

  // Esc-to-close + focus trap. Subscribes once per open transition and reads
  // the latest handlers via refs, so it does not resubscribe (or steal focus)
  // on unrelated re-renders.
  useEffect(() => {
    if (!open) {
      return undefined;
    }
    const container = containerRef.current;

    function handleKeyDown(event: KeyboardEvent): void {
      if (event.key === "Escape" && !blockingRef.current) {
        onCloseRef.current();
        return;
      }
      if (event.key !== "Tab" || container === null) {
        return;
      }
      const focusable = Array.from(
        container.querySelectorAll<HTMLElement>(FOCUSABLE_SELECTOR),
      );
      if (focusable.length === 0) {
        return;
      }
      const first = focusable[0];
      const last = focusable[focusable.length - 1];
      if (event.shiftKey && document.activeElement === first) {
        event.preventDefault();
        last?.focus();
      } else if (!event.shiftKey && document.activeElement === last) {
        event.preventDefault();
        first?.focus();
      }
    }

    document.addEventListener("keydown", handleKeyDown);
    return () => {
      document.removeEventListener("keydown", handleKeyDown);
    };
  }, [open]);

  if (!open) {
    return null;
  }

  const widthClass =
    width === "compact"
      ? styles.modalCompact
      : width === "wide"
        ? styles.modalWide
        : "";
  const widthStyle =
    width === "compact"
      ? "min(480px, 100%)"
      : width === "wide"
        ? "min(1100px, 100%)"
        : undefined;

  return (
    <div className={styles.backdrop}>
      <div
        aria-describedby={description === undefined ? undefined : descriptionId}
        aria-labelledby={titleId}
        aria-modal="true"
        className={`${styles.modal} ${widthClass}`}
        ref={containerRef}
        role="dialog"
        style={widthStyle === undefined ? undefined : { width: widthStyle }}
      >
        <header className={styles.modalHeader}>
          <div>
            <h2 id={titleId}>{title}</h2>
            {description !== undefined ? (
              <p id={descriptionId}>{description}</p>
            ) : null}
          </div>
          {!blocking ? (
            <button
              aria-label="关闭"
              className={styles.iconButton}
              onClick={onClose}
              type="button"
            >
              <X aria-hidden="true" />
            </button>
          ) : null}
        </header>
        <div className={styles.modalBody}>{children}</div>
      </div>
    </div>
  );
}

interface EmptyStateProps {
  title: string;
  description: string;
  action?: ReactNode;
}

export function EmptyState({
  action,
  description,
  title,
}: EmptyStateProps): JSX.Element {
  return (
    <div className={styles.emptyState}>
      <div className={styles.emptyIcon}>
        <Info aria-hidden="true" />
      </div>
      <strong>{title}</strong>
      <p>{description}</p>
      {action}
    </div>
  );
}

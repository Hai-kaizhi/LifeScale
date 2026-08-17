import ReactMarkdown from "react-markdown";
import type { ReactNode } from "react";
import remarkGfm from "remark-gfm";
import styles from "./v011.module.css";

interface MarkdownRendererProps {
  source: string;
  onOpenLink?: (href: string) => void;
  highlightAnchor?: string | null;
}

function textOf(value: ReactNode): string {
  if (typeof value === "string" || typeof value === "number") return String(value);
  if (Array.isArray(value)) return value.map(textOf).join("");
  if (value && typeof value === "object" && "props" in value) {
    return textOf((value as { props: { children?: ReactNode } }).props.children);
  }
  return "";
}

export function markdownAnchor(value: string): string {
  return value.trim().toLowerCase().replace(/\s+/g, "-").replace(/[^\p{L}\p{N}_-]/gu, "");
}

export default function MarkdownRenderer({
  highlightAnchor,
  onOpenLink,
  source,
}: MarkdownRendererProps): JSX.Element {
  const heading = (level: 2 | 3) => ({ children, ...props }: { children?: ReactNode }) => {
    const anchor = markdownAnchor(textOf(children));
    const Tag = `h${level}` as const;
    return <Tag {...props} className={highlightAnchor === anchor ? styles.markdownAnchorHighlight : undefined} data-plan-anchor={anchor} id={anchor}>{children}</Tag>;
  };
  return (
    <div className={styles.markdownBody}>
      <ReactMarkdown
        components={{
          h2: heading(2),
          h3: heading(3),
          a: ({ href, ...props }) => (
            <a
              {...props}
              href={href}
              onClick={(event) => {
                if (href !== undefined && /\.md(?:[#?].*)?$/i.test(href)) {
                  event.preventDefault();
                  onOpenLink?.(href);
                }
              }}
            />
          ),
        }}
        remarkPlugins={[remarkGfm]}
      >
        {source}
      </ReactMarkdown>
    </div>
  );
}

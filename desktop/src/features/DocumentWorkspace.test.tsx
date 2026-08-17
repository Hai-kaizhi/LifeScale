import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { ServicesProvider } from "../app/ServicesContext";
import { ok } from "../domain/errors";
import type {
  DocumentRef,
  FileChange,
  KnowledgeTreeSnapshot,
  MarkdownDocument,
} from "../domain/model";
import type { AppServices } from "../domain/ports";
import { createMockServices } from "../mock/mockServices";
import { DocumentWorkspace } from "./DocumentWorkspace";

const DOCUMENT_REF: DocumentRef = {
  path: "notes/测试1.md",
  kind: "knowledge_note",
};

const DOCUMENT: MarkdownDocument = {
  ref: DOCUMENT_REF,
  title: "测试1",
  source: "# 测试1\n",
  revision: 1,
  modePolicy: "source_required",
  protectedSourceCount: 1,
  writable: true,
};

const TREE: KnowledgeTreeSnapshot = {
  revision: 4,
  layoutRevision: 2,
  nodes: [],
  trashCount: 0,
  warnings: [],
};

describe("DocumentWorkspace", () => {
  afterEach(() => {
    cleanup();
    localStorage.clear();
  });

  it("keeps routine auto-save state out of the header", async () => {
    const services = createMockServices("v011-complete", true);
    services.documents.open = vi.fn().mockResolvedValue(ok(DOCUMENT));

    render(
      <ServicesProvider services={services}>
        <DocumentWorkspace
          documentRef={DOCUMENT_REF}
          onBack={() => undefined}
          onOpenDocument={() => undefined}
          vaultId="demo-vault"
        />
      </ServicesProvider>,
    );

    expect(await screen.findByText("测试1")).toBeInTheDocument();
    expect(screen.queryByText("已保存")).not.toBeInTheDocument();
    expect(screen.queryByText("有未保存修改")).not.toBeInTheDocument();
  });

  it("renames a knowledge note by double-clicking its title", async () => {
    const services = createMockServices("v011-complete", true);
    const openDocument = vi.fn();
    const rename = vi.fn().mockResolvedValue(
      ok({
        tree: TREE,
        selectedPath: "notes/新的标题.md",
      }),
    );
    services.documents.open = vi.fn().mockResolvedValue(ok(DOCUMENT));
    services.knowledge.loadTree = vi.fn().mockResolvedValue(ok(TREE));
    services.knowledge.rename = rename;

    render(
      <ServicesProvider services={services}>
        <DocumentWorkspace
          documentRef={DOCUMENT_REF}
          onBack={() => undefined}
          onOpenDocument={openDocument}
          vaultId="demo-vault"
        />
      </ServicesProvider>,
    );

    const title = await screen.findByRole("button", {
      name: "重命名笔记“测试1”",
    });
    fireEvent.doubleClick(title);
    const input = screen.getByRole("textbox", { name: "笔记标题" });
    fireEvent.change(input, { target: { value: "新的标题" } });
    fireEvent.blur(input);

    await waitFor(() => {
      expect(rename).toHaveBeenCalledWith({
        vaultId: "demo-vault",
        path: "notes/测试1.md",
        name: "新的标题",
        expectedRevision: 4,
      });
    });
    expect(openDocument).toHaveBeenCalledWith({
      kind: "knowledge_note",
      path: "notes/新的标题.md",
    });
  });

  /** Build services with a watch port whose listener can be triggered
   * manually, mirroring the real file-change event flow. */
  function servicesWithEmittableWatch(): {
    services: AppServices;
    emit: (change: FileChange) => void;
  } {
    const services = createMockServices("v011-complete", true);
    let listener: ((change: FileChange) => void) | null = null;
    services.watch = {
      getStatus: services.watch.getStatus.bind(services.watch),
      subscribe(next) {
        listener = next;
        return () => {
          listener = null;
        };
      },
    };
    return {
      services,
      emit(change) {
        listener?.(change);
      },
    };
  }

  it("auto-reloads when the source file is edited externally and the view is clean", async () => {
    const { services, emit } = servicesWithEmittableWatch();
    const first = "# 周报 W31\n\n旧内容\n";
    const second = "# 周报 W31\n\n新内容（外部编辑后）\n";
    const reportRef: DocumentRef = { path: "我的记录/周报/周报-W31-2026.md", kind: "weekly_report" };
    const openDocument = vi
      .fn()
      .mockResolvedValueOnce(ok({ ...DOCUMENT, ref: reportRef, title: "周报 W31", source: first, modePolicy: "wysiwyg" }))
      .mockResolvedValueOnce(ok({ ...DOCUMENT, ref: reportRef, title: "周报 W31", source: second, modePolicy: "wysiwyg" }));
    services.documents.open = openDocument;

    render(
      <ServicesProvider services={services}>
        <DocumentWorkspace
          documentRef={reportRef}
          onBack={() => undefined}
          onOpenDocument={() => undefined}
          vaultId="demo-vault"
        />
      </ServicesProvider>,
    );
    // Initial load shows the old content.
    expect(await screen.findByText("周报 W31")).toBeInTheDocument();
    expect(openDocument).toHaveBeenCalledTimes(1);

    // External editor changes the same file → the view reloads from disk.
    emit({
      path: "我的记录/周报/周报-W31-2026.md",
      kind: "modified",
      occurredAt: "2026-08-04T00:00:00Z",
    });

    await waitFor(() => {
      expect(openDocument).toHaveBeenCalledTimes(2);
    });
  });

  it("ignores its own save echo without reopening the active editor", async () => {
    const { services, emit } = servicesWithEmittableWatch();
    const openDocument = vi.fn().mockResolvedValue(ok(DOCUMENT));
    services.documents.open = openDocument;
    render(
      <ServicesProvider services={services}>
        <DocumentWorkspace
          documentRef={DOCUMENT_REF}
          onBack={() => undefined}
          onOpenDocument={() => undefined}
          vaultId="demo-vault"
        />
      </ServicesProvider>,
    );
    await screen.findByText("测试1");
    emit({
      path: DOCUMENT_REF.path,
      kind: "modified",
      occurredAt: "2026-08-04T00:00:00Z",
      origin: "lifescale",
      mutationId: "save-1",
    });
    await Promise.resolve();
    expect(openDocument).toHaveBeenCalledTimes(1);
  });

  it("applies a clean external source update in place and preserves focus", async () => {
    const { services, emit } = servicesWithEmittableWatch();
    const openDocument = vi
      .fn()
      .mockResolvedValueOnce(ok(DOCUMENT))
      .mockResolvedValueOnce(ok({
        ...DOCUMENT,
        source: "# 测试1\n外部新增内容\n",
        revision: 2,
      }));
    services.documents.open = openDocument;
    render(
      <ServicesProvider services={services}>
        <DocumentWorkspace
          documentRef={DOCUMENT_REF}
          onBack={() => undefined}
          onOpenDocument={() => undefined}
          vaultId="demo-vault"
        />
      </ServicesProvider>,
    );
    const textarea = await screen.findByRole<HTMLTextAreaElement>("textbox", {
      name: "Markdown 源码",
    });
    textarea.focus();
    textarea.setSelectionRange(3, 3);
    emit({
      path: DOCUMENT_REF.path,
      kind: "modified",
      occurredAt: "2026-08-04T00:00:00Z",
      origin: "external",
    });
    await waitFor(() => {
      expect(textarea).toHaveValue("# 测试1\n外部新增内容\n");
      expect(textarea).toHaveFocus();
    });
  });

  it("does not overwrite unsaved edits: surfaces a conflict instead", async () => {
    const { services, emit } = servicesWithEmittableWatch();
    const reportRef: DocumentRef = { path: "我的记录/周报/周报-W31-2026.md", kind: "weekly_report" };
    const openDocument = vi
      .fn()
      .mockResolvedValueOnce(ok({ ...DOCUMENT, ref: reportRef, title: "周报 W31", source: "# 周报 W31\n", modePolicy: "source_required" }))
      .mockResolvedValueOnce(ok({
        ...DOCUMENT,
        ref: reportRef,
        title: "周报 W31",
        source: "# 周报 W31\n外部版本",
        revision: 2,
        modePolicy: "source_required",
      }));
    services.documents.open = openDocument;
    // Block auto-save so the edit stays dirty (unsaved) when the external
    // change arrives — mirrors a user mid-typing.
    services.documents.save = vi.fn().mockReturnValue(new Promise(() => undefined));

    render(
      <ServicesProvider services={services}>
        <DocumentWorkspace
          documentRef={reportRef}
          onBack={() => undefined}
          onOpenDocument={() => undefined}
          vaultId="demo-vault"
        />
      </ServicesProvider>,
    );
    await screen.findByText("周报 W31");

    // User starts editing in the source textarea (dirty now).
    const textarea = screen.getByRole("textbox", { name: "Markdown 源码" });
    fireEvent.change(textarea, { target: { value: "# 周报 W31\n用户正在编辑" } });

    // External change arrives while there are unsaved edits.
    emit({
      path: "我的记录/周报/周报-W31-2026.md",
      kind: "modified",
      occurredAt: "2026-08-04T00:00:00Z",
    });

    // The disk version is read in the background so the conflict dialog can
    // show an actionable choice, while the in-memory edit remains untouched.
    await waitFor(() => {
      expect(screen.getByText("重新载入磁盘版本")).toBeInTheDocument();
    });
    expect(openDocument).toHaveBeenCalledTimes(2);
    expect(textarea).toHaveValue("# 周报 W31\n用户正在编辑");
  });
});

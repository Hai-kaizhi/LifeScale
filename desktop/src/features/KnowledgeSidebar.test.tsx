import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, vi } from "vitest";
import { MemoryRouter, useNavigate } from "react-router-dom";
import { ServicesProvider } from "../app/ServicesContext";
import { err, ok } from "../domain/errors";
import type { FileChange, KnowledgeTreeSnapshot, Vault } from "../domain/model";
import type { AppServices } from "../domain/ports";
import { mockError } from "../mock/errors";
import { createMockServices } from "../mock/mockServices";
import { KnowledgeSidebar } from "./KnowledgeSidebar";

const VAULT: Vault = {
  id: "demo-vault",
  name: "我的 LifeScale",
  path: "C:\\Users\\Demo\\Documents\\LifeScale",
};

const TREE: KnowledgeTreeSnapshot = {
  revision: 1,
  layoutRevision: 1,
  nodes: [
    {
      id: "stable-note",
      kind: "note",
      name: "稳定刷新.md",
      path: "notes/稳定刷新.md",
      children: [],
    },
  ],
  trashCount: 0,
  warnings: [],
};

function createServices(tree = TREE): {
  services: AppServices;
  loadTree: ReturnType<typeof vi.fn>;
  emit: (change: FileChange) => void;
} {
  const services = createMockServices("v011-complete", true);
  const loadTree = vi.fn().mockResolvedValue(ok(tree));
  services.knowledge.loadTree = loadTree;
  let listener: ((change: FileChange) => void) | null = null;
  services.watch = {
    getStatus: services.watch.getStatus.bind(services.watch),
    subscribe(nextListener) {
      listener = nextListener;
      return () => {
        listener = null;
      };
    },
  };
  return {
    services,
    loadTree,
    emit(change) {
      listener?.(change);
    },
  };
}

function renderSidebar(
  services: AppServices,
  onOpen: (path?: string) => void,
  initialEntry = "/today",
) {
  return render(
    <ServicesProvider services={services}>
      <MemoryRouter
        future={{ v7_relativeSplatPath: true, v7_startTransition: true }}
        initialEntries={[initialEntry]}
      >
        <KnowledgeSidebar
          active={false}
          collapsed={false}
          onOpen={onOpen}
          onOpenAuth={() => undefined}
          onOpenSyncSettings={() => undefined}
          onRequestGlobalExpand={() => undefined}
          vault={VAULT}
        />
      </MemoryRouter>
    </ServicesProvider>,
  );
}

function RenameRouteTrigger(): JSX.Element {
  const navigate = useNavigate();
  return (
    <button
      onClick={() => {
        navigate("/knowledge?path=notes%2F%E6%96%B0%E6%A0%87%E9%A2%98.md");
      }}
      type="button"
    >
      模拟重命名路由
    </button>
  );
}

describe("KnowledgeSidebar refresh behavior", () => {
  afterEach(() => {
    cleanup();
    localStorage.clear();
  });

  it("shows the cloud-off glyph when sync is not enabled", async () => {
    // 无 SyncRunnerProvider 时 useSyncRunner 返回 null → 未开启态 → CloudOff（云+斜线）
    const { loadTree, services } = createServices();
    renderSidebar(services, vi.fn());
    expect(await screen.findByText("稳定刷新")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "云同步未开启" })).toBeInTheDocument();
    expect(loadTree).toHaveBeenCalled();
  });

  it("does not reload the tree when parent callbacks are recreated", async () => {
    const { loadTree, services } = createServices();
    const firstOpen = vi.fn();
    const view = renderSidebar(services, firstOpen);
    expect(await screen.findByText("稳定刷新")).toBeInTheDocument();
    expect(loadTree).toHaveBeenCalledTimes(1);

    view.rerender(
      <ServicesProvider services={services}>
        <MemoryRouter
          future={{ v7_relativeSplatPath: true, v7_startTransition: true }}
          initialEntries={["/today"]}
        >
          <KnowledgeSidebar
            active={false}
            collapsed={false}
            onOpen={vi.fn()}
            onOpenAuth={() => undefined}
            onOpenSyncSettings={() => undefined}
            onRequestGlobalExpand={() => undefined}
            vault={VAULT}
          />
        </MemoryRouter>
      </ServicesProvider>,
    );

    await act(async () => Promise.resolve());
    expect(loadTree).toHaveBeenCalledTimes(1);
    expect(screen.queryByText("正在读取知识库…")).not.toBeInTheDocument();
  });

  it("keeps the expanded frame full-height and pins trash to the bottom", async () => {
    const { services } = createServices();
    renderSidebar(services, vi.fn());
    expect(await screen.findByText("稳定刷新")).toBeInTheDocument();

    const module = screen.getByRole("region", { name: "知识库" });
    const trash = screen.getByRole("button", { name: "回收站" });
    expect(module.className).toContain("knowledgeModuleExpanded");
    expect(module.lastElementChild).toBe(trash);
  });

  it("ignores internal .lifescale changes and coalesces vault changes in the background", async () => {
    const { emit, loadTree, services } = createServices();
    renderSidebar(services, vi.fn());
    expect(await screen.findByText("稳定刷新")).toBeInTheDocument();

    // Changes under `.lifescale/` are internal state and must NOT refresh the
    // knowledge tree (the whole vault is the knowledge tree in v0.1.5, but
    // `.lifescale/` is still excluded as internal state).
    act(() => {
      emit({
        path: "C:\\vault\\.lifescale\\workstate.db",
        kind: "modified",
        occurredAt: "2026-07-25T12:00:00+08:00",
      });
    });
    await new Promise((resolve) => setTimeout(resolve, 200));
    expect(loadTree).toHaveBeenCalledTimes(1);

    // Any other vault change (daily cards, knowledge notes, reports) refreshes
    // the tree and is coalesced into a single reload.
    act(() => {
      emit({
        path: "C:\\vault\\我的记录\\每日卡片\\2026\\07\\2026-07-25.md",
        kind: "modified",
        occurredAt: "2026-07-25T12:00:01+08:00",
      });
      emit({
        path: "C:\\vault\\notes\\稳定刷新.md",
        kind: "modified",
        occurredAt: "2026-07-25T12:00:02+08:00",
      });
      emit({
        path: "C:\\vault\\notes\\新笔记.md",
        kind: "created",
        occurredAt: "2026-07-25T12:00:03+08:00",
      });
    });
    expect(screen.queryByText("正在读取知识库…")).not.toBeInTheDocument();
    await waitFor(() => {
      expect(loadTree).toHaveBeenCalledTimes(2);
    });
  });

  it("closes a selected note only after a knowledge refresh removes it", async () => {
    const { emit, loadTree, services } = createServices();
    loadTree
      .mockResolvedValueOnce(ok(TREE))
      .mockResolvedValueOnce(ok({ ...TREE, revision: 2, nodes: [] }));
    const onOpen = vi.fn();
    renderSidebar(
      services,
      onOpen,
      "/knowledge?path=notes%2F%E7%A8%B3%E5%AE%9A%E5%88%B7%E6%96%B0.md",
    );
    expect(await screen.findByText("稳定刷新")).toBeInTheDocument();

    // An internal `.lifescale/` change must NOT refresh the tree, so the
    // selected note stays open.
    act(() => {
      emit({
        path: "C:\\vault\\.lifescale\\workstate.db",
        kind: "modified",
        occurredAt: "2026-07-25T12:00:00+08:00",
      });
    });
    await new Promise((resolve) => setTimeout(resolve, 200));
    expect(onOpen).not.toHaveBeenCalled();

    // A vault change that empties the tree closes the selected note.
    act(() => {
      emit({
        path: "C:\\vault\\notes\\稳定刷新.md",
        kind: "deleted",
        occurredAt: "2026-07-25T12:00:01+08:00",
      });
    });
    await waitFor(() => {
      expect(onOpen).toHaveBeenCalledWith();
    });
  });

  it("does not reject a renamed path against the stale tree snapshot", async () => {
    const originalNode = TREE.nodes[0];
    if (originalNode === undefined) {
      throw new Error("tree fixture is incomplete");
    }
    const renamedTree: KnowledgeTreeSnapshot = {
      ...TREE,
      revision: 2,
      nodes: [
        {
          ...originalNode,
          name: "新标题.md",
          path: "notes/新标题.md",
        },
      ],
    };
    const { emit, loadTree, services } = createServices();
    loadTree
      .mockResolvedValueOnce(ok(TREE))
      .mockResolvedValueOnce(ok(renamedTree));
    const onOpen = vi.fn();

    render(
      <ServicesProvider services={services}>
        <MemoryRouter
          future={{ v7_relativeSplatPath: true, v7_startTransition: true }}
          initialEntries={[
            "/knowledge?path=notes%2F%E7%A8%B3%E5%AE%9A%E5%88%B7%E6%96%B0.md",
          ]}
        >
          <RenameRouteTrigger />
          <KnowledgeSidebar
            active
            collapsed={false}
            onOpen={onOpen}
            onOpenAuth={() => undefined}
            onOpenSyncSettings={() => undefined}
            onRequestGlobalExpand={() => undefined}
            vault={VAULT}
          />
        </MemoryRouter>
      </ServicesProvider>,
    );
    expect(await screen.findByText("稳定刷新")).toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: "模拟重命名路由" }));
    expect(onOpen).not.toHaveBeenCalled();
    expect(loadTree).toHaveBeenCalledTimes(1);

    act(() => {
      emit({
        path: "C:\\vault\\notes\\新标题.md",
        kind: "created",
        occurredAt: "2026-07-25T12:00:01+08:00",
      });
    });
    expect(await screen.findByText("新标题")).toBeInTheDocument();
    expect(onOpen).not.toHaveBeenCalled();
    expect(loadTree).toHaveBeenCalledTimes(2);
  });

  it("shows the delete confirmation with the 30-day retention notice", async () => {
    const { services } = createServices();
    renderSidebar(services, vi.fn());
    expect(await screen.findByText("稳定刷新")).toBeInTheDocument();

    // Open the per-node action menu via the "more actions" button.
    fireEvent.click(
      screen.getByRole("button", { name: /稳定刷新\.md的更多操作/ }),
    );
    fireEvent.click(screen.getByRole("menuitem", { name: "删除" }));

    // The dialog warns about the recycle bin and the 30-day auto-purge.
    expect(
      await screen.findByText(/将被移入回收站/),
    ).toBeInTheDocument();
    expect(screen.getByText(/超过 30 天未恢复的内容将被永久删除/)).toBeInTheDocument();
  });

  it("adjusts a note display group without moving the real file", async () => {
    const treeWithFolder: KnowledgeTreeSnapshot = {
      revision: 1,
      layoutRevision: 1,
      nodes: [
        {
          id: "archive-folder",
          kind: "folder",
          name: "归档",
          path: "notes/归档",
          children: [],
        },
        {
          id: "stable-note",
          kind: "note",
          name: "稳定刷新.md",
          path: "notes/稳定刷新.md",
          children: [],
        },
      ],
      trashCount: 0,
      warnings: [],
    };
    const { services } = createServices(treeWithFolder);
    const folderNode = treeWithFolder.nodes[0];
    const noteNode = treeWithFolder.nodes[1];
    if (folderNode === undefined || noteNode === undefined) {
      throw new Error("tree fixture is incomplete");
    }
    const placedTree: KnowledgeTreeSnapshot = {
      ...treeWithFolder,
      layoutRevision: 2,
      nodes: [
        {
          ...folderNode,
          children: [noteNode],
        },
      ],
    };
    const placeNode = vi.fn().mockResolvedValue(ok(placedTree));
    services.knowledge.placeNode = placeNode;
    renderSidebar(services, vi.fn());
    expect(await screen.findByText("归档")).toBeInTheDocument();

    fireEvent.click(
      screen.getByRole("button", { name: "稳定刷新.md的更多操作" }),
    );
    fireEvent.click(screen.getByRole("menuitem", { name: "调整显示位置…" }));
    fireEvent.change(screen.getByLabelText("显示分组"), {
      target: { value: "archive-folder" },
    });
    fireEvent.click(screen.getByRole("button", { name: "保存" }));

    await waitFor(() => {
      expect(placeNode).toHaveBeenCalledWith(
        expect.objectContaining({
          nodeId: "stable-note",
          targetParentId: "archive-folder",
          targetIndex: 0,
        }),
      );
    });
  });

  it("creates a folder at the vault root (empty parent path) without a path-invalid error", async () => {
    const { services } = createServices();
    const create = vi.fn().mockResolvedValue(
      ok({
        tree: {
          ...TREE,
          revision: 2,
          nodes: [
            ...TREE.nodes,
            { id: "new-folder", kind: "folder", name: "新建", path: "新建", children: [] },
          ],
        },
        selectedPath: "新建",
      }),
    );
    services.knowledge.create = create;
    renderSidebar(services, vi.fn());
    expect(await screen.findByText("稳定刷新")).toBeInTheDocument();

    // Right-click the knowledge module background (node === null → vault root).
    fireEvent.contextMenu(screen.getByText("知识库"));
    fireEvent.click(screen.getByRole("menuitem", { name: "新建文件夹" }));

    // Type a name and save.
    fireEvent.change(screen.getByLabelText("名称"), { target: { value: "新建" } });
    fireEvent.click(screen.getByRole("button", { name: "保存" }));

    await waitFor(() => {
      // The create call must carry an empty parentPath (the vault root), and
      // must not have been rejected as a path-invalid error upstream.
      expect(create).toHaveBeenCalledWith(
        expect.objectContaining({ parentPath: "", kind: "folder", name: "新建" }),
      );
    });
    // The dialog closes on success.
    await waitFor(() => {
      expect(screen.queryByRole("button", { name: "保存" })).not.toBeInTheDocument();
    });
  });

  it("reloads the tree after dismissing the dialog when a create failed", async () => {
    const { loadTree, services } = createServices();
    // First create fails (e.g. validation/stale revision); the tree must not
    // freeze on the stale snapshot after the user closes the dialog.
    const okTree: KnowledgeTreeSnapshot = { ...TREE, revision: 2 };
    const create = vi
      .fn()
      .mockResolvedValueOnce(err(mockError("knowledge_path_invalid")))
      .mockResolvedValue(ok({ tree: okTree, selectedPath: "新建" }));
    services.knowledge.create = create as typeof services.knowledge.create;
    renderSidebar(services, vi.fn());
    expect(await screen.findByText("稳定刷新")).toBeInTheDocument();
    expect(loadTree).toHaveBeenCalledTimes(1);

    fireEvent.contextMenu(screen.getByText("知识库"));
    fireEvent.click(screen.getByRole("menuitem", { name: "新建文件夹" }));
    fireEvent.change(screen.getByLabelText("名称"), { target: { value: "新建" } });
    fireEvent.click(screen.getByRole("button", { name: "保存" }));

    // The inline error shows inside the dialog.
    expect(await screen.findByText("只能在当前知识库目录内执行此操作。")).toBeInTheDocument();

    // Dismiss the dialog (cancel). The tree should reload so the user sees the
    // real on-disk state instead of the stale pre-action snapshot.
    fireEvent.click(screen.getByRole("button", { name: "取消" }));
    await waitFor(() => {
      expect(loadTree).toHaveBeenCalledTimes(2);
    });
    // The inline error is cleared so it does not block the tree view.
    expect(
      screen.queryByText("只能在当前知识库目录内执行此操作。"),
    ).not.toBeInTheDocument();
  });

  it("hides rename / move / delete for the read-only fixed sub-directories", async () => {
    const generatedTree: KnowledgeTreeSnapshot = {
      revision: 1,
      layoutRevision: 1,
      nodes: [
        {
          id: "daily-cards",
          kind: "folder",
          name: "每日卡片",
          path: "我的记录/每日卡片",
          children: [],
        },
        // User-created sibling under 我的记录/ — NOT one of the three fixed
        // sub-directories, so it must stay fully editable.
        {
          id: "user-daily-2026",
          kind: "folder",
          name: "每日卡片2026",
          path: "我的记录/每日卡片2026",
          children: [],
        },
        {
          id: "user-folder",
          kind: "folder",
          name: "项目笔记",
          path: "项目笔记",
          children: [],
        },
      ],
      trashCount: 0,
      warnings: [],
    };
    const { services } = createServices(generatedTree);
    renderSidebar(services, vi.fn());
    expect(await screen.findByText("每日卡片")).toBeInTheDocument();

    // Fixed sub-directory: destructive file-level mutations are hidden; only
    // display-order remains.
    fireEvent.contextMenu(screen.getByText("每日卡片"));
    expect(screen.queryByRole("menuitem", { name: "删除" })).not.toBeInTheDocument();
    expect(screen.queryByRole("menuitem", { name: "重命名" })).not.toBeInTheDocument();
    expect(screen.getByRole("menuitem", { name: "调整显示位置…" })).toBeInTheDocument();
    // And creating inside the read-only area is not offered either.
    expect(screen.queryByRole("menuitem", { name: "新建文件夹" })).not.toBeInTheDocument();

    // A user-created folder under 我的记录/ (not a fixed sub-directory) keeps
    // the full menu — only the three fixed dirs are protected.
    fireEvent.contextMenu(screen.getByText("每日卡片2026"));
    expect(screen.getByRole("menuitem", { name: "删除" })).toBeInTheDocument();
    expect(screen.getByRole("menuitem", { name: "重命名" })).toBeInTheDocument();
    expect(screen.getByRole("menuitem", { name: "新建文件夹" })).toBeInTheDocument();

    // A normal user folder at the vault root also exposes the full menu.
    fireEvent.contextMenu(screen.getByText("项目笔记"));
    expect(screen.getByRole("menuitem", { name: "删除" })).toBeInTheDocument();
    expect(screen.getByRole("menuitem", { name: "重命名" })).toBeInTheDocument();
    expect(screen.getByRole("menuitem", { name: "新建文件夹" })).toBeInTheDocument();
  });

  it("shows the delete failure inline inside the dialog instead of the tree area", async () => {
    const { services } = createServices();
    services.knowledge.softDelete = vi
      .fn()
      .mockResolvedValue(err(mockError("knowledge_path_invalid")));
    renderSidebar(services, vi.fn());
    expect(await screen.findByText("稳定刷新")).toBeInTheDocument();

    // Trigger delete via the per-node action menu.
    fireEvent.click(screen.getByRole("button", { name: /稳定刷新\.md的更多操作/ }));
    fireEvent.click(screen.getByRole("menuitem", { name: "删除" }));
    fireEvent.click(screen.getByRole("button", { name: "删除" }));

    // The error appears inside the dialog body…
    expect(
      await screen.findByText("只能在当前知识库目录内执行此操作。"),
    ).toBeInTheDocument();
    // …and the tree area behind it does NOT switch to the "点击重试" fallback.
    expect(screen.queryByText(/点击重试/)).not.toBeInTheDocument();
  });
});

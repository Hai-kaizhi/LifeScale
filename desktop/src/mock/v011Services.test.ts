import { beforeEach, describe, expect, it } from "vitest";
import { createMockServices } from "./mockServices";

describe("v0.1.1 Mock capability contracts", () => {
  beforeEach(() => {
    localStorage.clear();
  });

  it("supports revisioned knowledge CRUD, soft delete, and restore", async () => {
    const services = createMockServices("v011-complete", true);
    const initial = await services.knowledge.loadTree("demo-vault");
    expect(initial.ok).toBe(true);
    if (!initial.ok) return;

    const created = await services.knowledge.create({
      vaultId: "demo-vault",
      parentPath: "",
      kind: "note",
      name: "契约测试",
      expectedRevision: initial.value.revision,
    });
    expect(created.ok).toBe(true);
    if (!created.ok) return;
    expect(created.value.selectedPath).toBe("契约测试.md");

    const duplicate = await services.knowledge.create({
      vaultId: "demo-vault",
      parentPath: "",
      kind: "note",
      name: "契约测试.md",
      expectedRevision: created.value.tree.revision,
    });
    expect(duplicate).toMatchObject({
      ok: false,
      error: { code: "knowledge_name_conflict" },
    });

    const renamed = await services.knowledge.rename({
      vaultId: "demo-vault",
      path: created.value.selectedPath,
      name: "重命名后",
      expectedRevision: created.value.tree.revision,
    });
    expect(renamed.ok).toBe(true);
    if (!renamed.ok) return;

    const removed = await services.knowledge.softDelete({
      vaultId: "demo-vault",
      path: renamed.value.selectedPath,
      expectedRevision: renamed.value.tree.revision,
    });
    expect(removed.ok).toBe(true);
    if (!removed.ok) return;
    const trash = await services.knowledge.listTrash("demo-vault");
    expect(trash.ok && trash.value).toHaveLength(1);
    if (!trash.ok || trash.value[0] === undefined) return;

    const restored = await services.knowledge.restore({
      vaultId: "demo-vault",
      trashId: trash.value[0].id,
      targetFolderPath: "",
      name: trash.value[0].name,
      expectedRevision: removed.value.revision,
    });
    expect(restored.ok && restored.value.selectedPath).toBe("重命名后.md");
  });

  it("persists view placement without changing the mock document path", async () => {
    const services = createMockServices("v011-complete", true);
    const initial = await services.knowledge.loadTree("demo-vault");
    expect(initial.ok).toBe(true);
    if (!initial.ok) return;
    const created = await services.knowledge.create({
      vaultId: "demo-vault",
      parentPath: "",
      kind: "note",
      name: "只调整显示",
      expectedRevision: initial.value.revision,
    });
    expect(created.ok).toBe(true);
    if (!created.ok) return;
    const folder = created.value.tree.nodes.find(
      (node) => node.path === "notes/reading",
    );
    const createdNode = created.value.tree.nodes.find(
      (node) => node.path === "只调整显示.md",
    );
    expect(folder?.kind).toBe("folder");
    expect(createdNode?.kind).toBe("note");
    if (folder === undefined || createdNode === undefined) return;
    const placed = await services.knowledge.placeNode({
      vaultId: "demo-vault",
      nodeId: createdNode.id,
      targetParentId: folder.id,
      targetIndex: folder.children.length,
      expectedLayoutRevision: created.value.tree.layoutRevision,
    });
    expect(placed.ok).toBe(true);
    if (!placed.ok) return;
    expect(placed.value.layoutRevision).toBeGreaterThan(
      created.value.tree.layoutRevision,
    );
    expect(placed.value.nodes[0]?.children.at(-1)?.path).toBe(
      "只调整显示.md",
    );
  });

  it("opens, saves, and resolves standard relative Markdown links", async () => {
    const services = createMockServices("v011-complete", true);
    const ref = {
      path: "notes/reading/本地优先.md",
      kind: "knowledge_note" as const,
    };
    const opened = await services.documents.open("demo-vault", ref);
    expect(opened.ok).toBe(true);
    if (!opened.ok) return;
    const saved = await services.documents.save({
      vaultId: "demo-vault",
      ref,
      source: `${opened.value.source}\n\n保存测试`,
      expectedRevision: opened.value.revision,
    });
    expect(saved).toMatchObject({ ok: true, value: { kind: "saved" } });

    const tree = await services.knowledge.loadTree("demo-vault");
    expect(tree.ok).toBe(true);
    if (!tree.ok) return;
    const target = await services.knowledge.create({
      vaultId: "demo-vault",
      parentPath: "notes/reading",
      kind: "note",
      name: "关联目标",
      expectedRevision: tree.value.revision,
    });
    expect(target.ok).toBe(true);
    if (!target.ok) return;
    const resolved = await services.knowledge.resolveLink({
      vaultId: "demo-vault",
      sourcePath: ref.path,
      href: "./关联目标.md",
    });
    expect(resolved).toMatchObject({
      ok: true,
      value: { kind: "knowledge_note" },
    });
  });

  it("protects unknown Markdown extensions from rich-text round trips", async () => {
    const services = createMockServices("v011-markdown-guard", true);
    const ref = {
      path: "notes/扩展语法保护.md",
      kind: "knowledge_note" as const,
    };
    const opened = await services.documents.open("demo-vault", ref);
    expect(opened).toMatchObject({
      ok: true,
      value: { modePolicy: "source_required" },
    });
    if (!opened.ok) return;
    const save = await services.documents.save({
      vaultId: "demo-vault",
      ref,
      source: opened.value.source.replace("不能识别", "需要保护"),
      expectedRevision: opened.value.revision,
    });
    expect(save).toMatchObject({
      ok: true,
      value: { kind: "unsafe_roundtrip" },
    });
  });

  it("returns formal stats, exact-time conflicts, continuous patterns, and idempotent reports", async () => {
    const services = createMockServices("v011-complete", true);
    const range = await services.calendarReview.loadRange({
      vaultId: "demo-vault",
      startDate: "2026-07-21",
      endDate: "2026-07-27",
    });
    expect(range.ok).toBe(true);
    if (!range.ok) return;
    expect(range.value.conflicts).toHaveLength(1);
    expect(range.value.conflicts[0]?.time).toBe("14:00");
    expect(range.value.patterns).toHaveLength(1);
    expect(range.value.patterns[0]?.dates).toEqual([
      "2026-07-21",
      "2026-07-22",
      "2026-07-23",
    ]);

    const created = await services.calendarReview.generateReport({
      vaultId: "demo-vault",
      kind: "week",
      anchorDate: "2026-07-24",
      overwrite: false,
    });
    expect(created).toMatchObject({ ok: true, value: { kind: "created" } });
    const existing = await services.calendarReview.generateReport({
      vaultId: "demo-vault",
      kind: "week",
      anchorDate: "2026-07-24",
      overwrite: false,
    });
    expect(existing).toMatchObject({
      ok: true,
      value: { kind: "opened_existing" },
    });
  });

  it("consumes the v0.1.1 tree fault once and recovers on retry", async () => {
    const services = createMockServices("v011-failure", true);
    const first = await services.knowledge.loadTree("demo-vault");
    expect(first).toMatchObject({
      ok: false,
      error: { code: "knowledge_read_failed" },
    });
    const retried = await services.knowledge.loadTree("demo-vault");
    expect(retried.ok).toBe(true);
  });
});

import { describe, expect, it } from "vitest";
import type { KnowledgeNode } from "../domain/model";
import {
  dropIntentForRow,
  flattenVisibleKnowledgeTree,
  placeKnowledgeNode,
} from "./knowledgeTree";

function note(id: string): KnowledgeNode {
  return {
    id,
    kind: "note",
    name: `${id}.md`,
    path: `notes/${id}.md`,
    children: [],
  };
}

function folder(
  id: string,
  children: KnowledgeNode[] = [],
): KnowledgeNode {
  return {
    id,
    kind: "folder",
    name: id,
    path: `notes/${id}`,
    children,
  };
}

describe("knowledge view tree", () => {
  it("reorders siblings without changing paths", () => {
    const nodes = [note("a"), note("b"), note("c")];
    const result = placeKnowledgeNode(nodes, {
      nodeId: "a",
      targetParentId: null,
      targetIndex: 3,
    });
    expect(result?.map((node) => node.id)).toEqual(["b", "c", "a"]);
    expect(result?.at(-1)?.path).toBe("notes/a.md");
  });

  it("places a note inside a visual folder", () => {
    const nodes = [folder("reading"), note("idea")];
    const result = placeKnowledgeNode(nodes, {
      nodeId: "idea",
      targetParentId: "reading",
      targetIndex: 0,
    });
    expect(result?.map((node) => node.id)).toEqual(["reading"]);
    expect(result?.[0]?.children.map((node) => node.id)).toEqual(["idea"]);
    expect(result?.[0]?.children[0]?.path).toBe("notes/idea.md");
  });

  it("rejects placing a folder inside its descendant", () => {
    const nodes = [folder("parent", [folder("child")])];
    expect(
      placeKnowledgeNode(nodes, {
        nodeId: "parent",
        targetParentId: "child",
        targetIndex: 0,
      }),
    ).toBeNull();
  });

  it("flattens only expanded folders with stable depth and indexes", () => {
    const nodes = [folder("reading", [note("a"), note("b")]), note("root")];
    const flat = flattenVisibleKnowledgeTree(nodes, new Set(["reading"]));
    expect(
      flat.map(({ node, parentId, index, depth }) => ({
        id: node.id,
        parentId,
        index,
        depth,
      })),
    ).toEqual([
      { id: "reading", parentId: null, index: 0, depth: 0 },
      { id: "a", parentId: "reading", index: 0, depth: 1 },
      { id: "b", parentId: "reading", index: 1, depth: 1 },
      { id: "root", parentId: null, index: 1, depth: 0 },
    ]);
  });

  it("uses before, inside and after zones for folder rows", () => {
    const target = flattenVisibleKnowledgeTree(
      [folder("reading")],
      new Set(),
    )[0];
    if (target === undefined) {
      throw new Error("folder fixture is missing");
    }
    expect(dropIntentForRow("source", target, 10, 0, 100)?.position).toBe(
      "before",
    );
    expect(dropIntentForRow("source", target, 50, 0, 100)?.position).toBe(
      "inside",
    );
    expect(dropIntentForRow("source", target, 90, 0, 100)?.position).toBe(
      "after",
    );
  });

  it("projects a thousand-node move without cloning unaffected rows", () => {
    const leftChildren = Array.from({ length: 500 }, (_, index) =>
      note(`left-${index}`),
    );
    const rightChildren = Array.from({ length: 500 }, (_, index) =>
      note(`right-${index}`),
    );
    const nodes = [folder("left", leftChildren), folder("right", rightChildren)];
    const untouched = rightChildren[250];
    const result = placeKnowledgeNode(nodes, {
      nodeId: "left-0",
      targetParentId: "right",
      targetIndex: 500,
    });

    expect(result?.[1]?.children).toHaveLength(501);
    expect(result?.[1]?.children[250]).toBe(untouched);
    expect(result?.[1]?.children.at(-1)?.path).toBe("notes/left-0.md");
  });
});

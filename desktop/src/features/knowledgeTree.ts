import type { KnowledgeNode } from "../domain/model";

export interface FlatKnowledgeNode {
  node: KnowledgeNode;
  parentId: string | null;
  index: number;
  depth: number;
}

export interface KnowledgePlacement {
  nodeId: string;
  targetParentId: string | null;
  targetIndex: number;
}

export type KnowledgeDropPosition = "before" | "inside" | "after" | "root";

export interface KnowledgeDropIntent extends KnowledgePlacement {
  targetId: string | null;
  position: KnowledgeDropPosition;
}

export function flattenVisibleKnowledgeTree(
  nodes: KnowledgeNode[],
  expanded: ReadonlySet<string>,
): FlatKnowledgeNode[] {
  const output: FlatKnowledgeNode[] = [];
  function visit(
    children: KnowledgeNode[],
    parentId: string | null,
    depth: number,
  ): void {
    children.forEach((node, index) => {
      output.push({ node, parentId, index, depth });
      if (node.kind === "folder" && expanded.has(node.id)) {
        visit(node.children, node.id, depth + 1);
      }
    });
  }
  visit(nodes, null, 0);
  return output;
}

export function findKnowledgeNodeById(
  nodes: KnowledgeNode[],
  id: string,
): KnowledgeNode | null {
  for (const node of nodes) {
    if (node.id === id) {
      return node;
    }
    const child = findKnowledgeNodeById(node.children, id);
    if (child !== null) {
      return child;
    }
  }
  return null;
}

function findLocation(
  nodes: KnowledgeNode[],
  id: string,
  parentId: string | null = null,
): { parentId: string | null; index: number } | null {
  const index = nodes.findIndex((node) => node.id === id);
  if (index >= 0) {
    return { parentId, index };
  }
  for (const node of nodes) {
    const nested = findLocation(node.children, id, node.id);
    if (nested !== null) {
      return nested;
    }
  }
  return null;
}

function childrenForParent(
  nodes: KnowledgeNode[],
  parentId: string | null,
): KnowledgeNode[] | null {
  if (parentId === null) {
    return nodes;
  }
  const parent = findKnowledgeNodeById(nodes, parentId);
  return parent?.kind === "folder" ? parent.children : null;
}

function removeById(
  nodes: KnowledgeNode[],
  id: string,
): { nodes: KnowledgeNode[]; removed: KnowledgeNode } | null {
  const index = nodes.findIndex((node) => node.id === id);
  if (index >= 0) {
    const next = [...nodes];
    const [removed] = next.splice(index, 1);
    return removed === undefined ? null : { nodes: next, removed };
  }
  for (let index = 0; index < nodes.length; index += 1) {
    const node = nodes[index];
    if (node === undefined) {
      continue;
    }
    const removed = removeById(node.children, id);
    if (removed !== null) {
      const next = [...nodes];
      next[index] = { ...node, children: removed.nodes };
      return { nodes: next, removed: removed.removed };
    }
  }
  return null;
}

function insertUnderParent(
  nodes: KnowledgeNode[],
  parentId: string | null,
  index: number,
  node: KnowledgeNode,
): KnowledgeNode[] | null {
  if (parentId === null) {
    const next = [...nodes];
    next.splice(Math.max(0, Math.min(index, next.length)), 0, node);
    return next;
  }
  for (let nodeIndex = 0; nodeIndex < nodes.length; nodeIndex += 1) {
    const current = nodes[nodeIndex];
    if (current === undefined) {
      continue;
    }
    if (current.id === parentId) {
      if (current.kind !== "folder") {
        return null;
      }
      const children = [...current.children];
      children.splice(Math.max(0, Math.min(index, children.length)), 0, node);
      const next = [...nodes];
      next[nodeIndex] = { ...current, children };
      return next;
    }
    const children = insertUnderParent(
      current.children,
      parentId,
      index,
      node,
    );
    if (children !== null) {
      const next = [...nodes];
      next[nodeIndex] = { ...current, children };
      return next;
    }
  }
  return null;
}

function containsId(node: KnowledgeNode, id: string): boolean {
  return node.id === id || node.children.some((child) => containsId(child, id));
}

export function placeKnowledgeNode(
  nodes: KnowledgeNode[],
  placement: KnowledgePlacement,
): KnowledgeNode[] | null {
  const source = findKnowledgeNodeById(nodes, placement.nodeId);
  const location = findLocation(nodes, placement.nodeId);
  const destinationBeforeRemoval = childrenForParent(
    nodes,
    placement.targetParentId,
  );
  if (
    source === null ||
    location === null ||
    destinationBeforeRemoval === null ||
    placement.targetIndex < 0 ||
    placement.targetIndex > destinationBeforeRemoval.length ||
    (placement.targetParentId !== null &&
      containsId(source, placement.targetParentId))
  ) {
    return null;
  }
  const removed = removeById(nodes, placement.nodeId);
  if (removed === null) {
    return null;
  }
  const index =
    location.parentId === placement.targetParentId &&
    location.index < placement.targetIndex
      ? placement.targetIndex - 1
      : placement.targetIndex;
  return insertUnderParent(
    removed.nodes,
    placement.targetParentId,
    index,
    removed.removed,
  );
}

export function dropIntentForRow(
  sourceId: string,
  target: FlatKnowledgeNode,
  pointerY: number,
  rowTop: number,
  rowHeight: number,
): KnowledgeDropIntent | null {
  if (rowHeight <= 0 || target.node.id === sourceId) {
    return null;
  }
  const ratio = Math.max(0, Math.min(1, (pointerY - rowTop) / rowHeight));
  if (target.node.kind === "folder" && ratio >= 0.25 && ratio <= 0.75) {
    return {
      nodeId: sourceId,
      targetId: target.node.id,
      targetParentId: target.node.id,
      targetIndex: target.node.children.length,
      position: "inside",
    };
  }
  const after = target.node.kind === "folder" ? ratio > 0.75 : ratio >= 0.5;
  return {
    nodeId: sourceId,
    targetId: target.node.id,
    targetParentId: target.parentId,
    targetIndex: target.index + (after ? 1 : 0),
    position: after ? "after" : "before",
  };
}

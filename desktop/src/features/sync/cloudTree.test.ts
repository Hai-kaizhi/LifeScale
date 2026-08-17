import { describe, expect, it } from "vitest";
import type { SyncManifest } from "../../domain/model";
import {
  allDirPaths,
  buildCloudTree,
  cloudRelativeTime,
  flattenCloudTree,
  formatBytes,
} from "./cloudTree";

const manifest: SyncManifest = {
  headRev: 10,
  files: [
    { objectId: "o1", versionNo: 2, path: "b.md", contentHash: "h1", size: 2300, mediaType: "text/markdown", sourceDeviceId: null, updatedAt: null },
    { objectId: "o2", versionNo: 1, path: "a/b.md", contentHash: "h2", size: 150, mediaType: "text/markdown", sourceDeviceId: null, updatedAt: "2026-08-10T12:00:00" },
    { objectId: "o3", versionNo: 3, path: "a/c/d.md", contentHash: "h3", size: 10, mediaType: "image/png", sourceDeviceId: null, updatedAt: null },
    { objectId: "o4", versionNo: 1, path: "a/c/e.md", contentHash: "h4", size: 5, mediaType: "text/plain", sourceDeviceId: null, updatedAt: null },
  ],
  directories: ["empty/"],
};

describe("cloudTree", () => {
  it("builds folders-first alphabetical tree from a flat manifest", () => {
    const root = buildCloudTree(manifest);

    // 目录在前（a、empty 字母序），文件 b.md 在后
    expect(root.map((n) => n.name)).toEqual(["a", "empty", "b.md"]);
    const a = root.find((n) => n.name === "a")!;
    expect(a.kind).toBe("folder");
    // a 下：目录 c 在前、文件 b.md 在后
    expect(a.children!.map((n) => n.name)).toEqual(["c", "b.md"]);
    const c = a.children!.find((n) => n.name === "c")!;
    expect(c.children!.map((n) => n.name)).toEqual(["d.md", "e.md"]);
  });

  it("normalizes explicit directories with trailing slashes", () => {
    const root = buildCloudTree(manifest);
    expect(root.find((n) => n.name === "empty")!.path).toBe("empty");
  });

  it("flattens rows by expanded set with depth", () => {
    const root = buildCloudTree(manifest);
    const rows = flattenCloudTree(root, new Set(["a", "a/c"]));

    expect(rows.map((r) => r.node.name)).toEqual([
      "a", "c", "d.md", "e.md", "b.md", "empty", "b.md",
    ]);
    expect(rows[0]!.depth).toBe(0); // a
    expect(rows[1]!.depth).toBe(1); // c（目录在 a 的子文件中在前）
    expect(rows[2]!.depth).toBe(2); // d.md
  });

  it("lists all dir paths for default-expanded state", () => {
    const root = buildCloudTree(manifest);
    expect(allDirPaths(root)).toEqual(["a", "a/c", "empty"]);
  });

  it("formats bytes like the mobile client", () => {
    expect(formatBytes(500)).toBe("500 B");
    expect(formatBytes(2300)).toBe("2.2 KB");
    expect(formatBytes(2_500_000)).toBe("2.4 MB");
  });

  it("formats relative time like the mobile client", () => {
    expect(cloudRelativeTime(null)).toBe("");
    expect(cloudRelativeTime("not-a-date")).toBe("");
    expect(cloudRelativeTime(new Date(Date.now() - 30_000).toISOString())).toBe("刚刚");
    expect(cloudRelativeTime(new Date(Date.now() - 5 * 60_000).toISOString())).toBe("5分钟前");
    expect(cloudRelativeTime(new Date(Date.now() - 3 * 3_600_000).toISOString())).toBe("3小时前");
    expect(cloudRelativeTime(new Date(Date.now() - 2 * 86_400_000).toISOString())).toBe("2天前");
    expect(cloudRelativeTime("2026-01-05T08:00:00")).toBe("2026-01-05");
  });
});

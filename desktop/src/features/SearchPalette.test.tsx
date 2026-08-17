import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { ServicesProvider } from "../app/ServicesContext";
import { err, ok } from "../domain/errors";
import type {
  OpenOriginalOutcome,
  SearchHit,
  SearchIndexStatus,
} from "../domain/model";
import { createMockServices } from "../mock/mockServices";
import { MemoryRouter } from "react-router-dom";
import { SearchPalette } from "./SearchPalette";

const READY: SearchIndexStatus = {
  phase: "ready",
  totalCount: 0,
  failedCount: 0,
  message: null,
};

const BUILDING: SearchIndexStatus = {
  phase: "building",
  totalCount: 0,
  failedCount: 0,
  message: null,
};

const UNAVAILABLE: SearchIndexStatus = {
  phase: "unavailable",
  totalCount: 0,
  failedCount: 0,
  message: null,
};

const PARTIAL: SearchIndexStatus = {
  phase: "partial",
  totalCount: 4,
  failedCount: 1,
  message: null,
};

function hit(overrides: Partial<SearchHit> = {}): SearchHit {
  return {
    relativePath: "notes/arch.md",
    title: "架构设计",
    fileName: "arch",
    contentType: "knowledge_note",
    contentTypeLabel: "知识库笔记",
    mtimeMillis: 1_700_000_000_000,
    snippet: [{ text: "采用", highlighted: false }, { text: "重点", highlighted: true }, { text: "策略", highlighted: false }],
    sourceLabel: "notes/arch.md",
    ...overrides,
  };
}

function renderPalette(
  overrides: Partial<ReturnType<typeof createMockServices>> = {},
  status: SearchIndexStatus = READY,
  onClose: () => void = () => undefined,
): ReturnType<typeof render> {
  const services = createMockServices("v011-complete", true);
  services.search.getStatus = vi.fn().mockResolvedValue(ok(status));
  services.search.subscribe = vi.fn().mockReturnValue(() => undefined);
  Object.assign(services, overrides);
  return render(
    <MemoryRouter>
      <ServicesProvider services={services}>
        <SearchPalette open onClose={onClose} />
      </ServicesProvider>
    </MemoryRouter>,
  );
}

describe("SearchPalette", () => {
  afterEach(() => {
    cleanup();
    localStorage.clear();
  });

  it("shows the idle hint when no keyword is entered (R-024-3)", () => {
    renderPalette();
    expect(
      screen.getByText(
        /输入关键词，跨每日卡片、知识库笔记、周报与月报搜索/,
      ),
    ).toBeInTheDocument();
  });

  it("does not query for empty/whitespace keyword (R-024-3)", async () => {
    const services = createMockServices("v011-complete", true);
    services.search.getStatus = vi.fn().mockResolvedValue(ok(READY));
    services.search.subscribe = vi.fn().mockReturnValue(() => undefined);
    const search = vi.fn().mockResolvedValue(ok([]));
    services.search.search = search;
    render(
      <MemoryRouter>
        <ServicesProvider services={services}>
          <SearchPalette open onClose={() => undefined} />
        </ServicesProvider>
      </MemoryRouter>,
    );
    const input = screen.getByLabelText("搜索关键词");
    fireEvent.change(input, { target: { value: "   " } });
    await waitFor(() => {
      expect(search).not.toHaveBeenCalled();
    });
  });

  it("renders results with title, type label, source and highlighted snippet (AC-D4-1-1, R-024-6/7/8)", async () => {
    renderPalette({
      search: Object.assign(createMockServices("v011-complete", true).search, {
        getStatus: vi.fn().mockResolvedValue(ok(READY)),
        subscribe: vi.fn().mockReturnValue(() => undefined),
        search: vi.fn().mockResolvedValue(ok([hit(), hit({
          relativePath: "我的记录/每日卡片/2026/07/2026-07-30.md",
          title: "今日卡片",
          contentType: "daily_card",
          contentTypeLabel: "每日卡片",
          sourceLabel: "2026-07-30",
        })])),
      }),
    });
    const input = screen.getByLabelText("搜索关键词");
    fireEvent.change(input, { target: { value: "重点" } });
    expect(await screen.findByText("架构设计")).toBeInTheDocument();
    expect(screen.getByText("知识库笔记")).toBeInTheDocument();
    expect(screen.getByText("每日卡片")).toBeInTheDocument();
    // Highlighted fragment rendered as <mark>.
    const marks = screen.getAllByText("重点");
    expect(marks.some((node) => node.tagName === "MARK")).toBe(true);
  });

  it("shows the no-results message when the index returns no hits (R-024-9, AC-D4-1-2)", async () => {
    renderPalette({
      search: Object.assign(createMockServices("v011-complete", true).search, {
        getStatus: vi.fn().mockResolvedValue(ok(READY)),
        subscribe: vi.fn().mockReturnValue(() => undefined),
        search: vi.fn().mockResolvedValue(ok([])),
      }),
    });
    fireEvent.change(screen.getByLabelText("搜索关键词"), {
      target: { value: "不存在的词" },
    });
    expect(await screen.findByText("未找到相关内容")).toBeInTheDocument();
  });

  it("blocks the query and shows the building notice (R-024-13)", async () => {
    renderPalette({}, BUILDING);
    expect(await screen.findByText(/正在建立搜索索引/)).toBeInTheDocument();
    expect(await screen.findByLabelText("搜索关键词")).toBeDisabled();
  });

  it("shows the rebuild entry when the index is unavailable (R-023-14)", async () => {
    renderPalette({}, UNAVAILABLE);
    expect(await screen.findByText("搜索索引暂不可用")).toBeInTheDocument();
    expect(await screen.findByText("重新建立索引")).toBeInTheDocument();
  });

  it("shows the partial-coverage notice when the index is partial (R-024-14)", async () => {
    renderPalette({
      search: Object.assign(createMockServices("v011-complete", true).search, {
        getStatus: vi.fn().mockResolvedValue(ok(PARTIAL)),
        subscribe: vi.fn().mockReturnValue(() => undefined),
        search: vi.fn().mockResolvedValue(ok([hit()])),
      }),
    });
    fireEvent.change(screen.getByLabelText("搜索关键词"), {
      target: { value: "重点" },
    });
    expect(
      await screen.findByText(/部分文件未加入索引，搜索结果可能不完整/),
    ).toBeInTheDocument();
  });

  it("opens the original on click, navigates and closes the palette (AC-D4-1-3, R-024-10)", async () => {
    const outcome: OpenOriginalOutcome = {
      kind: "opened",
      relativePath: "notes/arch.md",
      contentType: "knowledge_note",
      matchText: "重点",
    };
    const openOriginal = vi.fn().mockResolvedValue(ok(outcome));
    const onClose = vi.fn();
    renderPalette(
      {
        search: Object.assign(createMockServices("v011-complete", true).search, {
          getStatus: vi.fn().mockResolvedValue(ok(READY)),
          subscribe: vi.fn().mockReturnValue(() => undefined),
          search: vi.fn().mockResolvedValue(ok([hit()])),
          openOriginal,
        }),
      },
      READY,
      onClose,
    );
    fireEvent.change(screen.getByLabelText("搜索关键词"), {
      target: { value: "重点" },
    });
    const item = await screen.findByText("架构设计");
    const resultButton = item.closest("button");
    if (resultButton === null) throw new Error("search result button missing");
    fireEvent.click(resultButton);
    await waitFor(() => {
      expect(openOriginal).toHaveBeenCalled();
      expect(onClose).toHaveBeenCalled();
    });
  });

  it("opens the original on the updated branch and closes the palette (R-024-11)", async () => {
    // When the exact match moved but the file still exists, we still navigate
    // to the latest version AND close the palette (the document carries the
    // content; keeping the overlay open would trap the user).
    const outcome: OpenOriginalOutcome = {
      kind: "updated",
      relativePath: "notes/arch.md",
      contentType: "knowledge_note",
    };
    const onClose = vi.fn();
    const services = createMockServices("v011-complete", true);
    services.search.getStatus = vi.fn().mockResolvedValue(ok(READY));
    services.search.subscribe = vi.fn().mockReturnValue(() => undefined);
    services.search.search = vi.fn().mockResolvedValue(ok([hit()]));
    const openOriginal = vi.fn().mockResolvedValue(ok(outcome));
    services.search.openOriginal = openOriginal;
    render(
      <MemoryRouter>
        <ServicesProvider services={services}>
          <SearchPalette open onClose={onClose} />
        </ServicesProvider>
      </MemoryRouter>,
    );
    fireEvent.change(screen.getByLabelText("搜索关键词"), {
      target: { value: "重点" },
    });
    const item = await screen.findByText("架构设计");
    const resultButton = item.closest("button");
    if (resultButton === null) throw new Error("search result button missing");
    fireEvent.click(resultButton);
    // openOriginal was invoked and the palette requested to close.
    await waitFor(() => {
      expect(openOriginal).toHaveBeenCalled();
      expect(onClose).toHaveBeenCalled();
    });
  });

  it("shows the missing notice when the original is gone (R-024-12)", async () => {
    const outcome: OpenOriginalOutcome = { kind: "missing" };
    renderPalette({
      search: Object.assign(createMockServices("v011-complete", true).search, {
        getStatus: vi.fn().mockResolvedValue(ok(READY)),
        subscribe: vi.fn().mockReturnValue(() => undefined),
        search: vi.fn().mockResolvedValue(ok([hit()])),
        openOriginal: vi.fn().mockResolvedValue(ok(outcome)),
      }),
    });
    fireEvent.change(screen.getByLabelText("搜索关键词"), {
      target: { value: "重点" },
    });
    const item = await screen.findByText("架构设计");
    const resultButton = item.closest("button");
    if (resultButton === null) throw new Error("search result button missing");
    fireEvent.click(resultButton);
    expect(
      await screen.findByText("原文已不存在，搜索结果已刷新"),
    ).toBeInTheDocument();
  });

  it("surfaces a query error as a notice (R-024 exception path)", async () => {
    renderPalette({
      search: Object.assign(createMockServices("v011-complete", true).search, {
        getStatus: vi.fn().mockResolvedValue(ok(READY)),
        subscribe: vi.fn().mockReturnValue(() => undefined),
        search: vi.fn().mockResolvedValue(
          err({
            code: "search_query_failed",
            title: "搜索失败",
            message: "本次搜索未能完成",
            nextAction: "请重试",
            retryable: true,
          }),
        ),
      }),
    });
    fireEvent.change(screen.getByLabelText("搜索关键词"), {
      target: { value: "重点" },
    });
    expect(await screen.findByText("本次搜索未能完成")).toBeInTheDocument();
  });
});

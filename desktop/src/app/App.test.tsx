import {
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
  within,
} from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, vi } from "vitest";
import { ok } from "../domain/errors";
import type { AppServices } from "../domain/ports";
import { createMockServices } from "../mock/mockServices";
import { ServicesProvider } from "./ServicesContext";
import { App } from "./App";

function renderScenario(
  scenario: Parameters<typeof createMockServices>[0],
): void {
  render(
    <ServicesProvider services={createMockServices(scenario, true)}>
      <App />
    </ServicesProvider>,
  );
}

function renderServices(services: AppServices): void {
  render(
    <ServicesProvider services={services}>
      <App />
    </ServicesProvider>,
  );
}

async function enterSeededVault(user: ReturnType<typeof userEvent.setup>) {
  const recentVault = await screen.findByRole("button", {
    name: /我的 LifeScale/,
  });
  await user.click(recentVault);
  return screen.findByRole("heading", { name: "今日", level: 1 });
}

describe("LifeScale app flows", () => {
  afterEach(() => {
    cleanup();
    localStorage.clear();
    window.location.hash = "";
  });

  it("keeps the Mock marker out of page content on a first run", async () => {
    renderScenario("first-run");
    expect(
      await screen.findByRole("heading", { name: "欢迎使用 LifeScale" }),
    ).toBeInTheDocument();
    expect(screen.queryByText(/Mock|演示/)).not.toBeInTheDocument();
    expect(await screen.findByText("还没有最近仓库")).toBeInTheDocument();
  });

  it("keeps an existing vault on welcome until the user opens it", async () => {
    const user = userEvent.setup();
    renderScenario("draft-populated");
    expect(
      await screen.findByRole("heading", { name: "欢迎使用 LifeScale" }),
    ).toBeInTheDocument();
    await enterSeededVault(user);
    for (const section of ["今日日程", "日程清单", "快速记录"]) {
      expect(screen.getAllByText(section).length).toBeGreaterThan(0);
    }
    expect(screen.getByText("知识库")).toBeInTheDocument();
    expect(await screen.findByText("暂无知识内容")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "打开设置中心" })).toBeInTheDocument();
  });

  it(
    "opens the unified calendar from Today and keeps review inside Today",
    async () => {
      const user = userEvent.setup();
      renderScenario("draft-populated");
      await enterSeededVault(user);

      // 今日页顶部切「日历」进入统一日历（v0.6 R-168），默认周粒度。
      await user.click(screen.getByRole("button", { name: "日历" }));
      expect(
        await screen.findByRole("heading", { name: "日历", level: 1 }),
      ).toBeInTheDocument();
      expect(screen.getByRole("button", { name: "周" })).toHaveAttribute(
        "aria-pressed",
        "true",
      );

      // 页头对称的「今日|日历」切换返回今日模式（v0.6 对称入口）；
      // 复盘模块默认折叠，先展开。
      const calendarHeading = screen.getByRole("heading", {
        name: "日历",
        level: 1,
      });
      const calendarHeader = calendarHeading.closest("header");
      expect(calendarHeader).not.toBeNull();
      await user.click(
        within(calendarHeader as HTMLElement).getByRole("button", {
          name: "今日",
        }),
      );
      await user.click(await screen.findByRole("button", { name: /今日复盘/ }));
      expect(
        await screen.findByRole("textbox", { name: "今日复盘内容" }),
      ).toHaveAttribute("placeholder", expect.stringContaining("遇到的问题"));
      expect(screen.getByRole("button", { name: "完成复盘" })).toBeEnabled();
    },
    // Long flow (open vault → calendar mode → back to today → expand review);
    // routinely takes 5–7s under vitest's jsdom flush overhead.
    15000,
  );

  it("keeps quick-note input after the one-shot save failure", async () => {
    const user = userEvent.setup();
    renderScenario("save-failure");
    await enterSeededVault(user);
    await user.click(screen.getByRole("button", { name: "快速记录" }));
    const input = await screen.findByRole("textbox", { name: "快速记录内容" });
    await user.type(input, "这段输入不能丢失");
    await user.click(screen.getByRole("button", { name: "保存" }));
    expect(await screen.findByText("草稿保存失败")).toBeInTheDocument();
    expect(input).toHaveValue("这段输入不能丢失");
  });

  it("requires explicit confirmation before deleting a schedule", async () => {
    const user = userEvent.setup();
    renderScenario("draft-populated");
    await enterSeededVault(user);
    const moreButtons = await screen.findAllByRole("button", {
      name: /更多日程操作：/,
    });
    await user.click(moreButtons[0] as HTMLButtonElement);
    await user.click(
      await screen.findByRole("menuitem", { name: "删除日程…" }),
    );
    expect(
      screen.getByRole("heading", { name: "确认删除日程？" }),
    ).toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "取消" }));
    expect(
      screen.getAllByText("检查每日工作台交互").length,
    ).toBeGreaterThan(0);
  });

  it("keeps routine draft saves in the inline status without a success banner", async () => {
    const user = userEvent.setup();
    const services = createMockServices("draft-populated", true);
    const apply = vi.spyOn(services.dailyRecords, "apply");
    renderServices(services);
    await enterSeededVault(user);
    const completion = screen.getByRole("button", { name: "标记为未完成" });
    await user.click(completion);
    await waitFor(() => {
      expect(apply).toHaveBeenCalledTimes(1);
      expect(screen.getByRole("status")).toHaveTextContent("已保存草稿");
    });
    expect(screen.queryByText("草稿已保存")).not.toBeInTheDocument();
  });

  it("keeps the knowledge tree stable while automatically syncing a card", async () => {
    const user = userEvent.setup();
    const services = createMockServices("v011-complete", true);
    const loadTree = vi.spyOn(services.knowledge, "loadTree");
    renderServices(services);
    await enterSeededVault(user);
    await waitFor(() => {
      expect(loadTree).toHaveBeenCalledTimes(1);
    });

    await user.click(screen.getByRole("button", { name: /跨日待处理/ }));
    await user.click(
      screen.getByRole("dialog", { name: "跨日待处理" }).querySelector(
        'button[aria-label="关闭"]',
      ) as HTMLButtonElement,
    );
    expect(loadTree).toHaveBeenCalledTimes(1);

    await user.click(screen.getByRole("button", { name: "标记为未完成" }));
    expect(await screen.findByText("已同步")).toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: "更新每日卡片" }),
    ).not.toBeInTheDocument();
    expect(screen.queryByText("每日卡片已更新")).not.toBeInTheDocument();
    expect(loadTree).toHaveBeenCalledTimes(1);
    expect(screen.queryByText("正在读取知识库…")).not.toBeInTheDocument();
  });

  it("loads history review inside the unified calendar", async () => {
    const user = userEvent.setup();
    const services = createMockServices("v011-complete", true);
    const loadRange = vi.spyOn(services.calendarReview, "loadRange");
    renderServices(services);
    await enterSeededVault(user);
    // 计划与历史折叠进今日页「日历」模式（v0.6 R-168）。
    await user.click(screen.getByRole("button", { name: "日历" }));
    await waitFor(() => {
      expect(loadRange).toHaveBeenCalledTimes(1);
    });
    expect(await screen.findByRole("heading", { name: "日历" })).toBeInTheDocument();
  }, 10_000);

  it("collects a name and parent location before creating a vault", async () => {
    const user = userEvent.setup();
    renderScenario("first-run");
    await user.click(
      await screen.findByRole("button", { name: "新建仓库" }),
    );
    expect(screen.queryByText("将创建以下标准目录")).not.toBeInTheDocument();
    expect(
      screen.queryByText(
        "只操作你明确选择的仓库位置，不会覆盖或删除其中已有的文件。",
      ),
    ).not.toBeInTheDocument();
    const create = screen.getByRole("button", { name: "创建并进入今日" });
    expect(create).toBeDisabled();

    const name = screen.getByPlaceholderText("例如：我的 LifeScale");
    await user.type(name, "MyLife");
    await user.click(screen.getByRole("button", { name: "浏览" }));
    expect(
      await screen.findByText("C:\\Users\\Demo\\Documents\\MyLife"),
    ).toBeInTheDocument();
    expect(create).toBeEnabled();
    await user.click(create);
    expect(
      await screen.findByRole("heading", { name: "今日", level: 1 }),
    ).toBeInTheDocument();
    expect(screen.queryByText("仓库文件夹已创建")).not.toBeInTheDocument();
  });

  it("shows Windows name validation without losing the input", async () => {
    const user = userEvent.setup();
    renderScenario("first-run");
    await user.click(
      await screen.findByRole("button", { name: "新建仓库" }),
    );
    const name = screen.getByPlaceholderText("例如：我的 LifeScale");
    await user.type(name, "CON");
    expect(
      screen.getByText("该名称是 Windows 保留名称，请更换"),
    ).toBeInTheDocument();
    expect(name).toHaveValue("CON");
    expect(
      screen.getByRole("button", { name: "创建并进入今日" }),
    ).toBeDisabled();
  });

  it("opens an existing folder immediately after selection", async () => {
    const user = userEvent.setup();
    renderScenario("first-run");
    await user.click(
      await screen.findByRole("button", { name: "打开本地仓库" }),
    );
    expect(
      await screen.findByRole("heading", { name: "今日", level: 1 }),
    ).toBeInTheDocument();
    expect(
      screen.queryByRole("heading", { name: "确认仓库位置" }),
    ).not.toBeInTheDocument();
    expect(screen.queryByText("仓库已打开")).not.toBeInTheDocument();
  });

  it("treats directory selection cancellation as a normal welcome-page result", async () => {
    const user = userEvent.setup();
    const services = createMockServices("first-run", true);
    const selectDirectory = vi
      .spyOn(services.vault, "selectDirectory")
      .mockResolvedValue(ok(null));
    renderServices(services);

    await user.click(
      await screen.findByRole("button", { name: "打开本地仓库" }),
    );
    await waitFor(() => {
      expect(selectDirectory).toHaveBeenCalledWith("open-existing");
    });
    expect(
      screen.getByRole("heading", { name: "欢迎使用 LifeScale" }),
    ).toBeInTheDocument();
    expect(screen.queryByRole("alert")).not.toBeInTheDocument();
  });

  it("shows the redesigned empty timeline and checklist without old placeholder copy", async () => {
    const user = userEvent.setup();
    renderScenario("ready-empty");
    await enterSeededVault(user);

    for (const label of ["早晨", "上午", "下午", "晚上"]) {
      expect(screen.getByText(label)).toBeInTheDocument();
    }
    expect(screen.queryByText("凌晨")).not.toBeInTheDocument();
    expect(screen.queryByText("今天还没有日程")).not.toBeInTheDocument();
    expect(
      screen.queryByText("点击“新建日程”开始安排今天。"),
    ).not.toBeInTheDocument();
    expect(screen.getByText("暂无日程")).toBeInTheDocument();

    expect(
      screen.queryByRole("button", { name: "添加一项" }),
    ).not.toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "新建日程" }));
    expect(
      screen.getByRole("heading", { name: "新增日程" }),
    ).toBeInTheDocument();
    expect(
      screen.queryByRole("textbox", { name: "新增重点" }),
    ).not.toBeInTheDocument();
  });

  it("persists the compact sidebar preference", async () => {
    const user = userEvent.setup();
    renderScenario("draft-populated");
    await enterSeededVault(user);

    await user.click(screen.getByRole("button", { name: "收起侧栏" }));
    expect(
      screen.getByRole("button", { name: "展开侧栏" }),
    ).toBeInTheDocument();
    expect(localStorage.getItem("lifescale.ui.sidebar-collapsed.v1")).toBe(
      "true",
    );
    await user.click(screen.getByRole("button", { name: "展开侧栏" }));
    expect(
      screen.getByRole("button", { name: "收起侧栏" }),
    ).toBeInTheDocument();
  });

  it("restores the adjustable sidebar width after collapsing", async () => {
    localStorage.setItem("lifescale.ui.sidebar-width.v1", "360");
    const user = userEvent.setup();
    renderScenario("draft-populated");
    await enterSeededVault(user);

    const handle = screen.getByRole("separator", {
      name: "调整左侧栏宽度",
    });
    expect(handle).toHaveAttribute("aria-valuenow", "360");
    fireEvent.keyDown(handle, { key: "ArrowRight" });
    expect(localStorage.getItem("lifescale.ui.sidebar-width.v1")).toBe(
      "368",
    );

    await user.click(screen.getByRole("button", { name: "收起侧栏" }));
    expect(
      screen.queryByRole("separator", { name: "调整左侧栏宽度" }),
    ).not.toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "展开侧栏" }));
    expect(
      screen.getByRole("separator", { name: "调整左侧栏宽度" }),
    ).toHaveAttribute("aria-valuenow", "368");
  });

  it("opens the settings center and returns through Change Local Vault", async () => {
    const user = userEvent.setup();
    renderScenario("draft-populated");
    await enterSeededVault(user);

    const settings = screen.getByRole("button", { name: "打开设置中心" });
    await user.click(settings);
    expect(screen.getByRole("dialog")).toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "本地仓库" }));
    expect(screen.getByText("我的 LifeScale")).toBeInTheDocument();
    expect(
      screen.getByText("C:\\Users\\Demo\\Documents\\LifeScale"),
    ).toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "更换本地仓库" }));
    expect(
      await screen.findByRole("heading", { name: "欢迎使用 LifeScale" }),
    ).toBeInTheDocument();
  });

  it("guards a direct workbench route when no vault is current", async () => {
    window.location.hash = "#/today";
    renderScenario("first-run");
    expect(
      await screen.findByRole("heading", { name: "欢迎使用 LifeScale" }),
    ).toBeInTheDocument();
  });

  it("switches the sidebar to a dedicated local vault history page", async () => {
    const user = userEvent.setup();
    renderScenario("draft-populated");
    const start = await screen.findByRole("button", { name: "开始" });
    const library = screen.getByRole("button", { name: "本地文档库" });
    expect(start).toHaveAttribute("aria-current", "page");
    expect(library).not.toHaveAttribute("aria-current");

    await user.click(library);

    expect(
      screen.getByRole("heading", { name: "本地文档库", level: 1 }),
    ).toBeInTheDocument();
    expect(library).toHaveAttribute("aria-current", "page");
    expect(start).not.toHaveAttribute("aria-current");
    expect(await screen.findByText("当前仓库")).toBeInTheDocument();
    expect(screen.getByText(/最近打开：/)).toBeInTheDocument();
  });

  it("keeps all history while the home page shows only the newest five", async () => {
    const user = userEvent.setup();
    renderScenario("history-many");
    await screen.findByText("历史仓库 6");
    expect(screen.queryByText("历史仓库 1")).not.toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "本地文档库" }));

    expect(await screen.findByText("历史仓库 1")).toBeInTheDocument();
    for (let index = 2; index <= 6; index += 1) {
      expect(screen.getByText(`历史仓库 ${index}`)).toBeInTheDocument();
    }
  });

  it("blocks an unavailable history item and confirms record-only removal", async () => {
    const user = userEvent.setup();
    renderScenario("invalid-vault");
    await user.click(
      await screen.findByRole("button", { name: "本地文档库" }),
    );

    const unavailable = await screen.findByRole("button", {
      name: /^我的 LifeScale/,
    });
    expect(unavailable).toBeDisabled();
    expect(screen.getByText("位置不可用")).toBeInTheDocument();

    await user.click(
      screen.getByRole("button", {
        name: "从列表移除 我的 LifeScale",
      }),
    );
    expect(
      screen.getByText(
        "此操作只会移除 LifeScale 保存的历史记录，不会删除磁盘上的仓库文件夹。",
      ),
    ).toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "从列表移除" }));
    expect(await screen.findByText("还没有历史仓库")).toBeInTheDocument();
  });
});

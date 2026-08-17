import { browser, expect, $ } from "@wdio/globals";

describe("LifeScale Windows shell", () => {
  it("launches the desktop shell in a valid local entry state", async () => {
    await browser.pause(800);
    const title = $("h1");
    await expect(title).toBeDisplayed();
    expect(["欢迎使用 LifeScale", "今日"]).toContain(await title.getText());
    expect(await browser.getTitle()).toBe("LifeScale");
    await expect($("body")).not.toHaveText(expect.stringContaining("Mock"));
  });

  it("opens local vault settings and returns to the vault chooser", async () => {
    const title = $("h1");
    if ((await title.getText()) === "今日") {
      const settingsButton = $('button[aria-label="打开我的设置"]');
      await settingsButton.click();
      await expect($('[role="menu"]')).toHaveText(
        expect.stringContaining("当前仓库"),
      );
      await $("button=选择新的仓库").click();
    }

    await expect(title).toHaveText("欢迎使用 LifeScale");
    await expect($("main")).toHaveText(expect.stringContaining("新建仓库"));
    await expect($("main")).toHaveText(expect.stringContaining("打开本地仓库"));
  });
});

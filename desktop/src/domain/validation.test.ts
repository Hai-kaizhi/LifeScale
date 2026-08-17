import {
  createPointScheduleTime,
  createScheduleTime,
  normalizeRequired,
  validateVaultName,
} from "./validation";

describe("domain validation", () => {
  it("trims required text and rejects whitespace-only input", () => {
    expect(normalizeRequired("  记录今天  ", "不能为空")).toEqual({
      ok: true,
      value: "记录今天",
    });
    expect(normalizeRequired("   ", "不能为空")).toEqual({
      ok: false,
      message: "不能为空",
    });
  });

  it("creates the required schedule time range", () => {
    expect(createScheduleTime("23:30", "01:00")).toEqual({
      ok: true,
      value: {
        mode: "range",
        start: "23:30",
        end: "01:00",
        endsAtDayBoundary: false,
      },
    });
  });

  it("creates point schedule times", () => {
    expect(createPointScheduleTime("08:45")).toEqual({
      ok: true,
      value: {
        mode: "point",
        at: "08:45",
      },
    });
    expect(createPointScheduleTime("24:00")).toEqual({
      ok: false,
      message: "请选择有效的时间",
    });
  });

  it("rejects malformed times", () => {
    expect(createScheduleTime("25:00", "01:00")).toEqual({
      ok: false,
      message: "请选择有效的开始时间",
    });
  });

  it("validates Windows vault folder names", () => {
    expect(validateVaultName("  我的 LifeScale  ")).toEqual({
      ok: true,
      value: "我的 LifeScale",
    });
    expect(validateVaultName("CON")).toEqual({
      ok: false,
      message: "该名称是 Windows 保留名称，请更换",
    });
    expect(validateVaultName("notes?")).toEqual({
      ok: false,
      message: "仓库名称包含 Windows 不允许的字符或结尾",
    });
  });
});

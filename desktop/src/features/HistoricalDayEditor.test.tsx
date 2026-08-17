import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useState } from "react";
import { describe, expect, it, vi } from "vitest";
import { ServicesProvider } from "../app/ServicesContext";
import type { DailyRecord } from "../domain/model";
import { createMockServices } from "../mock/mockServices";
import { HistoricalDayEditor } from "./HistoricalDayEditor";

function Harness({
  initial,
  onDirtyChange,
}: {
  initial: DailyRecord;
  onDirtyChange: (dirty: boolean) => void;
}): JSX.Element {
  const [record, setRecord] = useState(initial);
  return (
    <HistoricalDayEditor
      onDirtyChange={onDirtyChange}
      onOpenDocument={() => undefined}
      onRecordChange={setRecord}
      record={record}
    />
  );
}

describe("HistoricalDayEditor", () => {
  it("creates, edits, and soft-deletes a historical quick note through DailyRecordPort", async () => {
    const user = userEvent.setup();
    const services = createMockServices("v011-complete", true);
    const vault = await services.vault.getCurrent();
    if (!vault.ok || vault.value === null) {
      throw new Error("seeded vault missing");
    }
    const loaded = await services.dailyRecords.load(
      vault.value.id,
      services.clock.today(),
    );
    if (!loaded.ok) {
      throw new Error("seeded record missing");
    }
    const apply = vi.spyOn(services.dailyRecords, "apply");
    render(
      <ServicesProvider services={services}>
        <Harness initial={loaded.value} onDirtyChange={() => undefined} />
      </ServicesProvider>,
    );

    await user.type(
      screen.getByRole("textbox", { name: "新增历史快速记录" }),
      "历史快记",
    );
    await user.click(screen.getByRole("button", { name: "添加" }));
    expect(await screen.findByText("历史快记")).toBeInTheDocument();

    const editButtons = screen.getAllByRole("button", {
      name: "编辑快速记录",
    });
    const editButton = editButtons.at(-1) as HTMLButtonElement;
    await waitFor(() => {
      expect(editButton).toBeEnabled();
    });
    await user.click(editButton);
    const editor = screen.getByRole("textbox", { name: "编辑历史快速记录" });
    await user.clear(editor);
    await user.type(editor, "历史快记已修改");
    const saveNote = screen.getByRole("button", {
      name: "保存快速记录修改",
    });
    await waitFor(() => {
      expect(saveNote).toBeEnabled();
    });
    await user.click(saveNote);
    await waitFor(() => {
      expect(
        screen.queryByRole("textbox", { name: "编辑历史快速记录" }),
      ).not.toBeInTheDocument();
      expect(screen.getByText("历史快记已修改")).toBeInTheDocument();
    });

    const editedNote = screen.getByText("历史快记已修改").closest("article");
    const deleteButton = editedNote?.querySelector<HTMLButtonElement>(
      'button[aria-label="删除快速记录"]',
    );
    if (deleteButton === null || deleteButton === undefined) {
      throw new Error("edited quick-note delete action missing");
    }
    await waitFor(() => {
      expect(deleteButton).toBeEnabled();
    });
    await user.click(deleteButton);
    const confirmDelete = screen.getByRole("button", { name: "确认删除" });
    await waitFor(() => {
      expect(confirmDelete).toBeEnabled();
    });
    await user.click(confirmDelete);
    await waitFor(() => {
      expect(screen.queryByText("历史快记已修改")).not.toBeInTheDocument();
    });
    expect(
      apply.mock.calls.flatMap(([input]) =>
        input.operations.map(({ kind }) => kind),
      ),
    ).toEqual(
      expect.arrayContaining([
        "upsert_quick_note",
        "delete_quick_note",
      ]),
    );
  });

  it("reports only an unsaved review draft as dirty", async () => {
    const user = userEvent.setup();
    const services = createMockServices("v011-complete", true);
    const vault = await services.vault.getCurrent();
    if (!vault.ok || vault.value === null) {
      throw new Error("seeded vault missing");
    }
    const loaded = await services.dailyRecords.load(
      vault.value.id,
      services.clock.today(),
    );
    if (!loaded.ok) {
      throw new Error("seeded record missing");
    }
    const dirty = vi.fn();
    render(
      <ServicesProvider services={services}>
        <Harness initial={loaded.value} onDirtyChange={dirty} />
      </ServicesProvider>,
    );
    const review = screen.getByRole("textbox", { name: "编辑历史复盘" });
    await user.type(review, "补充");
    expect(dirty).toHaveBeenLastCalledWith(true);
    await user.click(screen.getByRole("button", { name: "保存复盘修改" }));
    await waitFor(() => {
      expect(dirty).toHaveBeenLastCalledWith(false);
    });
  });
});

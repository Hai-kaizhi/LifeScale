import { createMockServices } from "./mockServices";

describe("mock capability contracts", () => {
  beforeEach(() => {
    localStorage.clear();
  });

  it("routes first run to setup without a vault", async () => {
    const services = createMockServices("first-run", true);
    const result = await services.bootstrap.inspect();
    expect(result.ok).toBe(true);
    if (result.ok) {
      expect(result.value.kind).toBe("setup");
    }
  });

  it("creates a vault below the selected parent and records it as recent", async () => {
    const services = createMockServices("first-run", true);
    const selection = await services.vault.selectDirectory("create-parent");
    expect(selection.ok && selection.value !== null).toBe(true);
    if (!selection.ok || selection.value === null) {
      return;
    }
    const created = await services.vault.create({
      name: "MyLife",
      selectionToken: selection.value.token,
    });
    expect(created.ok && created.value.path).toBe(
      "C:\\Users\\Demo\\Documents\\MyLife",
    );
    const recent = await services.vault.listHistory();
    expect(recent.ok && recent.value[0]?.name).toBe("MyLife");
  });

  it("keeps complete sorted history and removes only the selected record", async () => {
    const services = createMockServices("first-run", true);
    for (let index = 1; index <= 6; index += 1) {
      const selection = await services.vault.selectDirectory("create-parent");
      if (!selection.ok || selection.value === null) {
        throw new Error("Mock directory selection should succeed");
      }
      await services.vault.create({
        name: `Vault ${index}`,
        selectionToken: selection.value.token,
      });
    }

    const history = await services.vault.listHistory();
    expect(history.ok && history.value).toHaveLength(6);
    if (!history.ok) {
      return;
    }
    expect(history.value.map((item) => item.name)).toEqual([
      "Vault 6",
      "Vault 5",
      "Vault 4",
      "Vault 3",
      "Vault 2",
      "Vault 1",
    ]);

    const current = await services.vault.getCurrent();
    expect(current.ok && current.value?.name).toBe("Vault 6");
    await services.vault.removeHistory(history.value[0]?.id ?? "");
    const afterRemoval = await services.vault.listHistory();
    expect(afterRemoval.ok && afterRemoval.value).toHaveLength(5);
    const currentAfterRemoval = await services.vault.getCurrent();
    expect(currentAfterRemoval.ok && currentAfterRemoval.value).toBeNull();
  });

  it("persists structured record operations with a revisioned Mock change log", async () => {
    const services = createMockServices("draft-populated", true);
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
    const saved = await services.dailyRecords.apply({
      vaultId: vault.value.id,
      date: loaded.value.date,
      expectedRevision: loaded.value.revision,
      operations: [
        {
          kind: "set_review",
          review: { content: "统一记录 Mock", completed: false },
        },
      ],
    });
    expect(saved).toMatchObject({
      ok: true,
      value: {
        revision: loaded.value.revision + 1,
        review: { content: "统一记录 Mock" },
      },
    });
    const state = JSON.parse(
      localStorage.getItem("lifescale.mock.v7.draft-populated") ?? "{}",
    ) as {
      schemaVersion?: number;
      recordChanges?: Array<{ operation: string; resultingRevision: number }>;
    };
    expect(state.schemaVersion).toBe(7);
    expect(state.recordChanges).toContainEqual(
      expect.objectContaining({
        operation: "apply",
        resultingRevision: loaded.value.revision + 1,
      }),
    );
  });
});

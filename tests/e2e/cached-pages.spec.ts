import { expect, test } from "@playwright/test";
import { adminLogin } from "./harness";
import type { AdminPack } from "@/lib/admin/types";

// Pages built once and served from the cache until something changes (owner request 2026-12-07,
// lib/cache-tags.ts): an admin change must show on the very next visit, never later.
test.beforeEach(({}, info) => {
  info.skip(info.project.name !== "desktop", "runs once");
});

test("hiding a pack takes it off Start a game on the next visit", async ({ browser, baseURL }) => {
  const admin = await adminLogin(browser, baseURL!);
  const api = admin.page.request;
  const packs: AdminPack[] = await (await api.get("/api/v1/admin/packs")).json();
  const pack = packs.find((p) => p.id === "roadtrip")!;
  const body = (status: AdminPack["status"]) => ({
    name: pack.name,
    blurb: pack.blurb,
    icon: pack.icon,
    tone: pack.tone,
    minAge: pack.minAge,
    section: pack.section,
    spice: pack.spice,
    premium: pack.premium,
    region: pack.region,
    status,
    sortOrder: pack.sortOrder,
  });
  const html = async () => (await (await api.get("/create")).text()).includes(pack.name);
  try {
    expect(await html()).toBe(true);
    expect((await api.patch(`/api/v1/admin/packs/${pack.id}`, { data: body("hidden") })).ok()).toBe(
      true,
    );
    expect(await html()).toBe(false);
  } finally {
    await api.patch(`/api/v1/admin/packs/${pack.id}`, { data: body("live") });
    expect(await html()).toBe(true);
    await admin.cleanup();
  }
});

test("changing the player minimum shows on How to play on the next visit", async ({
  browser,
  baseURL,
}) => {
  const admin = await adminLogin(browser, baseURL!);
  const api = admin.page.request;
  const { settings: before } = (await (await api.get("/api/v1/admin/settings")).json()) as {
    settings: {
      questionsPerGame: number;
      minPlayers: number;
      maxPlayers: number;
      ageLockHours: number;
    };
  };
  const save = (minPlayers: number) =>
    api.patch("/api/v1/admin/settings", {
      data: {
        questionsPerGame: before.questionsPerGame,
        minPlayers,
        maxPlayers: before.maxPlayers,
        ageLockHours: before.ageLockHours,
      },
    });
  const next = before.minPlayers === 3 ? 2 : 3;
  try {
    expect((await save(next)).ok()).toBe(true);
    expect(await (await api.get("/how-to-play")).text()).toContain(
      `You need ${next} or more people`,
    );
  } finally {
    await save(before.minPlayers);
    await admin.cleanup();
  }
});

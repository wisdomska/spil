import "server-only";
import { cacheLife, cacheTag } from "next/cache";
import { accountsReady } from "@/lib/api/account";
import { livePacksStrict } from "@/lib/api/packs";
import type { Pack } from "@/lib/api/types";
import { CACHE_TAGS, DEPLOYMENT } from "@/lib/cache-tags";
import { DEFAULT_SETTINGS, fetchSettings, type Settings } from "@/lib/flags";
import type { MinAge } from "@/lib/game";

/*
 * Reads for pages and public routes, cached until an admin changes them (lib/cache-tags.ts) or a
 * new release ships (the deployment is part of every key). When the database cannot be read the
 * fallback is kept for a minute only (the "minutes" profile), so a blip is never cached for long
 * and a build without database access still produces the pages.
 */

async function settingsFor(deployment: string): Promise<Settings> {
  "use cache";
  cacheTag(CACHE_TAGS.config);
  void deployment;
  try {
    const settings = await fetchSettings();
    cacheLife("max");
    return settings;
  } catch {
    cacheLife("minutes");
    return DEFAULT_SETTINGS;
  }
}

/** Admin settings (length, players, age lock, notice, games switched off). */
export const cachedSettings = () => settingsFor(DEPLOYMENT);

async function packsFor(floor: MinAge, deployment: string): Promise<Pack[]> {
  "use cache";
  cacheTag(CACHE_TAGS.config, CACHE_TAGS.content);
  void deployment;
  try {
    const packs = await livePacksStrict(floor);
    cacheLife("max");
    return packs;
  } catch {
    cacheLife("minutes");
    return [];
  }
}

/** The live packs a band starting at `floor` may see, as /create shows them. */
export const cachedLivePacks = (floor: MinAge) => packsFor(floor, DEPLOYMENT);

async function accountsFor(deployment: string): Promise<boolean> {
  "use cache";
  void deployment;
  try {
    const ready = await accountsReady();
    // Once the accounts migration is applied it stays applied; until then, look again soon.
    if (ready) cacheLife("max");
    else cacheLife("minutes");
    return ready;
  } catch {
    cacheLife("minutes");
    return false;
  }
}

/** Whether accounts are switched on (their migration is applied). */
export const cachedAccountsReady = () => accountsFor(DEPLOYMENT);

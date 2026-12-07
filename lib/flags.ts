import "server-only";
import { getAdminClient } from "./supabase/admin";
import { IS_PROD } from "./supabase/env";
import { expireCachedContent } from "./cache-tags";

export type FlagKey =
  "polling_only" | "adult_packs_enabled" | "test_players" | "payments_enabled" | "party_mode";

export type Settings = {
  questionsPerGame: number;
  maxPlayers: number;
  minPlayers: number;
  /** Hours a minor's age stays locked on their device (SPIL-02). */
  ageLockHours: number;
  /** A short notice shown to every player while on (maintenance, events). */
  notice: string;
  noticeOn: boolean;
  /** Games switched off from the admin console. */
  disabledModes: string[];
};

// Settings and flags change rarely (admin edits); a short in-memory cache saves two queries on
// every request. Admin writes call invalidateConfig() so their own instance updates at once.
const TTL_MS = 15_000;
let settingsCache: { at: number; value: Settings } | null = null;
let flagsCache: { at: number; value: Record<FlagKey, boolean> } | null = null;

export function invalidateConfig() {
  settingsCache = null;
  flagsCache = null;
  // Pages and routes cached until a change (lib/cache.ts) rebuild on their next visit.
  expireCachedContent();
}

const SETTINGS_COLUMNS =
  "questions_per_game, max_players, min_players, age_lock_hours, notice, notice_on, disabled_modes";

type SettingsRow = {
  questions_per_game: number | null;
  max_players: number | null;
  min_players: number | null;
  age_lock_hours: number | null;
  notice: string | null;
  notice_on: boolean | null;
  disabled_modes: string[] | null;
};

function toSettings(data: SettingsRow | null): Settings {
  return {
    questionsPerGame: data?.questions_per_game ?? 10,
    maxPlayers: data?.max_players ?? 12,
    minPlayers: data?.min_players ?? 1,
    ageLockHours: data?.age_lock_hours ?? 24,
    notice: data?.notice ?? "",
    noticeOn: data?.notice_on ?? false,
    disabledModes: data?.disabled_modes ?? [],
  };
}

/** The defaults, used when the database cannot be read. */
export const DEFAULT_SETTINGS: Settings = toSettings(null);

/** Settings straight from the database; throws when it cannot be read (for long-lived caches). */
export async function fetchSettings(): Promise<Settings> {
  const { data, error } = await getAdminClient()
    .from("settings")
    .select(SETTINGS_COLUMNS)
    .maybeSingle();
  if (error) throw error;
  return toSettings(data);
}

export async function getSettings(): Promise<Settings> {
  if (settingsCache && Date.now() - settingsCache.at < TTL_MS) return settingsCache.value;
  const value = await fetchSettings().catch(() => DEFAULT_SETTINGS);
  settingsCache = { at: Date.now(), value };
  return value;
}

/** Flags straight from the database; throws when they cannot be read (for long-lived caches). */
export async function fetchFlags(): Promise<Record<FlagKey, boolean>> {
  const { data, error } = await getAdminClient().from("feature_flags").select("key, enabled");
  if (error) throw error;
  return toFlags(data);
}

function toFlags(data: { key: string; enabled: boolean }[] | null): Record<FlagKey, boolean> {
  const flags: Record<FlagKey, boolean> = {
    polling_only: false,
    adult_packs_enabled: true,
    test_players: false,
    payments_enabled: false,
    party_mode: false,
  };
  for (const row of data ?? []) if (row.key in flags) flags[row.key as FlagKey] = row.enabled;
  // Test players never exist in production, whatever the flag says (spec section 2).
  if (IS_PROD) flags.test_players = false;
  return flags;
}

export async function getFlags(): Promise<Record<FlagKey, boolean>> {
  if (flagsCache && Date.now() - flagsCache.at < TTL_MS) return flagsCache.value;
  const flags = await fetchFlags().catch(() => toFlags(null));
  flagsCache = { at: Date.now(), value: flags };
  return flags;
}

import "server-only";
import { revalidateTag } from "next/cache";

/**
 * Cache tags for content that only changes when an admin edits it or a release ships (owner
 * request 2026-12-07: keep server CPU low without any visible change). Pages and routes that use
 * them are built once and served from the cache until a change, instead of being rebuilt on a
 * timer or on every visit.
 */
export const CACHE_TAGS = {
  /** Settings, the notice and feature flags. */
  config: "spil-config",
  /** Packs and questions. */
  content: "spil-content",
} as const;

/**
 * The release: cached entries are keyed by it, so a new deployment (which may carry content
 * migrations) never serves what the previous one cached.
 */
export const DEPLOYMENT =
  process.env.VERCEL_DEPLOYMENT_ID ?? process.env.VERCEL_GIT_COMMIT_SHA ?? "local";

/**
 * Everything cached under the tags is out of date: the next request rebuilds it before answering
 * (expire 0), so nobody sees the old version after an admin saves.
 */
export function expireCachedContent() {
  for (const tag of Object.values(CACHE_TAGS)) {
    try {
      revalidateTag(tag, { expire: 0 });
    } catch {
      // Outside a request (scripts, unit tests): nothing is cached there.
    }
  }
}

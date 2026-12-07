import { cachedAccountsReady } from "@/lib/cached";

/**
 * GET /account/ready: whether accounts are switched on (their migration is applied). Public, and
 * served from the cache: the answer only changes when a release applies the migration.
 */
export async function GET() {
  return Response.json({ ready: await cachedAccountsReady() });
}

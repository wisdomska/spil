import { NextResponse } from "next/server";
import { cachedSettings } from "@/lib/cached";

/**
 * GET /notice: the notice admins show to every player (maintenance, events), or an empty text
 * when it is off. Built once and served from the cache; saving the notice in the admin console
 * rebuilds it on the next request (lib/cache-tags.ts), so players see a change at once.
 */
export async function GET() {
  const s = await cachedSettings();
  return NextResponse.json({ text: s.noticeOn ? s.notice.trim() : "" });
}

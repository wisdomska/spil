import { countryFromTimeZone } from "@/lib/game";

/**
 * Where this phone is, from its time zone (owner request 2026-12-07): the best-fit edition is
 * worked out on the phone, so the setup page needs no per-request server work. Read in the
 * browser only; anywhere it cannot be read counts as Global.
 */
export function deviceCountry(): string | null {
  try {
    return countryFromTimeZone(Intl.DateTimeFormat().resolvedOptions().timeZone);
  } catch {
    return null;
  }
}

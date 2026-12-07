import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { pageMetadata } from "@/lib/seo";
import { Suspense } from "react";
import { IntlScope } from "@/components/site/IntlScope";
import { SiteHeader } from "@/components/site/SiteHeader";
import { cachedLivePacks, cachedSettings } from "@/lib/cached";
import { CreateRoom, PickerSkeleton } from "./CreateRoom";

export async function generateMetadata(): Promise<Metadata> {
  const t = await getTranslations("meta");
  return pageMetadata({
    title: t("createTitle"),
    description: t("createDescription"),
    path: "/create",
  });
}

async function Picker() {
  // Packs and settings change only when an admin edits them: the page is built once and rebuilt
  // on the next visit after a change (lib/cache-tags.ts). Only the 13+ packs are rendered here;
  // older bands fetch theirs after the age screen (SPIL-02), so an under-18 player's page never
  // carries an adult pack.
  const [packs, settings] = await Promise.all([cachedLivePacks(13), cachedSettings()]);
  return (
    <IntlScope scope="create">
      <CreateRoom
        packs={packs}
        questionsPerGame={settings.questionsPerGame}
        ageLockHours={settings.ageLockHours}
        disabledModes={settings.disabledModes}
      />
    </IntlScope>
  );
}

export default async function CreatePage() {
  const t = await getTranslations("packs");
  return (
    <div className="flex min-h-[100dvh] flex-col">
      <SiteHeader back="/" />
      <Suspense fallback={<PickerSkeleton label={t("group")} />}>
        <Picker />
      </Suspense>
    </div>
  );
}

/// Imports a REVIEWED help-assistant FAQ file into the knowledge base.
///
///   npx tsx scripts/assistant-faq-import.ts <path-to-approved-faq.json>
///
/// Refuses (and writes nothing) when:
///   - any entry is not approved (approved: true + approvedByUserId), or the
///     file is otherwise invalid (see src/assistant/faq-import.ts);
///   - NODE_ENV=production, unless ALLOW_PRODUCTION_ASSISTANT_IMPORT=true;
///   - DATABASE_URL is not a local database, unless
///     ALLOW_REMOTE_ASSISTANT_IMPORT=true;
///   - a loyalty answer is approved but the loyalty program is not live.
/// Unapproved loyalty answers are left out and listed, never imported.
/// Existing intents with the same key are replaced (phrases included).
import { PrismaClient } from "@prisma/client";
import { readFileSync } from "node:fs";
import { isLocalDatabaseUrl } from "../prisma/seed-guard";
import { isLoyaltyIntent } from "../src/assistant/assistant-constants";
import { normalizeArabic } from "../src/assistant/engine/arabic";
import { validateFaqForImport } from "../src/assistant/faq-import";

async function main() {
  const path = process.argv[2];
  if (!path) throw new Error("Usage: tsx scripts/assistant-faq-import.ts <approved-faq.json>");
  const { errors, intents, held } = validateFaqForImport(JSON.parse(readFileSync(path, "utf8")));
  if (errors.length) {
    throw new Error(`Refusing to import: ${errors.length} problem(s).\n- ${errors.join("\n- ")}`);
  }
  if (process.env.NODE_ENV === "production" && process.env.ALLOW_PRODUCTION_ASSISTANT_IMPORT !== "true") {
    throw new Error("Refusing to import with NODE_ENV=production.");
  }
  if (!isLocalDatabaseUrl(process.env.DATABASE_URL) && process.env.ALLOW_REMOTE_ASSISTANT_IMPORT !== "true") {
    throw new Error("Refusing to import into a non-local database.");
  }

  const prisma = new PrismaClient();
  try {
    if (intents.some(isLoyaltyIntent)) {
      const program = await prisma.loyaltyProgram.findUnique({ where: { id: 1 } });
      if (!program?.isEnabled || program.referenceValueSyp === null) {
        throw new Error("Refusing to import loyalty answers: the loyalty program is not live.");
      }
    }
    const now = new Date();
    await prisma.$transaction(async (tx) => {
      for (const e of intents) {
        const data = {
          category: e.category,
          titleAr: e.titleAr.trim(),
          answerAr: e.answerAr.trim(),
          resolver: e.resolver,
          keywords: e.keywords ?? [],
          followUpKeys: e.followUpKeys ?? [],
          status: "APPROVED" as const,
          approvedByUserId: e.approvedByUserId!,
          approvedAt: now,
        };
        const intent = await tx.assistantIntent.upsert({
          where: { key: e.key },
          create: { key: e.key, ...data },
          update: data,
        });
        await tx.assistantPhrase.deleteMany({ where: { intentId: intent.id } });
        await tx.assistantPhrase.createMany({
          data: e.phrases.map((p) => ({ intentId: intent.id, textAr: p.trim(), normalized: normalizeArabic(p) })),
        });
      }
      // Remote databases need more than Prisma's default 5 seconds.
    }, { maxWait: 30_000, timeout: 120_000 });
    console.log(`Imported ${intents.length} approved intent(s).`);
    if (held.length) console.log(`Left out (loyalty, not approved): ${held.join(", ")}`);
  } finally {
    await prisma.$disconnect();
  }
}

main().catch((error) => {
  console.error((error as Error).message);
  process.exit(1);
});

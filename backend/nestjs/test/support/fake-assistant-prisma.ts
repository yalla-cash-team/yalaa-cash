import { Prisma } from "@prisma/client";
import { randomUUID } from "node:crypto";

/**
 * In-memory PrismaService stand-in for the assistant module: knowledge base
 * tables are writable; customer, purchase, store and offer data are
 * READ-ONLY (no write methods exist). `calls` records every model.method.
 */

type Row = Record<string, any>;

function whereMatch(row: Row, where: Row = {}): boolean {
  return Object.entries(where).every(([key, cond]) => {
    const value = row[key];
    if (cond !== null && typeof cond === "object" && !(cond instanceof Date) && !Array.isArray(cond)) {
      if ("in" in cond) return cond.in.includes(value);
      if ("not" in cond) return value !== cond.not;
      if ("lt" in cond) return value < cond.lt;
      if ("gte" in cond) return value >= cond.gte;
      return true;
    }
    return value === cond;
  });
}

const unique = () => new Prisma.PrismaClientKnownRequestError("Unique", { code: "P2002", clientVersion: "test" });

export function createFakeAssistantPrisma(seed: {
  users?: { id: string; role: string }[];
  customers?: { userId: string; governorateId: string }[];
  stores?: { id: string; name: string; category?: string; city?: string; governorateId: string; isActive?: boolean }[];
  offers?: { id: string; storeId: string; title: string; isActive?: boolean }[];
  purchases?: { customerId: string; amountSyp: bigint; createdAt: Date; storeId: string }[];
} = {}) {
  const calls: string[] = [];
  const intents: Row[] = [];
  const phrases: Row[] = [];
  const synonyms: Row[] = [];
  const logs: Row[] = [];
  const stores = (seed.stores ?? []).map((s) => ({ category: "مطعم", city: "دمشق", isActive: true, displayOrder: 0, ...s }));
  const offers = (seed.offers ?? []).map((o) => ({ isActive: true, discountLabel: null, displayOrder: 0, createdAt: new Date(), ...o }));

  const withPhrases = (intent: Row) => ({ ...intent, phrases: phrases.filter((p) => p.intentId === intent.id).map((p) => ({ ...p })) });

  const track = <T extends Record<string, (...args: any[]) => any>>(model: string, methods: T): T =>
    Object.fromEntries(
      Object.entries(methods).map(([name, fn]) => [
        name,
        jest.fn(async (...args: any[]) => {
          calls.push(`${model}.${name}`);
          return fn(...args);
        }),
      ]),
    ) as unknown as T;

  const fake: any = {
    calls,
    _intents: intents,
    _phrases: phrases,
    _synonyms: synonyms,
    _logs: logs,
    user: track("user", {
      findUnique: ({ where }: any) => {
        const u = (seed.users ?? []).find((x) => x.id === where.id);
        return u ? { id: u.id, role: u.role, isActive: true } : null;
      },
    }),
    assistantIntent: track("assistantIntent", {
      findMany: ({ where, include }: any = {}) => {
        const rows = intents.filter((i) => whereMatch(i, where)).sort((a, b) => a.displayOrder - b.displayOrder || a.key.localeCompare(b.key));
        return rows.map((r) => (include?.phrases ? withPhrases(r) : { ...r }));
      },
      findUnique: ({ where, include }: any) => {
        const row = intents.find((i) => i.id === where.id || (where.key && i.key === where.key));
        if (!row) return null;
        return include?.phrases ? withPhrases(row) : { ...row };
      },
      create: ({ data }: any) => {
        if (intents.some((i) => i.key === data.key)) throw unique();
        const { phrases: nested, ...rest } = data;
        const row = {
          id: randomUUID(),
          resolver: null,
          keywords: [],
          followUpKeys: [],
          displayOrder: 0,
          approvedByUserId: null,
          approvedAt: null,
          createdAt: new Date(),
          updatedAt: new Date(),
          ...rest,
        };
        intents.push(row);
        for (const p of nested?.create ?? []) phrases.push({ id: randomUUID(), intentId: row.id, createdAt: new Date(), ...p });
        return withPhrases(row);
      },
      update: ({ where, data }: any) => {
        const row = intents.find((i) => i.id === where.id);
        if (!row) throw new Prisma.PrismaClientKnownRequestError("nf", { code: "P2025", clientVersion: "test" });
        for (const [k, v] of Object.entries(data)) if (v !== undefined) row[k] = v;
        return withPhrases(row);
      },
    }),
    assistantPhrase: track("assistantPhrase", {
      deleteMany: ({ where }: any) => {
        const before = phrases.length;
        for (let i = phrases.length - 1; i >= 0; i--) if (phrases[i].intentId === where.intentId) phrases.splice(i, 1);
        return { count: before - phrases.length };
      },
      createMany: ({ data }: any) => {
        for (const p of data) phrases.push({ id: randomUUID(), createdAt: new Date(), ...p });
        return { count: data.length };
      },
    }),
    assistantSynonym: track("assistantSynonym", {
      findMany: () => synonyms.map((s) => ({ ...s })),
      findUnique: ({ where }: any) => synonyms.find((s) => s.id === where.id) ?? null,
      create: ({ data }: any) => {
        if (synonyms.some((s) => s.term === data.term)) throw unique();
        const row = { id: randomUUID(), createdAt: new Date(), ...data };
        synonyms.push(row);
        return row;
      },
      delete: ({ where }: any) => {
        const i = synonyms.findIndex((s) => s.id === where.id);
        return synonyms.splice(i, 1)[0];
      },
    }),
    assistantQueryLog: track("assistantQueryLog", {
      create: ({ data }: any) => {
        const row = { id: randomUUID(), helpful: null, createdAt: new Date(), ...data };
        logs.push(row);
        return { id: row.id };
      },
      updateMany: ({ where, data }: any) => {
        const rows = logs.filter((l) => whereMatch(l, where));
        rows.forEach((r) => Object.assign(r, data));
        return { count: rows.length };
      },
      deleteMany: ({ where }: any) => {
        const before = logs.length;
        for (let i = logs.length - 1; i >= 0; i--) if (whereMatch(logs[i], where)) logs.splice(i, 1);
        return { count: before - logs.length };
      },
      findMany: ({ where, take, select }: any) =>
        logs
          .filter((l) => whereMatch(l, where))
          .slice(0, take)
          .map((l) => (select ? Object.fromEntries(Object.keys(select).map((k) => [k, l[k]])) : { ...l })),
      groupBy: ({ by, where }: any) => {
        const key = by[0];
        const counts = new Map<unknown, number>();
        for (const l of logs.filter((x) => whereMatch(x, where))) counts.set(l[key], (counts.get(l[key]) ?? 0) + 1);
        return [...counts].map(([k, n]) => ({ [key]: k, _count: { _all: n } }));
      },
    }),
    // READ-ONLY data below.
    customerProfile: track("customerProfile", {
      findUnique: ({ where }: any) => (seed.customers ?? []).find((c) => c.userId === where.userId) ?? null,
    }),
    store: track("store", {
      findMany: ({ where, take }: any) =>
        stores
          .filter((s) => s.isActive && (!where.governorateId || s.governorateId === where.governorateId))
          .slice(0, take)
          .map(({ id, name, category, city }) => ({ id, name, category, city })),
    }),
    storeOffer: track("storeOffer", {
      findMany: ({ where, take }: any) =>
        offers
          .filter((o) => o.isActive && where.storeId.in.includes(o.storeId))
          .slice(0, take)
          .map((o) => ({ ...o, store: { name: stores.find((s) => s.id === o.storeId)!.name } })),
    }),
    loyaltyTransaction: track("loyaltyTransaction", {
      findFirst: ({ where }: any) => {
        const own = (seed.purchases ?? [])
          .filter((p) => p.customerId === where.customerId)
          .sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime())[0];
        return own ? { ...own, store: { name: stores.find((s) => s.id === own.storeId)?.name ?? "?" } } : null;
      },
    }),
    $transaction: jest.fn(async (fn: (tx: any) => Promise<unknown>): Promise<unknown> => fn(fake)),
  };
  return fake;
}

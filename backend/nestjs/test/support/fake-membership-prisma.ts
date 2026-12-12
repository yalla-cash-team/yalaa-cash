import { Prisma } from "@prisma/client";
import { randomUUID } from "node:crypto";

/**
 * In-memory PrismaService stand-in for the membership module. Only the calls
 * the module makes exist. Purchase data (loyaltyTransaction), customers and
 * stores are READ-ONLY here: they have no write methods at all, so any
 * attempted write fails loudly. `calls` records every model.method call.
 */

type Row = Record<string, any>;

function matches(row: Row, where: Row = {}): boolean {
  return Object.entries(where).every(([key, cond]) => {
    const value = row[key];
    if (cond !== null && typeof cond === "object" && !(cond instanceof Date)) {
      if ("in" in cond) return cond.in.includes(value);
      if ("gte" in cond && !(value >= cond.gte)) return false;
      if ("lte" in cond && !(value <= cond.lte)) return false;
      if ("gt" in cond && !(value > cond.gt)) return false;
      if ("lt" in cond && !(value < cond.lt)) return false;
      return true;
    }
    return value === cond;
  });
}

function compare(a: any, b: any): number {
  if (a === b) return 0;
  if (a === null || a === undefined) return -1;
  if (b === null || b === undefined) return 1;
  return a < b ? -1 : 1;
}

function order(rows: Row[], orderBy?: Row | Row[]): Row[] {
  if (!orderBy) return rows;
  const keys = (Array.isArray(orderBy) ? orderBy : [orderBy]).map((o) => Object.entries(o)[0]);
  return [...rows].sort((x, y) => {
    for (const [field, dir] of keys) {
      const c = compare(x[field], y[field]);
      if (c !== 0) return dir === "desc" ? -c : c;
    }
    return 0;
  });
}

function unique(key: string) {
  return new Prisma.PrismaClientKnownRequestError(`Unique constraint failed on ${key}`, {
    code: "P2002",
    clientVersion: "test",
  });
}

function notFound() {
  return new Prisma.PrismaClientKnownRequestError("Record not found", { code: "P2025", clientVersion: "test" });
}

class Table {
  rows: Row[] = [];
  constructor(
    private readonly pk: string,
    private readonly defaults: () => Row = () => ({}),
    private readonly uniques: string[] = [],
  ) {}

  insert(data: Row): Row {
    const row: Row = { ...this.defaults(), ...data };
    if (row[this.pk] === undefined) row[this.pk] = randomUUID();
    for (const key of [this.pk, ...this.uniques]) {
      if (row[key] !== undefined && row[key] !== null && this.rows.some((r) => r[key] === row[key])) throw unique(key);
    }
    this.rows.push(row);
    return { ...row };
  }

  find(where: Row): Row | undefined {
    return this.rows.find((r) => matches(r, where));
  }

  findMany(args: Row = {}): Row[] {
    let rows = order(this.rows.filter((r) => matches(r, args.where)), args.orderBy);
    if (args.take !== undefined) rows = rows.slice(0, args.take);
    return rows.map((r) => ({ ...r }));
  }

  update(where: Row, data: Row): Row {
    const row = this.find(where);
    if (!row) throw notFound();
    Object.assign(row, data, row.updatedAt !== undefined ? { updatedAt: new Date() } : {});
    return { ...row };
  }

  updateMany(where: Row, data: Row): { count: number } {
    const rows = this.rows.filter((r) => matches(r, where));
    rows.forEach((r) => Object.assign(r, data));
    return { count: rows.length };
  }

  delete(where: Row): Row {
    const row = this.find(where);
    if (!row) throw notFound();
    this.rows = this.rows.filter((r) => r !== row);
    return row;
  }
}

export interface FakePurchase {
  id?: string;
  customerId: string;
  storeId?: string;
  merchantAccountId?: string;
  amountSyp: bigint | number;
  createdAt: Date;
}

export const STORE_ID = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
export const MERCHANT_ID = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";

export function createFakeMembershipPrisma(seed: {
  customers?: { userId: string; name?: string }[];
  purchases?: FakePurchase[];
  users?: { id: string; role: string }[];
} = {}) {
  const calls: string[] = [];
  const now = () => new Date();

  const program = new Table("id", () => ({
    isEnabled: false,
    windowDays: 90,
    activityBlockDays: 7,
    eligibleAmountAboveSyp: 100n,
    referenceValueSyp: null,
    simulationValidityHours: 24,
    rulesVersion: 0,
    rulesFingerprint: null,
    activatedAt: null,
    updatedByUserId: null,
    createdAt: now(),
    updatedAt: now(),
  }));
  const levels = new Table("key", () => ({ createdAt: now(), updatedAt: now() }), ["rank"]);
  const benefits = new Table("id", () => ({ displayOrder: 0, isActive: true, createdAt: now(), updatedAt: now() }));
  const statuses = new Table("customerId");
  const history = new Table("id", () => ({ createdAt: now() }));
  const audit = new Table("id", () => ({ createdAt: now() }));
  const flags = new Table("id", () => ({ status: "OPEN", reviewNote: null, reviewedByUserId: null, reviewedAt: null, createdAt: now() }), ["dedupeKey"]);
  const syncState = new Table("id", () => ({
    purchaseCursorAt: null,
    sweepDate: null,
    sweepRulesVersion: null,
    sweepAfterCustomerId: null,
    sweepFailures: 0,
    sweepCompletedAt: null,
    updatedAt: now(),
  }));
  const starts = new Table("customerId", () => ({ recordedAt: now() }));
  const changes = new Table("id", () => ({
    status: "DRAFT",
    simulationId: null,
    simulationResult: null,
    simulatedAt: null,
    approvedByUserId: null,
    activatedAt: null,
    discardedAt: null,
    createdAt: now(),
    updatedAt: now(),
  }));

  const customers = (seed.customers ?? []).map((c) => ({ userId: c.userId, name: c.name ?? "Customer" }));
  const purchases = (seed.purchases ?? []).map((p) => ({
    id: p.id ?? randomUUID(),
    storeId: p.storeId ?? STORE_ID,
    merchantAccountId: p.merchantAccountId ?? MERCHANT_ID,
    customerId: p.customerId,
    amountSyp: BigInt(p.amountSyp),
    createdAt: p.createdAt,
  }));
  const frozenPurchases = JSON.stringify(purchases, (_k, v) => (typeof v === "bigint" ? v.toString() : v));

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

  const pick = (row: Row, select?: Row) => {
    if (!select) return row;
    const out: Row = {};
    for (const [key, value] of Object.entries(select)) {
      if (key === "store" && value) out.store = { id: row.storeId, name: "Test store" };
      else if (value) out[key] = row[key];
    }
    return out;
  };

  const fake = {
    calls,
    _program: program,
    _levels: levels,
    _benefits: benefits,
    _statuses: statuses,
    _history: history,
    _audit: audit,
    _flags: flags,
    _changes: changes,
    _syncState: syncState,
    _starts: starts,
    _customers: customers,
    _purchases: purchases,
    /** True when the purchase rows are byte-for-byte unchanged. */
    purchasesUnchanged: () =>
      JSON.stringify(purchases, (_k, v) => (typeof v === "bigint" ? v.toString() : v)) === frozenPurchases,

    user: track("user", {
      findUnique: ({ where }: any) => {
        const u = (seed.users ?? []).find((x) => x.id === where.id);
        return u ? { id: u.id, role: u.role, isActive: true } : null;
      },
    }),
    loyaltyProgram: track("loyaltyProgram", {
      findUnique: ({ where }: any) => {
        const row = program.find(where);
        return row ? { ...row } : null;
      },
      findUniqueOrThrow: ({ where }: any) => {
        const row = program.find(where);
        if (!row) throw notFound();
        return { ...row };
      },
      create: ({ data }: any) => program.insert(data),
      update: ({ where, data }: any) => program.update(where, data),
      updateMany: ({ where, data }: any) => program.updateMany(where, data),
    }),
    loyaltyLevel: track("loyaltyLevel", {
      findMany: (args: any) => levels.findMany(args),
      findUniqueOrThrow: ({ where }: any) => {
        const row = levels.find(where);
        if (!row) throw notFound();
        return { ...row };
      },
      createMany: ({ data, skipDuplicates }: any) => {
        let count = 0;
        for (const d of data) {
          try {
            levels.insert(d);
            count++;
          } catch (e) {
            if (!skipDuplicates) throw e;
          }
        }
        return { count };
      },
      update: ({ where, data }: any) => levels.update(where, data),
    }),
    loyaltyBenefit: track("loyaltyBenefit", {
      findMany: (args: any) => benefits.findMany(args).map((r) => pick(r, args?.select)),
      findUnique: ({ where }: any) => {
        const row = benefits.find(where);
        return row ? { ...row } : null;
      },
      create: ({ data }: any) => benefits.insert(data),
      update: ({ where, data }: any) => benefits.update(where, data),
      delete: ({ where }: any) => benefits.delete(where),
    }),
    customerLoyaltyStatus: track("customerLoyaltyStatus", {
      findUnique: ({ where }: any) => {
        const row = statuses.find(where);
        return row ? { ...row } : null;
      },
      create: ({ data }: any) => statuses.insert(data),
      updateMany: ({ where, data }: any) => statuses.updateMany(where, data),
      groupBy: ({ where }: any) => {
        const counts = new Map<string | null, number>();
        for (const row of statuses.findMany({ where })) counts.set(row.levelKey, (counts.get(row.levelKey) ?? 0) + 1);
        return [...counts].map(([levelKey, n]) => ({ levelKey, _count: { _all: n } }));
      },
    }),
    loyaltyLevelHistory: track("loyaltyLevelHistory", {
      create: ({ data }: any) => history.insert(data),
      findMany: (args: any) => history.findMany(args),
    }),
    loyaltyAuditLog: track("loyaltyAuditLog", {
      create: ({ data }: any) => audit.insert(JSON.parse(JSON.stringify(data))),
      findMany: (args: any) => audit.findMany(args),
    }),
    loyaltyFraudFlag: track("loyaltyFraudFlag", {
      findMany: (args: any) => flags.findMany(args),
      findUnique: ({ where }: any) => {
        const row = flags.find(where);
        return row ? { ...row } : null;
      },
      update: ({ where, data }: any) => flags.update(where, data),
      createMany: ({ data, skipDuplicates }: any) => {
        let count = 0;
        for (const d of data) {
          try {
            flags.insert(d);
            count++;
          } catch (e) {
            if (!skipDuplicates) throw e;
          }
        }
        return { count };
      },
    }),
    loyaltyRuleChange: track("loyaltyRuleChange", {
      create: ({ data }: any) => changes.insert(JSON.parse(JSON.stringify(data))),
      findUnique: ({ where }: any) => {
        const row = changes.find(where);
        return row ? { ...row } : null;
      },
      findMany: (args: any) => changes.findMany(args),
      update: ({ where, data }: any) => changes.update(where, data),
      updateMany: ({ where, data }: any) => changes.updateMany(where, data),
    }),
    loyaltySyncState: track("loyaltySyncState", {
      findUnique: ({ where }: any) => {
        const row = syncState.find(where);
        return row ? { ...row } : null;
      },
      findUniqueOrThrow: ({ where }: any) => {
        const row = syncState.find(where);
        if (!row) throw notFound();
        return { ...row };
      },
      create: ({ data }: any) => syncState.insert(data),
      update: ({ where, data }: any) => syncState.update(where, data),
    }),
    // Write-once: no update or delete methods on purpose.
    customerMembershipStart: track("customerMembershipStart", {
      findUnique: ({ where }: any) => {
        const row = starts.find(where);
        return row ? { ...row } : null;
      },
      findMany: (args: any) => starts.findMany(args).map((r) => pick(r, args?.select)),
      createMany: ({ data, skipDuplicates }: any) => {
        let count = 0;
        for (const d of data) {
          try {
            starts.insert(d);
            count++;
          } catch (e) {
            if (!skipDuplicates) throw e;
          }
        }
        return { count };
      },
    }),
    // READ-ONLY purchase / customer data: no write methods on purpose.
    loyaltyTransaction: track("loyaltyTransaction", {
      findMany: (args: any) => {
        let rows = order(purchases.filter((p) => matches(p, args.where)), args.orderBy);
        if (args.take !== undefined) rows = rows.slice(0, args.take);
        return rows.map((r) => pick({ ...r }, args.select));
      },
      findFirst: ({ where, orderBy, select }: any) => {
        const row = order(purchases.filter((p) => matches(p, where)), orderBy)[0];
        return row ? pick({ ...row }, select) : null;
      },
      groupBy: ({ where: { customer, ...where }, _min }: any) => {
        // `customer.membershipStart is null` = no stored start yet.
        const unstarted = customer?.membershipStart?.is === null;
        const rows = order(purchases.filter((p) => matches(p, where)), { createdAt: "asc" });
        return [...new Set(rows.map((p) => p.customerId))]
          .filter((customerId) => !unstarted || !starts.find({ customerId }))
          .map((customerId) => ({
            customerId,
            ...(_min ? { _min: { createdAt: rows.find((p) => p.customerId === customerId)!.createdAt } } : {}),
          }));
      },
    }),
    customerProfile: track("customerProfile", {
      findUnique: ({ where }: any) => customers.find((c) => c.userId === where.userId) ?? null,
      count: () => customers.length,
      findMany: (args: any) => {
        let rows = order(customers.filter((c) => matches(c, args.where)), args.orderBy);
        if (args.take !== undefined) rows = rows.slice(0, args.take);
        return rows.map((r) => pick({ ...r }, args.select));
      },
    }),
    $transaction: jest.fn(async (fn: (tx: any) => Promise<unknown>): Promise<unknown> => fn(self)),
  };
  const self: any = fake;
  return fake;
}

export type FakeMembershipPrisma = ReturnType<typeof createFakeMembershipPrisma>;

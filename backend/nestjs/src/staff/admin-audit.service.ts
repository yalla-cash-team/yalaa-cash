import { Injectable, Logger } from "@nestjs/common";
import { Prisma } from "@prisma/client";
import { PrismaService } from "../prisma/prisma.service";

export type AuditResult = "SUCCESS" | "FAILURE" | "DENIED";

export interface AuditEntry {
  actorUserId: string | null;
  actorName: string;
  actorRole: string;
  action: string;
  entityType?: string | null;
  entityId?: string | null;
  before?: unknown;
  after?: unknown;
  input?: unknown;
  reason?: string | null;
  result: AuditResult;
  statusCode?: number | null;
  method: string;
  path: string;
}

/// Keys whose values never reach the audit log.
const SECRET_KEY = /pass(word)?|secret|token|otp|code$|authorization|hash/i;
const MAX_JSON_CHARS = 20_000;
const MAX_DEPTH = 6;

/**
 * Removes secrets (passwords, tokens, codes) and binary data, converts
 * BigInt and Date values, and caps the size, so any request or response
 * can be stored as JSON safely.
 */
export function sanitizeForAudit(value: unknown, depth = 0): unknown {
  if (value === null || value === undefined) return null;
  if (typeof value === "bigint") return value.toString();
  if (value instanceof Date) return value.toISOString();
  if (Buffer.isBuffer(value)) return `[binary ${value.length} bytes]`;
  if (typeof value === "string") return value.length > 2000 ? `${value.slice(0, 2000)}…` : value;
  if (typeof value !== "object") return value;
  if (depth >= MAX_DEPTH) return "[…]";
  if (Array.isArray(value)) {
    const items = value.slice(0, 50).map((v) => sanitizeForAudit(v, depth + 1));
    return value.length > 50 ? [...items, `[+${value.length - 50} more]`] : items;
  }
  if (typeof (value as { pipe?: unknown }).pipe === "function") return "[stream]";
  const out: Record<string, unknown> = {};
  for (const [key, v] of Object.entries(value as Record<string, unknown>)) {
    out[key] = SECRET_KEY.test(key) ? "[redacted]" : sanitizeForAudit(v, depth + 1);
  }
  return out;
}

function toJson(value: unknown): Prisma.InputJsonValue | typeof Prisma.DbNull {
  if (value === undefined || value === null) return Prisma.DbNull;
  const clean = sanitizeForAudit(value);
  const text = JSON.stringify(clean);
  if (text.length > MAX_JSON_CHARS) {
    return { truncated: true, preview: text.slice(0, MAX_JSON_CHARS) };
  }
  return clean as Prisma.InputJsonValue;
}

/** Append-only writer and reader of the admin audit log. */
@Injectable()
export class AdminAuditService {
  private readonly logger = new Logger(AdminAuditService.name);

  constructor(private readonly prisma: PrismaService) {}

  /** Never throws: a failed audit write must not undo a completed action. */
  async record(entry: AuditEntry): Promise<void> {
    try {
      await this.prisma.adminAuditLog.create({
        data: {
          actorUserId: entry.actorUserId,
          actorName: entry.actorName.slice(0, 200),
          actorRole: entry.actorRole,
          action: entry.action.slice(0, 200),
          entityType: entry.entityType ?? null,
          entityId: entry.entityId ?? null,
          before: toJson(entry.before),
          after: toJson(entry.after),
          input: toJson(entry.input),
          reason: entry.reason?.slice(0, 1000) ?? null,
          result: entry.result,
          statusCode: entry.statusCode ?? null,
          method: entry.method,
          path: entry.path.slice(0, 500),
        },
      });
    } catch (error) {
      this.logger.error(
        `Audit write failed for ${entry.action}: ${error instanceof Error ? error.name : "unknown"}`,
      );
    }
  }

  async list(query: {
    actorUserId?: string;
    action?: string;
    entityType?: string;
    entityId?: string;
    result?: string;
    from?: Date;
    to?: Date;
    page: number;
    pageSize: number;
  }) {
    const where: Prisma.AdminAuditLogWhereInput = {
      ...(query.actorUserId ? { actorUserId: query.actorUserId } : {}),
      ...(query.action ? { action: { contains: query.action, mode: "insensitive" } } : {}),
      ...(query.entityType ? { entityType: query.entityType } : {}),
      ...(query.entityId ? { entityId: query.entityId } : {}),
      ...(query.result ? { result: query.result } : {}),
      ...(query.from || query.to
        ? { createdAt: { ...(query.from ? { gte: query.from } : {}), ...(query.to ? { lt: query.to } : {}) } }
        : {}),
    };
    const [total, rows] = await Promise.all([
      this.prisma.adminAuditLog.count({ where }),
      this.prisma.adminAuditLog.findMany({
        where,
        orderBy: [{ createdAt: "desc" }, { id: "desc" }],
        skip: (query.page - 1) * query.pageSize,
        take: query.pageSize,
      }),
    ]);
    return {
      total,
      page: query.page,
      pageSize: query.pageSize,
      items: rows.map((r) => ({ ...r, createdAt: r.createdAt.toISOString() })),
    };
  }
}

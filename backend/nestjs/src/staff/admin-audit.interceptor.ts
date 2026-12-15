import {
  CallHandler,
  ExecutionContext,
  HttpException,
  Injectable,
  NestInterceptor,
} from "@nestjs/common";
import { HTTP_CODE_METADATA } from "@nestjs/common/constants";
import { Reflector } from "@nestjs/core";
import { Observable, from, lastValueFrom } from "rxjs";
import { PrismaService } from "../prisma/prisma.service";
import { AdminAuditService } from "./admin-audit.service";
import { AdminRequest, isAdminRoute } from "./admin-permission.guard";
import { AUDITED_KEY, AuditSpec } from "./audited.decorator";

const MUTATING = new Set(["POST", "PUT", "PATCH", "DELETE"]);

/** Fields of a request body that explain why an admin did something. */
function reasonOf(body: unknown): string | null {
  if (!body || typeof body !== "object") return null;
  const b = body as Record<string, unknown>;
  for (const key of ["reason", "note", "reviewNote", "comment"]) {
    if (typeof b[key] === "string" && (b[key] as string).trim()) return (b[key] as string).trim();
  }
  return null;
}

function routeAction(method: string, path: string): string {
  // /admin/customers/<uuid>/points/grant -> POST customers/:id/points/grant
  const trimmed = path
    .replace(/^\/+/, "")
    .replace(/^admin\//, "")
    .replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi, ":id");
  return `${method} ${trimmed}`;
}

function entityFromParams(params: Record<string, string> | undefined) {
  const entries = Object.entries(params ?? {});
  if (!entries.length) return { entityType: null, entityId: null };
  const [key, value] = entries[0];
  return { entityType: key.replace(/Id$/, ""), entityId: value };
}

/**
 * Writes one audit entry for every admin change (POST/PUT/PATCH/DELETE on
 * an admin route) after it finishes, successful or not: actor, action,
 * entity, input without secrets, reason, result and status. Routes marked
 * @Audited also record the entity's state before and after the change.
 * Reads are not logged. Auditing never changes the response.
 */
@Injectable()
export class AdminAuditInterceptor implements NestInterceptor {
  constructor(
    private readonly reflector: Reflector,
    private readonly audit: AdminAuditService,
    private readonly prisma: PrismaService,
  ) {}

  intercept(context: ExecutionContext, next: CallHandler): Observable<unknown> {
    if (context.getType() !== "http" || !isAdminRoute(this.reflector, context)) {
      return next.handle();
    }
    const request = context.switchToHttp().getRequest<AdminRequest>();
    const spec = this.reflector.get<AuditSpec | undefined>(AUDITED_KEY, context.getHandler());
    if (!MUTATING.has(request.method) && !spec) return next.handle();
    const okStatus =
      this.reflector.get<number | undefined>(HTTP_CODE_METADATA, context.getHandler()) ??
      (request.method === "POST" ? 201 : 200);
    return from(this.run(request, spec, next, okStatus));
  }

  private async run(
    request: AdminRequest,
    spec: AuditSpec | undefined,
    next: CallHandler,
    okStatus: number,
  ) {
    const path = (request.originalUrl ?? request.url).split("?")[0];
    const fallback = entityFromParams(request.params);
    const body = request.body as Record<string, unknown> | undefined;
    const entityId = spec?.idParam
      ? (request.params?.[spec.idParam] ??
        (typeof body?.[spec.idParam] === "string" ? (body[spec.idParam] as string) : null))
      : fallback.entityId;
    const entityType = spec?.entityType ?? fallback.entityType;
    const snapshot = async () => {
      if (!spec?.snapshot) return undefined;
      try {
        return await spec.snapshot(this.prisma, entityId, body);
      } catch {
        return { unavailable: true };
      }
    };

    const before = await snapshot();
    const access = request.adminAccess;
    const base = {
      actorUserId: access?.userId ?? request.user?.id ?? null,
      actorName: access?.displayName ?? "مسؤول",
      actorRole: access?.staffRole ?? "SUPER_ADMIN",
      action: spec?.action ?? routeAction(request.method, path),
      entityType,
      entityId,
      input: body,
      reason: reasonOf(body),
      method: request.method,
      path,
    };
    try {
      const response = await lastValueFrom(next.handle(), { defaultValue: undefined });
      const after = spec?.snapshot ? await snapshot() : undefined;
      await this.audit.record({
        ...base,
        before,
        // Without a snapshot, the response itself is the "after" state.
        after: spec?.snapshot ? after : summarise(response),
        result: "SUCCESS",
        statusCode: okStatus,
      });
      return response;
    } catch (error) {
      await this.audit.record({
        ...base,
        before,
        after: null,
        result: "FAILURE",
        statusCode: error instanceof HttpException ? error.getStatus() : 500,
        reason: base.reason ?? (error instanceof HttpException ? error.message : null),
      });
      throw error;
    }
  }
}

/** Keeps small JSON responses; streams and files are described, not stored. */
function summarise(response: unknown): unknown {
  if (response === undefined || response === null) return null;
  if (typeof response !== "object") return response;
  if (typeof (response as { getStream?: unknown }).getStream === "function") return "[file]";
  return response;
}

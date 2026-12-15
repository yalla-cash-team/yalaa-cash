import {
  CanActivate,
  ExecutionContext,
  ForbiddenException,
  Injectable,
} from "@nestjs/common";
import { Reflector } from "@nestjs/core";
import { UserRole } from "@prisma/client";
import {
  ADMIN_PERMISSION_KEY,
  ANY_ADMIN,
  AdminPermission,
} from "../auth/admin-permissions";
import { ROLES_KEY } from "../auth/auth.constants";
import type { AuthenticatedUser } from "../auth/decorators/current-user.decorator";
import { AdminAccess, AdminAccessService } from "./admin-access.service";
import { AdminAuditService } from "./admin-audit.service";

export interface AdminRequest {
  user?: AuthenticatedUser;
  adminAccess?: AdminAccess;
  method: string;
  originalUrl?: string;
  url: string;
  params?: Record<string, string>;
  body?: unknown;
}

/** True when the route is restricted to the ADMIN role. */
export function isAdminRoute(reflector: Reflector, context: ExecutionContext): boolean {
  const roles = reflector.getAllAndOverride<UserRole[]>(ROLES_KEY, [
    context.getHandler(),
    context.getClass(),
  ]);
  return !!roles?.includes(UserRole.ADMIN);
}

/**
 * Server-side permission check for every admin route (runs after the JWT
 * and role guards). A route needs one of the permissions listed in its
 * @RequirePermission; a route without one is Super Admin only, so a
 * forgotten annotation fails closed. Refusals are written to the audit log.
 */
@Injectable()
export class AdminPermissionGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    private readonly access: AdminAccessService,
    private readonly audit: AdminAuditService,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    if (context.getType() !== "http") return true;
    if (!isAdminRoute(this.reflector, context)) return true;
    const request = context.switchToHttp().getRequest<AdminRequest>();
    if (request.user?.role !== UserRole.ADMIN) return true; // RolesGuard refused already

    const access = await this.access.resolve(request.user.id);
    request.adminAccess = access;
    const required =
      this.reflector.getAllAndOverride<string[]>(ADMIN_PERMISSION_KEY, [
        context.getHandler(),
        context.getClass(),
      ]) ?? [];

    if (access.staffRole === "SUPER_ADMIN") return true;
    if (required.includes(ANY_ADMIN)) return true;
    if (required.some((p) => access.permissions.includes(p as AdminPermission))) {
      return true;
    }

    await this.audit.record({
      actorUserId: access.userId,
      actorName: access.displayName,
      actorRole: access.staffRole,
      action: "permission.denied",
      entityType: null,
      entityId: null,
      input: { required: required.length ? required : ["SUPER_ADMIN"] },
      result: "DENIED",
      statusCode: 403,
      method: request.method,
      path: (request.originalUrl ?? request.url).split("?")[0],
    });
    throw new ForbiddenException("You do not have permission for this action.");
  }
}

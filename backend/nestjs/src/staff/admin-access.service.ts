import { Injectable } from "@nestjs/common";
import { UserRole } from "@prisma/client";
import {
  ADMIN_PERMISSIONS,
  AdminPermission,
  AdminRoleName,
  effectivePermissions,
} from "../auth/admin-permissions";
import { PrismaService } from "../prisma/prisma.service";

export interface AdminAccess {
  userId: string;
  displayName: string;
  email: string | null;
  staffRole: AdminRoleName;
  permissions: AdminPermission[];
  /// The platform owner: the oldest admin account. Always a Super Admin and
  /// can never be demoted, restricted or deactivated (lockout protection).
  isOwner: boolean;
}

/**
 * Works out what one admin may do. Admins without a staff profile (every
 * admin created before staff roles existed) are Super Admins, so the
 * existing team keeps exactly the access it had.
 */
@Injectable()
export class AdminAccessService {
  constructor(private readonly prisma: PrismaService) {}

  async ownerId(): Promise<string | null> {
    const owner = await this.prisma.user.findFirst({
      where: { role: UserRole.ADMIN },
      orderBy: [{ createdAt: "asc" }, { id: "asc" }],
      select: { id: true },
    });
    return owner?.id ?? null;
  }

  async resolve(userId: string): Promise<AdminAccess> {
    const [user, ownerId] = await Promise.all([
      this.prisma.user.findUnique({
        where: { id: userId },
        select: {
          email: true,
          adminProfile: {
            select: { displayName: true, staffRole: true, extraPermissions: true },
          },
        },
      }),
      this.ownerId(),
    ]);
    const profile = user?.adminProfile ?? null;
    const isOwner = ownerId === userId;
    const staffRole: AdminRoleName = isOwner
      ? "SUPER_ADMIN"
      : ((profile?.staffRole as AdminRoleName | undefined) ?? "SUPER_ADMIN");
    const permissions =
      staffRole === "SUPER_ADMIN"
        ? [...ADMIN_PERMISSIONS]
        : effectivePermissions(staffRole, profile?.extraPermissions ?? []);
    return {
      userId,
      displayName: profile?.displayName ?? user?.email ?? "مسؤول",
      email: user?.email ?? null,
      staffRole,
      permissions,
      isOwner,
    };
  }
}

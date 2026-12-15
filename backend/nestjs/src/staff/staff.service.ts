import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from "@nestjs/common";
import { AdminStaffRole, Prisma, UserRole } from "@prisma/client";
import {
  ADMIN_PERMISSIONS,
  ADMIN_ROLES,
  AdminRoleName,
  PERMISSION_LABELS,
  ROLE_LABELS,
  ROLE_PERMISSIONS,
  effectivePermissions,
} from "../auth/admin-permissions";
import { PasswordService } from "../auth/password.service";
import { PrismaService } from "../prisma/prisma.service";
import { AdminAccess, AdminAccessService } from "./admin-access.service";

export interface CreateStaffInput {
  email: string;
  password: string;
  displayName: string;
  staffRole: AdminRoleName;
  extraPermissions?: string[];
}

export interface UpdateStaffInput {
  displayName?: string;
  staffRole?: AdminRoleName;
  extraPermissions?: string[];
  isActive?: boolean;
}

/**
 * Admin team management (Super Admin only). Lockout protection:
 * - the owner (oldest admin) cannot be demoted, restricted or deactivated,
 *   and only the owner can change the owner's password;
 * - nobody can deactivate, demote or restrict their own account;
 * - the last active Super Admin cannot be demoted or deactivated.
 */
@Injectable()
export class StaffService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly access: AdminAccessService,
    private readonly passwords: PasswordService,
  ) {}

  catalog() {
    return {
      roles: ADMIN_ROLES.map((key) => ({
        key,
        label: ROLE_LABELS[key],
        permissions: [...ROLE_PERMISSIONS[key]],
      })),
      permissions: ADMIN_PERMISSIONS.map((key) => ({ key, label: PERMISSION_LABELS[key] })),
    };
  }

  me(access: AdminAccess) {
    return { ...access, roleLabel: ROLE_LABELS[access.staffRole] };
  }

  async list() {
    const [users, ownerId] = await Promise.all([
      this.prisma.user.findMany({
        where: { role: UserRole.ADMIN },
        orderBy: [{ createdAt: "asc" }, { id: "asc" }],
        select: {
          id: true,
          email: true,
          isActive: true,
          createdAt: true,
          adminProfile: { select: { displayName: true, staffRole: true, extraPermissions: true } },
        },
      }),
      this.access.ownerId(),
    ]);
    return users.map((u) => this.present(u, ownerId));
  }

  async create(actor: AdminAccess, input: CreateStaffInput) {
    this.assertSuperAdmin(actor);
    this.assertRole(input.staffRole);
    const extra = this.cleanPermissions(input.extraPermissions);
    const email = input.email.trim().toLowerCase();
    const passwordHash = await this.passwords.hash(input.password);
    try {
      const user = await this.prisma.user.create({
        data: {
          role: UserRole.ADMIN,
          email,
          passwordHash,
          adminProfile: {
            create: {
              displayName: input.displayName.trim(),
              staffRole: input.staffRole as AdminStaffRole,
              extraPermissions: extra,
            },
          },
        },
        select: this.staffSelect,
      });
      return this.present(user, await this.access.ownerId());
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2002") {
        throw new ConflictException("This email is already used by another account.");
      }
      throw error;
    }
  }

  async update(actor: AdminAccess, userId: string, input: UpdateStaffInput) {
    this.assertSuperAdmin(actor);
    const target = await this.findStaff(userId);
    const ownerId = await this.access.ownerId();
    const isOwner = target.id === ownerId;
    const changesAccess =
      input.staffRole !== undefined || input.extraPermissions !== undefined || input.isActive !== undefined;

    if (isOwner && changesAccess) {
      throw new ForbiddenException("The owner account is protected and always keeps full access.");
    }
    if (target.id === actor.userId && changesAccess) {
      throw new ForbiddenException("You cannot change your own role, permissions or status.");
    }
    if (input.staffRole !== undefined) this.assertRole(input.staffRole);

    const currentRole = (target.adminProfile?.staffRole ?? "SUPER_ADMIN") as AdminRoleName;
    const nextRole = input.staffRole ?? currentRole;
    const nextActive = input.isActive ?? target.isActive;
    const losesSuperAdmin =
      currentRole === "SUPER_ADMIN" && target.isActive && (nextRole !== "SUPER_ADMIN" || !nextActive);
    if (losesSuperAdmin && (await this.activeSuperAdmins()) <= 1) {
      throw new ConflictException("At least one active Super Admin must remain.");
    }

    const extra =
      input.extraPermissions !== undefined ? this.cleanPermissions(input.extraPermissions) : undefined;
    const displayName = input.displayName?.trim();
    await this.prisma.$transaction(async (tx) => {
      await tx.adminProfile.upsert({
        where: { userId },
        create: {
          userId,
          displayName: displayName || target.email || "مسؤول",
          staffRole: nextRole as AdminStaffRole,
          extraPermissions: extra ?? [],
        },
        update: {
          ...(displayName ? { displayName } : {}),
          ...(input.staffRole !== undefined ? { staffRole: input.staffRole as AdminStaffRole } : {}),
          ...(extra !== undefined ? { extraPermissions: extra } : {}),
        },
      });
      if (input.isActive !== undefined && input.isActive !== target.isActive) {
        await tx.user.update({ where: { id: userId }, data: { isActive: input.isActive } });
        // A deactivated admin is signed out everywhere at once.
        if (!input.isActive) {
          await tx.refreshToken.updateMany({
            where: { userId, revokedAt: null },
            data: { revokedAt: new Date() },
          });
        }
      }
    });
    const updated = await this.prisma.user.findUniqueOrThrow({
      where: { id: userId },
      select: this.staffSelect,
    });
    return this.present(updated, ownerId);
  }

  async resetPassword(actor: AdminAccess, userId: string, password: string) {
    const target = await this.findStaff(userId);
    const ownerId = await this.access.ownerId();
    if (target.id === ownerId && actor.userId !== ownerId) {
      throw new ForbiddenException("Only the owner can change the owner's password.");
    }
    if (actor.userId !== target.id) this.assertSuperAdmin(actor);
    const passwordHash = await this.passwords.hash(password);
    await this.prisma.$transaction([
      this.prisma.user.update({ where: { id: userId }, data: { passwordHash } }),
      this.prisma.refreshToken.updateMany({
        where: { userId, revokedAt: null },
        data: { revokedAt: new Date() },
      }),
    ]);
    return { success: true };
  }

  private readonly staffSelect = {
    id: true,
    email: true,
    isActive: true,
    createdAt: true,
    adminProfile: { select: { displayName: true, staffRole: true, extraPermissions: true } },
  } as const;

  private present(
    u: {
      id: string;
      email: string | null;
      isActive: boolean;
      createdAt: Date;
      adminProfile: { displayName: string; staffRole: AdminStaffRole; extraPermissions: string[] } | null;
    },
    ownerId: string | null,
  ) {
    const isOwner = u.id === ownerId;
    const staffRole = (isOwner ? "SUPER_ADMIN" : (u.adminProfile?.staffRole ?? "SUPER_ADMIN")) as AdminRoleName;
    return {
      id: u.id,
      email: u.email,
      displayName: u.adminProfile?.displayName ?? u.email ?? "مسؤول",
      staffRole,
      roleLabel: ROLE_LABELS[staffRole],
      extraPermissions: u.adminProfile?.extraPermissions ?? [],
      permissions:
        staffRole === "SUPER_ADMIN"
          ? [...ADMIN_PERMISSIONS]
          : effectivePermissions(staffRole, u.adminProfile?.extraPermissions ?? []),
      isActive: u.isActive,
      isOwner,
      createdAt: u.createdAt.toISOString(),
    };
  }

  private async findStaff(userId: string) {
    const target = await this.prisma.user.findFirst({
      where: { id: userId, role: UserRole.ADMIN },
      select: this.staffSelect,
    });
    if (!target) throw new NotFoundException("Staff member was not found.");
    return target;
  }

  /** Active admins whose role is Super Admin (no profile = Super Admin). */
  private async activeSuperAdmins(): Promise<number> {
    return this.prisma.user.count({
      where: {
        role: UserRole.ADMIN,
        isActive: true,
        OR: [{ adminProfile: null }, { adminProfile: { staffRole: AdminStaffRole.SUPER_ADMIN } }],
      },
    });
  }

  private assertSuperAdmin(actor: AdminAccess) {
    if (actor.staffRole !== "SUPER_ADMIN") {
      throw new ForbiddenException("Only a Super Admin can manage the admin team.");
    }
  }

  private assertRole(role: string) {
    if (!(ADMIN_ROLES as readonly string[]).includes(role)) {
      throw new BadRequestException("Unknown staff role.");
    }
  }

  private cleanPermissions(list: string[] | undefined): string[] {
    const known = new Set<string>(ADMIN_PERMISSIONS);
    const unknown = (list ?? []).filter((p) => !known.has(p));
    if (unknown.length) throw new BadRequestException(`Unknown permissions: ${unknown.join(", ")}`);
    return [...new Set(list ?? [])];
  }
}

import { SetMetadata } from "@nestjs/common";

/**
 * Administrator permissions. Enforced on the server by AdminPermissionGuard:
 * an admin route without @RequirePermission is restricted to Super Admin
 * (fail closed), so a forgotten annotation can never open a route to staff.
 */
export const ADMIN_PERMISSIONS = [
  "dashboard.view",
  "customers.view",
  "customers.notes",
  "customers.points",
  "customers.delete",
  "requests.view",
  "requests.manage",
  "stores.view",
  "stores.manage",
  "content.manage",
  "notifications.view",
  "notifications.send",
  "finance.view",
  "finance.settle",
  "finance.review",
  "settings.manage",
  "audit.view",
  "staff.manage",
] as const;

export type AdminPermission = (typeof ADMIN_PERMISSIONS)[number];

export const ADMIN_ROLES = [
  "SUPER_ADMIN",
  "FINANCE",
  "MARKETING",
  "SUPPORT",
  "STORE_MANAGER",
  "READ_ONLY",
] as const;

export type AdminRoleName = (typeof ADMIN_ROLES)[number];

/** Proposed role presets (Super Admin may add extra permissions per person). */
export const ROLE_PERMISSIONS: Record<AdminRoleName, readonly AdminPermission[]> = {
  SUPER_ADMIN: ADMIN_PERMISSIONS,
  FINANCE: [
    "dashboard.view", "customers.view", "customers.points", "requests.view", "requests.manage",
    "stores.view", "finance.view", "finance.settle", "finance.review", "audit.view",
  ],
  MARKETING: [
    "dashboard.view", "customers.view", "stores.view", "content.manage",
    "notifications.view", "notifications.send",
  ],
  SUPPORT: [
    "dashboard.view", "customers.view", "customers.notes", "customers.delete",
    "requests.view", "requests.manage", "stores.view", "notifications.view",
  ],
  STORE_MANAGER: ["dashboard.view", "stores.view", "stores.manage", "content.manage"],
  READ_ONLY: [
    "dashboard.view", "customers.view", "requests.view", "stores.view",
    "notifications.view", "finance.view",
  ],
};

export function effectivePermissions(role: string, extra: readonly string[] = []): AdminPermission[] {
  const base = ROLE_PERMISSIONS[role as AdminRoleName] ?? [];
  const known = new Set<string>(ADMIN_PERMISSIONS);
  return [...new Set([...base, ...extra.filter((p) => known.has(p))])] as AdminPermission[];
}

export const ADMIN_PERMISSION_KEY = "adminPermission";

/** Marker: the route is open to every active admin staff member. */
export const ANY_ADMIN = "any-admin";

/** The permission an admin route needs (any one of those listed). */
export const RequirePermission = (...permissions: AdminPermission[]) =>
  SetMetadata(ADMIN_PERMISSION_KEY, permissions);

/** Open to every admin staff member (own profile, reference lists). */
export const AnyAdmin = () => SetMetadata(ADMIN_PERMISSION_KEY, [ANY_ADMIN]);

/** Arabic labels shown in the Admin staff screens. */
export const PERMISSION_LABELS: Record<AdminPermission, string> = {
  "dashboard.view": "عرض لوحة المعلومات",
  "customers.view": "عرض العملاء",
  "customers.notes": "ملاحظات العملاء",
  "customers.points": "تعديل نقاط العملاء",
  "customers.delete": "حذف حسابات العملاء",
  "requests.view": "عرض الطلبات",
  "requests.manage": "معالجة الطلبات",
  "stores.view": "عرض المتاجر",
  "stores.manage": "إدارة المتاجر وحساباتها",
  "content.manage": "إدارة المحتوى والعروض",
  "notifications.view": "عرض الإشعارات والحملات",
  "notifications.send": "إرسال الإشعارات والحملات",
  "finance.view": "عرض التقارير المالية",
  "finance.settle": "تنفيذ التسويات",
  "finance.review": "مراجعة التنبيهات المالية",
  "settings.manage": "إعدادات المنصة",
  "audit.view": "عرض سجل التدقيق",
  "staff.manage": "إدارة فريق الإدارة والصلاحيات",
};

export const ROLE_LABELS: Record<AdminRoleName, string> = {
  SUPER_ADMIN: "مدير عام",
  FINANCE: "المالية",
  MARKETING: "التسويق",
  SUPPORT: "الدعم",
  STORE_MANAGER: "إدارة المتاجر",
  READ_ONLY: "قراءة فقط",
};

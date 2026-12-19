import {
  AuthMethod,
  Banner,
  City,
  BannerPlacement,
  CashRequestStatus,
  DigitalProduct,
  Governorate,
  LoyaltyTransaction,
  MerchantAccount,
  ProductRedemption,
  Store,
  User,
} from "@prisma/client";

type CustomerWithUser = {
  userId: string;
  name: string;
  governorate: string;
  governorateId: string | null;
  cityId?: string | null;
  contactPhone?: string | null;
  pointsBalance: bigint;
  createdAt: Date;
  user: Pick<User, "phone" | "authMethod">;
};

type TransactionWithStore = LoyaltyTransaction & {
  store?: Pick<Store, "name"> | null;
  customer?: { name: string } | null;
};

type ProductRedemptionWithDetails = ProductRedemption & {
  customer?: { name: string; user?: Pick<User, "phone"> | null } | null;
  product?: Pick<DigitalProduct, "name"> | null;
};

type CashRequestWithCustomer = {
  id: string;
  customerId: string;
  pointsRequested: bigint;
  cashValueSyp: bigint;
  status: CashRequestStatus;
  createdAt: Date;
  settledAt: Date | null;
  customer?: { name: string } | null;
};

type MerchantAccountWithStore = MerchantAccount & {
  user?: Pick<User, "email"> | null;
  store?: Pick<Store, "name"> | null;
  _count?: { devices: number };
};

export function toNumber(value: bigint | number): number {
  return typeof value === "bigint" ? Number(value) : value;
}

export function presentAuthMethod(value?: AuthMethod | null): string {
  return value?.toLowerCase() ?? "phone";
}

export function presentCustomer(customer: CustomerWithUser) {
  return {
    id: customer.userId,
    name: customer.name,
    phone: customer.user.phone,
    contactPhone: customer.contactPhone ?? null,
    authMethod: presentAuthMethod(customer.user.authMethod),
    governorate: customer.governorate,
    governorateId: customer.governorateId,
    cityId: customer.cityId ?? null,
    pointsBalance: toNumber(customer.pointsBalance),
    createdAt: customer.createdAt.toISOString(),
  };
}

/// What a merchant receives when scanning a customer's QR code: only what the
/// scan screen needs to confirm who is paying (name and governorate) plus the
/// account id that the invoice flow refers to. No phone number, email, sign-in
/// method, city, points balance or account date is sent.
///
/// `pointsBalance` and `createdAt` are neutral placeholders on purpose: Merchant
/// app versions already installed parse both fields as required and would fail
/// the scan if they were missing, and they never display them. They carry no
/// customer data. Remove them once no installed Merchant app needs them.
export const SCANNED_CUSTOMER_PLACEHOLDER_DATE = "1970-01-01T00:00:00.000Z";

export function presentScannedCustomer(customer: {
  userId: string;
  name: string;
  governorate: string;
}) {
  return {
    id: customer.userId,
    name: customer.name,
    governorate: customer.governorate,
    pointsBalance: 0,
    createdAt: SCANNED_CUSTOMER_PLACEHOLDER_DATE,
  };
}

export function presentGovernorate(governorate: Governorate) {
  return {
    id: governorate.id,
    nameAr: governorate.nameAr,
    isActive: governorate.isActive,
    displayOrder: governorate.displayOrder,
    createdAt: governorate.createdAt.toISOString(),
    updatedAt: governorate.updatedAt.toISOString(),
  };
}

export function presentBanner(banner: Banner) {
  return {
    id: banner.id,
    title: banner.title,
    subtitle: banner.subtitle,
    // An uploaded image takes precedence over the URL the admin entered.
    imageUrl:
      banner.imageVersion > 0
        ? `/banners/${banner.id}/image?v=${banner.imageVersion}`
        : banner.imageUrl,
    targetUrl: banner.targetUrl,
    placement: banner.placement.toLowerCase(),
    style: banner.style.toLowerCase(),
    isActive: banner.isActive,
    displayOrder: banner.displayOrder,
    startsAt: banner.startsAt?.toISOString() ?? null,
    endsAt: banner.endsAt?.toISOString() ?? null,
    governorateId: banner.governorateId,
    createdAt: banner.createdAt.toISOString(),
    updatedAt: banner.updatedAt.toISOString(),
  };
}

export function presentCity(city: City) {
  return {
    id: city.id,
    governorateId: city.governorateId,
    nameAr: city.nameAr,
    isActive: city.isActive,
    displayOrder: city.displayOrder,
    createdAt: city.createdAt.toISOString(),
    updatedAt: city.updatedAt.toISOString(),
  };
}

export function presentStore(store: Store) {
  return {
    id: store.id,
    name: store.name,
    category: store.category,
    city: store.city,
    commissionRate: Number(store.commissionRate),
    description: store.description,
    location: store.location,
    imageUrl: store.imageUrl,
    // Relative to the API base URL; null until an admin uploads a logo.
    logoUrl:
      store.logoVersion > 0
        ? `/stores/${store.id}/logo?v=${store.logoVersion}`
        : null,
    iconSeed: store.iconSeed,
    isActive: store.isActive,
    governorateId: store.governorateId,
    cityId: store.cityId ?? null,
    displayOrder: store.displayOrder ?? 0,
    // Both set or both null; older clients ignore these two fields.
    latitude: store.latitude ?? null,
    longitude: store.longitude ?? null,
    createdAt: store.createdAt.toISOString(),
  };
}

export function presentTransaction(transaction: TransactionWithStore) {
  return {
    id: transaction.id,
    storeId: transaction.storeId,
    storeName: transaction.store?.name ?? "",
    customerId: transaction.customerId,
    customerName: transaction.customer?.name ?? "",
    amountSyp: toNumber(transaction.amountSyp),
    commissionRateSnapshot: Number(transaction.commissionRateSnapshot),
    commissionAmountSyp: toNumber(transaction.commissionAmountSyp),
    platformRevenueSyp: toNumber(transaction.platformRevenueSyp),
    customerShareSyp: toNumber(transaction.customerShareSyp),
    pointValueSypSnapshot: Number(transaction.pointValueSypSnapshot),
    customerPointsEarned: toNumber(transaction.customerPointsEarned),
    createdAt: transaction.createdAt.toISOString(),
  };
}

export function presentDigitalProduct(product: DigitalProduct) {
  return {
    id: product.id,
    name: product.name,
    costInPoints: toNumber(product.costInPoints),
    // An uploaded image takes precedence over the legacy imageUrl text.
    imageUrl:
      product.imageVersion > 0
        ? `/digital-products/${product.id}/image?v=${product.imageVersion}`
        : product.imageUrl,
    iconSeed: product.iconSeed,
    requiresPhoneNumber: product.requiresPhoneNumber,
    isActive: product.isActive,
    createdAt: product.createdAt.toISOString(),
  };
}

export function presentCashRequest(request: CashRequestWithCustomer) {
  return {
    id: request.id,
    customerId: request.customerId,
    customerName: request.customer?.name,
    pointsRequested: toNumber(request.pointsRequested),
    cashValueSyp: toNumber(request.cashValueSyp),
    status: request.status.toLowerCase(),
    createdAt: request.createdAt.toISOString(),
    settledAt: request.settledAt?.toISOString() ?? null,
  };
}

export function presentProductRedemption(
  redemption: ProductRedemptionWithDetails,
) {
  return {
    id: redemption.id,
    customerId: redemption.customerId,
    customerName: redemption.customer?.name,
    customerPhone: redemption.customer?.user?.phone,
    productId: redemption.productId,
    productName: redemption.product?.name,
    pointsCostSnapshot: toNumber(redemption.pointsCostSnapshot),
    phoneNumber: redemption.phoneNumber,
    status: redemption.status.toLowerCase(),
    fulfilledAt: redemption.fulfilledAt?.toISOString() ?? null,
    createdAt: redemption.createdAt.toISOString(),
  };
}

export function presentMerchantAccount(account: MerchantAccountWithStore) {
  return {
    id: account.id,
    storeId: account.storeId,
    storeName: account.store?.name,
    email: account.user?.email,
    displayLabel: account.displayLabel,
    isActive: account.isActive,
    // Additive: older merchant apps ignore it. Accounts from before roles
    // are owners.
    role: (account.role ?? "OWNER").toLowerCase(),
    deviceCount: account._count?.devices ?? 0,
    createdAt: account.createdAt.toISOString(),
  };
}

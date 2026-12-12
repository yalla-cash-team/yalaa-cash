import type { Prisma } from "@prisma/client";
import { publiclyVisibleOfferWhere } from "../offers/offers.service";

/// Exactly the store columns customers may see on the map. An explicit select,
/// so the store's commission rate is never even read here.
export function mapStoreSelect(now: Date) {
  return {
    id: true,
    name: true,
    category: true,
    city: true,
    cityId: true,
    governorateId: true,
    location: true,
    description: true,
    imageUrl: true,
    iconSeed: true,
    logoVersion: true,
    latitude: true,
    longitude: true,
    // One aggregated count per store in the same query (no query per store).
    _count: { select: { offers: { where: publiclyVisibleOfferWhere(now) } } },
  } satisfies Prisma.StoreSelect;
}

export type MapStoreRow = Prisma.StoreGetPayload<{
  select: ReturnType<typeof mapStoreSelect>;
}>;

export function presentMapStore(store: MapStoreRow) {
  return {
    id: store.id,
    name: store.name,
    category: store.category,
    city: store.city,
    cityId: store.cityId,
    governorateId: store.governorateId,
    location: store.location,
    description: store.description,
    imageUrl: store.imageUrl,
    logoUrl:
      store.logoVersion > 0
        ? `/stores/${store.id}/logo?v=${store.logoVersion}`
        : null,
    iconSeed: store.iconSeed,
    latitude: store.latitude,
    longitude: store.longitude,
    activeOfferCount: store._count.offers,
  };
}

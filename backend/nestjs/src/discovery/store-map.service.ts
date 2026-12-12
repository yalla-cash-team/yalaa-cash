import { Injectable } from "@nestjs/common";
import { PrismaService } from "../prisma/prisma.service";
import { activeStoreWhere } from "../stores/stores.service";
import type { ListMapStoresDto } from "./dto/store-map.dto";
import { mapStoreSelect, presentMapStore } from "./map-store";

@Injectable()
export class StoreMapService {
  constructor(private readonly prisma: PrismaService) {}

  /// Active partner stores that belong to a city, with or without coordinates:
  /// the app pins the ones that have them and lists them all.
  async listStores(query: ListMapStoresDto, now = new Date()) {
    const stores = await this.prisma.store.findMany({
      where: { AND: [activeStoreWhere(query), { cityId: { not: null } }] },
      orderBy: [
        { city: "asc" },
        { displayOrder: "asc" },
        { name: "asc" },
        { id: "asc" },
      ],
      select: mapStoreSelect(now),
    });
    return { items: stores.map(presentMapStore) };
  }
}

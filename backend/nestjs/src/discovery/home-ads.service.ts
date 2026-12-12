import {
  BadRequestException,
  Injectable,
  NotFoundException,
} from "@nestjs/common";
import { HomeAdDestination, Prisma } from "@prisma/client";
import type { UploadOfferImageDto } from "../offers/dto/store-offer.dto";
import { offerStatus } from "../offers/offer-dates";
import { publiclyVisibleOfferWhere } from "../offers/offers.service";
import { PrismaService } from "../prisma/prisma.service";
import {
  DiscoverySettingsService,
  type DiscoverySettingsValues,
} from "./discovery-settings.service";
import type { CreateHomeAdDto, UpdateHomeAdDto } from "./dto/home-ad.dto";
import { decodeHomeAdImage } from "./home-ad-image";
import { mapStoreSelect, presentMapStore } from "./map-store";

const AD_NOT_FOUND = "Advertisement was not found.";

const HOME_AD_ORDER: Prisma.HomeAdOrderByWithRelationInput[] = [
  { displayOrder: "asc" },
  { createdAt: "desc" },
  { id: "asc" },
];

/// The single definition of "customers see this ad now": switched on, has an
/// image, targets this governorate, and leads somewhere that really exists.
/// An ad for an ended offer or a closed store disappears by itself.
export function publiclyVisibleHomeAdWhere(
  now: Date,
  options: { governorateId?: string; mapEnabled: boolean },
): Prisma.HomeAdWhereInput {
  return {
    isActive: true,
    image: { isNot: null },
    AND: [
      {
        OR: [
          { governorateId: null },
          ...(options.governorateId
            ? [{ governorateId: options.governorateId }]
            : []),
        ],
      },
      {
        OR: [
          { destination: HomeAdDestination.NONE },
          ...(options.mapEnabled
            ? [{ destination: HomeAdDestination.STORES_MAP }]
            : []),
          {
            destination: HomeAdDestination.STORE,
            store: { isActive: true, cityId: { not: null } },
          },
          {
            destination: HomeAdDestination.OFFER,
            offer: publiclyVisibleOfferWhere(now),
          },
        ],
      },
    ],
  };
}

const ADMIN_INCLUDE = {
  image: { select: { homeAdId: true } },
  store: { select: { id: true, name: true, isActive: true, cityId: true } },
  offer: {
    select: {
      id: true,
      title: true,
      isActive: true,
      startsAt: true,
      endsBefore: true,
      store: { select: { id: true, name: true, isActive: true } },
    },
  },
} satisfies Prisma.HomeAdInclude;

type AdminHomeAd = Prisma.HomeAdGetPayload<{ include: typeof ADMIN_INCLUDE }>;

interface Destination {
  destination: HomeAdDestination;
  storeId: string | null;
  offerId: string | null;
}

/// The secondary Home carousel. Nothing here reads or writes Banner.
@Injectable()
export class HomeAdsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: DiscoverySettingsService,
  ) {}

  // --------------------------------------------------------------- public

  async listPublic(governorateId?: string, now = new Date()) {
    const settings = await this.settings.current();
    if (!settings.homeAdsEnabled) return { items: [] };
    const store = { select: mapStoreSelect(now) };
    const ads = await this.prisma.homeAd.findMany({
      where: publiclyVisibleHomeAdWhere(now, {
        governorateId,
        mapEnabled: settings.mapEnabled,
      }),
      orderBy: HOME_AD_ORDER,
      include: { store, offer: { select: { id: true, store } } },
    });
    return {
      items: ads.map((ad) => {
        const target = ad.store ?? ad.offer?.store;
        return {
          id: ad.id,
          title: ad.title,
          imageUrl: imageUrlOf(ad),
          destination: ad.destination.toLowerCase(),
          // The store to open, for a store or an offer ad.
          store: target ? presentMapStore(target) : null,
          offerId: ad.offer?.id ?? null,
        };
      }),
    };
  }

  async getImage(adId: string) {
    const image = await this.prisma.homeAdImage.findUnique({
      where: { homeAdId: adId },
      select: { contentType: true, data: true },
    });
    if (!image) {
      throw new NotFoundException("Advertisement image was not found.");
    }
    return image;
  }

  // ---------------------------------------------------------------- admin

  async listForAdmin(now = new Date()) {
    const ads = await this.prisma.homeAd.findMany({
      orderBy: HOME_AD_ORDER,
      include: ADMIN_INCLUDE,
    });
    const settings = await this.settings.current();
    return { items: ads.map((ad) => presentAdminHomeAd(ad, settings, now)) };
  }

  async create(dto: CreateHomeAdDto, now = new Date()) {
    const destination = resolveDestination(dto, {
      destination: dto.destination,
      storeId: null,
      offerId: null,
    });
    await this.assertReachable(destination, now);
    await this.assertGovernorate(dto.governorateId);
    const ad = await this.withAdErrors(() =>
      this.prisma.homeAd.create({
        data: {
          title: dto.title,
          ...destination,
          governorateId: dto.governorateId ?? null,
          displayOrder: dto.displayOrder ?? 0,
        },
        include: ADMIN_INCLUDE,
      }),
    );
    return presentAdminHomeAd(ad, await this.settings.current(), now);
  }

  async update(adId: string, dto: UpdateHomeAdDto, now = new Date()) {
    const current = await this.prisma.homeAd.findUnique({
      where: { id: adId },
      include: ADMIN_INCLUDE,
    });
    if (!current) throw new NotFoundException(AD_NOT_FOUND);

    const destination = resolveDestination(dto, current);
    const changed =
      destination.destination !== current.destination ||
      destination.storeId !== current.storeId ||
      destination.offerId !== current.offerId;
    const activating = dto.isActive === true && !current.isActive;
    // A dead reference never blocks switching an ad off or renaming it, but a
    // new reference, and an ad being switched on, must lead somewhere real.
    if (changed || activating) await this.assertReachable(destination, now);
    if (activating && !current.image) {
      throw new BadRequestException(
        "Upload an image before activating the advertisement.",
      );
    }
    await this.assertGovernorate(dto.governorateId);
    const ad = await this.withAdErrors(() =>
      this.prisma.homeAd.update({
        where: { id: adId },
        data: {
          ...(changed ? destination : {}),
          ...(dto.title !== undefined ? { title: dto.title } : {}),
          ...(dto.governorateId !== undefined
            ? { governorateId: dto.governorateId }
            : {}),
          ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
          ...(dto.displayOrder !== undefined
            ? { displayOrder: dto.displayOrder }
            : {}),
        },
        include: ADMIN_INCLUDE,
      }),
    );
    return presentAdminHomeAd(ad, await this.settings.current(), now);
  }

  /// Deletes this one ad and its image. Stores, offers and banners are kept.
  async remove(adId: string) {
    await this.withAdErrors(() =>
      this.prisma.homeAd.delete({ where: { id: adId } }),
    );
    return { id: adId, deleted: true };
  }

  // Validates the image first, so nothing is written for an invalid file.
  async setImage(adId: string, dto: UploadOfferImageDto, now = new Date()) {
    const image = decodeHomeAdImage(dto.contentType, dto.dataBase64);
    const payload = { contentType: image.contentType, data: image.data };
    const ad = await this.withAdErrors(() =>
      this.prisma.homeAd.update({
        where: { id: adId },
        data: {
          imageVersion: { increment: 1 },
          image: { upsert: { create: payload, update: payload } },
        },
        include: ADMIN_INCLUDE,
      }),
    );
    return presentAdminHomeAd(ad, await this.settings.current(), now);
  }

  // -------------------------------------------------------------- helpers

  private async assertReachable(target: Destination, now: Date) {
    if (target.destination === HomeAdDestination.STORE) {
      const store = target.storeId
        ? await this.prisma.store.findUnique({
            where: { id: target.storeId },
            select: { isActive: true, cityId: true },
          })
        : null;
      if (!store?.isActive || !store.cityId) {
        throw new BadRequestException("Choose an active participating store.");
      }
    }
    if (target.destination === HomeAdDestination.OFFER) {
      const offer = target.offerId
        ? await this.prisma.storeOffer.findUnique({
            where: { id: target.offerId },
            select: {
              isActive: true,
              startsAt: true,
              endsBefore: true,
              store: { select: { isActive: true } },
            },
          })
        : null;
      // A scheduled offer is accepted: its ad appears when the offer starts.
      if (
        !offer?.store.isActive ||
        !["active", "scheduled"].includes(offerStatus(offer, now))
      ) {
        throw new BadRequestException(
          "Choose an existing offer that is active and has not ended.",
        );
      }
    }
  }

  private async assertGovernorate(id: string | null | undefined) {
    if (!id) return;
    const governorate = await this.prisma.governorate.findUnique({
      where: { id },
      select: { id: true },
    });
    if (!governorate) {
      throw new BadRequestException("Governorate was not found.");
    }
  }

  /// The ad, or the store/offer it points to, was deleted concurrently.
  private async withAdErrors<T>(operation: () => Promise<T>): Promise<T> {
    try {
      return await operation();
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError) {
        if (error.code === "P2025") throw new NotFoundException(AD_NOT_FOUND);
        if (error.code === "P2003") {
          throw new BadRequestException(
            "The chosen store or offer no longer exists.",
          );
        }
      }
      throw error;
    }
  }
}

/// Merges the request into [current]. A reference that does not belong to the
/// final destination is rejected when sent, and dropped when merely stored.
function resolveDestination(
  dto: Partial<Destination>,
  current: Destination,
): Destination {
  const destination = dto.destination ?? current.destination;
  const isStore = destination === HomeAdDestination.STORE;
  const isOffer = destination === HomeAdDestination.OFFER;
  if ((dto.storeId && !isStore) || (dto.offerId && !isOffer)) {
    throw new BadRequestException(
      "The chosen store or offer does not match the destination.",
    );
  }
  return {
    destination,
    storeId: isStore ? (dto.storeId ?? current.storeId) : null,
    offerId: isOffer ? (dto.offerId ?? current.offerId) : null,
  };
}

function imageUrlOf(ad: { id: string; imageVersion: number }) {
  return `/home-ads/${ad.id}/image?v=${ad.imageVersion}`;
}

/// Why customers do not see the ad right now, for the admin list. The same
/// conditions as publiclyVisibleHomeAdWhere, one by one.
function hiddenReason(
  ad: AdminHomeAd,
  settings: DiscoverySettingsValues,
  now: Date,
): string | null {
  if (!ad.isActive) return "inactive";
  if (!ad.image) return "no_image";
  if (
    ad.destination === HomeAdDestination.STORE &&
    (!ad.store?.isActive || !ad.store.cityId)
  ) {
    return "store_unavailable";
  }
  if (
    ad.destination === HomeAdDestination.OFFER &&
    (!ad.offer?.store.isActive || offerStatus(ad.offer, now) !== "active")
  ) {
    return "offer_unavailable";
  }
  if (ad.destination === HomeAdDestination.STORES_MAP && !settings.mapEnabled) {
    return "map_disabled";
  }
  return settings.homeAdsEnabled ? null : "carousel_disabled";
}

function presentAdminHomeAd(
  ad: AdminHomeAd,
  settings: DiscoverySettingsValues,
  now: Date,
) {
  return {
    id: ad.id,
    title: ad.title,
    destination: ad.destination.toLowerCase(),
    // For an offer ad: the offer's own store, so the editor can reopen it.
    storeId: ad.storeId ?? ad.offer?.store.id ?? null,
    storeName: ad.store?.name ?? ad.offer?.store.name ?? null,
    offerId: ad.offerId,
    offerTitle: ad.offer?.title ?? null,
    governorateId: ad.governorateId,
    imageUrl: ad.image ? imageUrlOf(ad) : null,
    isActive: ad.isActive,
    displayOrder: ad.displayOrder,
    hiddenReason: hiddenReason(ad, settings, now),
    createdAt: ad.createdAt.toISOString(),
    updatedAt: ad.updatedAt.toISOString(),
  };
}

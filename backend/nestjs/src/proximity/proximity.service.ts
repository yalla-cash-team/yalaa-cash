import {
  BadRequestException,
  Injectable,
  NotFoundException,
} from "@nestjs/common";
import { Prisma } from "@prisma/client";
import { DiscoverySettingsService } from "../discovery/discovery-settings.service";
import { decodeHomeAdImage } from "../discovery/home-ad-image";
import type { UploadOfferImageDto } from "../offers/dto/store-offer.dto";
import { offerStatus } from "../offers/offer-dates";
import { publiclyVisibleOfferWhere } from "../offers/offers.service";
import { PrismaService } from "../prisma/prisma.service";
import { DEFAULT_PROXIMITY_COMBINED } from "./combined-template";
import type {
  UpdateProximityBannerDto,
  UpdateProximityCombinedDto,
  UpdateStoreProximityAlertDto,
} from "./dto/proximity.dto";

const BANNER_ID = 1;
const COMBINED_ID = 1;
const STORE_NOT_FOUND = "Store was not found.";

/// What the Admin form starts with before anything was saved.
export const DEFAULT_PROXIMITY_BANNER = {
  isActive: false,
  title: "اجعل عروض المحلات تصلك أينما كنت",
  description:
    "فعّل الموقع والتنبيهات لتعرف العروض القريبة منك، حتى عندما يكون التطبيق مغلقاً.",
  buttonLabel: "فعّل الآن",
  imageVersion: 0,
};

/// The single definition of "this store may notify now": switched on by an
/// admin, an active store with a real position, and a text that is still true.
export function activeProximityAlertWhere(
  now: Date,
): Prisma.StoreProximityAlertWhereInput {
  return {
    isEnabled: true,
    store: {
      isActive: true,
      cityId: { not: null },
      latitude: { not: null },
      longitude: { not: null },
    },
    OR: [{ usesOffer: false }, { offer: publiclyVisibleOfferWhere(now) }],
  };
}

const ADMIN_STORE_SELECT = {
  id: true,
  isActive: true,
  cityId: true,
  latitude: true,
  longitude: true,
  proximityAlert: {
    include: {
      offer: {
        select: {
          title: true,
          isActive: true,
          startsAt: true,
          endsBefore: true,
        },
      },
    },
  },
} satisfies Prisma.StoreSelect;

type AdminStore = Prisma.StoreGetPayload<{ select: typeof ADMIN_STORE_SELECT }>;

/// Nearby-store notifications. The server only publishes what the phones may
/// show; it never sends these notifications and never receives a position.
@Injectable()
export class ProximityService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly settings: DiscoverySettingsService,
  ) {}

  // --------------------------------------------------------------- public

  /// The same answer for everybody, so asking for it reveals nothing about
  /// the customer. The nearby-stores switch is also the emergency stop.
  async publicConfig(now = new Date()) {
    const settings = await this.settings.current();
    if (!settings.mapEnabled) {
      return { enabled: false, banner: null, stores: [] };
    }
    const [banner, combined, alerts] = await Promise.all([
      this.prisma.proximityBanner.findUnique({
        where: { id: BANNER_ID },
        include: { image: { select: { bannerId: true } } },
      }),
      this.combinedText(),
      this.prisma.storeProximityAlert.findMany({
        where: activeProximityAlertWhere(now),
        orderBy: { storeId: "asc" },
        select: {
          title: true,
          body: true,
          offer: { select: { id: true, endsBefore: true } },
          store: {
            select: { id: true, name: true, latitude: true, longitude: true },
          },
        },
      }),
    ]);
    return {
      enabled: true,
      // The banner lives in the secondary carousel and follows its switch.
      banner:
        banner?.isActive && settings.homeAdsEnabled
          ? {
              title: banner.title,
              description: banner.description,
              buttonLabel: banner.buttonLabel,
              imageUrl: bannerImageUrl(banner),
            }
          : null,
      // Used when several stores are near at once. The phone fills in the
      // placeholders; without this field it uses the same default text.
      combined,
      stores: alerts.map(({ store, offer, ...content }) => ({
        storeId: store.id,
        storeName: store.name,
        latitude: store.latitude,
        longitude: store.longitude,
        title: content.title,
        body: content.body,
        offerId: offer?.id ?? null,
        // The phone stops using the text then, even without a connection.
        validUntil: offer?.endsBefore?.toISOString() ?? null,
      })),
    };
  }

  async getBannerImage() {
    const image = await this.prisma.proximityBannerImage.findUnique({
      where: { bannerId: BANNER_ID },
      select: { contentType: true, data: true },
    });
    if (!image) throw new NotFoundException("Banner image was not found.");
    return image;
  }

  // --------------------------------------------------------- admin: banner

  async adminBanner() {
    const [banner, settings] = await Promise.all([
      this.prisma.proximityBanner.findUnique({
        where: { id: BANNER_ID },
        include: { image: { select: { bannerId: true } } },
      }),
      this.settings.current(),
    ]);
    const content = banner ?? { ...DEFAULT_PROXIMITY_BANNER, image: null };
    return {
      isActive: content.isActive,
      title: content.title,
      description: content.description,
      buttonLabel: content.buttonLabel,
      imageUrl: bannerImageUrl(content),
      hiddenReason: !content.isActive
        ? "inactive"
        : !settings.mapEnabled
          ? "feature_disabled"
          : !settings.homeAdsEnabled
            ? "carousel_disabled"
            : null,
    };
  }

  async updateBanner(dto: UpdateProximityBannerDto) {
    const data = {
      isActive: dto.isActive,
      title: dto.title,
      description: dto.description,
      buttonLabel: dto.buttonLabel,
    };
    await this.prisma.proximityBanner.upsert({
      where: { id: BANNER_ID },
      create: { id: BANNER_ID, ...data },
      update: data,
    });
    return this.adminBanner();
  }

  /// Same image rules as the other pictures of this carousel. Before the
  /// first save the default text is stored with it, still switched off.
  async setBannerImage(dto: UploadOfferImageDto) {
    const { contentType, data } = decodeHomeAdImage(
      dto.contentType,
      dto.dataBase64,
    );
    const image = { contentType, data };
    await this.prisma.proximityBanner.upsert({
      where: { id: BANNER_ID },
      create: {
        id: BANNER_ID,
        ...DEFAULT_PROXIMITY_BANNER,
        imageVersion: 1,
        image: { create: image },
      },
      update: {
        imageVersion: { increment: 1 },
        image: { upsert: { create: image, update: image } },
      },
    });
    return this.adminBanner();
  }

  async removeBannerImage() {
    await this.prisma.proximityBannerImage.deleteMany({
      where: { bannerId: BANNER_ID },
    });
    return this.adminBanner();
  }

  // ------------------------------------------------ admin: several stores

  private async combinedText() {
    const saved = await this.prisma.proximityCombinedAlert.findUnique({
      where: { id: COMBINED_ID },
      select: { title: true, body: true },
    });
    return saved ?? { ...DEFAULT_PROXIMITY_COMBINED };
  }

  async adminCombined() {
    const saved = await this.prisma.proximityCombinedAlert.findUnique({
      where: { id: COMBINED_ID },
      select: { title: true, body: true },
    });
    return {
      ...(saved ?? DEFAULT_PROXIMITY_COMBINED),
      isDefault: saved === null,
      defaults: DEFAULT_PROXIMITY_COMBINED,
    };
  }

  async updateCombined(dto: UpdateProximityCombinedDto) {
    const data = { title: dto.title, body: dto.body };
    await this.prisma.proximityCombinedAlert.upsert({
      where: { id: COMBINED_ID },
      create: { id: COMBINED_ID, ...data },
      update: data,
    });
    return this.adminCombined();
  }

  async resetCombined() {
    await this.prisma.proximityCombinedAlert.deleteMany({
      where: { id: COMBINED_ID },
    });
    return this.adminCombined();
  }

  // --------------------------------------------------------- admin: stores

  async adminStoreAlert(storeId: string, now = new Date()) {
    const [store, settings] = await Promise.all([
      this.loadStore(storeId),
      this.settings.current(),
    ]);
    return presentAdminAlert(store, settings.mapEnabled, now);
  }

  async updateStoreAlert(
    storeId: string,
    dto: UpdateStoreProximityAlertDto,
    now = new Date(),
  ) {
    const store = await this.loadStore(storeId);
    const offerId = dto.offerId ?? null;
    if (dto.isEnabled) {
      if (!store.isActive || !store.cityId) {
        throw new BadRequestException("The store is not active.");
      }
      if (store.latitude === null || store.longitude === null) {
        throw new BadRequestException(
          "Enter the store's coordinates before enabling its notification.",
        );
      }
    }
    // An ended offer never blocks switching the alert off.
    if (
      offerId &&
      (dto.isEnabled || offerId !== store.proximityAlert?.offerId)
    ) {
      await this.assertOffer(storeId, offerId, now);
    }
    const data = {
      isEnabled: dto.isEnabled,
      title: dto.title,
      body: dto.body,
      usesOffer: offerId !== null,
      offerId,
    };
    try {
      await this.prisma.storeProximityAlert.upsert({
        where: { storeId },
        create: { storeId, ...data },
        update: data,
      });
    } catch (error) {
      if (
        error instanceof Prisma.PrismaClientKnownRequestError &&
        error.code === "P2003"
      ) {
        throw new BadRequestException("The chosen offer no longer exists.");
      }
      throw error;
    }
    return this.adminStoreAlert(storeId, now);
  }

  private async loadStore(storeId: string): Promise<AdminStore> {
    const store = await this.prisma.store.findUnique({
      where: { id: storeId },
      select: ADMIN_STORE_SELECT,
    });
    if (!store) throw new NotFoundException(STORE_NOT_FOUND);
    return store;
  }

  private async assertOffer(storeId: string, offerId: string, now: Date) {
    const offer = await this.prisma.storeOffer.findUnique({
      where: { id: offerId },
      select: {
        storeId: true,
        isActive: true,
        startsAt: true,
        endsBefore: true,
      },
    });
    // A scheduled offer is accepted: its alert starts with the offer.
    if (
      offer?.storeId !== storeId ||
      !["active", "scheduled"].includes(offerStatus(offer, now))
    ) {
      throw new BadRequestException(
        "Choose an offer of this store that is active and has not ended.",
      );
    }
  }
}

function bannerImageUrl(banner: { imageVersion: number; image: unknown }) {
  return banner.image
    ? `/proximity-alerts/banner/image?v=${banner.imageVersion}`
    : null;
}

/// hiddenReason: the conditions of activeProximityAlertWhere one by one, so
/// the admin sees why customers are not notified.
function presentAdminAlert(
  store: AdminStore,
  featureEnabled: boolean,
  now: Date,
) {
  const alert = store.proximityAlert;
  const offerVisible =
    !!alert?.offer && offerStatus(alert.offer, now) === "active";
  return {
    storeId: store.id,
    isEnabled: alert?.isEnabled ?? false,
    title: alert?.title ?? "",
    body: alert?.body ?? "",
    offerId: alert?.offerId ?? null,
    offerTitle: alert?.offer?.title ?? null,
    hiddenReason: !alert?.isEnabled
      ? "inactive"
      : !store.isActive || !store.cityId
        ? "store_unavailable"
        : store.latitude === null || store.longitude === null
          ? "no_coordinates"
          : alert.usesOffer && !offerVisible
            ? "offer_unavailable"
            : featureEnabled
              ? null
              : "feature_disabled",
  };
}

import { BadRequestException, Injectable } from "@nestjs/common";
import { ConfigService } from "@nestjs/config";
import { PrismaService } from "../prisma/prisma.service";
import type { UpdateDiscoverySettingsDto } from "./dto/store-map.dto";
import {
  assertTileUrlTemplate,
  needsApiKey,
  OPEN_STREET_MAP_ATTRIBUTION,
  resolveTileUrl,
} from "./tile-provider";

/// Used while the settings row does not exist: the map and its tiles are off.
export const DEFAULT_DISCOVERY_SETTINGS = {
  homeAdsEnabled: true,
  mapEnabled: false,
  tilesEnabled: false,
  tileUrlTemplate: null as string | null,
  tileAttribution: null as string | null,
  tileAttributionUrl: null as string | null,
  tileMaxZoom: 18,
};

export type DiscoverySettingsValues = typeof DEFAULT_DISCOVERY_SETTINGS;

@Injectable()
export class DiscoverySettingsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
  ) {}

  async current(): Promise<DiscoverySettingsValues> {
    const row = await this.prisma.discoverySettings.findUnique({
      where: { id: 1 },
    });
    return row ?? DEFAULT_DISCOVERY_SETTINGS;
  }

  /// What the customer app needs to draw the map. `tiles` is null whenever
  /// tiles are off or incomplete; the app then shows the store list.
  ///
  /// A provider that needs a key is reached through this API ([apiBaseUrl]),
  /// so the key never leaves the server.
  async publicMapSettings(apiBaseUrl: string) {
    const settings = await this.current();
    const upstream = this.upstreamTileUrl(settings);
    const urlTemplate =
      upstream && needsApiKey(settings.tileUrlTemplate)
        ? `${apiBaseUrl}/stores/map/tiles/{z}/{x}/{y}${
            settings.tileUrlTemplate!.includes("{r}") ? "{r}" : ""
          }.png`
        : upstream;
    return {
      enabled: settings.mapEnabled,
      tiles: urlTemplate
        ? {
            urlTemplate,
            maxZoom: settings.tileMaxZoom,
            attribution: [
              OPEN_STREET_MAP_ATTRIBUTION,
              {
                text: settings.tileAttribution,
                url: settings.tileAttributionUrl,
              },
            ],
          }
        : null,
    };
  }

  /// The provider's URL including the key: for server-side use only.
  upstreamTileUrl(settings: DiscoverySettingsValues): string | null {
    return settings.mapEnabled
      ? resolveTileUrl(settings, this.apiKey())
      : null;
  }

  /// The admin sees the template as stored and only WHETHER a key exists.
  async adminSettings() {
    return this.present(await this.current());
  }

  async update(dto: UpdateDiscoverySettingsDto) {
    const current = await this.current();
    const next: DiscoverySettingsValues = {
      homeAdsEnabled: dto.homeAdsEnabled ?? current.homeAdsEnabled,
      mapEnabled: dto.mapEnabled ?? current.mapEnabled,
      tilesEnabled: dto.tilesEnabled ?? current.tilesEnabled,
      tileUrlTemplate: pick(dto.tileUrlTemplate, current.tileUrlTemplate),
      tileAttribution: pick(dto.tileAttribution, current.tileAttribution),
      tileAttributionUrl: pick(
        dto.tileAttributionUrl,
        current.tileAttributionUrl,
      ),
      tileMaxZoom: dto.tileMaxZoom ?? current.tileMaxZoom,
    };
    if (next.tileUrlTemplate) assertTileUrlTemplate(next.tileUrlTemplate);
    if (
      next.tileAttributionUrl &&
      !/^https:\/\/\S+$/.test(next.tileAttributionUrl)
    ) {
      throw new BadRequestException(
        "The attribution link must start with https://.",
      );
    }
    if (next.tilesEnabled) {
      if (!next.tileUrlTemplate || !next.tileAttribution) {
        throw new BadRequestException(
          "Map tiles need a tile URL and the provider's attribution.",
        );
      }
      // Only blocks switching tiles ON: a key removed later must not lock the
      // other switches (without a key the app simply gets no tiles).
      if (
        !current.tilesEnabled &&
        needsApiKey(next.tileUrlTemplate) &&
        !this.apiKey()
      ) {
        throw new BadRequestException(
          "Set MAP_TILE_API_KEY on the server before enabling map tiles.",
        );
      }
    }
    const saved = await this.prisma.discoverySettings.upsert({
      where: { id: 1 },
      create: { id: 1, ...next },
      update: next,
    });
    return this.present(saved);
  }

  private present(settings: DiscoverySettingsValues) {
    return {
      homeAdsEnabled: settings.homeAdsEnabled,
      mapEnabled: settings.mapEnabled,
      tilesEnabled: settings.tilesEnabled,
      tileUrlTemplate: settings.tileUrlTemplate,
      tileAttribution: settings.tileAttribution,
      tileAttributionUrl: settings.tileAttributionUrl,
      tileMaxZoom: settings.tileMaxZoom,
      apiKeyConfigured: !!this.apiKey(),
    };
  }

  private apiKey(): string | undefined {
    return this.config.get<string>("MAP_TILE_API_KEY")?.trim() || undefined;
  }
}

/// undefined = unchanged; null or blank = cleared.
function pick(value: string | null | undefined, current: string | null) {
  return value === undefined ? current : value || null;
}

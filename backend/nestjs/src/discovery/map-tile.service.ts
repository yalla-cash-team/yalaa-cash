import {
  BadGatewayException,
  Injectable,
  Logger,
  NotFoundException,
} from "@nestjs/common";
import {
  DiscoverySettingsService,
  DiscoverySettingsValues,
} from "./discovery-settings.service";

export interface MapTile {
  contentType: string;
  cacheControl: string;
  data: Buffer;
}

const MIN_ZOOM = 5;
const SETTINGS_TTL_MS = 30_000;
const TIMEOUT_MS = 10_000;
const MAX_BYTES = 2_000_000;
/// Syria with a margin: the endpoint is public, so it only serves the area the
/// stores are in and cannot be used as a free world map.
const AREA = { west: 33, east: 45, south: 30, north: 39.5 };

/// Fetches map pictures for the app, so the provider's key stays here.
@Injectable()
export class MapTileService {
  private readonly logger = new Logger(MapTileService.name);
  private cached?: { at: number; value: DiscoverySettingsValues };

  constructor(private readonly settings: DiscoverySettingsService) {}

  async get(z: number, x: number, file: string): Promise<MapTile> {
    const name = /^(\d{1,7})(@2x)?\.png$/.exec(file);
    const settings = await this.current();
    const template = this.settings.upstreamTileUrl(settings);
    if (!name || !template) throw new NotFoundException("No such map tile.");
    const y = Number(name[1]);
    if (z < MIN_ZOOM || z > settings.tileMaxZoom || !inArea(z, x, y)) {
      throw new NotFoundException("No such map tile.");
    }
    const values: Record<string, string> = {
      z: `${z}`,
      x: `${x}`,
      y: `${y}`,
      r: name[2] ?? "",
    };
    const url = template.replace(/\{([zxyr])\}/g, (_, key) => values[key]);
    try {
      const response = await fetch(url, {
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
      const contentType = response.headers.get("content-type") ?? "";
      if (!response.ok || !/^image\/(png|jpeg|webp)\b/.test(contentType)) {
        await response.body?.cancel();
        throw new Error(`HTTP ${response.status}`);
      }
      const data = Buffer.from(await response.arrayBuffer());
      if (data.length > MAX_BYTES) throw new Error("tile too large");
      return {
        contentType,
        cacheControl:
          response.headers.get("cache-control") ?? "public, max-age=86400",
        data,
      };
    } catch (error) {
      // Never the URL: it carries the key.
      const reason = error instanceof Error ? error.message : "unknown";
      this.logger.warn(
        `Map tile failed: ${/^HTTP \d+$/.test(reason) ? reason : (error as Error)?.name}`,
      );
      throw new BadGatewayException("The map service did not answer.");
    }
  }

  /// One map screen asks for dozens of tiles: not one database read for each.
  private async current(): Promise<DiscoverySettingsValues> {
    if (!this.cached || Date.now() - this.cached.at > SETTINGS_TTL_MS) {
      this.cached = { at: Date.now(), value: await this.settings.current() };
    }
    return this.cached.value;
  }
}

function inArea(z: number, x: number, y: number): boolean {
  const n = 2 ** z;
  const lon = (value: number) => (value / n) * 360 - 180;
  const lat = (value: number) =>
    (Math.atan(Math.sinh(Math.PI * (1 - (2 * value) / n))) * 180) / Math.PI;
  return (
    x < n &&
    y < n &&
    lon(x + 1) > AREA.west &&
    lon(x) < AREA.east &&
    lat(y) > AREA.south &&
    lat(y + 1) < AREA.north
  );
}

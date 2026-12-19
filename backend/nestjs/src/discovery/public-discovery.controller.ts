import {
  Controller,
  Get,
  Param,
  ParseIntPipe,
  ParseUUIDPipe,
  Query,
  Req,
  Res,
} from "@nestjs/common";
import { ConfigService } from "@nestjs/config";
import { Throttle } from "@nestjs/throttler";
import type { Request, Response } from "express";
import { Public } from "../auth/decorators/public.decorator";
import { DiscoverySettingsService } from "./discovery-settings.service";
import { ListHomeAdsDto } from "./dto/home-ad.dto";
import { ListMapStoresDto } from "./dto/store-map.dto";
import { HomeAdsService } from "./home-ads.service";
import { MapTileService } from "./map-tile.service";
import { StoreMapService } from "./store-map.service";

/// Read-only customer endpoints. Public like the store list: nothing here
/// depends on the customer. Separate from StoresController, whose endpoints
/// keep their behaviour.
@Public()
@Controller()
export class PublicDiscoveryController {
  constructor(
    private readonly ads: HomeAdsService,
    private readonly map: StoreMapService,
    private readonly settings: DiscoverySettingsService,
    private readonly tiles: MapTileService,
    private readonly config: ConfigService,
  ) {}

  @Get("stores/map")
  stores(@Query() query: ListMapStoresDto) {
    return this.map.listStores(query);
  }

  @Get("stores/map/settings")
  mapSettings(@Req() req: Request) {
    // Render sets RENDER_EXTERNAL_URL itself; elsewhere use the caller's host.
    const base =
      this.config.get<string>("RENDER_EXTERNAL_URL") ||
      `${req.get("x-forwarded-proto")?.split(",")[0] ?? req.protocol}://${req.get("host")}`;
    return this.settings.publicMapSettings(base.replace(/\/+$/, ""));
  }

  // One map screen is dozens of pictures, and behind Render's proxy all
  // customers count as one address, so the general limit does not fit.
  @Get("stores/map/tiles/:z/:x/:file")
  @Throttle({ default: { limit: 3000, ttl: 60000 } })
  async tile(
    @Param("z", ParseIntPipe) z: number,
    @Param("x", ParseIntPipe) x: number,
    @Param("file") file: string,
    @Res() res: Response,
  ) {
    const tile = await this.tiles.get(z, x, file);
    res.setHeader("Content-Type", tile.contentType);
    res.setHeader("Cache-Control", tile.cacheControl);
    res.setHeader("Cross-Origin-Resource-Policy", "cross-origin");
    res.send(tile.data);
  }

  @Get("home-ads")
  homeAds(@Query() query: ListHomeAdsDto) {
    return this.ads.listPublic(query.governorateId);
  }

  // The version query parameter changes on every upload, so caching is safe.
  @Get("home-ads/:adId/image")
  async image(
    @Param("adId", ParseUUIDPipe) adId: string,
    @Res() res: Response,
  ) {
    const image = await this.ads.getImage(adId);
    res.setHeader("Content-Type", image.contentType);
    res.setHeader("Cache-Control", "public, max-age=86400");
    // Helmet defaults to same-origin; images are meant to load in other apps.
    res.setHeader("Cross-Origin-Resource-Policy", "cross-origin");
    res.send(Buffer.from(image.data));
  }
}

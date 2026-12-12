import {
  Controller,
  Get,
  Param,
  ParseUUIDPipe,
  Query,
  Res,
} from "@nestjs/common";
import type { Response } from "express";
import { Public } from "../auth/decorators/public.decorator";
import { DiscoverySettingsService } from "./discovery-settings.service";
import { ListHomeAdsDto } from "./dto/home-ad.dto";
import { ListMapStoresDto } from "./dto/store-map.dto";
import { HomeAdsService } from "./home-ads.service";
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
  ) {}

  @Get("stores/map")
  stores(@Query() query: ListMapStoresDto) {
    return this.map.listStores(query);
  }

  @Get("stores/map/settings")
  mapSettings() {
    return this.settings.publicMapSettings();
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

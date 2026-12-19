import { Module } from "@nestjs/common";
import { AdminDiscoveryController } from "./admin-discovery.controller";
import { DiscoverySettingsService } from "./discovery-settings.service";
import { HomeAdsService } from "./home-ads.service";
import { MapTileService } from "./map-tile.service";
import { PublicDiscoveryController } from "./public-discovery.controller";
import { StoreMapService } from "./store-map.service";

/// Nearby stores map and the secondary Home carousel.
@Module({
  controllers: [AdminDiscoveryController, PublicDiscoveryController],
  providers: [HomeAdsService, StoreMapService, DiscoverySettingsService, MapTileService],
  exports: [DiscoverySettingsService],
})
export class DiscoveryModule {}

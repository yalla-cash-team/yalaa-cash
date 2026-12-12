import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  HttpStatus,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
} from "@nestjs/common";
import { UserRole } from "@prisma/client";
import { Roles } from "../auth/decorators/roles.decorator";
import { UploadOfferImageDto } from "../offers/dto/store-offer.dto";
import { DiscoverySettingsService } from "./discovery-settings.service";
import { CreateHomeAdDto, UpdateHomeAdDto } from "./dto/home-ad.dto";
import { UpdateDiscoverySettingsDto } from "./dto/store-map.dto";
import { HomeAdsService } from "./home-ads.service";

/// Admin-only: secondary advertisements and the map/carousel settings.
@Roles(UserRole.ADMIN)
@Controller("admin")
export class AdminDiscoveryController {
  constructor(
    private readonly ads: HomeAdsService,
    private readonly settings: DiscoverySettingsService,
  ) {}

  @Get("home-ads")
  list() {
    return this.ads.listForAdmin();
  }

  @Post("home-ads")
  create(@Body() dto: CreateHomeAdDto) {
    return this.ads.create(dto);
  }

  @Patch("home-ads/:adId")
  update(
    @Param("adId", ParseUUIDPipe) adId: string,
    @Body() dto: UpdateHomeAdDto,
  ) {
    return this.ads.update(adId, dto);
  }

  @Delete("home-ads/:adId")
  remove(@Param("adId", ParseUUIDPipe) adId: string) {
    return this.ads.remove(adId);
  }

  @Post("home-ads/:adId/image")
  @HttpCode(HttpStatus.OK)
  setImage(
    @Param("adId", ParseUUIDPipe) adId: string,
    @Body() dto: UploadOfferImageDto,
  ) {
    return this.ads.setImage(adId, dto);
  }

  @Get("discovery-settings")
  getSettings() {
    return this.settings.adminSettings();
  }

  @Patch("discovery-settings")
  updateSettings(@Body() dto: UpdateDiscoverySettingsDto) {
    return this.settings.update(dto);
  }
}

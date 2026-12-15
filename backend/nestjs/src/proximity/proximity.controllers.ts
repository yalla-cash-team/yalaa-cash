import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  HttpStatus,
  Param,
  ParseUUIDPipe,
  Post,
  Put,
  Res,
} from "@nestjs/common";
import { UserRole } from "@prisma/client";
import type { Response } from "express";
import { Public } from "../auth/decorators/public.decorator";
import { Roles } from "../auth/decorators/roles.decorator";
import { UploadOfferImageDto } from "../offers/dto/store-offer.dto";
import {
  UpdateProximityBannerDto,
  UpdateProximityCombinedDto,
  UpdateStoreProximityAlertDto,
} from "./dto/proximity.dto";
import { ProximityService } from "./proximity.service";
import { RequirePermission } from "../auth/admin-permissions";

/// Public and without parameters: the request carries no account and no
/// position.
@Public()
@Controller("proximity-alerts")
export class PublicProximityController {
  constructor(private readonly proximity: ProximityService) {}

  @Get()
  config() {
    return this.proximity.publicConfig();
  }

  // The version query parameter changes on every upload, so caching is safe.
  @Get("banner/image")
  async image(@Res() res: Response) {
    const image = await this.proximity.getBannerImage();
    res.setHeader("Content-Type", image.contentType);
    res.setHeader("Cache-Control", "public, max-age=86400");
    // Helmet defaults to same-origin; images are meant to load in other apps.
    res.setHeader("Cross-Origin-Resource-Policy", "cross-origin");
    res.send(Buffer.from(image.data));
  }
}

/// Administrators only. Merchants have no endpoint for these notifications.
@Roles(UserRole.ADMIN)
@Controller("admin")
export class AdminProximityController {
  constructor(private readonly proximity: ProximityService) {}

  @RequirePermission("notifications.view", "content.manage")
  @Get("proximity-banner")
  banner() {
    return this.proximity.adminBanner();
  }

  @RequirePermission("notifications.send")
  @Put("proximity-banner")
  updateBanner(@Body() dto: UpdateProximityBannerDto) {
    return this.proximity.updateBanner(dto);
  }

  @RequirePermission("notifications.send")
  @Post("proximity-banner/image")
  @HttpCode(HttpStatus.OK)
  setImage(@Body() dto: UploadOfferImageDto) {
    return this.proximity.setBannerImage(dto);
  }

  @RequirePermission("notifications.send")
  @Delete("proximity-banner/image")
  removeImage() {
    return this.proximity.removeBannerImage();
  }

  @RequirePermission("notifications.view")
  @Get("proximity-combined")
  combined() {
    return this.proximity.adminCombined();
  }

  @RequirePermission("notifications.send")
  @Put("proximity-combined")
  updateCombined(@Body() dto: UpdateProximityCombinedDto) {
    return this.proximity.updateCombined(dto);
  }

  /// Back to the built-in text.
  @RequirePermission("notifications.send")
  @Delete("proximity-combined")
  resetCombined() {
    return this.proximity.resetCombined();
  }

  @RequirePermission("notifications.view")
  @Get("stores/:storeId/proximity-alert")
  storeAlert(@Param("storeId", ParseUUIDPipe) storeId: string) {
    return this.proximity.adminStoreAlert(storeId);
  }

  @RequirePermission("notifications.send")
  @Put("stores/:storeId/proximity-alert")
  updateStoreAlert(
    @Param("storeId", ParseUUIDPipe) storeId: string,
    @Body() dto: UpdateStoreProximityAlertDto,
  ) {
    return this.proximity.updateStoreAlert(storeId, dto);
  }
}

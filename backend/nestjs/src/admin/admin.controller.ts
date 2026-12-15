import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  Patch,
  Post,
  Put,
  Query,
} from "@nestjs/common";
import { UserRole } from "@prisma/client";
import { CurrentUser } from "../auth/decorators/current-user.decorator";
import type { AuthenticatedUser } from "../auth/decorators/current-user.decorator";
import { Roles } from "../auth/decorators/roles.decorator";
import { NotificationBroadcastService } from "../notifications/notification-broadcast.service";
import { MerchantTeamService } from "../merchant/merchant-team.service";
import { AdminService } from "./admin.service";
import {
  AdjustCustomerPointsDto,
  AdminListCashRequestsDto,
  AdminListProductRedemptionsDto,
  AdminListTransactionsDto,
  CreateBannerDto,
  CreateCityDto,
  CreateDigitalProductDto,
  CreateGovernorateDto,
  CreateMerchantAccountDto,
  CreateStoreDto,
  ResolveCashRequestDto,
  ResolveProductRedemptionDto,
  SendNotificationDto,
  UpdateMinCashWithdrawalDto,
  UpdateShareRewardDto,
  UpdateStoreLogoDto,
  MonthlySettlementDto,
  SettleStoreDto,
  SettlementQueryDto,
  UpdateBannerDto,
  UpdateCityDto,
  UpdateDigitalProductDto,
  UpdateGovernorateDto,
  UpdatePointSettingsDto,
  UpdateStoreDto,
} from "./dto/admin.dto";
import { AnyAdmin, RequirePermission } from "../auth/admin-permissions";
import { Audited, AuditSnapshots } from "../staff/audited.decorator";

@Roles(UserRole.ADMIN)
@Controller("admin")
export class AdminController {
  constructor(
    private readonly admin: AdminService,
    private readonly broadcasts: NotificationBroadcastService,
    private readonly merchantTeams: MerchantTeamService,
  ) {}

  @RequirePermission("dashboard.view")
  @Get("overview")
  overview() {
    return this.admin.overview();
  }

  @RequirePermission("customers.view")
  @Get("customers")
  listCustomers() {
    return this.admin.listCustomers();
  }

  @RequirePermission("finance.view", "customers.view", "dashboard.view")
  @Get("transactions")
  listRecentTransactions(@Query() query: AdminListTransactionsDto) {
    return this.admin.listRecentTransactions(query.limit ?? 8);
  }

  @RequirePermission("customers.points")
  @Audited({ action: "points.grant", entityType: "customer", idParam: "customerId", snapshot: AuditSnapshots.customerPoints })
  @Post("customers/:customerId/points/grant")
  grantPoints(
    @CurrentUser() user: AuthenticatedUser,
    @Param("customerId") customerId: string,
    @Body() dto: AdjustCustomerPointsDto,
  ) {
    return this.admin.grantPoints(user.id, customerId, dto);
  }

  @RequirePermission("customers.points")
  @Audited({ action: "points.deduct", entityType: "customer", idParam: "customerId", snapshot: AuditSnapshots.customerPoints })
  @Post("customers/:customerId/points/deduct")
  deductPoints(
    @CurrentUser() user: AuthenticatedUser,
    @Param("customerId") customerId: string,
    @Body() dto: AdjustCustomerPointsDto,
  ) {
    return this.admin.deductPoints(user.id, customerId, dto);
  }

  @RequirePermission("requests.view")
  @Get("cash-requests")
  listCashRequests(@Query() query: AdminListCashRequestsDto) {
    return this.admin.listCashRequests(query);
  }

  @RequirePermission("requests.manage")
  @Audited({ action: "cash-request.resolve", entityType: "cash-request", idParam: "requestId", snapshot: AuditSnapshots.cashRequest })
  @Post("cash-requests/:requestId/resolve")
  resolveCashRequest(
    @CurrentUser() user: AuthenticatedUser,
    @Param("requestId") requestId: string,
    @Body() dto: ResolveCashRequestDto,
  ) {
    return this.admin.resolveCashRequest(user.id, requestId, dto.approve);
  }

  @RequirePermission("requests.view")
  @Get("product-redemptions")
  listProductRedemptions(@Query() query: AdminListProductRedemptionsDto) {
    return this.admin.listProductRedemptions(query);
  }

  @RequirePermission("requests.manage")
  @Audited({ action: "product-redemption.resolve", entityType: "product-redemption", idParam: "redemptionId", snapshot: AuditSnapshots.productRedemption })
  @Post("product-redemptions/:redemptionId/resolve")
  resolveProductRedemption(
    @Param("redemptionId") redemptionId: string,
    @Body() dto: ResolveProductRedemptionDto,
  ) {
    return this.admin.resolveProductRedemption(redemptionId, dto);
  }

  // Broadcasts to every customer device. Admin-only via class-level @Roles.
  @RequirePermission("notifications.send")
  @Audited({ action: "notification.broadcast", entityType: "campaign" })
  @Post("notifications")
  sendNotification(
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: SendNotificationDto,
  ) {
    return this.broadcasts.send(user.id, dto);
  }

  @RequirePermission("notifications.view")
  @Get("notifications")
  listNotifications() {
    return this.broadcasts.list();
  }

  @RequirePermission("stores.view", "finance.view", "customers.view", "notifications.view", "content.manage")
  @Get("stores")
  listStores() {
    return this.admin.listStores();
  }

  @AnyAdmin()
  @Get("governorates")
  listGovernorates() {
    return this.admin.listGovernorates();
  }

  @AnyAdmin()
  @Get("cities")
  listCities(@Query("governorateId") governorateId?: string) {
    return this.admin.listCities(governorateId);
  }

  @RequirePermission("settings.manage")
  @Post("cities")
  createCity(@Body() dto: CreateCityDto) {
    return this.admin.createCity(dto);
  }

  @RequirePermission("settings.manage")
  @Patch("cities/:cityId")
  updateCity(@Param("cityId") cityId: string, @Body() dto: UpdateCityDto) {
    return this.admin.updateCity(cityId, dto);
  }

  @RequirePermission("content.manage")
  @Get("banners")
  listBanners(@Query("placement") placement?: string) {
    return this.admin.listBanners(placement);
  }

  @RequirePermission("content.manage")
  @Post("banners")
  createBanner(@Body() dto: CreateBannerDto) {
    return this.admin.createBanner(dto);
  }

  @RequirePermission("content.manage")
  @Patch("banners/:bannerId")
  updateBanner(
    @Param("bannerId") bannerId: string,
    @Body() dto: UpdateBannerDto,
  ) {
    return this.admin.updateBanner(bannerId, dto);
  }

  // Admin-only (class-level @Roles(ADMIN)); the file is validated in the service.
  @RequirePermission("content.manage")
  @Put("banners/:bannerId/image")
  setBannerImage(
    @Param("bannerId") bannerId: string,
    @Body() dto: UpdateStoreLogoDto,
  ) {
    return this.admin.setBannerImage(bannerId, dto);
  }

  @RequirePermission("content.manage")
  @Delete("banners/:bannerId/image")
  removeBannerImage(@Param("bannerId") bannerId: string) {
    return this.admin.removeBannerImage(bannerId);
  }

  @RequirePermission("content.manage")
  @Delete("banners/:bannerId")
  deleteBanner(@Param("bannerId") bannerId: string) {
    return this.admin.deleteBanner(bannerId);
  }

  @RequirePermission("settings.manage")
  @Post("governorates")
  createGovernorate(@Body() dto: CreateGovernorateDto) {
    return this.admin.createGovernorate(dto);
  }

  @RequirePermission("settings.manage")
  @Patch("governorates/:governorateId")
  updateGovernorate(
    @Param("governorateId") governorateId: string,
    @Body() dto: UpdateGovernorateDto,
  ) {
    return this.admin.updateGovernorate(governorateId, dto);
  }

  @RequirePermission("stores.manage")
  @Post("stores")
  createStore(@Body() dto: CreateStoreDto) {
    return this.admin.createStore(dto);
  }

  @RequirePermission("stores.manage")
  @Audited({ action: "store.update", entityType: "store", idParam: "storeId", snapshot: AuditSnapshots.store })
  @Patch("stores/:storeId")
  updateStore(@Param("storeId") storeId: string, @Body() dto: UpdateStoreDto) {
    return this.admin.updateStore(storeId, dto);
  }

  // Admin-only (class-level @Roles(ADMIN)); the file is validated in the service.
  @RequirePermission("stores.manage")
  @Put("stores/:storeId/logo")
  setStoreLogo(
    @Param("storeId") storeId: string,
    @Body() dto: UpdateStoreLogoDto,
  ) {
    return this.admin.setStoreLogo(storeId, dto);
  }

  @RequirePermission("stores.manage")
  @Delete("stores/:storeId/logo")
  removeStoreLogo(@Param("storeId") storeId: string) {
    return this.admin.removeStoreLogo(storeId);
  }

  // Soft delete only: deactivates the store (and its merchant accounts),
  // never physically deletes the row or any historical data. See
  // AdminService.deleteStore().
  @RequirePermission("stores.manage")
  @Audited({ action: "store.delete", entityType: "store", idParam: "storeId", snapshot: AuditSnapshots.store })
  @Delete("stores/:storeId")
  deleteStore(@Param("storeId") storeId: string) {
    return this.admin.deleteStore(storeId);
  }

  @RequirePermission("content.manage", "requests.view")
  @Get("products")
  listProducts() {
    return this.admin.listProducts();
  }

  @RequirePermission("content.manage")
  @Post("products")
  createProduct(@Body() dto: CreateDigitalProductDto) {
    return this.admin.createProduct(dto);
  }

  // Admin-only (class-level @Roles(ADMIN)); the file is validated in the service.
  @RequirePermission("content.manage")
  @Put("products/:productId/image")
  setProductImage(
    @Param("productId") productId: string,
    @Body() dto: UpdateStoreLogoDto,
  ) {
    return this.admin.setProductImage(productId, dto);
  }

  @RequirePermission("content.manage")
  @Delete("products/:productId/image")
  removeProductImage(@Param("productId") productId: string) {
    return this.admin.removeProductImage(productId);
  }

  @RequirePermission("content.manage")
  @Patch("products/:productId")
  updateProduct(
    @Param("productId") productId: string,
    @Body() dto: UpdateDigitalProductDto,
  ) {
    return this.admin.updateProduct(productId, dto);
  }

  @RequirePermission("stores.view")
  @Get("merchant-accounts")
  listMerchantAccounts() {
    return this.admin.listMerchantAccounts();
  }

  @RequirePermission("stores.manage")
  @Audited({ action: "merchant-account.create", entityType: "merchant-account" })
  @Post("merchant-accounts")
  createMerchantAccount(@Body() dto: CreateMerchantAccountDto) {
    return this.admin.createMerchantAccount(dto);
  }

  // Stores the minimum payout only; no withdrawal flow reads it yet.
  @RequirePermission("settings.manage")
  @Audited({ action: "settings.min-cash-withdrawal", entityType: "settings", snapshot: AuditSnapshots.platformSettings })
  @Patch("settings/min-cash-withdrawal")
  updateMinCashWithdrawal(@Body() dto: UpdateMinCashWithdrawalDto) {
    return this.admin.updateMinCashWithdrawal(dto);
  }

  @RequirePermission("settings.manage")
  @Audited({ action: "settings.share-reward", entityType: "settings", snapshot: AuditSnapshots.platformSettings })
  @Patch("settings/share-reward")
  updateShareReward(@Body() dto: UpdateShareRewardDto) {
    return this.admin.updateShareRewardPoints(dto);
  }

  @RequirePermission("dashboard.view")
  @Get("settings")
  getSettings() {
    return this.admin.getSettings();
  }

  @RequirePermission("settings.manage")
  @Audited({ action: "settings.update", entityType: "settings", snapshot: AuditSnapshots.platformSettings })
  @Patch("settings")
  updateSettings(@Body() dto: UpdatePointSettingsDto) {
    return this.admin.updateSettings(dto);
  }

  @RequirePermission("finance.view")
  @Get("settlements")
  listSettlements(@Query() query: SettlementQueryDto) {
    return this.admin.listSettlements(query);
  }

  // Monthly settlement: preview, bulk run (admin-only), and history.
  @RequirePermission("finance.view")
  @Get("settlements/monthly")
  previewMonthlySettlement(@Query() query: MonthlySettlementDto) {
    return this.admin.previewMonthlySettlement(query);
  }

  @RequirePermission("finance.settle")
  @Audited({ action: "settlement.monthly", entityType: "settlement" })
  @Post("settlements/monthly")
  runMonthlySettlement(
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: MonthlySettlementDto,
  ) {
    return this.admin.runMonthlySettlement(user.id, dto);
  }

  @RequirePermission("finance.view")
  @Get("settlements/monthly/history")
  listMonthlySettlementHistory() {
    return this.admin.listMonthlySettlementHistory();
  }

  @RequirePermission("finance.settle")
  @Audited({ action: "settlement.settle", entityType: "store", idParam: "storeId", snapshot: AuditSnapshots.storeSettlementState })
  @Post("settlements/settle")
  async settleStore(
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: SettleStoreDto,
  ) {
    const before = await this.merchantTeams.latestCycleSettlement(dto.storeId);
    const result = await this.admin.settleStore(user.id, dto);
    // A NEW settlement answers the store's open request and tells its
    // owners. Informational only: the settlement itself is already saved.
    if (result.id !== before?.id) {
      await this.merchantTeams
        .onStoreSettled(user.id, dto.storeId, { id: result.id, commissionDueSyp: result.commissionDueSyp })
        .catch(() => undefined);
    }
    return result;
  }
}

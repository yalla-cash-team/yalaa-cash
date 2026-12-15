import { Module } from "@nestjs/common";
import { ConfigModule } from "@nestjs/config";
import { APP_GUARD, APP_INTERCEPTOR } from "@nestjs/core";
import { ThrottlerGuard, ThrottlerModule } from "@nestjs/throttler";
import { AccountDeletionModule } from "./account-deletion/account-deletion.module";
import { AdminModule } from "./admin/admin.module";
import { AssistantModule } from "./assistant/assistant.module";
import { envValidationSchema } from "./config/env.validation";
import { AuthModule } from "./auth/auth.module";
import { JwtAuthGuard } from "./auth/guards/jwt-auth.guard";
import { RolesGuard } from "./auth/guards/roles.guard";
import { CustomerModule } from "./customer/customer.module";
import { DiscoveryModule } from "./discovery/discovery.module";
import { MembershipModule } from "./membership/membership.module";
import { MerchantModule } from "./merchant/merchant.module";
import { OffersModule } from "./offers/offers.module";
import { PrismaModule } from "./prisma/prisma.module";
import { ProximityModule } from "./proximity/proximity.module";
import { StoresModule } from "./stores/stores.module";
import { InsightsModule } from "./insights/insights.module";
import { AdminAuditInterceptor } from "./staff/admin-audit.interceptor";
import { AdminPermissionGuard } from "./staff/admin-permission.guard";
import { StaffModule } from "./staff/staff.module";
import { CampaignsModule } from "./campaigns/campaigns.module";
import { EngagementModule } from "./engagement/engagement.module";

@Module({
  imports: [
    ConfigModule.forRoot({
      isGlobal: true,
      validationSchema: envValidationSchema,
    }),
    PrismaModule,
    ThrottlerModule.forRoot([
      {
        name: "default",
        ttl: 60000,
        limit: 120,
      },
    ]),
    AuthModule,
    StoresModule,
    CustomerModule,
    MerchantModule,
    AdminModule,
    OffersModule,
    MembershipModule,
    AssistantModule,
    DiscoveryModule,
    ProximityModule,
    AccountDeletionModule,
    InsightsModule,
    StaffModule,
    CampaignsModule,
    EngagementModule,
  ],
  providers: [
    { provide: APP_GUARD, useClass: ThrottlerGuard },
    { provide: APP_GUARD, useClass: JwtAuthGuard },
    { provide: APP_GUARD, useClass: RolesGuard },
    // Staff permissions: after the JWT and role guards, so request.user is set.
    { provide: APP_GUARD, useClass: AdminPermissionGuard },
    { provide: APP_INTERCEPTOR, useClass: AdminAuditInterceptor },
  ],
})
export class AppModule {}

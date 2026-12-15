import { Module } from "@nestjs/common";
import { AuthModule } from "../auth/auth.module";
import { AdminMerchantTeamController, MerchantTeamController } from "./merchant-team.controller";
import { MerchantTeamService } from "./merchant-team.service";
import { MerchantController } from "./merchant.controller";
import { MerchantService } from "./merchant.service";

@Module({
  imports: [AuthModule],
  controllers: [MerchantController, MerchantTeamController, AdminMerchantTeamController],
  providers: [MerchantService, MerchantTeamService],
  exports: [MerchantService, MerchantTeamService],
})
export class MerchantModule {}

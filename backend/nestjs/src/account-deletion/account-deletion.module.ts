import { Module } from "@nestjs/common";
import { AuthModule } from "../auth/auth.module";
import {
  AdminAccountDeletionController,
  CustomerAccountDeletionController,
} from "./account-deletion.controllers";
import { AccountDeletionService } from "./account-deletion.service";

/// Customer account deletion: the request in the app and the Admin action.
@Module({
  imports: [AuthModule],
  controllers: [CustomerAccountDeletionController, AdminAccountDeletionController],
  providers: [AccountDeletionService],
})
export class AccountDeletionModule {}

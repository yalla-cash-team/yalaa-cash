import { Module } from "@nestjs/common";
import { PerUserRateLimitGuard } from "../common/per-user-rate-limit";
import { CustomerModule } from "../customer/customer.module";
import { MembershipModule } from "../membership/membership.module";
import { AdminAssistantController } from "./admin-assistant.controller";
import { AssistantAdminService } from "./assistant-admin.service";
import { AssistantKnowledgeService } from "./assistant-knowledge.service";
import { AssistantResolversService } from "./assistant-resolvers.service";
import { AssistantService } from "./assistant.service";
import { CustomerAssistantController } from "./customer-assistant.controller";

/// In-app help assistant: deterministic Arabic engine, no external AI.
/// Reads customer data only through read-only queries and services.
@Module({
  imports: [CustomerModule, MembershipModule],
  controllers: [CustomerAssistantController, AdminAssistantController],
  providers: [
    AssistantKnowledgeService,
    AssistantResolversService,
    AssistantService,
    AssistantAdminService,
    PerUserRateLimitGuard,
  ],
})
export class AssistantModule {}

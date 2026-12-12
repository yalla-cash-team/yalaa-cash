import { Body, Controller, Get, HttpCode, HttpStatus, Post, UseGuards } from "@nestjs/common";
import { UserRole } from "@prisma/client";
import { AuthenticatedUser, CurrentUser } from "../auth/decorators/current-user.decorator";
import { Roles } from "../auth/decorators/roles.decorator";
import { PerUserRateLimit, PerUserRateLimitGuard } from "../common/per-user-rate-limit";
import { AssistantService } from "./assistant.service";
import { AskAssistantDto, AssistantFeedbackDto } from "./dto/assistant.dto";

/// "مساعد يلا كاش" for the signed-in customer. The customer id always comes
/// from the JWT: answers only ever include the asking customer's own data.
@Roles(UserRole.CUSTOMER)
@UseGuards(PerUserRateLimitGuard)
@Controller("customer/assistant")
export class CustomerAssistantController {
  constructor(private readonly assistant: AssistantService) {}

  @Post("ask")
  @HttpCode(HttpStatus.OK)
  @PerUserRateLimit({ bucket: "assistant-ask", limit: 20, windowMs: 60_000 })
  ask(@CurrentUser() user: AuthenticatedUser, @Body() dto: AskAssistantDto) {
    return this.assistant.ask(user.id, dto);
  }

  @Get("topics")
  @PerUserRateLimit({ bucket: "assistant-topics", limit: 30, windowMs: 60_000 })
  topics() {
    return this.assistant.topics();
  }

  @Post("feedback")
  @HttpCode(HttpStatus.OK)
  @PerUserRateLimit({ bucket: "assistant-feedback", limit: 30, windowMs: 60_000 })
  feedback(@CurrentUser() user: AuthenticatedUser, @Body() dto: AssistantFeedbackDto) {
    return this.assistant.feedback(user.id, dto.queryId, dto.helpful);
  }
}

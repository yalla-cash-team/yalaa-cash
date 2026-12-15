import { Body, Controller, Delete, Get, HttpCode, HttpStatus, Param, ParseUUIDPipe, Patch, Post, Query } from "@nestjs/common";
import { UserRole } from "@prisma/client";
import { AuthenticatedUser, CurrentUser } from "../auth/decorators/current-user.decorator";
import { Roles } from "../auth/decorators/roles.decorator";
import { AssistantAdminService } from "./assistant-admin.service";
import {
  AssistantListQueryDto,
  AssistantTestDto,
  CreateAssistantIntentDto,
  CreateAssistantSynonymDto,
  UpdateAssistantIntentDto,
} from "./dto/assistant.dto";
import { RequirePermission } from "../auth/admin-permissions";

/// Admin-only knowledge-base management for the help assistant.
@Roles(UserRole.ADMIN)
@Controller("admin/assistant")
export class AdminAssistantController {
  constructor(private readonly admin: AssistantAdminService) {}

  @RequirePermission("content.manage")
  @Get("intents")
  listIntents(@Query() query: AssistantListQueryDto) {
    return this.admin.listIntents(query);
  }

  @RequirePermission("content.manage")
  @Post("intents")
  createIntent(@CurrentUser() user: AuthenticatedUser, @Body() dto: CreateAssistantIntentDto) {
    return this.admin.createIntent(user.id, dto);
  }

  @RequirePermission("content.manage")
  @Patch("intents/:id")
  updateIntent(
    @CurrentUser() user: AuthenticatedUser,
    @Param("id", ParseUUIDPipe) id: string,
    @Body() dto: UpdateAssistantIntentDto,
  ) {
    return this.admin.updateIntent(user.id, id, dto);
  }

  @RequirePermission("content.manage")
  @Post("intents/:id/approve")
  @HttpCode(HttpStatus.OK)
  approve(@CurrentUser() user: AuthenticatedUser, @Param("id", ParseUUIDPipe) id: string) {
    return this.admin.approveIntent(user.id, id);
  }

  @RequirePermission("content.manage")
  @Post("intents/:id/archive")
  @HttpCode(HttpStatus.OK)
  archive(@CurrentUser() user: AuthenticatedUser, @Param("id", ParseUUIDPipe) id: string) {
    return this.admin.archiveIntent(user.id, id);
  }

  @RequirePermission("content.manage")
  @Get("synonyms")
  listSynonyms() {
    return this.admin.listSynonyms();
  }

  @RequirePermission("content.manage")
  @Post("synonyms")
  createSynonym(@Body() dto: CreateAssistantSynonymDto) {
    return this.admin.createSynonym(dto);
  }

  @RequirePermission("content.manage")
  @Delete("synonyms/:id")
  deleteSynonym(@Param("id", ParseUUIDPipe) id: string) {
    return this.admin.deleteSynonym(id);
  }

  @RequirePermission("content.manage")
  @Get("logs")
  logs(@Query() query: AssistantListQueryDto) {
    return this.admin.logs(query);
  }

  @RequirePermission("content.manage")
  @Get("stats")
  stats() {
    return this.admin.stats();
  }

  @RequirePermission("content.manage")
  @Post("logs/purge")
  @HttpCode(HttpStatus.OK)
  purge() {
    return this.admin.purgeLogs();
  }

  @RequirePermission("content.manage")
  @Post("test")
  @HttpCode(HttpStatus.OK)
  test(@Body() dto: AssistantTestDto) {
    return this.admin.test(dto);
  }
}

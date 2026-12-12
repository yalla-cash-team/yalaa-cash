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

/// Admin-only knowledge-base management for the help assistant.
@Roles(UserRole.ADMIN)
@Controller("admin/assistant")
export class AdminAssistantController {
  constructor(private readonly admin: AssistantAdminService) {}

  @Get("intents")
  listIntents(@Query() query: AssistantListQueryDto) {
    return this.admin.listIntents(query);
  }

  @Post("intents")
  createIntent(@CurrentUser() user: AuthenticatedUser, @Body() dto: CreateAssistantIntentDto) {
    return this.admin.createIntent(user.id, dto);
  }

  @Patch("intents/:id")
  updateIntent(
    @CurrentUser() user: AuthenticatedUser,
    @Param("id", ParseUUIDPipe) id: string,
    @Body() dto: UpdateAssistantIntentDto,
  ) {
    return this.admin.updateIntent(user.id, id, dto);
  }

  @Post("intents/:id/approve")
  @HttpCode(HttpStatus.OK)
  approve(@CurrentUser() user: AuthenticatedUser, @Param("id", ParseUUIDPipe) id: string) {
    return this.admin.approveIntent(user.id, id);
  }

  @Post("intents/:id/archive")
  @HttpCode(HttpStatus.OK)
  archive(@CurrentUser() user: AuthenticatedUser, @Param("id", ParseUUIDPipe) id: string) {
    return this.admin.archiveIntent(user.id, id);
  }

  @Get("synonyms")
  listSynonyms() {
    return this.admin.listSynonyms();
  }

  @Post("synonyms")
  createSynonym(@Body() dto: CreateAssistantSynonymDto) {
    return this.admin.createSynonym(dto);
  }

  @Delete("synonyms/:id")
  deleteSynonym(@Param("id", ParseUUIDPipe) id: string) {
    return this.admin.deleteSynonym(id);
  }

  @Get("logs")
  logs(@Query() query: AssistantListQueryDto) {
    return this.admin.logs(query);
  }

  @Get("stats")
  stats() {
    return this.admin.stats();
  }

  @Post("logs/purge")
  @HttpCode(HttpStatus.OK)
  purge() {
    return this.admin.purgeLogs();
  }

  @Post("test")
  @HttpCode(HttpStatus.OK)
  test(@Body() dto: AssistantTestDto) {
    return this.admin.test(dto);
  }
}

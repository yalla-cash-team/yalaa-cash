import { Body, Controller, Get, Post, Query } from "@nestjs/common";
import { Prisma, UserRole } from "@prisma/client";
import { CurrentUser } from "../auth/decorators/current-user.decorator";
import type { AuthenticatedUser } from "../auth/decorators/current-user.decorator";
import { Roles } from "../auth/decorators/roles.decorator";
import { PaginationQueryDto } from "../common/pagination.dto";
import {
  MerchantPeriodQueryDto,
  RegisterInvoiceDto,
  RegisterMerchantDeviceDto,
  ResolveCustomerQrDto,
} from "./dto/merchant.dto";
import { MerchantService } from "./merchant.service";

/// Invoices are registered in Serializable transactions, so invoices submitted
/// at the same instant can abort each other. An aborted attempt changes nothing,
/// which makes it safe to run again with the SAME idempotency key.
export const INVOICE_MAX_ATTEMPTS = 14;
const RETRY_BASE_MS = 15;
const RETRY_CAP_MS = 800;

/// "conflict": PostgreSQL aborted the transaction (P2034).
/// "same-key": another request committed this idempotency key first (P2002 on
/// that column only). Every other error, including any other unique
/// constraint, is genuine and returns null.
export function invoiceContention(error: unknown): "conflict" | "same-key" | null {
  if (!(error instanceof Prisma.PrismaClientKnownRequestError)) return null;
  if (error.code === "P2034") return "conflict";
  if (error.code !== "P2002") return null;
  const target = error.meta?.target;
  const columns = Array.isArray(target) ? target : [target];
  return columns.length === 1 && columns[0] === "idempotencyKey" ? "same-key" : null;
}

@Roles(UserRole.MERCHANT)
@Controller("merchant")
export class MerchantController {
  constructor(private readonly merchant: MerchantService) {}

  @Get("me")
  getWorkspace(@CurrentUser() user: AuthenticatedUser) {
    return this.merchant.getWorkspace(user.id);
  }

  @Post("devices")
  registerDevice(
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: RegisterMerchantDeviceDto,
  ) {
    return this.merchant.registerDevice(user.id, dto);
  }

  @Post("qr/resolve")
  resolveCustomerQr(
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: ResolveCustomerQrDto,
  ) {
    return this.merchant.resolveCustomerQr(user.id, dto);
  }

  @Post("invoices")
  async registerInvoice(
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: RegisterInvoiceDto,
  ) {
    let sameKeySeen = false;
    for (let attempt = 1; ; attempt++) {
      try {
        return await this.merchant.registerInvoice(user.id, dto);
      } catch (error) {
        const contention = invoiceContention(error);
        // A second duplicate-key error is not contention: the first retry
        // already sees the committed invoice.
        const retryable = contention === "conflict" || (contention === "same-key" && !sameKeySeen);
        if (!retryable || attempt >= INVOICE_MAX_ATTEMPTS) throw error;
        sameKeySeen ||= contention === "same-key";
        const ceiling = Math.min(RETRY_BASE_MS * 2 ** (attempt - 1), RETRY_CAP_MS);
        await new Promise((resolve) => setTimeout(resolve, Math.random() * ceiling));
      }
    }
  }

  @Get("summary")
  getSummary(
    @CurrentUser() user: AuthenticatedUser,
    @Query() query: MerchantPeriodQueryDto,
  ) {
    return this.merchant.getSummary(user.id, query);
  }

  @Get("transactions")
  listTransactions(
    @CurrentUser() user: AuthenticatedUser,
    @Query() query: PaginationQueryDto,
  ) {
    return this.merchant.listTransactions(user.id, query);
  }
}

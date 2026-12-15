import {
  Controller,
  Delete,
  Get,
  Param,
  ParseUUIDPipe,
  Post,
  Query,
} from "@nestjs/common";
import { UserRole } from "@prisma/client";
import { CurrentUser } from "../auth/decorators/current-user.decorator";
import type { AuthenticatedUser } from "../auth/decorators/current-user.decorator";
import { Roles } from "../auth/decorators/roles.decorator";
import { DeleteCustomerQueryDto } from "./account-deletion.dto";
import { AccountDeletionService } from "./account-deletion.service";
import { RequirePermission } from "../auth/admin-permissions";
import { Audited, AuditSnapshots } from "../staff/audited.decorator";

/// The signed-in customer's own deletion request.
@Roles(UserRole.CUSTOMER)
@Controller("customer/account-deletion")
export class CustomerAccountDeletionController {
  constructor(private readonly deletion: AccountDeletionService) {}

  @Get()
  status(@CurrentUser() user: AuthenticatedUser) {
    return this.deletion.status(user.id);
  }

  @Post()
  request(@CurrentUser() user: AuthenticatedUser) {
    return this.deletion.request(user.id);
  }
}

/// Administrators carry deletions out; see docs/ACCOUNT_DELETION.md.
@Roles(UserRole.ADMIN)
@Controller("admin")
export class AdminAccountDeletionController {
  constructor(private readonly deletion: AccountDeletionService) {}

  @RequirePermission("requests.view", "customers.delete")
  @Get("account-deletion-requests")
  list() {
    return this.deletion.listOpen();
  }

  @RequirePermission("customers.delete")
  @Audited({ action: "customer.delete", entityType: "customer", idParam: "customerId", snapshot: AuditSnapshots.customerAccount })
  @Delete("customers/:customerId")
  deleteCustomer(
    @CurrentUser() user: AuthenticatedUser,
    @Param("customerId", new ParseUUIDPipe()) customerId: string,
    @Query() query: DeleteCustomerQueryDto,
  ) {
    return this.deletion.deleteCustomer(user.id, customerId, query.confirmBalance === true);
  }
}

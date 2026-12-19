import { Injectable, Logger, OnModuleInit } from "@nestjs/common";
import { ConfigService } from "@nestjs/config";
import { LinkSyriaOtpService } from "./linksyria/linksyria-otp.service";
import { MsgPlusOtpService } from "./msgplus/msgplus-otp.service";

/**
 * The SMS provider that delivers OTP codes: MsgPlus, or LinkSyria with
 * SMS_PROVIDER=linksyria (rollback without a new release). There is no
 * automatic fallback between them, which could send the same code twice.
 */
@Injectable()
export class OtpSmsService implements OnModuleInit {
  private readonly logger = new Logger(OtpSmsService.name);

  constructor(
    private readonly config: ConfigService,
    private readonly msgPlus: MsgPlusOtpService,
    private readonly linkSyria: LinkSyriaOtpService,
  ) {}

  /// Once at boot, whether the settings reached this process; never a value.
  onModuleInit(): void {
    this.logger.log(
      `OTP SMS: provider=${this.name} configured=${this.isConfigured()}`,
    );
  }

  isConfigured(): boolean {
    return this.provider.isConfigured();
  }

  sendOtp(phone: string, code: string): Promise<void> {
    return this.provider.sendOtp(phone, code);
  }

  private get name(): string {
    return this.config.get<string>("SMS_PROVIDER", "msgplus");
  }

  private get provider(): MsgPlusOtpService | LinkSyriaOtpService {
    return this.name === "linksyria" ? this.linkSyria : this.msgPlus;
  }
}

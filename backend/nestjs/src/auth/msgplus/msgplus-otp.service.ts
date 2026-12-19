import {
  Injectable,
  Logger,
  ServiceUnavailableException,
} from "@nestjs/common";
import { ConfigService } from "@nestjs/config";
import { normalizePhone } from "../phone";

/// The texts the approved template expects besides the code.
const TEMPLATE_TEXTS = { P1: "العميل", P2: "يلا كاش" };

/// What the customer sees. Arabic, because the apps show the server's text as
/// it is; the actual cause goes to the server log only.
const UNAVAILABLE = "تعذر إرسال رمز التحقق حالياً. حاول مرة أخرى لاحقاً.";
const UNCONFIRMED =
  "لم نتمكن من تأكيد إرسال رمز التحقق. انتظر دقيقة ثم اطلب رمزاً جديداً.";

/**
 * Sends OTP SMS messages through MsgPlus (API v1, Syriatel BMS).
 *
 * Like the LinkSyria adapter, it only delivers a code AuthService generated.
 * MsgPlus has no idempotency key, so a request is sent exactly once: after a
 * timeout or a server error the SMS may already be queued, and a retry could
 * send and charge it twice. WhatsApp (API v2) is not used.
 *
 * The API key, the code, the full phone number and the provider's answer are
 * never logged.
 */
@Injectable()
export class MsgPlusOtpService {
  private readonly logger = new Logger(MsgPlusOtpService.name);
  private static readonly SEND_PATH = "/api/v1/send";

  constructor(private readonly config: ConfigService) {}

  isConfigured(): boolean {
    return Boolean(
      this.config.get<string>("MSGPLUS_API_KEY") &&
        this.config.get<number>("MSGPLUS_SENDER") &&
        this.config.get<number>("MSGPLUS_TEMPLATE_ID"),
    );
  }

  async sendOtp(phone: string, code: string): Promise<void> {
    if (!this.isConfigured()) {
      throw new ServiceUnavailableException("SMS provider is not configured.");
    }
    // MsgPlus wants "9639XXXXXXXX", without the plus sign.
    const number = normalizePhone(phone).slice(1);
    const to = `*****${number.slice(-4)}`;
    const baseUrl = this.config
      .get<string>("MSGPLUS_API_URL", "https://sms.msgplus.tech")
      .replace(/\/+$/, "");
    const codeVariable = this.config.get<string>("MSGPLUS_CODE_VARIABLE", "P3");

    let status: number;
    let answer: Record<string, unknown>;
    try {
      const response = await fetch(`${baseUrl}${MsgPlusOtpService.SEND_PATH}`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${this.config.get<string>("MSGPLUS_API_KEY")}`,
          "X-Timestamp": String(Math.floor(Date.now() / 1000)),
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: JSON.stringify({
          sender_id: Number(this.config.get("MSGPLUS_SENDER")),
          template_id: Number(this.config.get("MSGPLUS_TEMPLATE_ID")),
          numbers: [number],
          vars: { ...TEMPLATE_TEXTS, [codeVariable]: code },
        }),
        // The key is for this address only.
        redirect: "error",
        signal: AbortSignal.timeout(
          this.config.get<number>("MSGPLUS_TIMEOUT_MS", 10000),
        ),
      });
      status = response.status;
      answer = await this.readAnswer(response);
    } catch (error) {
      this.logger.error(
        `MsgPlus gave no answer for ${to} (${this.errorName(error)}); the SMS may or may not be queued, not retried.`,
      );
      throw this.failure(UNCONFIRMED, "sms_unconfirmed");
    }

    if (status >= 200 && status < 300 && answer.success !== false) {
      // 202: queued, not yet delivered. The id finds it in MsgPlus's SMS log.
      const id = Number(answer.sms_log_id);
      this.logger.log(
        `MsgPlus queued an OTP for ${to}, sms_log_id=${Number.isInteger(id) ? id : "unknown"}`,
      );
      return;
    }

    const reason = this.refusal(status, answer);
    this.logger.error(
      `MsgPlus refused an OTP for ${to}: HTTP ${status}, ${reason}; not retried.`,
    );
    throw status >= 500
      ? this.failure(UNCONFIRMED, "sms_unconfirmed")
      : this.failure(UNAVAILABLE, "sms_unavailable");
  }

  /// An unreadable body is no failure by itself: the HTTP status decides. A
  /// timeout while reading it still is.
  private async readAnswer(
    response: Response,
  ): Promise<Record<string, unknown>> {
    const text = await response.text();
    try {
      const parsed: unknown = JSON.parse(text);
      return parsed && typeof parsed === "object"
        ? (parsed as Record<string, unknown>)
        : {};
    } catch {
      return {};
    }
  }

  /// A fixed description, never the provider's own words: a validation answer
  /// may repeat the request.
  private refusal(status: number, answer: Record<string, unknown>): string {
    const said = [answer.code, answer.error, answer.message]
      .filter((part) => typeof part === "string")
      .join(" ");
    if (/balance|رصيد/i.test(said)) {
      return "INSUFFICIENT BALANCE - top up the MsgPlus account";
    }
    if (/timestamp/i.test(said)) {
      return "X-Timestamp refused - check the server clock";
    }
    switch (status) {
      case 401:
        return "API key missing or invalid - check MSGPLUS_API_KEY";
      case 403:
        return "sender, template or server address not approved";
      case 422:
        return "number, template or template variables not accepted";
      case 429:
        return "MsgPlus rate limit reached";
      default:
        return status >= 500
          ? "MsgPlus server error, the SMS may be queued"
          : "request not accepted";
    }
  }

  private failure(message: string, reason: string) {
    return new ServiceUnavailableException({ message, reason });
  }

  private errorName(error: unknown): string {
    const { name, cause } = (error ?? {}) as {
      name?: unknown;
      cause?: { code?: unknown };
    };
    if (name === "TimeoutError" || name === "AbortError") return "timed out";
    if (typeof cause?.code === "string") return cause.code;
    return typeof name === "string" ? name : "unknown error";
  }
}

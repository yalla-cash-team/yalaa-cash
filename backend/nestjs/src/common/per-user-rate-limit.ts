import {
  CanActivate,
  ExecutionContext,
  HttpException,
  HttpStatus,
  Injectable,
  SetMetadata,
} from "@nestjs/common";
import { Reflector } from "@nestjs/core";

/// Per-USER rate limiting for authenticated endpoints. The global throttler
/// keys by IP, and behind a proxy many users can share one IP, so this keys
/// by the JWT subject instead. Apply with
///   @UseGuards(PerUserRateLimitGuard) @PerUserRateLimit({ bucket, limit, windowMs })
/// Controller guards run after the global JwtAuthGuard, so request.user is set.
///
/// In-memory, fixed window, per process: with several instances each one
/// enforces its own limit (acceptable for abuse protection, not a quota).

export interface PerUserRateLimitOptions {
  bucket: string;
  limit: number;
  windowMs: number;
}

export const PER_USER_RATE_LIMIT_KEY = "perUserRateLimit";
export const PerUserRateLimit = (options: PerUserRateLimitOptions) =>
  SetMetadata(PER_USER_RATE_LIMIT_KEY, options);

const MAX_TRACKED_KEYS = 50_000;

@Injectable()
export class PerUserRateLimitGuard implements CanActivate {
  private readonly hits = new Map<string, { count: number; resetAt: number }>();
  /// Overridable clock for tests.
  now: () => number = () => Date.now();

  constructor(private readonly reflector: Reflector) {}

  canActivate(context: ExecutionContext): boolean {
    const options = this.reflector.getAllAndOverride<PerUserRateLimitOptions | undefined>(
      PER_USER_RATE_LIMIT_KEY,
      [context.getHandler(), context.getClass()],
    );
    if (!options) return true;
    const request = context.switchToHttp().getRequest<{ user?: { id?: string } }>();
    const userId = request.user?.id;
    // Unauthenticated requests never reach here on protected routes.
    if (!userId) return true;

    const now = this.now();
    const key = `${options.bucket}:${userId}`;
    const entry = this.hits.get(key);
    if (!entry || entry.resetAt <= now) {
      if (this.hits.size >= MAX_TRACKED_KEYS) this.prune(now);
      this.hits.set(key, { count: 1, resetAt: now + options.windowMs });
      return true;
    }
    if (entry.count >= options.limit) {
      throw new HttpException(
        { message: "Too many requests. Please try again shortly.", retryAfterSeconds: Math.ceil((entry.resetAt - now) / 1000) },
        HttpStatus.TOO_MANY_REQUESTS,
      );
    }
    entry.count++;
    return true;
  }

  private prune(now: number) {
    for (const [key, entry] of this.hits) if (entry.resetAt <= now) this.hits.delete(key);
    if (this.hits.size >= MAX_TRACKED_KEYS) this.hits.clear();
  }
}

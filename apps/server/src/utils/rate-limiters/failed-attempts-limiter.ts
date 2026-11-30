import { isRateLimitingBypassed } from '.';

type TFailedAttemptsLimiterOptions = {
  maxFailures: number;
  windowMs: number;
  blockMs: number;
  maxBlockMs: number;
  maxEntries?: number;
};

type TFailedAttemptsEntry = {
  failures: number;
  windowResetAt: number;
  blockedUntil: number;
  strikes: number;
};

// counts failures per key and blocks the key once it reaches maxFailures inside windowMs. each
// block after the first doubles, up to maxBlockMs, and the strikes are forgotten once a full
// maxBlockMs has passed after the last block. a full table keeps its active blocks and skips
// the new key, so flooding it with addresses can't free a blocked one
class FailedAttemptsLimiter {
  private readonly entries = new Map<string, TFailedAttemptsEntry>();
  private readonly maxFailures: number;
  private readonly windowMs: number;
  private readonly blockMs: number;
  private readonly maxBlockMs: number;
  private readonly maxEntries: number;

  constructor({
    maxFailures,
    windowMs,
    blockMs,
    maxBlockMs,
    maxEntries = 10_000
  }: TFailedAttemptsLimiterOptions) {
    this.maxFailures = maxFailures;
    this.windowMs = windowMs;
    this.blockMs = blockMs;
    this.maxBlockMs = maxBlockMs;
    this.maxEntries = maxEntries;
  }

  public getRetryAfterMs = (key: string): number => {
    const entry = this.entries.get(key);

    if (!entry) return 0;

    return Math.max(0, entry.blockedUntil - Date.now());
  };

  public recordFailure = (key: string): number => {
    if (isRateLimitingBypassed()) return 0;

    const now = Date.now();

    let entry = this.entries.get(key);

    if (!entry) {
      this.gc(now);

      // preserve active blocks when no slot is available for a new key
      if (this.entries.size >= this.maxEntries) return 0;
    }

    if (!entry || this.getForgetAt(entry) <= now) {
      entry = { failures: 0, windowResetAt: 0, blockedUntil: 0, strikes: 0 };

      this.entries.set(key, entry);
    }

    if (entry.windowResetAt <= now) {
      entry.failures = 0;
      entry.windowResetAt = now + this.windowMs;
    }

    entry.failures += 1;

    if (entry.failures < this.maxFailures) return 0;

    const blockMs = Math.min(
      this.blockMs * 2 ** entry.strikes,
      this.maxBlockMs
    );

    entry.failures = 0;
    entry.strikes += 1;
    entry.blockedUntil = now + blockMs;

    return blockMs;
  };

  // a success starts the key over, so its next mistake is not a step towards a block
  public forget = (key: string) => {
    this.entries.delete(key);
  };

  public clear = () => {
    this.entries.clear();
  };

  public get size() {
    return this.entries.size;
  }

  private getForgetAt = (entry: TFailedAttemptsEntry) =>
    Math.max(
      entry.windowResetAt,
      entry.strikes > 0 ? entry.blockedUntil + this.maxBlockMs : 0
    );

  private gc = (now: number) => {
    if (this.entries.size < this.maxEntries) return;

    for (const [key, entry] of this.entries) {
      if (this.getForgetAt(entry) <= now) {
        this.entries.delete(key);
      }
    }

    if (this.entries.size < this.maxEntries) return;

    for (const [key, entry] of this.entries) {
      if (entry.blockedUntil <= now) {
        this.entries.delete(key);

        return;
      }
    }
  };
}

export { FailedAttemptsLimiter };

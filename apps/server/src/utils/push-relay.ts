import { sign } from 'crypto';
import { config } from '../config';
import { getPushRelayKey } from './push-relay-key';

// three tries inside the queue's 30 second job timeout: 8 + 0.5 + 8 + 2 + 8 seconds at worst
const REQUEST_TIMEOUT_MS = 8_000;
const RETRY_DELAYS_MS = [500, 2_000];

// apple's status and reason as the relay passed them on, or the relay's own
type TRelayResult = {
  status: number;
  reason?: string;
};

type TRelayNotification = {
  ticket: string;
  encrypted: string;
};

// signed with this server's key, the one sealed into every ticket issued for it. signed again
// for every try, since the relay turns away a timestamp that is too old
const postToRelay = async ({
  ticket,
  encrypted
}: TRelayNotification): Promise<TRelayResult> => {
  const body = JSON.stringify({ ticket, encrypted });
  const timestamp = `${Date.now()}`;
  const { privateKey } = await getPushRelayKey();
  const signature = sign(
    null,
    Buffer.from(`${timestamp}\n${body}`),
    privateKey
  ).toString('base64url');

  const response = await fetch(new URL('/v1/push', config.push.relayUrl), {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      'x-sharkord-timestamp': timestamp,
      'x-sharkord-signature': signature
    },
    body,
    signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS)
  });

  let reason: string | undefined;

  try {
    ({ reason } = (await response.json()) as { reason?: string });
  } catch {
    reason = undefined;
  }

  return { status: response.status, reason };
};

// a relay or apple that is down or slow for a moment is tried again. an answer about the
// device or ticket is final, so a 4xx is handed back at once and the device can be dropped
const sendRelayNotification = async (
  notification: TRelayNotification,
  retryDelaysMs: number[] = RETRY_DELAYS_MS
): Promise<TRelayResult> => {
  for (const delayMs of retryDelaysMs) {
    try {
      const result = await postToRelay(notification);

      if (result.status < 500) {
        return result;
      }
    } catch {
      // unreachable or timed out, tried again below
    }

    await Bun.sleep(delayMs);
  }

  return postToRelay(notification);
};

export { sendRelayNotification };
export type { TRelayResult };

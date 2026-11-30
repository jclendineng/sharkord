import { DisconnectCode } from '@sharkord/shared';
import { logger } from '../logger';
import { drainActivityLogQueue } from '../queues/activity-log';
import { drainLoginsQueue } from '../queues/logins';
import { drainPushNotificationsQueue } from '../queues/push-notifications';
import { closeAllSockets } from './wss';

// docker waits 10 seconds after asking before it kills the container, so the queues get half
const DRAIN_TIMEOUT_MS = 5_000;

let isShuttingDown = false;

// an update restarts the container. the apps are told it is a restart, so they reconnect at once
// instead of waiting out a dropped connection, and the work already queued (notifications, the
// activity log, sign in records) lands before the process goes
const shutdown = async () => {
  if (isShuttingDown) return;

  isShuttingDown = true;

  logger.info('Shutting down: closing connections and finishing queued work');

  closeAllSockets(DisconnectCode.SERVER_SHUTDOWN, 'The server is restarting');

  await Promise.race([
    Promise.all([
      drainPushNotificationsQueue(),
      drainActivityLogQueue(),
      drainLoginsQueue()
    ]),
    Bun.sleep(DRAIN_TIMEOUT_MS)
  ]);

  process.exit(0);
};

export { shutdown };

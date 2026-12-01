import * as Sentry from '@sentry/bun';
import { config } from '../config';
import { logger } from '../logger';
import { IS_PRODUCTION, SERVER_VERSION } from './env';

let isEnabled = false;

// the sdk drops a report it couldn't deliver without a word, so a wrong address or a reporting
// server that refuses it would look the same as nothing going wrong
// an envelope also carries session updates, only the ones holding a report are worth a line
const hasEvent = (
  envelope: Parameters<ReturnType<typeof Sentry.makeFetchTransport>['send']>[0]
) => {
  const [, items] = envelope;

  return items.some(([header]) => header.type === 'event');
};

const loggingTransport = (
  options: Parameters<typeof Sentry.makeFetchTransport>[0]
) => {
  const transport = Sentry.makeFetchTransport(options);

  return {
    ...transport,
    send: async (envelope: Parameters<typeof transport.send>[0]) => {
      try {
        const response = await transport.send(envelope);
        const { statusCode } = response;

        if (statusCode && statusCode >= 300) {
          logger.warn(
            'The error reporting server refused a report (HTTP %d)',
            statusCode
          );
        } else if (hasEvent(envelope)) {
          logger.info('The error reporting server accepted a report');
        }

        return response;
      } catch (error) {
        logger.warn(
          'Could not send a report to the error reporting server: %o',
          error
        );

        throw error;
      }
    }
  };
};

// errors go to a sentry compatible server, such as a self hosted bugsink, only when one is set.
// what a request carried, who sent it and from where is dropped before anything leaves
const initErrorReporting = () => {
  const { dsn } = config.errors;

  if (!dsn) {
    logger.info('Error reporting is off, no dsn is set');

    return;
  }

  Sentry.init({
    dsn,
    release: SERVER_VERSION,
    environment: IS_PRODUCTION ? 'production' : 'development',
    transport: loggingTransport,
    // dedupe drops a report identical to the one before it, so a second blocked upload of the same
    // file never arrived. the reporting server already groups repeats into one issue
    integrations: (defaults) =>
      defaults.filter(({ name }) => name !== 'Dedupe'),
    beforeSend: (event) => {
      logger.info(
        'Sending a %s report to the error reporting server',
        event.level ?? 'error'
      );

      delete event.request;
      delete event.user;
      delete event.server_name;

      return event;
    }
  });

  const { host, pathname } = new URL(dsn);

  // the address and project only, the key in the dsn stays out of the log
  logger.info(
    'Error reporting is on, sending to %s project %s',
    host,
    pathname.replace(/^\//, '')
  );

  isEnabled = true;
};

const reportError = (error: unknown) => {
  if (!isEnabled) return;

  Sentry.captureException(error);
};

// for something that went right but someone should hear about. the message is what groups the
// reports, so it names the kind of event and never the person or file behind it
const reportWarning = (message: string) => {
  if (!isEnabled) return;

  const eventId = Sentry.captureMessage(message, 'warning');

  logger.info('Queued a warning for the error reporting server (%s)', eventId);
};

export { initErrorReporting, reportError, reportWarning };

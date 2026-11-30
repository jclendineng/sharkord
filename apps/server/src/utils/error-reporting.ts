import * as Sentry from '@sentry/bun';
import { config } from '../config';
import { IS_PRODUCTION, SERVER_VERSION } from './env';

let isEnabled = false;

// errors go to a sentry compatible server, such as a self hosted bugsink, only when one is set.
// what a request carried, who sent it and from where is dropped before anything leaves
const initErrorReporting = () => {
  const { dsn } = config.errors;

  if (!dsn) return;

  Sentry.init({
    dsn,
    release: SERVER_VERSION,
    environment: IS_PRODUCTION ? 'production' : 'development',
    beforeSend: (event) => {
      delete event.request;
      delete event.user;
      delete event.server_name;

      return event;
    }
  });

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

  Sentry.captureMessage(message, 'warning');
};

export { initErrorReporting, reportError, reportWarning };

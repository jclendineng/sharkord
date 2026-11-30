import { getUrlFromServer } from './get-file-url';

let isStarted = false;

// errors from the browser go to the server's reporting project through its /error-report, so the
// reporting server can stay on a private network. the sdk is only downloaded when the server has
// reporting on, and the page's address, cookies and the user are dropped before anything is sent
export const startErrorReporting = async (dsn: string | undefined) => {
  if (!dsn || isStarted) return;

  isStarted = true;

  const Sentry = await import('@sentry/react');

  Sentry.init({
    dsn,
    tunnel: `${getUrlFromServer()}/error-report`,
    release: VITE_APP_VERSION,
    beforeSend: (event) => {
      delete event.request;
      delete event.user;

      return event;
    }
  });
};

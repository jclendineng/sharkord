import http from 'http';
import { config } from '../config';
import { getWsInfo } from '../helpers/get-ws-info';
import { createRateLimiter } from '../utils/rate-limiters/rate-limiter';
import { enforceHttpRateLimit, getTextBody, sendJsonError } from './helpers';

const MAX_ENVELOPE_BYTES = 1024 * 1024;

const errorReportRateLimiter = createRateLimiter({
  maxRequests: config.rateLimiters.errorReport.maxRequests,
  windowMs: config.rateLimiters.errorReport.windowMs
});

// the web client's sentry tunnel. browsers send their error reports here and the server passes
// them to the reporting server, which can then stay on the private network. only envelopes for
// the configured web dsn are passed on, so this can't be used to reach anything else
const errorReportRouteHandler = async (
  req: http.IncomingMessage,
  res: http.ServerResponse
) => {
  const { webDsn } = config.errors;

  if (!webDsn) {
    sendJsonError(res, 404, 'Not found');
    return;
  }

  const allowed = enforceHttpRateLimit(
    res,
    errorReportRateLimiter,
    getWsInfo(undefined, req)?.ip,
    { route: '/error-report', message: 'Too many error reports.' }
  );

  if (!allowed) return;

  const envelope = await getTextBody(req, MAX_ENVELOPE_BYTES);
  const [firstLine = ''] = envelope.split('\n', 1);
  let headerDsn: unknown;

  try {
    headerDsn = (JSON.parse(firstLine) as { dsn?: unknown }).dsn;
  } catch {
    headerDsn = undefined;
  }

  if (headerDsn !== webDsn) {
    sendJsonError(res, 400, 'Unknown error reporting project');
    return;
  }

  const dsn = new URL(webDsn);
  const projectId = dsn.pathname.replace(/^\//, '');
  const target = `${dsn.protocol}//${dsn.host}/api/${projectId}/envelope/`;

  const upstream = await fetch(target, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-sentry-envelope' },
    body: envelope,
    signal: AbortSignal.timeout(10_000)
  }).catch(() => undefined);

  res.writeHead(upstream?.ok ? 200 : 502, {
    'Content-Type': 'application/json'
  });
  res.end('{}');
};

export { errorReportRouteHandler };

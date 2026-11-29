import http from 'http';
import { config } from '../config';
import { getDataExport } from '../db/queries/data-export';
import { getSettings } from '../db/queries/server';
import { getUserByToken } from '../db/queries/users';
import { generateFileToken } from '../helpers/files-crypto';
import { getWsInfo } from '../helpers/get-ws-info';
import { createRateLimiter } from '../utils/rate-limiters/rate-limiter';
import {
  enforceHttpRateLimit,
  getPublicBaseUrl,
  getRequestToken,
  sendJsonError
} from './helpers';

const dataExportRateLimiter = createRateLimiter({
  maxRequests: config.rateLimiters.dataExport.maxRequests,
  windowMs: config.rateLimiters.dataExport.windowMs
});

// the signed in person's own account, messages and uploads as one json file. file links are
// signed like any other, so they last as long as the server's signed link lifetime
const dataExportRouteHandler = async (
  req: http.IncomingMessage,
  res: http.ServerResponse
) => {
  const allowed = enforceHttpRateLimit(
    res,
    dataExportRateLimiter,
    getWsInfo(undefined, req)?.ip,
    {
      route: '/export',
      message: 'Too many exports. Please try again in a few minutes.'
    }
  );

  if (!allowed) return;

  const user = await getUserByToken(getRequestToken(req));

  if (!user) {
    sendJsonError(res, 401, 'Unauthorized');
    return;
  }

  const [data, { storageSignedUrlsTtlSeconds }] = await Promise.all([
    getDataExport(user.id),
    getSettings()
  ]);

  const baseUrl = getPublicBaseUrl(req);
  const expiresAt = Date.now() + storageSignedUrlsTtlSeconds * 1000;
  const body = JSON.stringify(
    {
      exportedAt: new Date().toISOString(),
      server: baseUrl,
      account: data.account,
      messages: data.messages,
      files: data.files.map(({ id, name, ...file }) => ({
        ...file,
        url: `${baseUrl}/public/${encodeURIComponent(name)}?accessToken=${generateFileToken(id, expiresAt)}&expires=${expiresAt}`,
        urlExpiresAt: expiresAt
      }))
    },
    null,
    2
  );

  res.writeHead(200, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Disposition': 'attachment; filename="sharkord-export.json"',
    'Cache-Control': 'no-store'
  });
  res.end(body);
};

export { dataExportRouteHandler };

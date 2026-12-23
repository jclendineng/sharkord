import dns from 'dns';
import http, { type IncomingMessage } from 'http';
import https from 'https';
import { isIP, type LookupFunction } from 'net';
import { text } from 'stream/consumers';
import { isPrivateIP } from '../../helpers/network';

const MAX_REDIRECTS = 5;
const FETCH_TIMEOUT_MS = 5000;

type TPage = {
  url: string;
  headers: Record<string, string>;
  data: string;
};

// every address the host resolves to has to be allowed, or one of them could be the private one
const resolveHost = async (
  hostname: string,
  isBlockedAddress: (address: string) => boolean
) => {
  const bare = hostname.replace(/^\[|\]$/g, '');
  let addresses = [bare];

  if (!isIP(bare)) {
    const entries = await dns.promises.lookup(bare, { all: true });

    addresses = entries.map((entry) => entry.address);
  }

  if (addresses.length === 0 || addresses.some(isBlockedAddress)) {
    return undefined;
  }

  // ipv4 first, a server without ipv6 could not reach the other
  const address = addresses.find((entry) => isIP(entry) === 4) ?? addresses[0]!;

  return {
    address,
    isPrivate: addresses.some((address) => isPrivateIP(address))
  };
};

// connects to the address that was checked. fetch would look the host up a second time, and a
// host that answers differently by then could point the server at its own network
const requestPage = (
  url: URL,
  address: string,
  options: https.RequestOptions
): Promise<IncomingMessage> => {
  const { request } = url.protocol === 'https:' ? https : http;
  const family = isIP(address);

  const lookup: LookupFunction = (_hostname, { all }, callback) => {
    if (all) {
      callback(null, [{ address, family }]);

      return;
    }

    callback(null, address, family);
  };

  return new Promise((resolve, reject) => {
    const req = request(url, { ...options, lookup }, resolve);

    req.on('error', reject);
    req.end();
  });
};

// fetched here rather than by link-preview-js, which refuses every private address and every host
// without a tld by itself, so a server allowed to preview its own network never could. each
// redirect is checked again, a public page must not be able to bounce the server inward
const fetchPage = async (
  url: string,
  isBlockedAddress: (address: string) => boolean
): Promise<TPage | undefined> => {
  let current = url;

  for (let hop = 0; hop <= MAX_REDIRECTS; hop++) {
    const parsed = new URL(current);

    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
      return undefined;
    }

    const host = await resolveHost(parsed.hostname, isBlockedAddress);

    if (!host) {
      return undefined;
    }

    const response = await requestPage(parsed, host.address, {
      signal: AbortSignal.timeout(FETCH_TIMEOUT_MS),
      headers: {
        'user-agent': 'Mozilla/5.0 (compatible; Sharkord link preview)',
        accept: 'text/html,application/xhtml+xml,*/*;q=0.8',
        // the body is read as it comes
        'accept-encoding': 'identity'
      },
      // routers, nas boxes and the like on a home network serve self signed certificates
      rejectUnauthorized: !host.isPrivate
    });
    const { statusCode = 0 } = response;

    if (statusCode >= 300 && statusCode < 400) {
      const { location } = response.headers;

      response.destroy();

      if (!location) {
        return undefined;
      }

      current = new URL(location, current).toString();

      continue;
    }

    // a refusal or an error page, such as a bot check's "access denied", is not the page
    if (statusCode < 200 || statusCode >= 300) {
      response.destroy();

      return undefined;
    }

    const headers: Record<string, string> = {};

    for (const [name, value] of Object.entries(response.headers)) {
      if (value !== undefined) headers[name] = String(value);
    }

    // anything but a page is described by its content type alone, so a big file is never read
    const contentType = headers['content-type'] ?? '';
    const isPage = contentType.includes('html');
    let data = '';

    if (isPage) {
      data = await text(response);
    } else {
      response.destroy();
    }

    return { url: current, headers, data };
  }

  return undefined;
};

export { fetchPage };

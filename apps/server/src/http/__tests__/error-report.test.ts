import { afterEach, describe, expect, test } from 'bun:test';
import { testsBaseUrl } from '../../__tests__/setup';
import { config } from '../../config';

const originalErrors = { ...config.errors };

afterEach(() => {
  Object.assign(config.errors, originalErrors);
});

const envelopeFor = (dsn: string) =>
  `${JSON.stringify({ dsn, sent_at: new Date().toISOString() })}\n{"type":"event"}\n{"message":"boom"}`;

const postReport = (body: string) =>
  fetch(`${testsBaseUrl}/error-report`, { method: 'POST', body });

describe('/error-report', () => {
  test('should not exist while web error reporting is off', async () => {
    const response = await postReport(envelopeFor('http://key@bugsink.test/1'));

    expect(response.status).toBe(404);
  });

  test('should refuse an envelope for any other project', async () => {
    config.errors.webDsn = 'http://key@127.0.0.1:1/7';

    const response = await postReport(
      envelopeFor('http://key@elsewhere.test/7')
    );

    expect(response.status).toBe(400);
  });

  test("should pass the web client's envelope on to the reporting server", async () => {
    let received: { path: string; body: string } | undefined;

    const bugsink = Bun.serve({
      port: 0,
      fetch: async (request) => {
        received = {
          path: new URL(request.url).pathname,
          body: await request.text()
        };

        return new Response('{}');
      }
    });

    try {
      const dsn = `http://key@127.0.0.1:${bugsink.port}/7`;

      config.errors.webDsn = dsn;

      const envelope = envelopeFor(dsn);
      const response = await postReport(envelope);

      expect(response.status).toBe(200);
      expect(received).toEqual({ path: '/api/7/envelope/', body: envelope });
    } finally {
      bugsink.stop(true);
    }
  });
});

import { ActivityLogType } from '@sharkord/shared';
import { afterEach, describe, expect, spyOn, test } from 'bun:test';
import { eq } from 'drizzle-orm';
import net from 'net';
import { uploadFile } from '../../__tests__/helpers';
import { tdb } from '../../__tests__/setup';
import { config } from '../../config';
import { activityLog } from '../../db/schema';
import { createSessionToken } from '../../helpers/sessions';
import * as errorReporting from '../../utils/error-reporting';

const originalUploads = { ...config.uploads };

afterEach(() => {
  Object.assign(config.uploads, originalUploads);
});

// a clamd stand in: reads the stream to its zero length end, then answers with what was asked
const startFakeClamd = (answer: (body: string) => string) =>
  new Promise<{ port: number; close: () => void }>((resolve) => {
    const server = net.createServer((socket) => {
      let received = Buffer.alloc(0);

      socket.on('data', (data) => {
        received = Buffer.concat([received, Buffer.from(data)]);

        if (received.subarray(-4).equals(Buffer.alloc(4))) {
          socket.end(`${answer(received.toString())}\0`);
        }
      });
    });

    server.listen(0, '127.0.0.1', () => {
      const { port } = server.address() as net.AddressInfo;

      resolve({ port, close: () => server.close() });
    });
  });

const textFile = (content: string) =>
  new File([new Blob([content], { type: 'text/plain' })], 'note.txt', {
    type: 'text/plain'
  });

describe('/upload with ClamAV', () => {
  test('should keep a file that scans clean', async () => {
    const clamd = await startFakeClamd(() => 'stream: OK');

    config.uploads.clamavHost = '127.0.0.1';
    config.uploads.clamavPort = clamd.port;

    try {
      const token = await createSessionToken(1, 0, undefined);
      const response = await uploadFile(textFile('hello'), token);

      expect(response.status).toBe(200);
    } finally {
      clamd.close();
    }
  });

  test('should refuse a file clamd finds malware in, log it and report it', async () => {
    const reportWarning = spyOn(errorReporting, 'reportWarning');
    const clamd = await startFakeClamd((body) =>
      body.includes('EICAR')
        ? 'stream: Eicar-Test-Signature FOUND'
        : 'stream: OK'
    );

    config.uploads.clamavHost = '127.0.0.1';
    config.uploads.clamavPort = clamd.port;

    try {
      const token = await createSessionToken(1, 0, undefined);
      const response = await uploadFile(textFile('X5O EICAR test'), token);

      expect(response.status).toBe(422);
      expect(await response.json()).toHaveProperty(
        'error',
        'This file was blocked because it contains malware.'
      );

      await Bun.sleep(20);

      const entries = await tdb
        .select({ userId: activityLog.userId, details: activityLog.details })
        .from(activityLog)
        .where(eq(activityLog.type, ActivityLogType.BLOCKED_UPLOAD));

      expect(entries).toEqual([
        {
          userId: 1,
          details: { fileName: 'note.txt', signature: 'Eicar-Test-Signature' }
        }
      ]);
      expect(reportWarning).toHaveBeenCalledWith(
        'Blocked an upload: Eicar-Test-Signature'
      );
    } finally {
      clamd.close();
    }
  });

  test('should let a file through when clamd is down, unless set to fail closed', async () => {
    config.uploads.clamavHost = '127.0.0.1';
    config.uploads.clamavPort = 1;

    const token = await createSessionToken(1, 0, undefined);
    const open = await uploadFile(textFile('hello'), token);

    expect(open.status).toBe(200);

    config.uploads.clamavFailClosed = true;

    const closed = await uploadFile(textFile('hello'), token);

    expect(closed.status).toBe(503);
  });

  test('should not scan when no clamd is set', async () => {
    const token = await createSessionToken(1, 0, undefined);
    const response = await uploadFile(textFile('X5O EICAR test'), token);

    expect(response.status).toBe(200);
  });
});

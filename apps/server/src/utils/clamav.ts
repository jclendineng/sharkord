import fs from 'fs';
import net from 'net';

const CHUNK_SIZE = 64 * 1024;
const TIMEOUT_MS = 30_000;

type TScanResult =
  | { status: 'clean' }
  | { status: 'infected'; signature: string }
  | { status: 'unavailable'; error: string };

// clamd's INSTREAM: the file in chunks, each led by its length as four big endian bytes, a zero
// length to end, then one answer such as "stream: OK" or "stream: Eicar-Signature FOUND". no
// package for it, the protocol is this small
const scanFile = (filePath: string, host: string, port: number) =>
  new Promise<TScanResult>((resolve) => {
    let answer = '';
    let settled = false;

    const finish = (result: TScanResult) => {
      if (settled) return;

      settled = true;
      socket.destroy();
      resolve(result);
    };

    const socket = net.createConnection({ host, port }, async () => {
      try {
        socket.write('zINSTREAM\0');

        for await (const chunk of fs.createReadStream(filePath, {
          highWaterMark: CHUNK_SIZE
        })) {
          const length = Buffer.alloc(4);

          length.writeUInt32BE((chunk as Buffer).length);
          socket.write(length);
          socket.write(chunk as Buffer);
        }

        socket.write(Buffer.alloc(4));
      } catch (error) {
        finish({ status: 'unavailable', error: String(error) });
      }
    });

    socket.setTimeout(TIMEOUT_MS, () =>
      finish({ status: 'unavailable', error: 'timed out' })
    );
    socket.on('error', (error) =>
      finish({ status: 'unavailable', error: error.message })
    );
    socket.on('data', (data) => {
      answer += data.toString();
    });
    socket.on('end', () => {
      const text = answer.replace(/\0/g, '').trim();
      const found = text.match(/^stream: (.+) FOUND$/);

      if (found) {
        finish({ status: 'infected', signature: found[1]! });
      } else if (text === 'stream: OK') {
        finish({ status: 'clean' });
      } else {
        finish({ status: 'unavailable', error: text || 'no answer' });
      }
    });
  });

export { scanFile };
export type { TScanResult };

import { TRPCError } from '@trpc/server';
import { describe, expect, test } from 'bun:test';
import { initTest } from '../../__tests__/helpers';
import { appRouter } from '../index';

// every query and mutation, called by the low permission user with input it should never
// accept. any refusal is fine; an internal error means a procedure trusted its input or its
// caller somewhere it shouldn't. subscriptions are left out, they need a socket
const HOSTILE_INPUTS: unknown[] = [
  undefined,
  null,
  {},
  'x'.repeat(100_000),
  { id: -1, channelId: -1, userId: -1, messageId: -1, fileId: -1, roleId: -1 },
  { id: 1, channelId: 5, userId: 1, messageId: 1, roleId: 1 },
  {
    id: Number.MAX_SAFE_INTEGER,
    channelId: 1.5,
    userId: '1',
    content: 'x'.repeat(100_000),
    name: '',
    identity: '<script>alert(1)</script>'
  }
];

type TProcedure = { _def: { type: string } };

const procedures = Object.entries(
  (appRouter as unknown as { _def: { procedures: Record<string, TProcedure> } })
    ._def.procedures
).filter(([, procedure]) => procedure._def.type !== 'subscription');

const callPath = (caller: unknown, path: string, input: unknown) => {
  let target = caller as Record<string, unknown>;

  for (const segment of path.split('.')) {
    target = target[segment] as Record<string, unknown>;
  }

  return (target as unknown as (input: unknown) => Promise<unknown>)(input);
};

describe('hostile input', () => {
  test('should have procedures to try', () => {
    expect(procedures.length).toBeGreaterThan(50);
  });

  test('should never answer hostile input with an internal error', async () => {
    const { caller } = await initTest(2);
    const failures: string[] = [];

    for (const [path] of procedures) {
      for (const input of HOSTILE_INPUTS) {
        try {
          await callPath(caller, path, input);
        } catch (error) {
          if (
            error instanceof TRPCError &&
            error.code === 'INTERNAL_SERVER_ERROR'
          ) {
            failures.push(
              `${path} ${JSON.stringify(input)?.slice(0, 60)}: ${error.message}`
            );
          }
        }
      }
    }

    expect(failures).toEqual([]);
  }, 120_000);
});

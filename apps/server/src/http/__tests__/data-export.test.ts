import { describe, expect, test } from 'bun:test';
import { testsBaseUrl } from '../../__tests__/setup';
import { createSessionToken } from '../../helpers/sessions';

const getExport = (token?: string) =>
  fetch(`${testsBaseUrl}/export`, {
    headers: token ? { Authorization: `Bearer ${token}` } : {}
  });

describe('/export', () => {
  test('should refuse a request without a sign in', async () => {
    const response = await getExport();

    expect(response.status).toBe(401);
  });

  test("should hand back the owner's account and only their own messages", async () => {
    const token = await createSessionToken(1, 0, undefined);
    const response = await getExport(token);

    expect(response.status).toBe(200);
    expect(response.headers.get('Content-Disposition')).toContain('attachment');

    const data = await response.json();

    expect(data.account).toMatchObject({ id: 1, identity: 'testowner' });
    expect(data.messages).toHaveLength(1);
    expect(data.messages[0]).toMatchObject({
      content: 'Test message',
      channelName: 'General',
      isDirectMessage: false,
      files: []
    });
  });

  test('should include direct messages the person wrote', async () => {
    const token = await createSessionToken(3, 0, undefined);
    const response = await getExport(token);
    const data = await response.json();

    expect(data.messages).toHaveLength(1);
    expect(data.messages[0]).toMatchObject({
      content: 'Hello User B',
      isDirectMessage: true
    });
  });
});

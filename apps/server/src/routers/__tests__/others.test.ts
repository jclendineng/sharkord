import {
  ActivityLogType,
  Permission,
  STORAGE_MAX_AVATAR_SIZE,
  STORAGE_MAX_BANNER_SIZE,
  STORAGE_MAX_FILE_SIZE,
  STORAGE_MAX_FILES_PER_MESSAGE,
  type TTempFile
} from '@sharkord/shared';
import { describe, expect, spyOn, test } from 'bun:test';
import { eq } from 'drizzle-orm';
import {
  getCaller,
  initTest,
  login,
  uploadFile
} from '../../__tests__/helpers';
import { TEST_SECRET_TOKEN } from '../../__tests__/seed';
import { tdb } from '../../__tests__/setup';
import { getSettings } from '../../db/queries/server';
import { activityLog, logins, rolePermissions, users } from '../../db/schema';
import * as loginHelpers from '../../helpers/logins';
import { pluginManager } from '../../plugins';
import { drainLoginsQueue } from '../../queues/logins';
import { SERVER_VERSION } from '../../utils/env';

describe('others router', () => {
  test('should throw when user tries to join with no handshake', async () => {
    const { caller } = await getCaller(1);

    await expect(
      caller.others.joinServer({
        handshakeHash: ''
      })
    ).rejects.toThrow('Invalid handshake hash');
  });

  test('should allow user to join with valid handshake', async () => {
    const joiningUserId = 1;

    const { caller } = await getCaller(joiningUserId);
    const { handshakeHash } = await caller.others.handshake();

    const result = await caller.others.joinServer({
      handshakeHash
    });

    expect(result).toHaveProperty('categories');
    expect(result).toHaveProperty('channels');
    expect(result).toHaveProperty('users');
    expect(result).toHaveProperty('serverId');
    expect(result).toHaveProperty('serverName');
    expect(result).toHaveProperty('ownUserId');
    expect(result).toHaveProperty('voiceMap');
    expect(result).toHaveProperty('roles');
    expect(result).toHaveProperty('emojis');
    expect(result).toHaveProperty('channelPermissions');
    expect(result).toHaveProperty('commands');
    expect(result).toHaveProperty('pluginIdsWithComponents');

    expect(result.ownUserId).toBe(joiningUserId);
    expect(result.serverVersion).toBe(SERVER_VERSION);

    for (const user of result.users) {
      expect(user._identity).toBeUndefined();
    }
  });

  test('should ask for password if server has one set', async () => {
    const { caller } = await initTest(1);
    const { hasPassword } = await caller.others.handshake();

    expect(hasPassword).toBe(false);

    await caller.others.updateSettings({
      password: 'testpassword'
    });

    const { hasPassword: hasPasswordAfter } = await caller.others.handshake();

    expect(hasPasswordAfter).toBe(true);
  });

  test('should record the login when the location lookup fails', async () => {
    // a dns blocker or an offline server, the login has to be stored without a location
    spyOn(loginHelpers, 'getIpInfo').mockRejectedValue(
      new Error('getaddrinfo ENOTFOUND ipinfo.io')
    );

    await initTest(2);
    await drainLoginsQueue();

    const savedLogin = await tdb
      .select({ ip: logins.ip, country: logins.country })
      .from(logins)
      .where(eq(logins.userId, 2))
      .get();

    expect(savedLogin).toBeDefined();
    expect(savedLogin?.ip).toBeTruthy();
    expect(savedLogin?.country).toBeNull();

    const { initialData } = await initTest(2);

    expect(initialData.showWelcomeDialog).toBe(false);
  });

  test('should only ask for password on first join when setting is enabled', async () => {
    const { caller } = await initTest(1);

    // joining queues the login row rather than awaiting it, and "has this user joined before"
    // reads that row. without the drain this passes only when a full run happens to give the
    // queue enough turns, and fails when the file runs alone
    await drainLoginsQueue();

    await caller.others.updateSettings({
      password: 'testpassword',
      onlyAskForPasswordOnFirstJoin: true
    });

    const { hasPassword: ownerHasPassword } = await caller.others.handshake();

    expect(ownerHasPassword).toBe(false);

    const { caller: secondUserCaller } = await getCaller(2);
    const { hasPassword: secondUserHasPassword } =
      await secondUserCaller.others.handshake();

    expect(secondUserHasPassword).toBe(true);
  });

  test('should reject a wrong server password of either length', async () => {
    const { caller } = await initTest(1);

    await caller.others.updateSettings({
      password: 'testpassword',
      onlyAskForPasswordOnFirstJoin: false
    });

    const { caller: secondUserCaller } = await getCaller(2);
    const { handshakeHash } = await secondUserCaller.others.handshake();

    // safeCompare returns early on a length mismatch and runs timingSafeEqual otherwise,
    // so both shapes are worth covering
    await expect(
      secondUserCaller.others.joinServer({ handshakeHash, password: 'short' })
    ).rejects.toThrow('Invalid password');

    await expect(
      secondUserCaller.others.joinServer({
        handshakeHash,
        password: 'testpasswerd'
      })
    ).rejects.toThrow('Invalid password');

    const joined = await secondUserCaller.others.joinServer({
      handshakeHash,
      password: 'testpassword'
    });

    expect(joined.ownUserId).toBe(2);
  });

  test('should require password for first join and skip it afterwards when setting is enabled', async () => {
    const { caller } = await initTest(1);

    await caller.others.updateSettings({
      password: 'testpassword',
      onlyAskForPasswordOnFirstJoin: true
    });

    const { caller: secondUserCaller } = await getCaller(2);
    const { handshakeHash } = await secondUserCaller.others.handshake();

    await expect(
      secondUserCaller.others.joinServer({
        handshakeHash
      })
    ).rejects.toThrow('Invalid password');

    await secondUserCaller.others.joinServer({
      handshakeHash,
      password: 'testpassword'
    });

    // the skip-it-afterwards half depends on this join's login row being written
    await drainLoginsQueue();

    const { hasPassword } = await secondUserCaller.others.handshake();

    expect(hasPassword).toBe(false);

    const { handshakeHash: secondHandshakeHash } =
      await secondUserCaller.others.handshake();

    await expect(
      secondUserCaller.others.joinServer({
        handshakeHash: secondHandshakeHash
      })
    ).resolves.toBeDefined();
  });

  test('should update server settings', async () => {
    const { caller } = await initTest(1);

    const newSettings = {
      name: 'Updated Test Server',
      description: 'An updated description',
      allowNewUsers: false,
      directMessagesEnabled: false,
      storageUploadEnabled: false,
      storageFileSharingInDirectMessages: false,
      storageQuota: 10 * 1024 * 1024 * 1024,
      storageMaxAvatarSize: 2 * 1024 * 1024,
      storageMaxBannerSize: 4 * 1024 * 1024,
      storageMaxFilesPerMessage: 6,
      webRtcSimulcastEnabled: true,
      storageImageOptimizationEnabled: true,
      storageImageOptimizationQuality: 72
    };

    await caller.others.updateSettings(newSettings);

    const settings = await caller.others.getSettings();

    expect(settings.name).toBe(newSettings.name);
    expect(settings.description).toBe(newSettings.description);
    expect(settings.allowNewUsers).toBe(newSettings.allowNewUsers);
    expect(settings.directMessagesEnabled).toBe(
      newSettings.directMessagesEnabled
    );
    expect(settings.storageUploadEnabled).toBe(
      newSettings.storageUploadEnabled
    );
    expect(settings.storageFileSharingInDirectMessages).toBe(
      newSettings.storageFileSharingInDirectMessages
    );
    expect(settings.storageQuota).toBe(newSettings.storageQuota);
    expect(settings.storageMaxAvatarSize).toBe(
      newSettings.storageMaxAvatarSize
    );
    expect(settings.storageMaxBannerSize).toBe(
      newSettings.storageMaxBannerSize
    );
    expect(settings.storageMaxFilesPerMessage).toBe(
      newSettings.storageMaxFilesPerMessage
    );
    expect(settings.webRtcSimulcastEnabled).toBe(
      newSettings.webRtcSimulcastEnabled
    );
    expect(settings.storageImageOptimizationEnabled).toBe(
      newSettings.storageImageOptimizationEnabled
    );
    expect(settings.storageImageOptimizationQuality).toBe(
      newSettings.storageImageOptimizationQuality
    );
  });

  test('should refuse a per-message file cap send-message could never honour', async () => {
    const { caller } = await initTest(1);

    // send-message rejects at STORAGE_MAX_FILES_PER_MESSAGE in zod before it reads this
    // setting, so anything above it is a limit the server would never apply
    await expect(
      caller.others.updateSettings({
        storageMaxFilesPerMessage: STORAGE_MAX_FILES_PER_MESSAGE + 1
      })
    ).rejects.toThrow();

    await caller.others.updateSettings({
      storageMaxFilesPerMessage: STORAGE_MAX_FILES_PER_MESSAGE
    });

    const settings = await caller.others.getSettings();

    expect(settings.storageMaxFilesPerMessage).toBe(
      STORAGE_MAX_FILES_PER_MESSAGE
    );
  });

  test('should refuse size limits above the most the server supports', async () => {
    const { caller } = await initTest(1);
    const before = await caller.others.getSettings();

    for (const limit of [
      { storageUploadMaxFileSize: STORAGE_MAX_FILE_SIZE + 1 },
      { storageMaxAvatarSize: STORAGE_MAX_AVATAR_SIZE + 1 },
      { storageMaxBannerSize: STORAGE_MAX_BANNER_SIZE + 1 }
    ]) {
      await expect(caller.others.updateSettings(limit)).rejects.toThrow();
    }

    const after = await caller.others.getSettings();

    expect(after.storageUploadMaxFileSize).toBe(
      before.storageUploadMaxFileSize
    );
    expect(after.storageMaxAvatarSize).toBe(before.storageMaxAvatarSize);
    expect(after.storageMaxBannerSize).toBe(before.storageMaxBannerSize);
  });

  describe('storage settings permissions', () => {
    const grantOnly = async (permissions: Permission[]) => {
      await tdb
        .delete(rolePermissions)
        .where(eq(rolePermissions.roleId, 2))
        .run();

      await tdb.insert(rolePermissions).values(
        permissions.map((permission) => ({
          roleId: 2,
          permission,
          createdAt: Date.now()
        }))
      );
    };

    test('should refuse a storage field without MANAGE_STORAGE', async () => {
      await grantOnly([Permission.MANAGE_SETTINGS]);

      const { caller } = await initTest(2);

      await expect(
        caller.others.updateSettings({ storageQuota: 123 })
      ).rejects.toThrow('Insufficient permissions');
    });

    test('should allow a storage field with MANAGE_STORAGE alone', async () => {
      await grantOnly([Permission.MANAGE_STORAGE]);

      const { caller } = await initTest(2);

      await caller.others.updateSettings({ storageQuota: 123 });

      const settings = await getSettings();

      expect(settings.storageQuota).toBe(123);
    });

    test('should refuse a non-storage field with MANAGE_STORAGE alone', async () => {
      await grantOnly([Permission.MANAGE_STORAGE]);

      const { caller } = await initTest(2);

      await expect(
        caller.others.updateSettings({ name: 'Renamed' })
      ).rejects.toThrow('Insufficient permissions');
    });

    test('should refuse the storage settings without MANAGE_STORAGE', async () => {
      await grantOnly([Permission.MANAGE_SETTINGS]);

      const { caller } = await initTest(2);

      await expect(caller.others.getStorageSettings()).rejects.toThrow(
        'Insufficient permissions'
      );
    });

    test('should list blocked uploads newest first, with who sent them', async () => {
      await tdb.insert(activityLog).values([
        {
          userId: 2,
          type: ActivityLogType.BLOCKED_UPLOAD,
          details: { fileName: 'old.zip', signature: 'Old-Signature' },
          createdAt: 1000
        },
        {
          userId: 2,
          type: ActivityLogType.USER_KICKED,
          details: { reason: undefined },
          createdAt: 2000
        },
        {
          userId: 1,
          type: ActivityLogType.BLOCKED_UPLOAD,
          details: { fileName: 'new.exe', signature: 'New-Signature' },
          createdAt: 3000
        }
      ]);

      const { caller } = await initTest(1);
      const { blockedUploads } = await caller.others.getStorageSettings();
      const [owner, member] = await Promise.all([
        tdb
          .select({ name: users.name })
          .from(users)
          .where(eq(users.id, 1))
          .get(),
        tdb
          .select({ name: users.name })
          .from(users)
          .where(eq(users.id, 2))
          .get()
      ]);

      expect(
        blockedUploads.map(
          ({ userId, userName, fileName, signature, createdAt }) => ({
            userId,
            userName,
            fileName,
            signature,
            createdAt
          })
        )
      ).toEqual([
        {
          userId: 1,
          userName: owner!.name,
          fileName: 'new.exe',
          signature: 'New-Signature',
          createdAt: 3000
        },
        {
          userId: 2,
          userName: member!.name,
          fileName: 'old.zip',
          signature: 'Old-Signature',
          createdAt: 1000
        }
      ]);
    });

    test('should require both when the update mixes the two', async () => {
      await grantOnly([Permission.MANAGE_STORAGE]);

      const { caller } = await initTest(2);

      await expect(
        caller.others.updateSettings({ name: 'Renamed', storageQuota: 123 })
      ).rejects.toThrow('Insufficient permissions');
    });
  });

  test('should let an admin read the join password back and clear it', async () => {
    const { caller } = await initTest(1);

    await caller.others.updateSettings({ password: 'testpassword' });

    const settings = await caller.others.getSettings();

    // the form shows what is actually set, which is what makes emptying it meaningful
    expect(settings.password).toBe('testpassword');

    // the ownership credential is a different thing and stays hidden
    expect('secretToken' in settings).toBe(false);

    await caller.others.updateSettings({ password: null });

    const { caller: joiner } = await getCaller(2);
    const { hasPassword } = await joiner.others.handshake();

    expect(hasPassword).toBe(false);
  });

  test('should keep the server password when saving unrelated settings', async () => {
    const { caller } = await initTest(1);

    await caller.others.updateSettings({
      password: 'testpassword'
    });

    // the storage settings form sends exactly this shape, with no password
    await caller.others.updateSettings({
      storageUploadEnabled: false
    });

    const { caller: secondUserCaller } = await getCaller(2);
    const { hasPassword } = await secondUserCaller.others.handshake();

    expect(hasPassword).toBe(true);
  });

  test('should not touch plugins when saving unrelated settings', async () => {
    const { caller } = await initTest(1);

    let unloadCalls = 0;
    const originalUnload = pluginManager.unloadPlugins;

    pluginManager.unloadPlugins = async () => {
      unloadCalls++;
    };

    try {
      await caller.others.updateSettings({
        storageUploadEnabled: false
      });
    } finally {
      pluginManager.unloadPlugins = originalUnload;
    }

    expect(unloadCalls).toBe(0);
  });

  test('should not log the server password', async () => {
    const { caller } = await initTest(1);

    await caller.others.updateSettings({
      name: 'Logged Server',
      password: 'testpassword'
    });

    await Bun.sleep(20);

    const entries = await tdb
      .select({ details: activityLog.details })
      .from(activityLog)
      .where(eq(activityLog.type, ActivityLogType.EDIT_SERVER_SETTINGS));

    expect(entries.length).toBeGreaterThan(0);
    expect(JSON.stringify(entries)).not.toContain('testpassword');
  });

  test('should not expose server secrets in get settings', async () => {
    const { caller } = await initTest(1);

    await caller.others.updateSettings({
      password: 'testpassword'
    });

    const settings = await caller.others.getSettings();

    expect('secretToken' in settings).toBe(false);
  });

  test('should throw when user lacks permissions (update settings)', async () => {
    const { caller } = await initTest(2);

    await expect(
      caller.others.updateSettings({
        name: 'Attempted Update'
      })
    ).rejects.toThrow('Insufficient permissions');
  });

  test('should throw when using invalid secret token', async () => {
    const { caller } = await initTest(2);

    await expect(
      caller.others.useSecretToken({ token: 'invalid-token' })
    ).rejects.toThrow('Invalid secret token');
  });

  test('should accept valid secret token and assign owner role', async () => {
    const { caller } = await initTest(2);

    await caller.others.useSecretToken({ token: TEST_SECRET_TOKEN });

    const allUsers = await caller.users.getAll();
    const updatedUser = allUsers.find((u) => u.id === 2);

    expect(updatedUser).toBeDefined();
    expect(updatedUser?.roleIds).toContain(1);
  });

  test('should reject a second ownership claim instead of crashing', async () => {
    const { caller } = await initTest(2);

    await caller.others.useSecretToken({ token: TEST_SECRET_TOKEN });

    await expect(
      caller.others.useSecretToken({ token: TEST_SECRET_TOKEN })
    ).rejects.toThrow('You already have the owner role');
  });

  test('should log an ownership claim', async () => {
    const { caller } = await initTest(2);

    await caller.others.useSecretToken({ token: TEST_SECRET_TOKEN });

    await Bun.sleep(20);

    const entries = await tdb
      .select({ userId: activityLog.userId })
      .from(activityLog)
      .where(eq(activityLog.type, ActivityLogType.USER_CLAIMED_OWNERSHIP));

    expect(entries.length).toBe(1);
    expect(entries[0]!.userId).toBe(2);
  });

  test('should rate limit repeated secret token attempts', async () => {
    const { caller } = await initTest(2);

    for (let i = 0; i < 5; i++) {
      await expect(
        caller.others.useSecretToken({ token: 'invalid-token' })
      ).rejects.toThrow('Invalid secret token');
    }

    await expect(
      caller.others.useSecretToken({ token: 'invalid-token' })
    ).rejects.toThrow('Too many requests. Please try again shortly.');
  });

  test('should refuse a gif as the server icon', async () => {
    const { caller, mockedToken } = await initTest();
    const file = new File(['GIF89a animation'], 'moving.gif', {
      type: 'image/gif'
    });
    const uploadResponse = await uploadFile(file, mockedToken);
    const { id } = (await uploadResponse.json()) as TTempFile;

    await expect(caller.others.changeLogo({ fileId: id })).rejects.toThrow(
      "GIFs can't be used as an avatar or server icon."
    );
  });

  test('should change logo', async () => {
    const { caller } = await initTest(1);

    const response = await login('testowner', 'password123');
    const { token } = (await response.json()) as { token: string };

    const logoFile = new File(['logo content'], 'logo.png', {
      type: 'image/png'
    });

    const uploadResponse = await uploadFile(logoFile, token);
    const tempFile = (await uploadResponse.json()) as TTempFile;

    expect(tempFile).toBeDefined();
    expect(tempFile.id).toBeDefined();

    const settingsBefore = await caller.others.getSettings();

    expect(settingsBefore.logo).toBeNull();

    await caller.others.changeLogo({ fileId: tempFile.id });

    const settingsAfter = await caller.others.getSettings();

    expect(settingsAfter.logo).toBeDefined();
    expect(settingsAfter.logo?.originalName).toBe(logoFile.name);

    await caller.others.changeLogo({});

    const settingsAfterRemoval = await caller.others.getSettings();

    expect(settingsAfterRemoval.logo).toBeNull();
  });

  test('should not let a user without MANAGE_SETTINGS change the logo', async () => {
    const { caller: admin, mockedToken: adminToken } = await initTest(1);

    const logoFile = new File(['owner logo'], 'owner-logo.png', {
      type: 'image/png'
    });
    const uploadResponse = await uploadFile(logoFile, adminToken);
    const tempFile = (await uploadResponse.json()) as TTempFile;

    await admin.others.changeLogo({ fileId: tempFile.id });

    const { caller: user } = await initTest(2);

    await expect(user.others.changeLogo({})).rejects.toThrow(
      'Insufficient permissions'
    );

    await expect(
      user.others.changeLogo({ fileId: 'does-not-exist' })
    ).rejects.toThrow('Insufficient permissions');

    const settings = await admin.others.getSettings();

    expect(settings.logo?.originalName).toBe('owner-logo.png');
  });

  test('should keep the existing logo when a replacement cannot be saved', async () => {
    const { caller, mockedToken: token } = await initTest();

    const logoFile = new File(['a logo'], 'keep-me.png', { type: 'image/png' });
    const uploadResponse = await uploadFile(logoFile, token);
    const tempFile = (await uploadResponse.json()) as TTempFile;

    await caller.others.changeLogo({ fileId: tempFile.id });

    const before = await caller.others.getSettings();

    expect(before.logo?.originalName).toBe('keep-me.png');

    // the route used to delete first and save second, so a rejected save left the server
    // with no logo at all
    await expect(
      caller.others.changeLogo({ fileId: 'does-not-exist' })
    ).rejects.toThrow();

    const after = await caller.others.getSettings();

    expect(after.logo?.originalName).toBe('keep-me.png');
  });

  // a refresh joins again, and counting those signed people out after a few refreshes
  test('should not limit joins that check no server password', async () => {
    const { caller } = await getCaller(1);

    for (let i = 0; i < 8; i++) {
      const { handshakeHash } = await caller.others.handshake();
      const joined = await caller.others.joinServer({ handshakeHash });

      expect(joined.ownUserId).toBe(1);
    }
  });

  test('should limit server password attempts, right ones included once limited', async () => {
    const { caller } = await initTest(1);

    await caller.others.updateSettings({
      password: 'testpassword',
      onlyAskForPasswordOnFirstJoin: false
    });

    const { caller: secondUserCaller } = await getCaller(2);
    const { handshakeHash } = await secondUserCaller.others.handshake();

    for (let i = 0; i < 5; i++) {
      await expect(
        secondUserCaller.others.joinServer({ handshakeHash, password: 'wrong' })
      ).rejects.toThrow('Invalid password');
    }

    await expect(
      secondUserCaller.others.joinServer({
        handshakeHash,
        password: 'testpassword'
      })
    ).rejects.toThrow('Too many requests. Please try again shortly.');
  });
});

describe('report address', () => {
  test('should be set and cleared by an admin', async () => {
    const { caller } = await initTest(1);

    await caller.others.updateSettings({ reportEmail: 'reports@example.com' });

    expect((await getSettings()).reportEmail).toBe('reports@example.com');

    await caller.others.updateSettings({ reportEmail: null });

    expect((await getSettings()).reportEmail).toBeNull();
  });

  test('should come back with the admin settings', async () => {
    const { caller } = await initTest(1);

    await caller.others.updateSettings({ reportEmail: 'reports@example.com' });

    const settings = await caller.others.getSettings();

    expect(settings.reportEmail).toBe('reports@example.com');
  });

  test('should refuse something that is not an email address', async () => {
    const { caller } = await initTest(1);

    await expect(
      caller.others.updateSettings({ reportEmail: 'not an email' })
    ).rejects.toThrow('Enter a valid email address.');

    expect((await getSettings()).reportEmail).toBeNull();
  });

  test('should refuse someone without permission to manage settings', async () => {
    const { caller } = await initTest(2);

    await expect(
      caller.others.updateSettings({ reportEmail: 'reports@example.com' })
    ).rejects.toThrow('Insufficient permissions');

    expect((await getSettings()).reportEmail).toBeNull();
  });
});

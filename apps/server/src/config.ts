import { getErrorMessage } from '@sharkord/shared';
import fs from 'fs/promises';
import { parse, stringify } from 'ini';
import { isIP } from 'net';
import z from 'zod';
import { applyEnvOverrides } from './helpers/apply-env-overrides';
import { closeOpenCorsDefault } from './helpers/close-open-cors-default';
import { ensureServerDirs } from './helpers/ensure-server-dirs';
import { getPrivateIp, getPublicIp } from './helpers/network';
import { CONFIG_INI_PATH } from './helpers/paths';
import { raiseRateLimitDefaults } from './helpers/raise-rate-limit-defaults';
import { deepMerge } from './utils/deep-merge';
import { IS_DEVELOPMENT, IS_TEST } from './utils/env';

const deepFreeze = <T>(value: T): T => {
  if (value && typeof value === 'object' && !Object.isFrozen(value)) {
    Object.freeze(value);
    Object.values(value).forEach(deepFreeze);
  }

  return value;
};

// apps/push-relay as deployed for the published app
const DEFAULT_PUSH_RELAY_URL = 'https://sharkord-push-relay.compmx.workers.dev';

const zRateLimiter = z.object({
  maxRequests: z.coerce.number().int().positive(),
  windowMs: z.coerce.number().int().positive()
});

const zFailedAttemptsLimiter = z.object({
  maxFailures: z.coerce.number().int().positive(),
  windowMs: z.coerce.number().int().positive(),
  blockMs: z.coerce.number().int().positive(),
  maxBlockMs: z.coerce.number().int().positive()
});

const zConfig = z.object({
  server: z.object({
    host: z.string().trim(),
    port: z.coerce.number().int().positive(),
    // the path a reverse proxy serves sharkord under, like /sharkord, empty at the root. with no
    // trailing slash, and stripped from every request whether or not the proxy already did
    basePath: z
      .string()
      .trim()
      .regex(
        /^(\/[\w.~-]+)*$/,
        'basePath looks like /sharkord, with no trailing slash'
      ),
    debug: z.coerce.boolean(),
    backupDatabase: z.coerce.boolean(),
    // daily copies of the database kept in backups/, the oldest removed first. 0 turns them off
    dailyBackups: z.coerce.number().int().min(0),
    maxRequestBodyBytes: z.coerce.number().int().positive(),
    allowedOrigins: z
      .preprocess(
        (value) => {
          if (Array.isArray(value)) return value;
          if (typeof value === 'string') return value.split(',');

          return [value];
        },
        z.array(z.string().trim().min(1))
      )
      .default([]),
    trustedProxies: z
      .preprocess(
        (value) => {
          if (Array.isArray(value)) return value;
          if (typeof value === 'string') return value.split(',');

          return [value];
        },
        z.array(z.string().trim().min(1))
      )
      .default([])
  }),
  oidc: z.object({
    enabled: z.coerce.boolean(),
    issuer: z.string(),
    clientId: z.string(),
    clientSecret: z.string(),
    redirectUri: z.string(),
    disableLocalLogin: z.coerce.boolean()
  }),
  push: z.object({
    // the relay every notification goes through, which holds the app's apns keys. empty is the
    // one the published app uses, a fork with its own app build sets its own
    relayUrl: z
      .string()
      .trim()
      .transform((url) => url || DEFAULT_PUSH_RELAY_URL),
    // whether push is on at all, mirrored with the settings screens by helpers/config-file-sync,
    // which reads it from the file. kept as it is here so a value it does not understand never
    // throws the whole file away
    relayEnabled: z.unknown().optional()
  }),
  // mirrored with the settings screens by helpers/config-file-sync, which owns these keys, so
  // they are kept as they are here rather than given defaults
  registration: z.record(z.string(), z.unknown()).default({}),
  storage: z.record(z.string(), z.unknown()).default({}),
  gifs: z.record(z.string(), z.unknown()).default({}),
  // a sentry compatible server (bugsink, glitchtip, sentry) errors are reported to. dsn is the
  // server's project, webDsn the web client's, which reaches it through /error-report. empty is off
  errors: z.object({
    dsn: z.string().trim(),
    webDsn: z.string().trim()
  }),
  // how many days activity log entries are kept, 0 keeps them for good. joins and disconnects,
  // one of each for every reconnect, have a shorter limit of their own
  activityLog: z.object({
    keepDays: z.coerce.number().int().min(0),
    connectionsKeepDays: z.coerce.number().int().min(0)
  }),
  // an optional clamd that every upload is scanned with before it can be used. empty is off
  uploads: z.object({
    clamavHost: z.string().trim(),
    clamavPort: z.coerce.number().int().positive(),
    // refuse uploads while clamd can't be reached, rather than let them through unscanned
    clamavFailClosed: z.coerce.boolean()
  }),
  webRtc: z.object({
    port: z.coerce.number().int().positive(),
    // :: listens on ipv6 as well as ipv4 where the host allows it, opt in since a container
    // without ipv6 would fail to bind it and lose voice entirely
    listenIp: z.string().refine((ip) => isIP(ip) !== 0, 'Invalid listen ip'),
    announcedAddress: z.string(),
    announcedAddressV6: z.string(),
    internalAnnouncedAddress: z.string(),
    maxBitrate: z.coerce.number().int().positive()
  }),
  rateLimiters: z.object({
    sendAndEditMessage: zRateLimiter,
    deleteMessage: zRateLimiter,
    joinVoiceChannel: zRateLimiter,
    moveMembers: zRateLimiter,
    login: zRateLimiter,
    loginIdentity: zRateLimiter,
    loginLockout: zFailedAttemptsLimiter,
    loginAccountBackoff: zFailedAttemptsLimiter,
    joinServer: zRateLimiter,
    upload: zRateLimiter,
    dataExport: zRateLimiter,
    errorReport: zRateLimiter,
    search: zRateLimiter,
    signalTyping: zRateLimiter,
    getMessages: zRateLimiter,
    markAsRead: zRateLimiter,
    toggleMessageReaction: zRateLimiter,
    addEmoji: zRateLimiter,
    openDirectMessage: zRateLimiter,
    handshake: zRateLimiter,
    updatePassword: zRateLimiter,
    revokeSession: zRateLimiter,
    loginLink: zRateLimiter,
    webhook: zRateLimiter,
    adminCreate: zRateLimiter,
    voiceTransport: zRateLimiter,
    voiceStream: zRateLimiter,
    voiceReaction: zRateLimiter,
    soundboardPlay: zRateLimiter,
    useSecretToken: zRateLimiter,
    pluginExecute: zRateLimiter,
    pluginInstall: zRateLimiter,
    pluginManage: zRateLimiter,
    messageAction: zRateLimiter,
    pluginRoute: zRateLimiter,
    oidc: zRateLimiter,
    pushDevice: zRateLimiter
  })
});

type TConfig = z.infer<typeof zConfig>;

const defaultConfig: TConfig = {
  server: {
    host: '',
    port: 4991,
    basePath: '',
    debug: IS_DEVELOPMENT,
    backupDatabase: true,
    dailyBackups: 7,
    maxRequestBodyBytes: 256 * 1024,
    // the web client is served by the server itself, so only another site would need this.
    // development keeps every origin, since vite serves the client from its own port
    allowedOrigins: IS_DEVELOPMENT && !IS_TEST ? ['*'] : [],
    // a proxy on the same host only. trusting the private ranges let any machine on the lan
    // claim any address in x-forwarded-for, which reset its rate limits and dodged ip bans.
    // a proxy on another machine or in another container is added by its address
    trustedProxies: ['127.0.0.1', '::1']
  },
  oidc: {
    enabled: false,
    issuer: '',
    clientId: '',
    clientSecret: '',
    redirectUri: '',
    disableLocalLogin: false
  },
  // relayEnabled is left to config-file-sync, which writes the settings' value into the file
  push: {
    relayUrl: DEFAULT_PUSH_RELAY_URL
  },
  registration: {},
  storage: {},
  gifs: {},
  errors: {
    dsn: '',
    webDsn: ''
  },
  activityLog: {
    keepDays: 365,
    connectionsKeepDays: 30
  },
  uploads: {
    clamavHost: '',
    clamavPort: 3310,
    clamavFailClosed: false
  },
  webRtc: {
    port: 40000,
    listenIp: '0.0.0.0',
    announcedAddress: '',
    // empty is off. upstream sharkord has the same key, so a server switching over keeps it
    announcedAddressV6: '',
    // empty is off. upstream sharkord has the same key, so a server switching over keeps it
    internalAnnouncedAddress: '',
    maxBitrate: 30_000_000 // 30 Mbps
  },
  rateLimiters: {
    sendAndEditMessage: {
      maxRequests: 60,
      windowMs: 60_000
    },
    // its own budget: clearing out messages one by one used up the one for sending
    deleteMessage: {
      maxRequests: 120,
      windowMs: 60_000
    },
    joinVoiceChannel: {
      maxRequests: 20,
      windowMs: 60_000
    },
    moveMembers: {
      maxRequests: 20,
      windowMs: 60_000
    },
    login: {
      maxRequests: 5,
      windowMs: 60_000
    },
    // per account rather than per address, so spreading attempts over many addresses does not
    // buy more guesses. looser than the address limit, since anyone can spend it for the owner
    loginIdentity: {
      maxRequests: 10,
      windowMs: 60_000
    },
    // wrong passwords from one address (an ipv6 /64) before it is locked out of /login
    loginLockout: {
      maxFailures: 20,
      windowMs: 15 * 60_000,
      blockMs: 15 * 60_000,
      maxBlockMs: 24 * 60 * 60_000
    },
    // wrong passwords for one account from any address. it only ever delays, never locks: a hard
    // lock would let anyone shut a member out by guessing wrong on purpose. after the first
    // minute it allows about five tries an hour, a hundred or so a day
    loginAccountBackoff: {
      maxFailures: 5,
      windowMs: 60 * 60_000,
      blockMs: 60_000,
      maxBlockMs: 60 * 60_000
    },
    joinServer: {
      maxRequests: 5,
      windowMs: 60_000
    },
    upload: {
      maxRequests: 60,
      windowMs: 60_000
    },
    // a whole account's messages in one answer, so a handful every ten minutes
    dataExport: {
      maxRequests: 3,
      windowMs: 10 * 60_000
    },
    // a browser in an error loop shouldn't flood the reporting server
    errorReport: {
      maxRequests: 30,
      windowMs: 60_000
    },
    search: {
      maxRequests: 30,
      windowMs: 60_000
    },
    signalTyping: {
      maxRequests: 40,
      windowMs: 5_000
    },
    getMessages: {
      maxRequests: 60,
      windowMs: 10_000
    },
    markAsRead: {
      maxRequests: 60,
      windowMs: 10_000
    },
    toggleMessageReaction: {
      maxRequests: 60,
      windowMs: 10_000
    },
    addEmoji: {
      maxRequests: 10,
      windowMs: 60_000
    },
    openDirectMessage: {
      maxRequests: 10,
      windowMs: 60_000
    },
    handshake: {
      maxRequests: 10,
      windowMs: 60_000
    },
    updatePassword: {
      maxRequests: 5,
      windowMs: 60_000
    },
    // signing your own old devices out one by one, nothing to guess at
    revokeSession: {
      maxRequests: 30,
      windowMs: 60_000
    },
    // a new device asks every couple of seconds whether it was approved yet
    loginLink: {
      maxRequests: 60,
      windowMs: 60_000
    },
    webhook: {
      maxRequests: 30,
      windowMs: 60_000
    },
    adminCreate: {
      maxRequests: 60,
      windowMs: 60_000
    },
    voiceTransport: {
      maxRequests: 30,
      windowMs: 60_000
    },
    voiceStream: {
      maxRequests: 200,
      windowMs: 60_000
    },
    voiceReaction: {
      maxRequests: 20,
      windowMs: 30_000
    },
    // a sound plays for everyone in the call, so it is held to fewer than reactions
    soundboardPlay: {
      maxRequests: 10,
      windowMs: 30_000
    },
    useSecretToken: {
      maxRequests: 5,
      windowMs: 60_000
    },
    pluginExecute: {
      maxRequests: 60,
      windowMs: 60_000
    },
    pluginInstall: {
      maxRequests: 10,
      windowMs: 60_000
    },
    // the web app saves a plugin's settings one key per call, so this is roomy
    pluginManage: {
      maxRequests: 120,
      windowMs: 60_000
    },
    // pinning, ending a poll and deleting an attachment, each limited on its own
    messageAction: {
      maxRequests: 120,
      windowMs: 60_000
    },
    pluginRoute: {
      maxRequests: 300,
      windowMs: 60_000
    },
    oidc: {
      maxRequests: 30,
      windowMs: 60_000
    },
    pushDevice: {
      maxRequests: 10,
      windowMs: 60_000
    }
  }
};

let config: TConfig = structuredClone(defaultConfig);

await ensureServerDirs();

const configExists = await fs.exists(CONFIG_INI_PATH);

if (!configExists) {
  // config does not exist, create it with the default config
  await fs.writeFile(CONFIG_INI_PATH, stringify(config));
} else {
  try {
    // config exists, we need to make sure it is up to date with the schema
    // to make this easy, we will read the existing config, merge it with the default config, and write it back to the file
    // this way we don't have to worry about migrating old config files when we add/remove config options
    const existingConfigText = await fs.readFile(CONFIG_INI_PATH, {
      encoding: 'utf-8'
    });

    const existingConfig = closeOpenCorsDefault(
      raiseRateLimitDefaults(parse(existingConfigText))
    );
    const mergedConfig = deepMerge(config, existingConfig);

    config = zConfig.parse(mergedConfig);

    await fs.writeFile(CONFIG_INI_PATH, stringify(config));
  } catch (error) {
    // something went wrong, just log the error and overwrite the config file with the default config
    console.error(
      `Error reading or parsing config.ini. Overwriting with default config. Error: ${getErrorMessage(error)}`
    );

    await fs.writeFile(CONFIG_INI_PATH, stringify(config));
  }
}

const envOverridesMap: Record<string, string> = {
  'server.host': 'SHARKORD_HOST',
  'server.port': 'SHARKORD_PORT',
  'server.basePath': 'SHARKORD_BASE_PATH',
  'server.debug': 'SHARKORD_DEBUG',
  'server.backupDatabase': 'SHARKORD_BACKUP_DATABASE',
  'server.dailyBackups': 'SHARKORD_DAILY_BACKUPS',
  'server.maxRequestBodyBytes': 'SHARKORD_MAX_REQUEST_BODY_BYTES',
  'server.allowedOrigins': 'SHARKORD_ALLOWED_ORIGINS',
  'server.trustedProxies': 'SHARKORD_TRUSTED_PROXIES',
  'oidc.enabled': 'SHARKORD_OIDC_ENABLED',
  'oidc.issuer': 'SHARKORD_OIDC_ISSUER',
  'oidc.clientId': 'SHARKORD_OIDC_CLIENT_ID',
  'oidc.clientSecret': 'SHARKORD_OIDC_CLIENT_SECRET',
  'oidc.redirectUri': 'SHARKORD_OIDC_REDIRECT_URI',
  'oidc.disableLocalLogin': 'SHARKORD_OIDC_DISABLE_LOCAL_LOGIN',
  'push.relayUrl': 'SHARKORD_PUSH_RELAY_URL',
  'errors.dsn': 'SHARKORD_ERROR_DSN',
  'errors.webDsn': 'SHARKORD_ERROR_WEB_DSN',
  'activityLog.keepDays': 'SHARKORD_ACTIVITY_LOG_KEEP_DAYS',
  'activityLog.connectionsKeepDays':
    'SHARKORD_ACTIVITY_LOG_CONNECTIONS_KEEP_DAYS',
  'uploads.clamavHost': 'SHARKORD_CLAMAV_HOST',
  'uploads.clamavPort': 'SHARKORD_CLAMAV_PORT',
  'uploads.clamavFailClosed': 'SHARKORD_CLAMAV_FAIL_CLOSED',
  'webRtc.port': 'SHARKORD_WEBRTC_PORT',
  'webRtc.listenIp': 'SHARKORD_WEBRTC_LISTEN_IP',
  'webRtc.announcedAddress': 'SHARKORD_WEBRTC_ANNOUNCED_ADDRESS',
  'webRtc.announcedAddressV6': 'SHARKORD_WEBRTC_ANNOUNCED_ADDRESS_V6',
  'webRtc.internalAnnouncedAddress':
    'SHARKORD_WEBRTC_INTERNAL_ANNOUNCED_ADDRESS',
  'webRtc.maxBitrate': 'SHARKORD_WEBRTC_MAX_BITRATE'
};

// validated again after the overrides, otherwise an env var could put a value
// in the config that does not match its type at all
config = zConfig.parse(applyEnvOverrides(config, envOverridesMap));
config = IS_TEST ? config : deepFreeze(config);

const SERVER_PRIVATE_IP = await getPrivateIp();

// only used as the mediasoup announced address when the operator has not set
// one, so an explicit announcedAddress makes the third party lookup pointless
const SERVER_PUBLIC_IP = config.webRtc.announcedAddress
  ? undefined
  : await getPublicIp();

export {
  config,
  deepFreeze,
  defaultConfig,
  envOverridesMap,
  SERVER_PRIVATE_IP,
  SERVER_PUBLIC_IP,
  zConfig
};

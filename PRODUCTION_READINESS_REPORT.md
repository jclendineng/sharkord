# Production Readiness Report

Audit of the Sharkord fork (`development` at 888c0e18, 2026-11-29) against `../production-readiness.md`, run before submitting iOS 1.0.1 to the App Store. Nothing was changed during the audit. The remediation plan at the end has since been carried out; see **Fixed since the audit** below, which the per-item tables do not reflect.

**What this product is.** A free, self-hosted chat server (Bun, tRPC, SQLite, mediasoup) with a web client and an iPhone, iPad and Mac app. Every server is run by whoever installs it; there is no central service, no billing and no AI. The one piece the project itself runs is the push relay (a Cloudflare Worker). Many items in the checklist are written for a hosted multi-tenant SaaS, and are marked N/A with the reason.

Statuses: ✅ done, with evidence · ⚠️ partial · ❌ missing · ➖ N/A · ❓ can't be verified from the code.

## Summary

| Section | ✅ | ⚠️ | ❌ | ➖ | ❓ |
|---|---|---|---|---|---|
| 1. Data model & database | 5 | 3 | 3 | 2 | 0 |
| 2. Authentication & sessions | 5 | 1 | 2 | 1 | 1 |
| 3. Authorization & tenancy | 2 | 0 | 0 | 2 | 1 |
| 4. Input, encoding & validation | 3 | 4 | 0 | 1 | 0 |
| 5. Security | 3 | 2 | 4 | 1 | 2 |
| 6. Compliance | 0 | 3 | 0 | 7 | 0 |
| 7. Infrastructure & deployment | 2 | 6 | 3 | 2 | 1 |
| 8. Background work & integrations | 4 | 1 | 2 | 3 | 1 |
| 9. Public API | 2 | 1 | 2 | 2 | 0 |
| 10. Billing | 0 | 0 | 0 | 9 | 0 |
| 11. AI features | 0 | 0 | 0 | 8 | 0 |
| 12. Observability & operations | 1 | 3 | 5 | 1 | 2 |
| 13. Testing | 5 | 2 | 0 | 0 | 0 |
| 14. User experience | 6 | 2 | 0 | 1 | 1 |
| 15. Code health & documentation | 8 | 2 | 2 | 0 | 0 |
| **Total** | **46** | **30** | **23** | **40** | **9** |

## Top 10 risks

Ranked by blast radius for the servers that run this code, and for the one server the project runs itself (chat.livingroomplay.com, which App Review uses).

1. **No routine database backups.** `db/migrate.ts:107` takes a `VACUUM INTO` copy only when migrations are about to run. Nothing backs the database up on a schedule, and no restore has ever been tested. A disk failure or a bad delete loses every message, account and file record on a server. The demo server App Review uses is in the same position.
2. **Sessions never expire.** `helpers/sessions.ts:11` signs a JWT with no expiry, on purpose (a week's expiry signed people out). A stolen token stays valid until the user ends that session from the devices list or changes their password. This is a deliberate product choice, but it has no idle timeout either.
3. **No error tracking or alerting.** Errors go to `logs/error.log` through winston (`logger.ts`). Nobody is told when the server, the push relay or the demo server breaks. App Review could hit a dead demo server and nobody would know.
4. **CORS allows every origin by default.** `config.ts:160` sets `allowedOrigins: ['*']`, and `http/helpers.ts:136` allows every header. Auth is a bearer token, not a cookie, so this does not by itself allow cross-site requests with the user's credentials. It still lets any web page call a server's HTTP routes from a visitor's browser.
5. **No vulnerability disclosure process.** There is no `SECURITY.md` or `security.txt`, so someone who finds a hole in a server people self-host has no private way to report it.
6. **npm dependencies are not scanned.** `.github/dependabot.yml` covers only GitHub Actions. CodeQL default setup is on, but nothing flags a vulnerable npm or Swift package.
7. **Single owner, single account.** The repo, the image on ghcr and the push relay sit on one personal GitHub account (the org move is still open). The bus factor is one, and no change gets a second reviewer.
8. **Updates take the server down.** One container, restarted by hand from Unraid. A plain Update in Unraid once restarted the old image without pulling. There is no health-gated rollout and no automatic rollback; rolling back means picking a `:sha-` tag by hand.
9. **Uploads are not scanned.** `http/upload.ts:82` enforces the size limit and files are served with `nosniff` and `attachment` outside an allow list (`http/public.ts:106`), so they can't execute in the browser. Nothing checks them for malware before other members download them.
10. **No data export.** A user can delete their account (`helpers/delete-user-account.ts`, which cascades) but can't download their messages and files first. Admins can't export a server either, apart from copying the data folder.

## Results by section

### 1. Data model & database

| Item | Status | Evidence |
|---|---|---|
| Designed schema | ✅ | `apps/server/src/db/schema.ts`, foreign keys with `onDelete: 'cascade'`, enums for status columns (AGENTS.md, Lifecycle state). |
| Survives "one small change" | ✅ | 80 Drizzle migrations applied in order at startup (`db/migrations`, `db/migrate.ts`). |
| Migrations roll back | ⚠️ | Forward only. `db/migrate.ts:107` copies the database before pending migrations run, so a failed upgrade can be restored by hand. There are no down migrations. |
| No long locks | ⚠️ | SQLite locks the whole file during a migration. Migrations run at startup, before the server listens, so users see the server as down rather than slow. |
| Indexes for large tables | ✅ | Composite indexes per AGENTS.md (`logins_user_created_idx`, `channels_category_position_idx`); load tested with 1000 members (`packages/e2e`, `test:load`). |
| Connection pooling | ➖ | SQLite runs in process; there is no connection to pool. |
| Nightly backups | ❌ | No scheduled backup; only the pre-migration copy. |
| Tested restore | ❌ | No restore procedure or test found. |
| Point-in-time recovery | ❌ | None. WAL is in use, but nothing ships it anywhere. |
| Soft deletes | ⚠️ | Invites are marked deleted (`schema.ts:659`, migration 0073). Messages, channels and users are hard deleted with cascades. |
| UTC timestamps | ✅ | Every timestamp is epoch milliseconds (`createdAt: Date.now()`), rendered in local time by the clients. |
| Money as integers | ➖ | No money is handled. |
| Retention rules | ✅ | Per-channel Delete Old Messages (`helpers/message-retention.ts`), stale upload sweep and orphan file cleanup crons (`crons/`). |

### 2. Authentication & sessions

| Item | Status | Evidence |
|---|---|---|
| `+` in email | ➖ | Sign in is by username, not email. OIDC passes its own identity through. |
| Reset links expire, single use | ✅ | `helpers/password-resets.ts:15` (TTL), `:56` (deleted on use, one winner under concurrency). |
| MFA with recovery | ✅ | TOTP with hashed recovery codes (`helpers/two-factor.ts:102`). |
| Sessions time out | ❌ | Deliberately none (`helpers/sessions.ts:11`). |
| Revoke every session for a user | ✅ | `routers/sessions/revoke-other-sessions.ts`, `revoke-session.ts`; a password change bumps the token version. |
| SSO | ✅ | OIDC (`helpers/oidc`, `http/oidc`), tested against `__tests__/fake-oidc-provider.ts`. |
| SAML | ❌ | Not supported. |
| SCIM | ❓ | Not supported. Matters only if an organisation runs a server against its identity provider; nobody has asked. |
| Login rate limits | ✅ | `http/login.ts:57`, limits from `config.rateLimiters.login`. |
| Sensible lockouts | ⚠️ | Per-address lockout with doubling blocks (`utils/rate-limiters/failed-attempts-limiter.ts`, e174d119). It locks the address, not the account, so a distributed guesser is only slowed by the rate limit. |

### 3. Authorization & tenancy

| Item | Status | Evidence |
|---|---|---|
| Roles deeper than admin | ✅ | Roles with per-permission grants and per-channel overrides (`role_permissions`, `channel_role_permissions`). |
| Object-level checks (IDOR) | ✅ | `helpers/assert-channel-access.ts` on every channel route, ordered checks in AGENTS.md, rejection tests per route in `routers/__tests__`. |
| Tenant isolation | ➖ | One server is one community with its own database; there are no tenants sharing a database. |
| Log in as user, audited | ➖ | Not offered at all; the moderation view and activity log (`queues/activity-log`) cover support. |
| Least privilege, including agents | ❓ | Depends on who holds the Unraid host, ghcr and App Store Connect keys. |

### 4. Input, encoding & validation

| Item | Status | Evidence |
|---|---|---|
| Server-side validation | ✅ | Every procedure validates with zod (AGENTS.md, route files). |
| Apostrophes | ✅ | Parameterised Drizzle queries; no string-built SQL found. |
| Emoji, accents, RTL | ⚠️ | Emoji and accents are used throughout (8 locales). Right-to-left layout is not handled in either client. |
| Sanitisation | ✅ | `helpers/sanitize-html.ts` on message HTML, re-checked after sanitising. |
| OWASP Top 10 | ⚠️ | SQL injection and XSS covered as above; CSRF does not apply to bearer-token auth. CSP is set on the web interface (`http/interface.ts:37`). No penetration test (see 5). |
| Uploads scanned, limited, non-executable | ⚠️ | Size limit `http/upload.ts:82`, rate limit, served `attachment` with `nosniff`. Not scanned. |
| Duplicate submits | ⚠️ | Rate limiters on writes; no idempotency key on message sends, so a retried send can post twice. |
| Idempotency for payments | ➖ | No payments. |

### 5. Security

| Item | Status | Evidence |
|---|---|---|
| No secrets in repo or history | ✅ | No `.env`, `.p8` or key files tracked; the only private key in history is generated inside a test (`apps/push-relay/src/__tests__/relay.test.ts`). Gitleaks was not available to scan history fully. |
| Rotated keys | ❓ | The App Store Connect key has been used from local scripts in AI sessions. Whether it should be rotated is the owner's call. |
| Packages verified | ❓ | Lockfile is frozen in CI (`bun install --frozen-lockfile`); no provenance check. |
| Dependency scanning in CI | ⚠️ | CodeQL default setup is on; Dependabot covers Actions only. |
| CORS not "allow everything" | ❌ | Default `['*']` (`config.ts:160`). |
| Security headers | ✅ | `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy` (`http/index.ts:125`), CSP and HSTS on the interface (`http/interface.ts:37,42`). |
| Encryption at rest and in transit | ⚠️ | In transit depends on the operator's proxy (TLS via Cloudflare on the project's server). Push payloads are encrypted for the device (`utils/push-encryption.ts`). Files and the database are not encrypted at rest. |
| Logs without secrets | ✅ | Activity log records who did what; no password or token values found in logger calls. |
| Penetration test | ❌ | None. |
| Security questionnaire | ➖ | No enterprise customers. |
| Disclosure process | ❌ | No `SECURITY.md` or `security.txt`. |
| Stolen laptop plan | ❌ | Not written down. The Mac holds the App Store Connect key and signing. |

### 6. Compliance

| Item | Status | Evidence |
|---|---|---|
| SOC 2 | ➖ | Free self-hosted software, no hosted service. |
| HIPAA | ➖ | No patient data. |
| BAAs | ➖ | As above. |
| View audit trails | ➖ | Not required for this product. |
| PCI | ➖ | No cards. |
| GDPR deletion | ⚠️ | Account deletion cascades (`helpers/delete-user-account.ts:126`). Pre-migration backups and log files keep old data. |
| Data residency | ➖ | The operator chooses where the server runs. |
| Access reviews | ➖ | No staff. |
| Accessibility | ⚠️ | App Store labels declare Dark Interface, Larger Text and Reduced Motion. VoiceOver isn't verified end to end. |
| Terms and privacy match the code | ⚠️ | Privacy page at livingroomplay.com/sharkord/privacy.html matches App Privacy ("Data Not Collected"). No Sharkord terms; the App Store uses Apple's standard EULA. |

### 7. Infrastructure & deployment

| Item | Status | Evidence |
|---|---|---|
| Matching environments | ⚠️ | Local dev, `:development` image and `:latest` from `main`. The project's own server runs `:development`, so it is staging and production at once. |
| Infrastructure as code | ⚠️ | Dockerfile, entrypoint and image workflows are in the repo. The Unraid template, Cloudflare Tunnel and DNS are set up by hand. |
| CI runs tests first | ✅ | `.github/workflows/ci.yml`: format, lint, types, tests, build. Images publish separately (`fork-image.yml`) and don't wait for CI. |
| One-click rollback | ⚠️ | Every build has an immutable `:sha-` tag (`fork-image.yml:46`); rolling back is editing the Unraid repository field by hand. |
| Zero-downtime deploys | ❌ | One container, restarted. |
| Feature flags | ⚠️ | Server settings switch features on and off per server; no flags for code still in progress. |
| Autoscaling | ➖ | One process per community by design; load tested at 1000 members. |
| CDN | ⚠️ | The project's server is behind Cloudflare. Not part of the product. |
| DNS and SSL renewal | ❓ | Cloudflare for the project's server; up to each operator otherwise. |
| Storage lifecycle | ✅ | `crons/cleanup-files.ts`, `crons/sweep-stale-uploads.ts`. |
| Cost alerts | ➖ | No paid usage-based services found apart from the Cloudflare Worker, which is on Cloudflare's account settings. |
| Disaster recovery plan | ❌ | None. |
| Multi-region | ❌ | Not needed contractually, but App Review and every user depend on one Unraid box. |
| Company-owned accounts | ⚠️ | The Apple developer account and bundle id are the LLC's (com.livingroomplay.sharkord). The GitHub repo and ghcr are still on a personal account (risk 7). |

### 8. Background work & integrations

| Item | Status | Evidence |
|---|---|---|
| Job queue | ✅ | `queues/` (push notifications, message metadata, activity log, logins) with `drain.ts`. In process. |
| Retries with backoff | ❌ | The push relay call (`utils/push-relay.ts`) and link preview fetches are not retried. |
| Dead-letter queue | ❌ | None; a failed push is dropped. |
| Jobs don't run twice | ✅ | One server process by design. |
| Caching with invalidation | ✅ | AGENTS.md forbids caches; the only one is a short IP lookup cache with expiry (`utils/ip-cache.ts`). |
| SPF, DKIM, DMARC | ➖ | The server sends no email. |
| Bounce handling | ➖ | As above. |
| Inbound webhooks verified | ✅ | Token per webhook compared in constant time, same answer for wrong id or token (`http/webhook.ts:23-44`). |
| Outbound webhooks retry | ➖ | No outbound webhooks. |
| Third-party format changes | ❓ | GIFs (`utils/klipy.ts`) and sounds (`utils/freesound.ts`) parse external responses; not checked against malformed ones. |
| OAuth refresh | ⚠️ | OIDC is used only to sign in, so there is no stored token to refresh. |

### 9. Public API

| Item | Status | Evidence |
|---|---|---|
| Versioned API | ⚠️ | tRPC is not versioned. The apps read the server version from `/info` and show an upgrade card for older servers (3da0453b). |
| Customer API keys | ❌ | Only per-channel webhooks. |
| API rate limits | ✅ | `rateLimitedProcedure` with `config.rateLimiters`. |
| Sandbox | ➖ | Anyone can run a server locally. |
| Cursor pagination | ✅ | `lt(createdAt, cursor)` in `routers/messages/get-messages.ts` (AGENTS.md). |
| Data export | ❌ | None (risk 10). |
| CSV import | ➖ | Nothing to import. |

### 10. Billing — ➖ all nine items

The software is free and has no payments, subscriptions or invoices.

### 11. AI features — ➖ all eight items

No AI features.

### 12. Observability & operations

| Item | Status | Evidence |
|---|---|---|
| Structured logs | ⚠️ | Plain-text winston logs to `logs/combined.log` and `error.log`; not structured or searchable. |
| Error tracking | ❌ | None. |
| External uptime checks | ❓ | None in the repo; the owner may have one. |
| Alerts | ❌ | None. |
| Dashboards | ⚠️ | Disk and storage metrics in Server Settings (`utils/metrics.ts`); no latency or error rate. |
| Tracing | ➖ | One service. |
| On-call | ❓ | One person. |
| Runbooks | ❌ | None; memory notes cover deploys only. |
| Postmortems | ❌ | None written. |
| Status page | ❌ | None. |
| Admin panel | ✅ | Server Settings with members, roles, invites, storage, plugins and the moderation view. |
| Support tooling | ⚠️ | Help page and support address; no ticketing. |

### 13. Testing

| Item | Status | Evidence |
|---|---|---|
| Unit tests | ✅ | 123 test files; every route covered per AGENTS.md. |
| Third-party integration tests | ⚠️ | Most web UI is checked by hand. OIDC has a fake provider; the push relay has its own tests (`apps/push-relay/src/__tests__`); Klipy and Freesound are untested against real responses. |
| End-to-end tests | ✅ | Playwright in `packages/e2e` (connect, auto-login, categories, DMs). |
| Load testing | ✅ | `test:load`, 1000 members. |
| Realistic test data | ✅ | `src/__tests__/seed.ts`, in-memory database per test. |
| Regression tests | ✅ | Bug fixes land with tests (for example `__tests__/transactions.test.ts`). |
| Old hardware | ⚠️ | iPhone SE checked by hand; no older browsers. |

### 14. User experience

| Item | Status | Evidence |
|---|---|---|
| Slow connections | ❓ | Not measured. |
| Empty, loading, error states | ✅ | Covered in the November audits (`paginated-table` empty text, voice empty state). |
| Actionable errors | ✅ | `invariant` messages are user facing (AGENTS.md); toasts use `getTrpcError`. |
| Forms keep input | ✅ | Settings forms keep values on failure (`settings-shell/use-settings-form.ts`). |
| Email rendering | ➖ | No email. |
| Notifications can be turned off | ✅ | Per server and per channel settings, and a server-wide push switch. |
| Undo | ⚠️ | Messages can be edited; deletes and moderation have no undo. |
| Keyboard and screen reader | ⚠️ | aria-labels on the web; 57 VoiceOver labels in the app, not verified end to end. |
| Translations | ✅ | 8 web locales, 7 app languages, local dates. |
| Back button | ✅ | Dead ends fixed today (691a0681). |

### 15. Code health & documentation

| Item | Status | Evidence |
|---|---|---|
| Readable code | ✅ | Small files, conventions in AGENTS.md, lint and format in CI. |
| Code review on every change | ❌ | Changes go straight to `development` without review. |
| Branching strategy | ✅ | `development` for work, `main` for stable, fast-forwarded when the owner asks. |
| Dependency upgrades | ✅ | Every release takes the newest packages; Dependabot for Actions. |
| Framework upgrades | ✅ | Bun pinned to one version across local, CI and Docker (1.4.4). |
| Dead code removed | ✅ | `knip.json` in the repo; dead keys and files removed in the November audit. |
| Oversized files | ⚠️ | `apps/ios/Sharkord/State/SessionStore.swift` (3019 lines), `apps/client/src/components/voice-provider/index.tsx` (1663). |
| ADRs | ⚠️ | Decisions live in AGENTS.md and code comments, not in records. |
| README | ✅ | `README.md`, `DEVELOPMENT.md`, `./start.sh`. |
| Docs for whoever inherits | ✅ | `docs/features.md`, `apps/ios/README.md`, AGENTS.md. |
| Customer changelog | ✅ | `CHANGELOG.md` and livingroomplay.com/sharkord/changes.html. |
| Bus factor above one | ❌ | One maintainer. |

## Items that need a human

These can't be satisfied by code and are not claimed as done:

- Reading the AI-written code before it ships, and reviewing changes (nothing is reviewed today).
- Deciding whether sessions should get an idle timeout, against the reason they don't expire.
- Running and testing a restore of the database, and deciding where backups live.
- Rotating the App Store Connect key, given it has been used from AI sessions.
- Moving the repo, ghcr images and push relay to an organisation account.
- Watching the project's server and the push relay, and answering when they go down.
- Patching Bun, mediasoup and WebRTC when a vulnerability is published.
- Testing VoiceOver end to end before declaring it on the App Store.

## Proposed remediation plan

Nothing here has been changed. In order of priority:

1. **Back up the database on a schedule** (server cron with `VACUUM INTO`, keeping the last N, configurable), document the restore, and test it once. *Before 1.0.1 if possible, since App Review uses the demo server.*
2. **Add `SECURITY.md`** with a private reporting address, and enable GitHub private vulnerability reporting.
3. **Turn on Dependabot for npm (bun) and Swift packages**, alerts only, matching the "latest packages" rule.
4. **Default CORS to the server's own origin** instead of `*`, keeping the setting for operators who need more. Needs a check that the apps (native, so not affected) and plugins still work.
5. **Add an external uptime check** for chat.livingroomplay.com and the push relay (owner's choice of service).
6. **Retry push relay calls** with a short backoff before dropping them.
7. **Data export** for a user's own messages and files.
8. **Idle session timeout** as a server setting, off by default, if the owner wants one.
9. **Split `SessionStore.swift` and `voice-provider/index.tsx`** when they are next touched.

None of these block 1.0.1, which is a one-line iPhone fix on top of the live 1.0; the risks above were all present in 1.0 too. Item 1 is the one I'd do before relying on the demo server for review.

## Fixed since the audit

All nine items of the remediation plan shipped on 2026-11-29 and 2026-11-30:

| # | Fix | Commit |
|---|---|---|
| 1 | Daily database backups, the last seven kept (`server.dailyBackups`), restore steps in `docs/features.md` | af887cac |
| 2 | `SECURITY.md`, and GitHub private vulnerability reporting turned on | af887cac |
| 3 | `bun audit --audit-level=high` in CI for the lockfile's packages. The app has no Swift packages to scan | af887cac |
| 4 | CORS allows no other origin by default in production; a `config.ini` at the old `*` default moves over once | 4549c99d |
| 5 | External uptime checks: Uptime Kuma on the server and the relay's new `GET /health`. A GitHub Actions check was tried and removed, since GitHub ran its schedule about once in 14 hours | 0713b770, ae5969d3 |
| 6 | Push relay sends retried up to three times | 0713b770 |
| 7 | Download Your Data on the web and in the apps (`GET /export`) | 4a327e63 |
| 8 | Sign Out Unused Devices, a server setting (never, 7, 30 or 90 days) | 806a27e2 |
| 9 | `SessionStore.swift` split into one extension per area. `voice-provider/index.tsx` left whole: it is long but has one job | 88ccf0dc |

Most of what was still open after those shipped on 2026-11-30 too, in [#254](https://github.com/jclendineng/sharkord/pull/254), following [READINESS_IMPLEMENTATION_PLAN.md](READINESS_IMPLEMENTATION_PLAN.md):

| Gap | Fix | Commit |
|---|---|---|
| Lockout only per address | Growing waits per account, whichever address the guesses come from | 4311e50d |
| Restarts cut work short | Graceful shutdown: queued work finishes and the apps are told the server is restarting | f8997056 |
| Uploads not scanned | Optional ClamAV scan of every upload, off by default | c8d6d6c7 |
| No error tracking | Optional reporting from the server and web client to Bugsink or anything Sentry compatible | cf51a1d7 |
| No security testing | Weekly OWASP ZAP scan and a hostile input test for every procedure | ca09b29e |
| Changes straight to `development` | Branch protection: a pull request that passed CI, `CODEOWNERS` | 4f9ca653 |
| No runbooks | [MAINTAINING.md](MAINTAINING.md): releases, deploys, rollback, keys and monitoring | 4f9ca653 |

Still open as of 2026-12-24:

- No paid penetration test.
- No review by a second person, automated or human, before a change merges.
- One maintainer, with the repo, the images and the push relay on personal accounts.
- A restart still drops everyone for a few seconds, which one server process with one SQLite file can't avoid.
- The items that need a human above, apart from the idle timeout, which is now a server setting.

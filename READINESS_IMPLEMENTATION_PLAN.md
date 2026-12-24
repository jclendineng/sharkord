# Readiness Implementation Plan

How to close the seven items still open in [PRODUCTION_READINESS_REPORT.md](PRODUCTION_READINESS_REPORT.md), written 2026-11-30 against `development` at 4c7ff68a. Items 1 to 5 shipped the same day in [#254](https://github.com/jclendineng/sharkord/pull/254), and 6 and 7 in part. The sections below are the plan as it was written: "Today" in them means before that work. Each item says what it protects against, where things stand, the options, the recommended way, the work involved, and what only you can decide.

Effort is rough: **S** is under a day, **M** a few days, **L** a week or more.

| # | Item | Recommendation | Effort | Needs you |
|---|---|---|---|---|
| 1 | Lockout across addresses | Per-account backoff on failed sign ins, never a hard lock | S | No |
| 2 | Malware scanning of uploads | Optional ClamAV scan between upload and save, off by default | M | Whether to run ClamAV on Unraid |
| 3 | Error tracking | Optional Sentry-compatible reporting, self-hosted GlitchTip, plus Apple's crash reports | M | Where to host GlitchTip |
| 4 | Zero-downtime deploys | Not possible with this design; make restarts graceful and short instead | S | No |
| 5 | Code review on changes | Pull requests into `development` with CI required and an automated review | S | Turning on branch protection |
| 6 | Penetration test | Automated scans in CI now, a paid test before any hosted service | S now, external later | Budget, if a paid test |
| 7 | A second maintainer | Organisation account, access split by role, a maintainer guide | S to set up | Who, and the org move |

## Where each one stands

As of 2026-12-24:

| # | Item | Status | What shipped | What's left |
|---|---|---|---|---|
| 1 | Lockout across addresses | Done | Growing waits per account, from any address, and a notification to its devices (4311e50d). The first wait is a minute, doubling to an hour | Nothing |
| 2 | Malware scanning of uploads | Done | Optional ClamAV scan, off by default (c8d6d6c7) | Nothing in the code. Each server turns it on |
| 3 | Error tracking | Done | Optional reporting from the server and web client to Bugsink or anything Sentry compatible (cf51a1d7). The apps rely on Apple's crash reports | Nothing |
| 4 | Zero-downtime deploys | Done as planned | Graceful shutdown: queued work finishes and the apps are told the server is restarting (f8997056) | A restart still drops people for a few seconds, by design |
| 5 | Code review on changes | Done, without a reviewer | `development` takes only pull requests that passed CI, and `CODEOWNERS` | Automated or human review isn't required to merge |
| 6 | Penetration test | Part done | Weekly OWASP ZAP scan and a hostile input test for every procedure (ca09b29e) | A paid test, before any hosted service |
| 7 | A second maintainer | Part done | [MAINTAINING.md](MAINTAINING.md) (4f9ca653) | The person, and moving the repo to an organisation |

## The plan

Suggested order: 1, 4, 5 (small and self-contained), then 3 and 2, then 6 and 7 as the project grows.

---

## 1. A lockout that holds when someone guesses from many addresses

**Protects against:** a password guessed slowly from many addresses, for example a botnet trying one account.

**Today:**
- `http/login.ts` locks an *address* out after 20 failures in 15 minutes, doubling up to a day (`config.rateLimiters.loginLockout`, `utils/rate-limiters/failed-attempts-limiter.ts`).
- Per *account* there is only a plain rate limit of 10 attempts a minute (`loginIdentity`).
- Someone using many addresses therefore gets about 14,000 guesses a day at one account.

**Options:**
- **Hard account lock after N failures.** Stops guessing, but anyone can then lock any member out by guessing wrong on purpose, and on a chat server usernames are public. Not recommended.
- **Per-account backoff (recommended).** After a few failures the account needs a growing wait between attempts, whichever address they come from. The owner signing in with the right password still gets in once the wait is over, and a working session is never touched.
- **CAPTCHA.** Needs a third-party service or a self-hosted one, and the apps have no web view for it. Not a fit.

**Recommended design:**
- **The limiter.** A second `createFailedAttemptsLimiter` keyed by the lower-cased identity, as `rateLimiters.loginAccountBackoff`, defaulting to 5 failures, then 30 seconds, doubling to at most 15 minutes. That cuts a distributed attack from about 14,000 guesses a day to about 100.
- **Where it runs.** Check it before verifying the password, and record a failure in `recordLoginFailure` next to the address one. A success clears the key.
- **Same answer every time.** It answers 429 with the same "Too many failed login attempts" message for existing and unknown identities, so it does not reveal which usernames exist.
- **Telling the owner.** After the first backoff, queue a login notification to the account's devices ("Someone is trying to sign in to your account"), reusing `queues/push-notifications/login.ts`.
- **Where state lives.** In memory like the address limiter, so a restart forgets it. That's acceptable at this size.

**Files:**
- `config.ts`
- `http/login.ts`
- a test in `http/__tests__/login.test.ts`
- `docs/features.md`

**Effort:** S.

---

## 2. Malware scanning of uploads

**Protects against:** a member sharing an infected file that other members download. Files are already stored outside the web root, served with `nosniff`, and sent as `attachment` unless they're on an allow list. So the risk is to people's devices, not to the server.

**Today:**
- `http/upload.ts` enforces size and rate limits.
- `helpers/file-manager.ts` moves an upload to a temporary file, then into public storage when the message or avatar is saved.
- Nothing inspects the contents.

**Options:**
- **ClamAV (recommended).** Free and self-hostable; the official `clamav/clamav` image runs `clamd` on port 3310 and updates its own signatures. Catches known malware, not new threats. It needs about 1 to 1.5 GB of RAM for its signatures.
- **VirusTotal or a cloud scanner.** Better detection, but it sends members' files to a third party, which goes against the privacy promise on the store listing and site ("nothing you write reaches us"). Not recommended.
- **Type checks only.** Refuse executables and scripts by their content, not their name. Cheap, but it isn't scanning.

**Recommended design:**
- **Setting.** Optional and off by default, so small servers aren't forced to run a 1 GB scanner: `[uploads] clamavHost=` and `clamavPort=3310` in `config.ini`, with env overrides.
- **When the scan runs.** In `fileManager.addTemporaryFile`, after the temporary file is written and before it can be attached. Stream it to clamd with the `INSTREAM` command (a small TCP client in `utils/clamav.ts`; no package needed).
- **What happens on a result:**
  - **Clean:** the file goes on as today.
  - **Infected:** delete the temporary file, answer 422 "This file was blocked because it contains malware.", and write an activity log entry with the user, file name and signature.
  - **Scanner unreachable:** a setting decides whether uploads are refused (fail closed) or allowed with a warning in the log (fail open). Default fail open, so a scanner outage doesn't stop people sharing files.
- **Admins see it.** Storage settings shows whether scanning is on and when it last worked.
- **On your Unraid box:** add the `clamav/clamav` container on the same network and point `clamavHost` at it.

**Files:**
- `config.ts`
- `utils/clamav.ts`
- `helpers/file-manager.ts`
- the storage settings route and UI
- tests with a fake clamd socket that answers `stream: OK` or `stream: Eicar-Test-Signature FOUND`
- `docs/features.md`

**Effort:** M.

**Your call:** whether your server runs ClamAV, given its memory use.

---

## 3. Error tracking

**Protects against:** problems nobody notices. Today errors go to `logs/error.log` on the server and stay there, and the apps report nothing.

**Options:**
- **Sentry SaaS.** Easiest, but it sends stack traces, and sometimes message context, to a third party. That conflicts with "Data Not Collected" on the App Store unless it's scrubbed carefully, and would mean updating the App Privacy answers.
- **Self-hosted GlitchTip (recommended for the server and web).** A small, Sentry-compatible server (Postgres plus one container) that runs on Unraid. The standard Sentry SDKs report to it, and nothing leaves your network.
- **Apple's own crash reports (recommended for the apps).** TestFlight and App Store users who share analytics already send crash logs to Xcode's Organizer, at no cost and without changing the privacy label. MetricKit can add hangs and launch-time reports later.

**Recommended design:**
- **Server:**
  - `@sentry/bun`, started in `index.ts` only when `SHARKORD_SENTRY_DSN` is set; off by default, so no self-hosted server reports anywhere.
  - Strip request bodies, message content, tokens and IPs in `beforeSend`, and tag events with the server version.
  - Capture uncaught exceptions, unhandled rejections and tRPC `INTERNAL_SERVER_ERROR`s (one place, the error formatter in `utils/trpc.ts`).
- **Web client:** `@sentry/react` in the same opt-in way. The server passes the DSN to the client through `/info` only when it's set.
- **Apps:**
  - Rely on Xcode Organizer crash reports. Keep "Include app symbols" on (the default for App Store Connect exports, which the current ExportOptions leave as is) so the reports are readable.
  - No SDK, so the App Store privacy label stays "Data Not Collected".
- **Alerts:** GlitchTip emails on new issues, which closes the "alerts" gap in the readiness report too.

**Files:**
- `index.ts`
- `utils/error-reporting.ts`
- `utils/trpc.ts`
- the client's `main.tsx`
- `config.ts` env map
- `docs/features.md`

**Effort:** M, including GlitchTip on Unraid.

**Your call:** whether to host GlitchTip, and where.

---

## 4. Zero-downtime deploys

**Protects against:** everyone being dropped while the server restarts for an update.

**Why it can't be fully done here:** zero downtime normally means starting the new version beside the old one and switching traffic over. Sharkord can't run two copies at once:
- the database is one SQLite file with one writer;
- calls live in the process (mediasoup routers, transports and ports);
- live updates go out over each process's own WebSocket connections.

Making it possible would mean moving to Postgres, a shared pub/sub and an external media server. That would make the server far harder to self-host, which is the point of the project. Not recommended.

**What's worth doing (recommended): make restarts short and graceful.**
- **Clean shutdown.** `index.ts` exits on SIGTERM straight away. Instead:
  - stop accepting new connections;
  - finish the queues already in flight (`queues/drain.ts` exists for this, and push sends retry);
  - close every WebSocket with a "server restarting" code, so the apps show their reconnecting banner at once rather than waiting for a timeout;
  - exit within the 10 seconds Docker allows.
- **Back faster after a restart.** The apps already reconnect and refresh without a loading screen. Check that a call reconnects by itself: the apps rejoin the voice channel they were in when the socket returns, within a time limit.
- **Shorter downtime on update.** Pull the new image before restarting. Unraid's Force Update already does this, so the restart is a few seconds once the pull finishes.
- **Deploy when it's quiet.** No code; a habit, or a scheduled update.

**Files:** `index.ts` (shutdown sequence), the server's WebSocket close code in `utils/wss.ts`, and a check in both apps that a "restarting" close reconnects straight away.

**Effort:** S.

---

## 5. Code review on changes

**Protects against:** a mistake reaching `development` (and your server, which runs `:development`) without a second look.

**Today:** commits go straight to `development`, and branch protection is off (the API answers "Branch not protected"). CI runs after the push, so a failing change is already in the image.

**Recommended design:**
- **Pull requests, not direct pushes.** Work happens on short branches, and `development` is protected: a pull request is required, CI must pass, and you can't merge your own PR without at least an automated review. As the admin you keep a bypass for emergencies.
- **Automated review on every PR.** Claude Code's GitHub review, or `/code-review` run before merging, posts comments on the diff. It catches the AGENTS.md rules (security check order, no queries in loops, i18n) that are easy to miss.
- **Images only from merged code.** `fork-image.yml` already builds only on pushes to `development`, so once PRs are required, nothing unreviewed is published.
- **The cost:** every change becomes a branch, a PR and a merge. For a solo maintainer that's about a minute per change, which buys a CI gate before anything ships.

**Steps:**
1. Turn on branch protection on `development` with "Require a pull request" and "Require status checks: CI".
2. Add `CODEOWNERS` naming you.
3. Switch how I work: a branch and a PR for each change, then merge once CI is green.

**Effort:** S.

**Your call:** turning on protection is a repo setting you control, and it changes how both of us work.

---

## 6. Penetration test

**Protects against:** vulnerabilities that the code's own tests don't think to try.

**Today:** CodeQL runs on every push, and the routes have permission-rejection tests. Nothing tries to attack a running server.

**Options:**
- **Automated scans in CI (recommended now).**
  - Run OWASP ZAP's baseline and API scans against the server the e2e job already starts. That finds missing headers, reflected input, auth gaps on HTTP routes and the like.
  - Add a small tRPC fuzz test: every procedure called as user 2 with hostile input (long strings, other people's IDs, negative numbers). The suite should show every one rejected cleanly, with nothing written.
- **A paid penetration test.** A qualified tester spends a few days on the server, web client, apps and push relay. Typically a few thousand to fifteen thousand dollars. Worth it before offering a hosted server to the public (issue #55) or selling to organisations, not before.
- **A bug bounty.** Only after a paid test, and once `SECURITY.md` reports are coming in.

**Recommended design (now):**
- **A `security.yml` workflow**, weekly and on demand: start the server with seed data, run the `zaproxy/action-api-scan` action against the HTTP routes and a URL list of the web client, and upload the report. It fails only on high-risk findings at first.
- **`routers/__tests__/hostile-input.test.ts`:** a table of every procedure with hostile inputs. It checks that each answers with an error code, not a 500, and that nothing was written.

**Effort:** S for the automated part.

**Your call:** whether and when to pay for an external test.

---

## 7. A second maintainer

**Protects against:** the project stopping if you're unavailable, and every key sitting with one person.

**Today:** one person holds everything, and it's spread across your own accounts:
- the repo, images and Actions secrets on your personal GitHub;
- the push relay on Cloudflare;
- signing and App Store Connect on the LLC's Apple account;
- the Unraid server and the domain.

**Recommended design:**
- **Move to an organisation first** (the open "GitHub organization" item):
  - The repo moves to a `livingroomplay` org and images to `ghcr.io/livingroomplay/sharkord`. Update Unraid's repository field once.
  - The org holds the Actions secrets (App Store Connect key, signing), so access is granted, not shared.
- **Split access by role:**
  - **Code maintainer:** write access to the repo, and can merge reviewed PRs.
  - **Release manager:** an App Store Connect role of App Manager (TestFlight and submissions), not Admin.
  - **Infrastructure:** Cloudflare account membership for the relay, and Unraid access only if needed.
- **Write down what lives only in your head**, in a `MAINTAINING.md`:
  - how to release (TestFlight, App Store, version bumps after each release);
  - how to deploy the relay;
  - how the server is deployed and rolled back (the `:sha-` tags);
  - where the keys are and how to rotate them.

  Much of this is in the repo already, spread across READMEs and `CHANGELOG.md`.
- **Recovery:** make sure the Apple account, Cloudflare and the domain registrar each have a second way in, so losing one person or device doesn't lock the project out.

**Effort:** S to set up the org and the guide; finding the person is the real work.

**Your call:** who, and when to move to the organisation.

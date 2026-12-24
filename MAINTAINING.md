# Maintaining Sharkord

What someone looking after this fork needs that isn't obvious from the code. How the code is
organised is in [AGENTS.md](AGENTS.md); what each feature does is in [docs/features.md](docs/features.md).

## Making a change

- Work on a branch and open a pull request into `development`. The branch is protected: CI has
  to pass before anything merges, and nothing reaches the server image without it.
- Run `bun run magic` and `bun run test` before pushing.
- Every user-facing change goes in `CHANGELOG.md`, `docs/features.md` and, for the apps,
  `apps/ios/README.md`. Changelogs and store text describe features without naming other apps.
- New web strings go in all eight locales (`bun run synci18n` in `packages/scripts` lists what's
  missing). New app strings need entries in `apps/ios/Sharkord/Localizable.xcstrings` for all
  seven languages, added by hand, since command line builds don't add them.

## Server releases and deploys

- Merging into `development` publishes `ghcr.io/jclendineng/sharkord:development` (the
  `Publish Fork Image` workflow), unless only the app or the docs changed. `main` is the stable channel and publishes `:latest`; it is
  fast-forwarded from `development` when a release is ready.
- Every build also gets an immutable `:sha-<short sha>` tag. **To roll back**, point the
  container at the last good `:sha-` tag and restart it.
- **Updating the Unraid server:** Docker tab, *Check for Updates*, then *Force Update*. A plain
  *Update* has restarted the cached image without pulling. Check the deploy took with
  `curl -sI https://chat.livingroomplay.com/`: `last-modified` and the `assets/index-*.js` name
  change.
- The server finishes queued work and tells the apps it is restarting when it stops, so an
  update drops people for a few seconds and they reconnect by themselves.
- Database migrations run at startup. The database is copied to `backups/` before any pending
  migration and every day at 04:00 (the last seven are kept).

## App releases

The iPhone, iPad and Mac app is one Xcode project, `apps/ios`. App Store Connect app id
6839653428, bundle id `com.livingroomplay.sharkord`, team KNSS87R6RR.

1. Archive with release Xcode, `CURRENT_PROJECT_VERSION` set to the date and time
   (`date +%Y%m%d%H%M`), once for `generic/platform=iOS` and once for `generic/platform=macOS`,
   and export with `method app-store-connect, destination upload`.
2. Set each build's TestFlight notes, add it to the Public group and submit it for beta review.
   `apps/ios/scripts/testflight.ts` does this, but it also expires every older build, so don't
   use it while an older build is attached to an App Store version in review.
3. For the App Store, create the next version, attach the build, copy the review details
   (including the demo account) and submit.
4. **Right after an App Store release, bump `MARKETING_VERSION`.** Apple closes a version to
   external TestFlight testing once it's released, even for builds already uploaded.

## The push relay

`apps/push-relay` is a Cloudflare Worker at `sharkord-push-relay.compmx.workers.dev`. Deploy
with `bun run deploy` there (wrangler, signed in to the Cloudflare account). It holds the APNs
key in its secrets; servers never see it. `GET /health` is for uptime monitors.

## Keys and where they live

| Key | Where | Used for |
|---|---|---|
| App Store Connect API key | Maintainer's Mac (`~/.appstoreconnect/private_keys`), GitHub Actions secrets | Uploads, TestFlight, submissions |
| APNs key | Cloudflare Worker secrets | Sending pushes through the relay |
| Relay ticket secret | Cloudflare Worker secrets | Sealing device tickets |
| Each server's signing secret | That server's database | Session tokens, its relay key |

Rotate a key by issuing a new one where it's made, updating where it's stored, then revoking the
old one. Never revoke the APNs key without a replacement in place: every device stops receiving
pushes.

## Monitoring

- Uptime Kuma watches `https://chat.livingroomplay.com/healthz` and the relay's `/health`.
- Errors go to Bugsink when `[errors]` is set (below).
- A weekly OWASP ZAP scan runs in GitHub Actions (`Security Scan`); its report is the run's
  artifact.
- Security reports come in privately through GitHub (see [SECURITY.md](SECURITY.md)).

## Optional add-ons on Unraid

Both are off unless set in the server's `config.ini` (in its appdata folder) or with the
matching environment variables in the container template. Restart the container after a change.

### ClamAV, to scan uploads

1. Docker tab, *Add Container*. Repository `clamav/clamav:stable`, on the same Docker network as
   Sharkord. No ports need publishing. It needs about 1.5 GB of memory, and its first start
   takes a few minutes while it downloads signatures.
2. In Sharkord's `config.ini`:

   ```ini
   [uploads]
   clamavHost=clamav
   clamavPort=3310
   clamavFailClosed=false
   ```

   `clamavHost` is the ClamAV container's name on a shared custom network, or the Unraid
   server's address with port 3310 published if they're on the default bridge.
3. Check it: upload the EICAR test file (a harmless file every scanner flags). It should be
   refused with "This file was blocked because it contains malware."

### Bugsink, for error reports

1. In Bugsink, create two projects, `sharkord-server` and `sharkord-web`, and copy each one's DSN.
2. In Sharkord's `config.ini`, with addresses the **Sharkord container** can reach (the
   internal one is fine; Bugsink doesn't need to be public):

   ```ini
   [errors]
   dsn=http://<key>@<bugsink address>/<server project id>
   webDsn=http://<key>@<bugsink address>/<web project id>
   ```

   Browsers send their reports to the Sharkord server's `/error-report`, which passes them to
   Bugsink, so only Sharkord has to reach it.
3. Check it: the next error on either side arrives in its Bugsink project as an issue, tagged
   with the server version.

# Security

## Reporting a problem

Please report security problems privately, not in a public issue:

- Through GitHub: on this repository's **Security** tab, choose **Report a vulnerability**.
- Or by email to support@livingroomplay.com, with "Security" in the subject.

Say what you found, how to reproduce it, and which part it affects: the server, the web client,
the iPhone, iPad or Mac app, or the push relay. You'll get a reply within a week. Once a fix
ships, the report can be made public, with credit if you want it.

## What's covered

- The latest commit on `development` and the newest server image (`:development`, `:latest`).
- The newest app on the App Store and on TestFlight.
- The push relay at sharkord-push-relay.compmx.workers.dev.

Older images and app versions get fixes only by updating.

Every server is run by whoever installed it, so a problem on one particular server (an exposed
port, an old image, a weak admin password) is for its owner. Problems in upstream Sharkord that
this fork hasn't changed can also go to [Sharkord/sharkord](https://github.com/Sharkord/sharkord).

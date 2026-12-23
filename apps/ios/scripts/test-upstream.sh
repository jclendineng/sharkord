#!/bin/bash
# runs SharkordTests on this mac against real upstream servers, each started on empty data, so
# UpstreamServerTests fails when the app and upstream stop agreeing
#
#   scripts/test-upstream.sh <upstream server binary>...
set -euo pipefail
cd "$(dirname "$0")/.."

port=${PORT:-4899}
derived=${DERIVED_DATA:-$(mktemp -d)}
data=""
pid=""

stop() {
  # upstream's server can ignore a plain kill, and nothing it holds is worth saving
  if [ -n "$pid" ]; then kill -9 "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
  if [ -n "$data" ]; then rm -rf "$data"; fi
  pid=""
  data=""
}

finish() {
  status=$?
  if [ "$status" -ne 0 ] && [ -n "$data" ]; then tail -50 "$data/server.log"; fi
  stop
  if [ -z "${DERIVED_DATA:-}" ]; then rm -rf "$derived"; fi
}
trap finish EXIT

# signed for this mac only, under ids of its own, so it needs no apple account and never opens
# the data of a sharkord installed here
# shellcheck disable=SC2016
xcode() {
  xcodebuild "$1" -project Sharkord.xcodeproj -scheme SharkordTests -quiet \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" \
    "${@:2}" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_ENTITLEMENTS= \
    'PRODUCT_BUNDLE_IDENTIFIER=sharkord.upstream-tests$(ID_SUFFIX_$(TARGET_NAME))' \
    ID_SUFFIX_SharkordNotifications=.notifications ID_SUFFIX_SharkordShare=.share ID_SUFFIX_SharkordTests=.tests
}

xcode build-for-testing

for server in "$@"; do
  echo "testing against $server"
  data=$(mktemp -d)

  SHARKORD_DATA_PATH="$data" SHARKORD_PORT="$port" SHARKORD_WEBRTC_PORT="$((port + 1))" \
    SHARKORD_AUTOUPDATE=false SHARKORD_RATE_LIMITERS_ENABLED=false \
    "$server" > "$data/server.log" 2>&1 &
  pid=$!

  curl -fs --retry 60 --retry-delay 1 --retry-all-errors "http://localhost:$port/healthz" > /dev/null

  # printed once, on the first start, and what makes an account the owner
  uuid='[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[0-9a-f]{4}-[0-9a-f]{12}'
  token=$(grep -oE "$uuid" "$data/server.log" | tail -1)

  # a conversation only a plugin can start, from 0.0.35 on. account 1 is the server's own, 2 is
  # the first to sign up, which the tests make the owner
  has_plugin_chat=0
  if sqlite3 "$data/db.sqlite" 'pragma table_info(direct_messages)' | grep -q plugin_id; then
    has_plugin_chat=1
    sqlite3 "$data/db.sqlite" "
      insert into channels (type, name, position, private, is_dm_channel, created_at)
        values ('TEXT', 'plugin chat', 0, 1, 1, 1);
      insert into direct_messages (channel_id, user_one_id, plugin_id, created_at)
        values (last_insert_rowid(), 2, 'test-plugin', 1);"
  fi

  # the summary below decides, since it can name what failed
  TEST_RUNNER_SHARKORD_UPSTREAM_SERVER="http://localhost:$port" \
    TEST_RUNNER_SHARKORD_UPSTREAM_TOKEN="$token" \
    TEST_RUNNER_SHARKORD_UPSTREAM_PLUGIN_CHAT="$has_plugin_chat" \
    xcode test-without-building -resultBundlePath "$data/result.xcresult" || true

  summary=$(xcrun xcresulttool get test-results summary --path "$data/result.xcresult")
  jq -r '"\(.passedTests) passed, \(.failedTests) failed, \(.skippedTests) skipped",
    (.testFailures[]? | "FAILED \(.testName): \(.failureText)")' <<< "$summary"

  # a test skipped for want of a server passes too, which would hide that nothing was checked
  jq -e '.result == "Passed" and .skippedTests == 0' <<< "$summary" > /dev/null

  stop
done

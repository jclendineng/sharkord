# Sharkord for iOS

Native SwiftUI client. Open `Sharkord.xcodeproj` in Xcode and run the `Sharkord` scheme.
Requires Xcode 27+ and iOS 27+.

Source files live in `Sharkord/`, which is a synchronized folder: new files added there
are picked up by the project automatically, no project file edits needed.

## How it talks to the server

- `POST /login` and `GET /info` over HTTP (`Networking/AuthAPI.swift`).
- Everything else over the tRPC v11 websocket (`Networking/TRPCClient.swift`): the url gets
  `?connectionParams=1`, the first frame carries `{ token }`, then `others.handshake` and
  `others.joinServer` before any protected procedure or subscription. The server uses no
  transformer, so payloads are plain JSON and the models in `Models/` mirror the types in
  `packages/shared`.

Procedure paths are strings (`"messages.send"`), so a renamed route on the server
breaks here at runtime, not at compile time.

`State/SessionStore.swift` holds the state of one signed in server, its permissions and the
request helpers. What it does is split by area into extensions beside it: `+Auth`,
`+Connection` (joining, live updates, reconnecting), `+Channels`, `+Account`, `+People`,
`+Emojis` and `+Voice`. Stored state can only live in the class itself, and a member an
extension reads or writes can't be `private`, since Swift keeps `private` to one file.

## Status

Done: several servers at once (Discord style server rail, one socket per server), search
including direct messages, invite links, an inbox with mentions and unreads, sign in, OIDC
sign in, QR sign in both ways (scan a signed in device's code, or show one for it to scan when
there is no camera), server password, channel list with unread counts, an iPad landscape layout with the list and the chat side by side, a "new messages since" bar and NEW line that jump to the first unread message, a button back to the bottom, the new member lounge (Use as Rules Message), message history with pagination,
sending, live new/edited/deleted messages, auto reconnect, DMs, threads, reactions with emoji
picker, uploads, files opened in Quick Look with a preview of their first page, rich message rendering, push notifications, voice with webcams and watching
screen shares, sharing your own screen, profile editing, settings (account, devices, voice and
video, notifications, about with the server's contact), the full server settings (with who joined with each invite, and the activity log), polls, voice messages, and Discord's
attachment and expression panels (emoji, GIFs, stickers), typing indicators, pinning messages
and a channel's pinned list, a channel screen from its name (members, media, pins, links, files),
search in the expression panel at full height, a double tap reaction you pick, friends and friend requests, blocking (Block on a profile and in the member menu, a blocked person's messages folded into one row, kept on the device on upstream's server), group direct messages, direct message menus (close, pin, mute for a while), profile banners, voice reactions, the soundboard (playing in calls, your own soundboard volume, and managing sounds with uploads and the server's library), moving people between voice
channels, a member's activity for moderators, posting locked where a private channel does
not allow it, Discord style Markdown in the composer (`HTMLText.messageHTML(fromMarkdown:)`,
turned back with `markdown(from:)` when editing) with lists, quotes, strikethrough and
underline drawn in messages, two-factor sign in (a code field after the password, and setup with
a QR code in Account settings), deleting your own account, turning off incoming video in the
voice sheet, a private channel's member column showing only who can see it, generated avatars,
webhook messages under their name, and for moderators an optional IP ban, password reset links
shared from a member's page, each moderation action shown only with its own permission, and the AFK channel in General settings. Calls send 1080p, with each tile asking for the quality it needs when the server has simulcast on; video continues in picture in picture; a signal badge shows ping and packet loss; the call sheet opens the app's own Video Effects sheet (reactions, Center Stage, Portrait and Studio Light status); a gear in the call opens its settings; long pressing someone in a voice channel opens their member menu with Move To; a member's menu has Kick and Ban for those allowed; and tapping a tile in a call brings it to the front. On an iPhone, camera video stays upright as you turn it, as in FaceTime, and each camera tile takes its picture's shape. An iPad beside the list takes the Mac's dropdown search, thread panel and full window settings, and its user and server settings run their pages down the side as on a Mac. Someone without a picture shows their initials, as on the web. Messages, members, channels, conversations and server icons light up the moment they are pressed, and every hold menu opens after the same short hold, and a thread's first message can be edited and reacted to from the thread. Long pressing a channel or a category opens its menu (copy link, hide names in voice, edit, duplicate, mute or set notifications for a whole category, create a channel in it), a right click on a Mac. Not in the app: plugin slash commands, actions and plugin panels, which are web
only. See
[docs/features.md](../../docs/features.md) for what the server side of each needs.

[API_AUDIT.md](API_AUDIT.md) lists the iOS 26 and 27 SDK changes still to adopt, with the
deprecations the compiler reports.

## Sending and reacting without waiting

Text sent from the composer shows at once as a faint row with a negative id
(`ChannelMessagesStore.addPending`), and the box empties for the next message. The server's
own copy arriving live takes the place of the oldest placeholder (`insert`), and if the send
returns an id that is already in the list, its placeholder goes then. A send that fails takes
its placeholder away and puts the text and reply back in the box. If no live copy came within
ten seconds the page is loaded again. Files and slash commands still wait for the server.
Reactions do the same in `ReactionsView`: a tap shows at once, and each emoji holds the state
you asked for until the message from the server agrees.

## The composer's panels

The attachment panel and the expression panel take the keyboard's place under the
composer. They share one model, `AttachPanelModel`, and one frame, `ComposerPanel`: the panel
is exactly the keyboard's last height (`KeyboardMetrics`), so the two trade places with the
composer holding still, the screen ignoring the keyboard while they do. A drag up grows the
panel over the conversation, a drag down slides the composer and panel together as an
offset, so nothing is laid out again under the finger. `AnimatedImage` plays GIFs, APNGs and
animated WebPs, decoding frames off the main thread at the size they are shown.

## Sharing and pasting files

The `SharkordShare` extension copies what was shared into the app group's
`ShareInbox` folder and opens `sharkord://share/<id>`, through the runtime since an extension
may not call `UIApplication.open`. The app also looks in the inbox each time it comes forward,
so a share it could not open still arrives. `ShareToSheet` sends it on, uploading to each
server picked. The message box's paste goes through `FilePaste`, a paste delegate set on the
text view under the `TextEditor`, since the field itself drops any file that isn't a picture.
On the Mac there is no paste delegate, so `FilePaste` adds its own paste and drop to SwiftUI's
text view class, and the extension opens the app with `NSWorkspace`. The Mac's app group is
named for the team, which a sandbox allows without a profile granting it.

## Mentions in the composer

The composer's box is `ComposerField`, a `TextEditor` over an `AttributedString`, since a
`TextField` cannot tint part of its text. A picked mention is a run carrying
`ComposerMentionAttribute`, which added text never inherits and an edit to the run drops. It
crosses into UIKit's text storage as JSON, or the first keystroke would lose it. On send,
`ComposerMention.draft(of:)` swaps each run for a private use placeholder, the Markdown
conversion runs, and `HTMLText.messageHTML(fromMarkdown:mentions:)` puts the web editor's
mention span in each placeholder's place. Typed `@name` and `#name` that match exactly are
resolved the same way (`ComposerMention.resolvingTyped`).

## Voice and video

The server scopes `voice.onNewProducer` and `voice.onProducerClosed` to the voice channel a
socket is in at the moment it subscribes, so the app subscribes to both after each join and
stops them on leave (`subscribeToProducers`). Subscribed at connect they never sent anything,
and whoever spoke or turned a camera on after the app joined was never heard or seen.

The WebRTC factory always gets the default video encoder and decoder factories: the plain one
knows only H264 baseline, which left the phone unable to take a browser's VP8 or VP9. The phone
sends H264 baseline on purpose (`baselineH264`), the hardware encodes it and every browser
decodes it, where mediasoup's own pick would be the server's first codec, VP9, in software.

On a phone the voice channel sheet's settings sit hidden under the join box until it is pulled
up, and are only built half a second after it opens, or at the first pull (`buildsSettings`).
Built with the rest, they made the first open a 253 ms hang on an iPhone SE in a Release build
(Time Profiler), all of it SwiftUI making the view graph inside the presentation's animation.

On a phone, joining or Open Call grows the voice sheet itself into the call, as Discord's does,
rather than covering it with a second screen. A sheet height picked through SwiftUI is jumped to,
so the call's detent is added first and then selected through the sheet's own
`UISheetPresentationController` in `animateChanges`, found by the name SwiftUI gives it
(`Custom:CallDetent`). The contents only learn the final height, so the call fades in on a timer
over the join box. The rise starts at the tap and the join runs under it; a failed join drops
the sheet back. A Mac and an iPad keep the full screen call.

Joining and leaving a call play the web client's join and leave chords, and your own mute,
deafen, camera and screen share its clicks (`State/CallSounds.swift`). They are its own recipes
from `apps/client/src/helpers/sounds.ts`, rendered once to `Resources/call-*.caf`, apart from mute:
the web's 60 ms blips started at full volume and came out as a hard tick, so the app's are two
notes a fourth apart, rising to unmute and falling to mute, each faded in over 12 ms, with a faint
octave above. Deafening plays the same two sounds. The call setting up or tearing down its audio
cuts off a sound already playing, so the join sound waits for the call's audio to run (WebRTC's
`audioSessionDidStartPlayOrRecord`, or the mixing device's engine starting), two seconds at most,
and a leave by hand sounds at the tap, while the sheet slides away and before the call stops.
A call ended by another device, a moderator or a dropped connection sounds as it stops, and
`stopVoice` closes that connection 350 ms later so the sound plays out. A move to another call
(a new channel, a moderator's move, a join on another server) leaves without a sound
(`leaveVoice(playsSound: false)`) and closes at once, since two calls' audio can't share the
hardware. Someone else joining, leaving or starting or stopping a share in your call plays the
web's remote sounds (`playSoundForOthers`, read against the state before the event is stored). The
players run on a queue of their own: starting one can wait on the audio hardware, which stalled
the sheet's animation on the main thread.

The same goes for anything that asks `AVAudioSession` during a join. The call's audio starting
is a route change, and `AudioInputPreference` answers route changes on a queue of its own: on the
main thread its `availableInputs` and `setPreferredInput` calls took over 400 ms while the call
set its audio up, and froze the sheet's rise. The join sound waits for that queue as well
(`AudioInputPreference.settled()`): played while the route still moved, it was swallowed.

## Screen sharing

`ScreenCapture` uses ScreenCaptureKit, which iOS 27 brought to the phone. The share button
shows the system picker, and once the screen is picked the app captures it itself with an
`SCStream`, sized to the stream quality setting, and hands each frame straight to the
`screen` producer, its orientation passed along as webrtc's rotation rather than drawn in. With
app audio on, the stream also captures the other apps' sound, converted to 48khz mono for
`MixingAudioDevice`. There is no broadcast extension any more.

An iPad is different, measured on an iPad mini (A17 Pro): its frames carry no
`SCStreamFrameInfo.videoOrientation`, nor anything else that changes as it turns, and its screen
is always captured as it lies, landscape however it is held. A portrait sized capture drew it on
its side, shrunk between black bars, and iOS can neither resize a running `SCStream` nor start a
second one on the same pick (the picker then reports a failure). So on an iPad the capture is
sized wide from the start, and a frame whose picture (`SCStreamFrameInfo.contentRect`) is wide is
turned by the way the iPad is held. That comes from the accelerometer (`CMMotionManager`, no
permission needed): a share is mostly of other apps, and in the background the app hears nothing
of the interface turning, its scene's `interfaceOrientation` stays where it was. Flat on a table
the last way stands, and with rotation lock on the viewer sees the screen as its holder does.

A screen share's tile on the receiving side takes the share's own shape from the frame size the
video view reports (`VideoView(onVideoSize:)`), so a portrait share is no longer boxed into 16:9.

The noise gate (`NoiseGate`) runs inside `MixingAudioDevice`, the only place the app sees the mic's
samples, so an iPhone call joined with it on uses that device instead of WebRTC's. On iOS it
starts its engine again after a route change or an interruption, and builds it again only when a
sample rate moved. While Siri or a phone call has the sound the engine stays stopped, since starting
it takes the sound back and closes Siri. On AirPods Siri can still close:
they turn its recording down when iOS starts it before their playback link. The app has no say in
that order, and other voice chat apps get it too. Opened again while the call's sound is still
coming back, Siri costs the app its mic until it is opened: in the background iOS only gives it back
to an app that was recording when it was interrupted. So the engine starts as soon as Siri is done, before
the AirPods' link is back: waiting for the link first took over a second. If the mic is lost anyway, the call is played without it until then,
and a notification (`MicOffNotice`) says so to anyone who was not muted.

A call has a live activity (`CallActivity`), drawn by the `SharkordWidgets` extension in the Dynamic
Island and on the Lock Screen, on iPhone and iPad only. iOS's own mic indicator goes away with the mic, which
looked as if the call had ended. It follows `callActivityPhase`, and stays up while a dropped connection
comes back, since iOS does not let an app in the background start another. One left by a crash is
ended when the app opens.

Voice Isolation (`VoiceIsolation`) is Apple's sound isolation audio unit, run by `MixingAudioDevice`
(so by default an iPhone call uses that device too) on the mic before the noise gate, and by the mic test. The system's own can only be picked by the
user in Control Center, and does nothing for a Mac call. Run over the system's
own, with AirPods, it cut into speech, so only one runs: on headphones the system's processing is
bypassed for this one, on the speaker, where it cancels the echo, this one stands back. It adds about 60 ms, which the device
counts in its input latency for WebRTC's echo canceller.

A native Mac call always uses `MixingAudioDevice`, since WebRTC's own Mac device only records the
system's default mic. There it has no audio session: the engine is pointed at the mic picked in
Voice & Video (`AudioInputPreference.apply(to:inputDeviceId:)`) and built again on
`AVAudioEngineConfigurationChange`, when a mic comes or goes. Echo cancellation stays WebRTC's
own, since voice processing on a Mac turns every other app's sound down. The Mac WebRTC framework
exports `RTCAudioDevice.h` for it (`patch-mac-framework.py`, release `mediasoup-0.13.2-mac2`).
Mac video is drawn through `SampleBufferVideoView`, the layer picture in picture uses, which fits,
fills and mirrors where WebRTC's Mac view only stretched. Picture in picture starts when the window
is minimized or the app hidden, since a Mac never starts it by itself.

The share keeps running with the app in the background only because `Info.plist` lists the
`screen-capture` background mode beside `audio`. Without it iOS stops the stream the moment the
app leaves the screen (`SCStreamErrorMissingBackgroundMode`).

## On a Mac

The app runs on the Mac as the iPad app. A Mac hands it a right click only as a context menu
request, never as a touch, so each row with a menu carries a view that answers that request
(`Helpers/SecondaryClick.swift`) and the window has one more for right clicks on nothing. The
menus themselves are the long press sheets drawn compact (`isPointerMenu`) in one layer over the
window (`PointerMenuLayer`), not system popovers: a popover's backdrop swallowed the next right
click and was slow to close. That layer also draws the submenus beside a menu and the hover
tooltips.

Whatever can be picked lights up under the pointer, so it is clear what a click will do. Rows use
`hoverHighlight()`, tiles and cards with a background of their own `hoverBrighten()`
(`Helpers/HoverHighlight.swift`), and a `List` `listHoverHighlight()`, which tints the cell
under the pointer through the list's collection view. The server rail squares an icon off and
shows a short pill instead, as Discord's does. A server menu and the search card close each
other, since they are drawn in separate layers.

Escape closes whatever is open: every sheet (`appSheet`), the menus, the composer's panels and
the search panel, and goes back from a thread or a channel's info (`escapeGoesBack`). A menu
item that opens a sheet hands it to the view that owns the menu, so the menu is gone before the
sheet shows rather than left open behind it.

Laid out the way Discord's Mac app is: the server's menu drops down under its name, server
settings take the whole window with the pages down the side, a thread opens in a panel beside
the chat in the member list's place, the plus by the message box is a short menu, and the emoji
picker keeps to its own width under its button. The member list grows with a wide window.
The user bar carries mute, deafen and settings, user settings open in a settings window of
their own (`Views/Settings/SettingsScene.swift`), and the message box has GIF, sticker and emoji
buttons. The menu bar carries the app's commands (`Views/AppCommands.swift`): New Message, Hide
Sidebar, Back and Forward, Search, Direct Messages, Previous and Next Server, and Mute, Deafen,
Show Call and Leave Call. Rows drawn with plain gestures take Tab focus and open with Return or
Space (`Helpers/KeyboardActivation.swift`). Back and forward step through
the channels shown (`ServerListStore.visits`, ⌘[ and ⌘]). A channel's threads list drops down
from the top bar (`messages.getThreads`). Push to talk reads its key through the GameController
framework (`PushToTalk`), which sees a modifier held on its own even while typing. Voice & Video
picks the input and output device; Automatic uses a headset's or USB mic whenever
one is plugged in, kept to on every route change (`AudioInputPreference`).

## Pictures

One viewer shows every picture: `MediaViewer`, opened from a channel's media and, through
`MessageMediaButton`, from an attachment or a linked picture in a message, which hands it the
message's pictures (`Message.viewerItems`). `ZoomableView` wraps each page in the system's own
scroll view (`UIScrollView` on iPhone and iPad, `NSScrollView` on a Mac), which does the zoom
about the fingers, the pan with momentum and the double tap. Unzoomed it has nothing to
scroll, so a swipe goes on to the pages and a pull down to the zoom transition's own close.

## Motion and corners

`Helpers/Motion.swift` names the app's few speeds by what moves (`quick`, `standard`, `panel`,
`fade`, `press`) and the corners that have to match across screens (`Radius`). A gesture's own
follow through, tuned against the finger, keeps its numbers beside the gesture. Background
failures go to the system log through `Helpers/Log.swift`, not `print`.

## Swiping back

Pushed screens use the system's swipe back, which follows the finger. A screen that pages
sideways (`PagedTabs`, channel info's tabs) hands the swipe to the system on its first page and
keeps it for paging on the others (`PagerSwipeBack`). On an iPad the chat card sits away from
the screen's edge, where only the system's content swipe reaches. A Mac has a drag in from the
card's edge instead, since a pointer has no swipe back of its own.

## Appearance

Every colour comes from `Helpers/Theme.swift`, where each one has a light and a dark value and a
stronger one for Increase Contrast, resolved by the system as either changes. Text colours keep
4.5:1 on every surface they sit on: blurple fills buttons, and text in the accent colour uses
`accentText`, red text `redText`. Settings › App Settings › Appearance picks Light, Dark or
System (`AppSettings.appearance`); a Mac applies it as the app's appearance, so the settings
window follows too. Calls and the sign in screens stay dark either way (`alwaysDark()`).

## Languages

The app's text lives in `Sharkord/Localizable.xcstrings`, a String Catalog with the web client's
languages. SwiftUI text written as a literal is picked up by Xcode on its own; text built in code
goes through `String(localized:)`, and a name worked out at runtime, such as a permission's or an
emoji group's, is looked up with `String(localized: String.LocalizationValue(name))` and added to
the catalog by hand. A count is written as its own sentence for one and for many rather than by
adding an "s", since that does not carry into other languages. Opening the project in Xcode adds
any new string to the catalog, marked as needing translation.

## Sessions

Each sign in is a row in the server's `sessions` table, and its id rides in the token. The
Devices screen lists them and can sign one or all others out. The app renews its token on
every connect (`sessions.refreshToken`), so a device in regular use is never signed out by
the token's one week expiry.

## Your data

Settings, Account, Download Your Data fetches `/export` with the session token and offers the
JSON to save through the system's file picker. It only shows on a server that lists the
`data-export` feature. Code `Views/Settings/DataExportSection.swift`, `Networking/DataExportAPI.swift`.

## Servers under a subpath

A server behind a proxy at a path, `https://example.com/sharkord`, is entered with that path.
`ServerAddress` keeps it in `baseURL`, so every route, the socket and file links go under it,
and emoji stored as `/public/...` are appended to it rather than resolved against the host.

## OIDC sign in

The app opens `/login/oidc` in an `ASWebAuthenticationSession` and the server redirects back
to `sharkord://oidc`. The browser's state cookie is not shared with the app, so the login is
bound to a PKCE style challenge the app sends up and proves with its verifier on exchange.

Upstream Sharkord's server ignores the challenge and always finishes on its web page, so the
app only offers SSO on a server that lists `features` (`ServerInfo.offersAppSSO`).

## Upstream servers

`SessionStore.isUpstreamServer` is true for a server whose `/info` lists no `features`. What the
app does differently there:

- Pins go through `messages.setPinned`, falling back to `messages.togglePin` before 0.0.35.
- `Permission.upstreamEquivalent` maps the permissions this fork split off back to the wider one,
  and the role editor offers only those with `existsUpstream`.
- Kicks and bans close the socket with 4000 and 4001 rather than 4100 and 4101.

## Push notifications

Through the push relay, on any server whose `/info` publishes a `pushRelayKey`; a server whose
admins turned push off publishes none. For each server the app makes a P-256 key
(`Shared/PushKeys.swift`, in the `com.sharkord.shared` keychain group so the extension can read
it), asks the relay for a ticket (`Networking/PushRelay.swift`) and registers the ticket and the
public key with the server. The relay's address is the `SHARKORD_PUSH_RELAY_URL` build setting,
read from `SharkordPushRelayURL` in Info.plist.

A push from the relay holds only ciphertext. The `SharkordNotifications` extension tries each
server's key, and the one that opens it gives the title, body, thread and the `serverId`,
`channelId`, `messageId` and `parentMessageId` a tap opens. A tap that launches the app waits
in `ServerListStore` until that server has loaded. Signing out drops that server's key.

## Voice

`State/VoiceConnection.swift`, on top of
[mediasoup-client-swift](https://github.com/VLprojects/mediasoup-client-swift). One send
transport for the microphone, one receive transport for everyone else.

Who is talking comes from webrtc's own stats: ten times a second `audioLevels()` reads the
`audioLevel` of each audio consumer's `inbound-rtp` entry and of the microphone producer's
`media-source`, and `SessionStore.speakingUserIds` lights anyone above a speech threshold for a
moment after they stop. The app mixes everyone into one playback device, so it cannot measure
each person's sound the way the web client's analysers do.

The same readings feed a `HowlGuard` for each microphone heard. Two devices in one room play each
other's mic back into it, and echo cancellation only knows a device's own speaker. Sound that
stays at full level for two seconds, which speech never does, is turned down a step at a time until
the loop dies, and comes back a step after 30 seconds without a howl.

A lowered call is `VoiceBar` above the user bar on every device. It alone presents the call,
through `ServerListStore.isCallPresented`, with a zoom transition whose source is the bar, so
the call always grows out of it and shrinks back into it. A voice channel's sheet joins, puts
itself away and then sets the flag, since the bar cannot present while the sheet is up.

## Debug launch

In debug builds, `Helpers/DebugLaunch.swift` reads `SHARKORD_DEV_*` environment variables
so a simulator launch can sign in and open a tab or channel without typing (see the
comment in that file).

`Info.plist` allows plain http so a server on the local network or Tailscale can be reached
without TLS, but `ServerAddress.isInsecure` refuses plain http to anything else before
signing in or connecting.

## Tests

`SharkordTests` holds unit tests (Swift Testing) for what the app decodes from the server and
its logic: addresses and the plain http rule, search inputs and links, typing, HTML to text.
`SharkordUITests` signs in through the welcome and login screens and opens the main screens,
against a real server and account taken from the environment, so nothing is committed. It
only reads, it never posts, edits or deletes.

```bash
# unit tests
xcodebuild test -project Sharkord.xcodeproj -scheme Sharkord \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:SharkordTests

# ui tests against a server, skipped when the variables are missing
TEST_RUNNER_SHARKORD_TEST_SERVER=chat.example.com \
TEST_RUNNER_SHARKORD_TEST_IDENTITY=someone TEST_RUNNER_SHARKORD_TEST_PASSWORD=... \
xcodebuild test -project Sharkord.xcodeproj -scheme Sharkord \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:SharkordUITests
```

Screenshots of every step are kept in the result bundle.

`UpstreamServerTests` runs the app's own code against real upstream servers, started on empty data:
joining, messages, pins, custom emoji, roles, kicking, the admin screens' data and profile
pictures. The **Upstream** workflow does this on pull requests that change the app, with upstream's newest
release and 0.0.34, the last one before pins and direct messages changed. Calls and what only
shows on screen are not covered. On a Mac, with upstream's `sharkord-macos-arm64`:

```bash
apps/ios/scripts/test-upstream.sh ./sharkord-macos-arm64
```

## TestFlight

The Mac app goes to TestFlight from GitHub Actions: run the **Mac TestFlight** workflow, with
the tester notes as its input. It archives on the `xcode-27` runner, signs with Apple's cloud
managed certificates through the App Store Connect key, uploads, and then
`scripts/testflight.ts` waits for processing, sets the notes, adds the build to the Public group,
submits it for beta review and expires the older Mac builds. TestFlight and the App Store keep
the app up to date by themselves, so nobody downloads a release by hand.

The archive also makes a development certificate for the runner, and an account only holds a
few, so a full account stops the workflow at signing. `scripts/ci-certificates.ts` saves the
account's certificates before the archive and revokes the ones that appeared once the run ends,
whether it passed or not. Runs queue one at a time so a cleanup never revokes a certificate
another run is still signing with.

The workflow needs three repository secrets from the same key: `ASC_KEY_ID`, `ASC_ISSUER_ID` and
`ASC_PRIVATE_KEY` (the contents of the `.p8`). The script works for the iOS builds too, run with
`--platform IOS` after an upload from Xcode.

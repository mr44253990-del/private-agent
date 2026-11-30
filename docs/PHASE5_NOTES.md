# Rakib Assistant Phase 5 — Dynamic Lucid pink home + chat restyle + thinking fix + Live auto-connect + always-on Live + default assistant + more permissions (2026-11-30)

Branch: `feature/rakib-assistant-v5` (off `feature/rakib-assistant-v4` `c7d70ff`).
No secrets/keys/keystores in git. Package unchanged
`com.orailnoor.privateagent`. No Linux runnable.

Reference picture: `~/workspace/user/files/1000110715_1_2q58.png`
(black background, hot-pink/magenta neon "Dynamic Lucid" liquid-glass,
"RakibAssistant" top bar + "I love developing apps ♡", crown + settings
top-right, dark-glass profile card, glowing pink "Agent >" pill, centre
robot with big headphones + gold crown + pink happy face holding a
glowing pink holographic card on a pink platform with orbit rings,
"Hello, good afternoon. ♡", floating glass tiles, "How can I help you?"
(help in pink), Suggestions card with three pills — "Open YouTube and
search for cats", "Call Mom", "Fun with AI" (paw) — and a bottom bar
with a big glowing pink-ring mic button, "Listening... ♪ waveform" pill
and a glowing pink send button).

## 1. Home redesign — Dynamic Lucid pink liquid-glass

`lib/widgets/pink_theme.dart` (new) holds the palette
(`#EC4899` / `#FF2E93` / `#F472B6` / `#F9A8D4` / `#DB2777`), a `glass()`
liquid-glass decoration, `PinkShimmerGlow` (animated pink glow behind
the robot) and `VoiceGlow` (item 7). `lib/screens/home_screen.dart`
re-themes the whole Phase 4 home pink: title gradient, profile-card
border/gradient, Agent pill, orbit rings, nebula glows, suggestion
card, input bar, mic/send gradients, live card, thinking spinner.
`lib/widgets/neon_robot.dart`: the robot now wears **big headphones**
(headband arc + dark cups with pink rings) and a **gold crown**, with
hot-pink happy eyes/smile and a glowing pink "R" on its chest, on a
pink platform with pink orbit rings (face-only painter restyled the
same way, so the profile card + bubble match). Top bar gains the
picture's **crown button** (toggles Always-on Live: pink/glowing while
ON). Judged against the picture on RunCloud — see §11.

## 2. Chat style redesign

`lib/widgets/message_bubble.dart` rewritten: modern glass bubbles —
user right in a pink gradient, assistant left in dark glass with the
robot face avatar, subtle timestamps, smooth entrance animation
(fade + 6 px rise), no clutter. Action results render as
`ActionStatusCard`s (item 4), never raw text.

## 3. Stuck "Thinking…" — fixed (P0)

Root cause found: `_isLoading` (the "Thinking…" indicator) used to
stay true through the **whole action execution** after the model had
already answered, and `AvatarStateService` stayed in `thinking` too —
so a long or hung action left "Thinking…" spinning forever, with no
timeout anywhere. Fix (`lib/screens/home_screen.dart`):
- Thinking ends the moment the model stream closes, **before** any
  action runs; the avatar goes idle there too.
- The action itself gets its own `_actionInProgress` progress card.
- A **90 s watchdog timer** clears thinking, cancels the task, resets
  the avatar and posts "That took too long — I stopped waiting" if
  anything ever sticks.
- `finally` always clears thinking + watchdog + avatar state on every
  path (stream error, action failure, dispose).

## 4. Action display — no raw code

`lib/widgets/pink_theme.dart`: `friendlyActionText()` strips anything
that looks like raw JSON/code (`{...}`, `[...]`, code fences, or a
JSON object embedded in a sentence) and returns a short human sentence;
`friendlyActionLabel()` turns an action id into plain words
("Opening YouTube", "Calling Mom"). `ActionStatusCard` shows a slim
"Doing X…" progress state, then "✓ Done — <what happened>" (or
"✗ Couldn't — <reason>"). Home no longer adds a `⏳ <msg>` chat
message per progress update — progress updates the card label only.
Raw JSON/code now exists only in logs/debug. Unit-tested
(`test/phase5_test.dart`, incl. a widget test that a JSON action
message renders as a card with no `open_app` text visible).

## 5. Gemini Live — test fix + auto-connect (P0)

- `testLiveConnectionDetailed` (`lib/services/live_voice_controller.dart`):
  `session.onDisconnected` is now wired into the test's `done`
  completer, so a **silent server close is reported as a
  disconnection** ("The live server closed the connection without an
  error… the key was not reported as wrong"), never as "the key may be
  wrong". The 20 s timeout message also no longer blames the key —
  it says the server never answered and the network may be slow/blocked.
  `LiveVoiceController.start()` gets the same wiring: a silent close
  during connect now fails the attempt honestly instead of waiting out
  the 10 s timeout and proceeding with a dead session.
- **Auto-test on key save** (`lib/screens/settings_screen.dart`):
  when the Google Live key field changes, the key is persisted to
  secure storage (same path as before — survives restarts) and, after a
  1.5 s debounce, the connection test runs automatically and arms
  `autoConnectLive`.
- **Auto-connect** (`lib/screens/home_screen.dart`): Home consumes
  `autoConnectLive` on launch and on every resume (e.g. returning from
  Settings) — if the provider is configured it turns hands-free voice
  ON and connects Live by itself. The whole home page reloads settings
  on resume, so a saved key takes effect immediately. Auto-connect runs
  once per launch (a manual stop is respected) and never runs without a
  key. A failed attempt shows its honest error; nothing is faked.
- NOTE: the user's real Google API key is held by the coordinator and
  was NOT available to this phase — no real key was used or invented.
  The save→auto-connect flow was tested on the emulator with a dummy
  key (see §11): the attempt happens and the failure is reported
  honestly. Phase 4 already proved the real key + `gemini-3.8-live` +
  config correct at protocol level; that was not re-proven, and the
  in-app Live test is NOT claimed to have passed.

## 6. Always-on Live

- `LiveSettings.alwaysOnLive` (default ON, persisted) + a Settings
  toggle ("Always-on Live") and the crown button on Home.
- `android/.../LiveForegroundService.kt` (new, modelled on
  `TelegramPollService`): a microphone foreground service
  (`FOREGROUND_SERVICE_MICROPHONE`, channel `live_session_channel`)
  that holds the live session + voice alive when the app is
  backed/minimised. Started when Live connects (if the toggle is ON),
  stopped when Live stops or the toggle goes OFF.
- `didChangeAppLifecycleState`: with the toggle OFF, minimising ends
  the live session (back to normal mode); with it ON the session stays
  alive so the user can keep talking.
- Honest limit: the session itself runs in the Dart isolate; the
  service holds the process alive with a persistent notification. A
  real-phone minimise test is still needed (see §12).

## 7. Live voice animation

`VoiceGlow` (`lib/widgets/pink_theme.dart`): a pulsing glow ring
around the centre robot (Home) and around the avatar in the overlay
live/mini screens — **pink while the USER speaks, cyan/purple while
the ASSISTANT speaks**, dim pink idle. The speaker is tracked from
`onTranscript` (`isUser`) in both Home and `lib/overlay_main.dart`,
and the transcript text shows below (Home voice bubble / overlay live
lines). Works minimised: the overlay isolate tracks the same speaker
state and shows the same glow + transcript.

## 8. Default Assistant

- `android/.../RakibVoiceInteractionService.kt` (new) +
  `android/app/src/main/res/xml/voice_interaction.xml` (new) + manifest
  entry: a `VoiceInteractionService` whose session launches the app
  with an `assistant_launch` flag when the user long-presses home.
- `MainActivity.kt`: `consumeAssistantLaunch` channel method (flag
  consumed once per launch); Home auto-connects Live + turns voice on
  when launched that way (item 5's `_maybeAutoConnectLive` with
  `fromAssistantLaunch: true`).
- Settings > Default Assistant card: real status via RoleManager
  (`isDefaultAssistant`), a "Choose default assistant" button that
  opens `Settings.ACTION_VOICE_INPUT_SETTINGS`, and a "Check status"
  refresh. Honest: Android only lets the USER pick the default
  assistant in system Settings — the app cannot set itself, and the
  card says whether it is set or not. Never faked.

## 9. More permissions + always Agent mode

- `lib/config/permission_info.dart`: new File Manager (all-files
  access), Photos, Media videos entries.
- Settings > App Permissions now lists Photos + Media videos
  (`Permission.photos` / `Permission.videos`) and a File Manager tile
  with real status (`isAllFilesAccessGranted` via
  `Environment.isExternalStorageManager()`) + a Grant button opening
  `Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION`.
- Manifest: `MANAGE_EXTERNAL_STORAGE`, `READ_MEDIA_IMAGES`,
  `READ_MEDIA_VIDEO`, `READ_MEDIA_AUDIO`, `FOREGROUND_SERVICE_MICROPHONE`.
- Always Agent mode: the old chat-only system prompt
  (`_chatSystemPrompt`, "You cannot perform device actions") is
  **deleted** from `lib/services/ai_service.dart` — `_promptFor` now
  always uses the agent prompt, so the assistant always acts, one
  action after another. No chat-only prompt/mode remains anywhere.

## 10. Scroll behaviour + smarter suggestions

- Scrolling down on Home collapses the top elements (profile card +
  Agent pill) with a 300 ms `AnimatedSize`; scrolling back up brings
  them back. The chat list and the empty-state scroll share the same
  controller.
- `smartSuggestions()` (`lib/widgets/pink_theme.dart`, pure +
  unit-tested): time-of-day pills (morning briefing / evening
  wind-down / late-night alarm), a live-state pill while Live is on,
  and a one-tap repeat of the most recent task — always including the
  picture's three pills (YouTube cats, Call Mom, **Fun with AI** with
  the paw icon) in one row; "See all" reveals the rest.

## 11. Test results

(TODO — fill in CI runs, APK, RunCloud rounds.)

## 12. Not done / not tested

- Real-key Live end-to-end: NOT tested here (no real key in this
  phase; the RunCloud emulator cannot complete a real Live session —
  Phase 4 proved the Dart→Google Live WebSocket path is blackholed
  there). Needs the user's real Infinix.
- Real phone: not tested on Rakibul's Infinix (RunCloud x86_64
  emulator only). In particular: minimise-with-Live-alive, bubble
  glow minimised, long-press-home default-assistant launch, all-files
  grant flow, and the pink home on a real screen.
- Release signing: still debug-signed (no release keystore secret in
  the repo) — the release APK will NOT update over a release-signed
  install; uninstall first (same as Phase 1–4).
- Kept working (no regressions intended): Phase 4 Live config
  (`?key=` auth, setupComplete gating), voice persistence, relay mode,
  background browser, system prompt, grouped Settings, per-chat
  memory, bubble physics (56 px, edge half-hide, fling/gravity,
  zero-gravity float), notifications.

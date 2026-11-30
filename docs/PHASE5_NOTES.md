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

### CI (GitHub Actions, branch `feature/rakib-assistant-v5`)
- Debug workflow `Android debug APK` — 6 runs, all green at the end.
  Failures along the way (each fixed, re-pushed, re-run green):
  - `46401247827` — 91 passed, 1 failed: the action-card fallback
    (`result.details ?? 'Done.'`) was itself raw JSON
    (`{"action": "open_app"}`); fixed by sanitising the fallback too
    (`7fc587d`).
  - `46401855976` — same test failed on the matcher: `find.textContaining('Done')`
    matched both the card title and the detail; fixed by asserting the
    exact title (`f649997`).
  - `46403280514` — Kotlin build error: `catch (_)` needs a type
    annotation in this toolchain; fixed to `catch (_: Exception)`
    (`333e576`).
  - `46405134126` — `'onNewSession' overrides nothing`: the method
    takes a non-null `Bundle`; fixing the signature alone did not
    help (`ebc8911`).
  - `46407666993` — same error: `onNewSession` belongs to
    `VoiceInteractionSessionService`, NOT `VoiceInteractionService`.
    Fixed by splitting into the correct three classes
    (`RakibVoiceInteractionService`,
    `RakibVoiceInteractionSessionService` with `onNewSession`,
    `RakibVoiceInteractionSession` with `onShow`) + manifest/XML
    (`66997ed`).
  - `46409769725` — **SUCCESS** (first green run).
  - `46414444314` — **SUCCESS** (pill polish: smaller text, maxLines 3).
  - `46417032535` — **SUCCESS** (pill polish: maxLines 4).
  - `46420033535` — **SUCCESS** (pill polish: YouTube pill double
    flex). Final commit `4db27ff`.
- Release workflow `android-release.yml` (workflow_dispatch, arm64-only,
  R8/shrunk) — `46411862838` SUCCESS (commit `135acff`),
  `46417032038` SUCCESS (commit `e76cf60`), `46422367830` **SUCCESS**
  (final commit `4db27ff`).
- 92 tests pass in CI (91 pre-existing + Phase 5 additions in
  `test/phase5_test.dart`: friendlyActionText/label, MessageBubble and
  ActionStatusCard widget tests, VoiceGlow, smartSuggestions,
  LiveSettings persistence).

### Release APK (final, run 46422367830)
- `~/workspace/exports/rakib-assistant-v5/run-46422367830/rakib-assistant-android-release-arm64/rakib-assistant-v2-arm64-release.apk`
- Size 61,192,500 bytes (~58.35 MB) — same as Phase 4.
- SHA-256 `ed3f68b9624c4fd2e14d45786af1fa70c6feab44089de9f44ceeccfcc416a406`
  (matches CI `SHA256SUMS.txt`).
- Package `com.orailnoor.privateagent`, versionCode 2200, versionName 2.0.0.
- **Debug-signed** (CN=Android Debug, SHA-256 fingerprint
  `D9:7C:40:75:F5:F6:52:A7:C0:92:C0:26:C3:57:17:1C:18:B4:C5:8F:CB:3A:43:43:1D:07:A1:40:90:72:73:62`).
  Honest limit: no release keystore secret exists in CI, so each CI
  runner generates a fresh debug keystore — the fingerprint differs
  from run to run (earlier Phase 5 release: `16:4D:B2:8A:…`). The APK
  will NOT update over any previous install; uninstall first.
- Debug APK for emulator testing (run 46420033535):
  `~/workspace/exports/rakib-assistant-v5/run-46420033535/rakib-assistant-android/rakib-assistant-debug.apk`,
  172,714,139 bytes, SHA-256
  `802c407196f02db29523912a12265bf6db9453499c6d8af7e7f74303ad0d8326`.

### RunCloud (Pixel Android 16 x86_64, $0.02/min)
- Credits: $3.86 at start → $3.566 at end (Phase 5 spend ~$0.29).
  5 sessions; all released, `android list` empty at the end.
  Credential name is `custom.run-cloud` (the `run-cloud` name 403s);
  helper recreated at `/tmp/runcloud-auth.sh` after the VM restart
  (npm `runcloud` 0.2.245 reinstalled). Sessions have a 60 s
  inactivity timer — batch taps into one call and poll the
  accessibility tree instead of reading screenshots between steps.
- Session 1 (`da6f8679…`, debug run 46409769725): app launches cleanly
  (no crash, zero FATAL in logcat). Onboarding completed: Screen
  Control (Accessibility) granted in system Settings (shows "On"),
  Mic/Overlay/Notifications already granted, Local Server provider
  chosen, Finish Setup validated. **Pink home verified against the
  reference picture** (`shot-13-home.png`, `shot-14-home-bottom.png`):
  pink "RakibAssistant" title + subtitle, pink profile card with
  crowned robot face, pink "Agent >" pill with orbit rings, centre
  robot with gold crown + headphones + pink happy face + pink "R",
  orbit rings, floating glass tiles, "Hello, good afternoon." /
  "How can I help you?" (pink "help"), Suggestions card with the
  picture's three pills, bottom bar with pink-ring mic, "Listening…"
  waveform pill and pink send button. Genuinely close to the picture.
  Two defects found: (1) the YouTube pill truncated to "YouTu…";
  (2) the Settings "Assistant Avatar" preview still shows the old
  Phase 4 robot (cyan eyes, yellow antenna) — that widget is the
  separate user-customisable avatar, left as-is (see §12).
- Session 1 also verified the Live card in Settings: "Model:
  gemini-3.8-live — GA — default · Voice: Puck" below the key field,
  "Always-on Live" ON (default), "Auto-connect Live when a key is
  saved" ON (default).
- Sessions 2–3: lost to the 60 s inactivity timer / lease expiry
  while reading screenshots between steps; no auto-test result
  captured. Lesson recorded above.
- Session 4 (`614820a3…`, debug run 46414444314): home confirmed again;
  the accessibility tree proved **scroll-collapse works** (item 10):
  after scrolling the home, the top bar / profile card / Agent pill
  collapse away. Pill fix round 1 (maxLines 3) still truncated
  ("and sear…").
- Session 5 (`de76969e…`, final debug run 46420033535): Finish
  validation is slow on this emulator (home took ~15 s to appear after
  the Finish tap — poll the tree, don't assume a fixed wait).
  **Pill fix verified** (`shot-60-home.png`): "Open YouTube and search
  for cats" now shows in full on two lines (double flex), "Call Mom"
  and "Fun with AI" fully visible.
  **Save → auto-test verified** (`shot-61-autotest.png`): a dummy key
  typed into the Google Live key field (masked dots shown — the key
  persisted in the field) triggered the auto-test, which ran 1 attempt
  and reported, in plain words, both in the Live card banner and in
  the result card below the Test button: "The live server closed the
  connection without an error — the session was disconnected, not
  rejected. This usually means the network or the provider ended the
  session; the key was not reported as wrong. Tap Retry to try again."
  plus "Tried (1 attempt): gemini-3.8-live" and "Server closed the
  WebSocket before the ready signal (onDisconnected)." — i.e. the
  `onDisconnected` wiring works end-to-end in the app, and a silent
  server close is never blamed on the key. The emulator cannot
  complete a real Live session (Phase 4's blackholed WebSocket), so
  this failure is the expected honest outcome on RunCloud; the
  in-app Live test itself did NOT pass, and is not claimed to have.
- Thinking-indicator fix + action cards: covered by CI tests
  (thinking ends when the model stream closes, 90 s watchdog,
  action progress/done cards, no raw JSON). NOT exercised live on
  the emulator (no chat LLM key configured there, so no action was
  triggered on-device).

## 12. Not done / not tested

- Real-key Live end-to-end: NOT tested here (no real key in this
  phase; the RunCloud emulator cannot complete a real Live session —
  Phase 4 proved the Dart→Google Live WebSocket path is blackholed
  there). Needs the user's real Infinix. The dummy-key auto-test DID
  run on the emulator and reported the silent close honestly (see §11).
- Real phone: not tested on Rakibul's Infinix (RunCloud x86_64
  emulator only). In particular: minimise-with-Live-alive, bubble
  glow minimised, long-press-home default-assistant launch, all-files
  grant flow, and the pink home on a real screen.
- Release signing: still debug-signed (no release keystore secret in
  the repo) — the release APK will NOT update over a release-signed
  install; uninstall first (same as Phase 1–4). Each CI run also
  generates a fresh debug keystore, so even Phase 5 release APKs from
  different runs have different fingerprints.
- Settings "Assistant Avatar" preview still shows the old Phase 4
  robot (cyan eyes, yellow antenna). That preview is the separate
  user-customisable `AssistantAvatar` widget (Classic/Cat/Robot/Blob
  styles + accent picker), not the home robot — deliberately left
  alone; the user can pick a pink accent there.
- "API not configured" banner still shows on home after choosing the
  Local Server provider in onboarding (pre-existing Phase 4
  behaviour: the chat provider is only "configured" when an API key
  is present). Cosmetic; unchanged by Phase 5.
- Thinking-indicator fix and action cards: proven by CI tests only,
  not exercised live on the emulator (no chat LLM key on-device).
- Kept working (no regressions intended): Phase 4 Live config
  (`?key=` auth, setupComplete gating), voice persistence, relay mode,
  background browser, system prompt, grouped Settings, per-chat
  memory, bubble physics (56 px, edge half-hide, fling/gravity,
  zero-gravity float), notifications.

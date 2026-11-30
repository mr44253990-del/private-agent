# Rakib Assistant Phase 4 — Correct Live config + debug key hook + bubble physics (2026-11-30)

Branch: `feature/rakib-assistant-v4` (off `feature/rakib-assistant-v3` `ea73270`).
No secrets/keys/keystores in git. Package unchanged
`com.orailnoor.privateagent`. No Linux runnable.

## 1. The correct Gemini Live config (Task A, P0)

Sources re-read at implementation time (2026-11-30), not guessed:

- `ai.google.dev/api/live` — Live API WebSockets reference
  (`BidiGenerateContentSetup`, `BidiGenerateContentToolResponse`,
  `AutomaticActivityDetection`, `RealtimeInputConfig`).
- `aistudio.google.com/docs/live-api/get-started-websocket` — Live
  API get-started (WebSockets): auth, first message, setupComplete,
  audio in/out, transcriptions, tool calls.
- `developers.openai.com/api/docs/guides/realtime-conversations` —
  OpenAI Realtime GA guide.
- Deepgram's own voice-agent skill + `developers.deepgram.com`
  voice-agent guides (nova-3 / aura-2).
- ElevenLabs Conversational AI docs + SDK references (signed URL,
  ping/pong, `conversation_initiation_metadata`).

### What was wrong in Phase 3, and what changed

| # | Phase 3 bug | Phase 4 fix | File |
|---|---|---|---|
| 1 | Auth sent as `x-goog-api-key` header on `WebSocket.connect` | Auth is the API key as a **query parameter**: `wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key=<url-encoded key>` — no header. Pure helper `geminiLiveWsUri(key)`, unit-tested (incl. a key with URL-special characters round-tripping). | `lib/services/live_providers.dart` |
| 2 | `responseModalities` + `speechConfig` nested under `generationConfig` — questioned | **Kept**: the reference defines them under `generationConfig` (the quickstart's flat form is a shorthand of the same message). The exact setup JSON is now built by the pure, unit-tested `buildGeminiSetup()` (`model: "models/<id>"`, `generationConfig.responseModalities: ["AUDIO"]`, prebuilt-voice `speechConfig`, input/output transcription on, VAD config). A server error mentioning `responseModalities` / `generationConfig` is surfaced **verbatim** by the error branch — never swallowed or reworded. | `lib/services/live_providers.dart`, `test/phase4_test.dart` |
| 3 | Session marked connected as soon as the socket opened; mic audio could stream before `setupComplete` | **Gated**: `isConnected` is now true only after the provider's ready signal (Gemini `setupComplete`, OpenAI `session.created/updated`, Deepgram `Welcome`/`SettingsApplied`, ElevenLabs `conversation_initiation_metadata`). Audio/text sent earlier is **queued** (bounded, 64 entries, oldest dropped with one error report) and flushed in order on the ready signal; `onConnected` fires only there. The controller already waits for `onConnected` before starting the mic. | `lib/services/live_providers.dart`, `lib/services/live_session.dart` |
| 4 | `_sendJson` silently dropped messages when `_ws` was null | Now reports a clear error (`Live message dropped: not connected … "<field>" was not sent.`) instead of dropping silently. Same for raw-bytes sends. | `lib/services/live_providers.dart` |
| 5 | Tool response on the `modelTurn` inline-`functionCall` path sent `name` + `response` with **no `id`**; the `toolCall` path fabricated `id` from the tool name | The reference matches `FunctionResponse`s to `FunctionCall`s **by `id`**. `buildGeminiToolResponse()` includes the server-supplied `id` whenever one exists and **omits it (never fabricates one)** when the server gave none. | `lib/services/live_providers.dart` |
| 6 | VAD sent `startOfSpeechSensitivity: "HIGH"`, `endOfSpeechSensitivity: "HIGH"` | **Wrong enum values.** The reference enums are `START_SENSITIVITY_HIGH` / `END_SENSITIVITY_HIGH`. Field names (`disabled`, `startOfSpeechSensitivity`, `endOfSpeechSensitivity`, `prefixPaddingMs`, `silenceDurationMs`) were already correct. Fixed + unit-tested. | `lib/services/live_providers.dart` |
| 7 | Other providers not re-checked | Re-verified 2026-11-30 (see §2). Two real bugs found and fixed: OpenAI listened for the **beta** event names `response.audio.delta` / `response.audio_transcript.delta` — the GA server sends `response.output_audio.delta` / `response.output_audio_transcript.delta`, so model audio would have been silently lost. ElevenLabs reported connected immediately after sending initiation data and ignored server `ping`s — now waits for `conversation_initiation_metadata` and answers `ping` with `pong`. Deepgram's raw-bytes audio send (`_ws?.add`) now goes through the same gating as the rest. | `lib/services/live_providers.dart` |

### Model IDs (verified 2026-11-30, unchanged from the Phase 3 catalog)

| Provider | Models (first = default, order = fallback order) |
|---|---|
| Gemini Live | `gemini-3.8-live` (GA 2026-09-15, default), `gemini-3.8-live-extended-thinking`, `gemini-live-2.5-flash-native-audio`, `gemini-2.5-flash-native-audio-preview-12-2025`, `gemini-3.1-flash-live-preview` (legacy) |
| OpenAI Realtime | `gpt-realtime-2.1`, `gpt-realtime-2.1-mini` |
| Deepgram Voice Agent | think `gpt-4o-mini` (also `gpt-4o`, `claude-sonnet-4-5`); listen `nova-3`, speak `aura-2-<voice>-en` |
| ElevenLabs | Conversational AI agent id (no model id) |

Error classification (invalid key / model-not-found / network / quota)
is unchanged and still unit-tested; a 404 still auto-retries with the
next verified model (max 3 attempts) and the working model is saved.

### Tests

`test/phase4_test.dart` (new; Phase 1–3 tests untouched and still run):

- Setup JSON shape: `models/<id>`, `generationConfig.responseModalities
  ["AUDIO"]`, prebuilt voice, transcriptions on, VAD config with the
  real enum values, tool declarations present.
- Auth URL contains `?key=` (dummy key string only, never a real key)
  and URL-encodes special characters.
- Audio gated until `setupComplete` — covered structurally: the gate
  lives in `_BaseLiveSession` (queue + flush on the ready signal) and
  every provider fires `onConnected` only from its ready handler;
  the controller starts the mic only after `onConnected`.
- `toolResponse` includes `id` when supplied, omits it when not.
- Error classification: invalid key / model-not-found + fallback
  order / network / quota still distinct; provider ids unchanged.
- Bubble physics (pure math) + zero-gravity float widget (see §3).

## 2. Debug-only real-key test hook (Task B)

So the coordinator can test Live with the user's real key on RunCloud
**without any key ever entering git, the UI, or a release build**:

```bash
# 1. Force-stop first so the extra is read in onCreate (a plain
#    relaunch also works — onNewIntent handles it — but this is sure):
adb shell am force-stop com.orailnoor.privateagent
# 2. Launch the DEBUG app with the key as an intent extra:
adb shell am start -n com.orailnoor.privateagent/.MainActivity \
  --es google_live_api_key 'AIza...'
# 3. In the app: Settings > Voice & Live > Test live connection
#    (or tap the floating bubble). The key is already stored.
```

How it is locked down:

- **Kotlin** (`MainActivity.kt`): the extra is kept in a companion
  `debugLiveApiKey` var (read in `onCreate` and `onNewIntent`) and
  exposed on the `com.privateagent/accessibility` MethodChannel as
  `getDebugLiveApiKey` — but **only when `BuildConfig.DEBUG` is
  true**. Release builds always answer `null`.
- **Dart** (`lib/services/debug_key_hook.dart`, called from `main()`):
  runs only under `kDebugMode` (compile-time constant, so the whole
  path is tree-shaken out of release builds). If a key is returned
  it is written to secure storage (same key Settings uses) so the
  overlay isolate — which runs Live — can read it.
- **Run-only**: the injection is flagged in SharedPreferences. On
  the next debug launch *without* the extra, the injected key is
  deleted again. A key the user typed in Settings is never touched
  (the flag is only set by an injection).
- There is **no UI field** for pasting a key outside Settings, and
  the release APK cannot accept an injected key at all.

## 3. Bubble physics + size (Task C)

Visual design is **unchanged** (Phase 3 slim glassy style — the user
will send a picture later if they want a redesign).

- **Size**: bubble 64px → **56px** everywhere (initial `showOverlay`
  in Settings was already 56; `_minimiseToBubble` now resizes to
  56×56 too; avatar inside 52 → 48).
- **Drag + edge half-hide**: the native overlay drag (already
  enabled, `positionGravity: auto`) moves the window with the finger
  and snaps it to the nearest edge on release. Dart gets no drag-end
  callback, so `overlay_main.dart` samples the window position at
  4 Hz while the bubble is shown; when the position is stable for
  two samples **and** the bubble actually moved since it was shown
  (a fresh bubble stays fully visible until dragged), it settles
  with a short momentum glide (see below) and animates (~300 ms,
  ease-out) to **half-hidden** — only a 16 dp sliver stays on
  screen, with a small chevron on the sliver. **Tapping the sliver
  brings the bubble fully back on-screen** (first tap restores, it
  does not start Live). While a live session is running/connecting
  the bubble never half-hides (the status dot must stay visible).
  The physics is pure Dart in `lib/services/bubble_physics.dart`
  (edge snap, half-hide targets, fling travel, layout-x conversion
  for the `centerRight` gravity) and unit-tested.
- **Fling/throw**: the release velocity is measured from the position
  samples; above 400 dp/s it counts as a fling and the bubble glides
  on with momentum (constant deceleration 2400 dp/s², capped at the
  screen width) before settling at the nearest edge and half-hiding.
  Note honestly: the native drag already snaps to the nearest edge,
  so on a real device the fling glide usually only matters when the
  native snap has not finished yet — the half-hide is the visible
  Phase 4 change.
- **Zero-gravity float**: new `lib/widgets/zero_gravity_float.dart`
  — a slow sine bob (3–4 px, ~3.6 s cycle, staggered phases) wrapped
  around the home avatar and the four floating icons in
  `home_screen.dart`. Visuals, sizes and positions unchanged; the
  home just feels alive. Widget-tested (offset moves and keeps
  moving).
- **Plugin change** (vendored `flutter_overlay_window`): the
  overlay's own `MediaQuery` only sees its 56px window, so the
  native side gained a `getScreenSize` method (dp) used by the Dart
  settle logic. No behaviour change for anything else.

### RunCloud proof

- Physics is proven by the unit tests (`test/phase4_test.dart`:
  nearest edge, half-hide targets leaving exactly the 16 dp sliver,
  layout-x round-trip, fling travel, settle targets).
- On-device drag proof was attempted on RunCloud (see §5): `adb
  input swipe` over the overlay — result recorded there, honestly.

## 4. Kept working (no regressions intended)

Voice persistence, relay mode, background browser, system prompt,
grouped Settings, per-chat memory, actions pipeline, bubble
tap-to-Live compact screen, Test Connection honest errors +
auto-retry on 404. Phase 1–3 tests still run unchanged.

## 5. Test results

- Local: `flutter pub get` / `flutter test` could **not** run on
  this machine — the installed Flutter 3.35.7 ships Dart 3.9.2 and
  the pubspec requires SDK `^3.10.3`. All verification ran in
  GitHub Actions (see below). `dart format --output=none` parsed
  all 11 changed Dart files cleanly (no syntax errors).
- CI (debug workflow, `android-apk.yml`, branch added for v4):
  - Run **46375217370** (first push of `6c271d2`): **failed** at
    Analyze — one warning, an unused `dart:typed_data` import in
    `test/phase4_test.dart` (warnings are fatal under
    `flutter analyze --no-fatal-infos`). Fixed by `e0ad169`.
  - Run **46375393218** (push of `e0ad169`): **failed** at "Build
    debug APK" — `MainActivity.kt:84:33 Unresolved reference
    'BuildConfig'`. Root cause: AGP 9 does not generate
    `BuildConfig` by default; the Phase 4 debug key hook is the
    first code in the app to reference it. Fixed by `0402220`
    (`buildFeatures { buildConfig = true }` in
    `android/app/build.gradle.kts`).
  - Run **46376493676** (push of `0402220`): **green** — Analyze ✓,
    tests ✓ (incl. `test/phase4_test.dart`), debug APK built in
    9m58s. Artifact `rakib-assistant-android`.
- Debug APK (from run 46376493676, dual-ABI, x86_64-capable):
  `~/workspace/exports/rakib-assistant-v4/run-46376493676/rakib-assistant-debug.apk`
  — 172,643,952 B, SHA-256
  `9a55809a486fa66c8a6e6827d3d1dee88a557b93c8015ee5005d73713b9c733e`
  (matches CI's `SHA256SUMS.txt`).
- Release APK (arm64-only, R8, via `android-release.yml`
  `workflow_dispatch`, run **46377864627**): **green** —
  `release-arm64` job in 11m18s (the `build` job is skipped on
  `workflow_dispatch`; it is the tag-triggered universal build).
  `~/workspace/exports/rakib-assistant-v4/run-46377864627/rakib-assistant-android-release-arm64/rakib-assistant-v2-arm64-release.apk`
  — 61,125,040 B (~58.3 MB), SHA-256
  `3a105bdec653fa412e29605ffbda6745e8b2c26b289d8838d9a6b3e8228d63d5`
  (matches CI's `SHA256SUMS.txt`). arm64-only confirmed
  (`lib/arm64-v8a/libapp.so` present, no x86_64 libs).
  **Signing: debug-signed** — `apksigner verify --print-certs`:
  Signer #1 `C=US, O=Android, CN=Android Debug`, SHA-256
  `84c527217a3b09c3a978718a2ff6b6fe79d26f53afb59f52963a6d98a66230b3`.
  No release keystore secret exists in the repo, so this APK will
  NOT update over a release-signed install (same as Phase 1–3).
  The debug APK is signed with a different ephemeral debug cert
  (SHA-256 `b82b3ba0…`).
- RunCloud smoke test (ONE short session, debug dual-ABI APK —
  the arm64-only release APK cannot run on the x86_64 emulator,
  same as Phase 3): session `164c7d84-9466-41b7-8a66-1124f8fe253e`,
  Pixel Android 16, created 2026-11-30T08:00:32Z, released
  08:03:44Z (~3.2 min, ~$0.06; balance $4.41 → $4.345).
  - Install + launch: clean, **zero FATAL** in the log tail
    (no `FATAL` / `AndroidRuntime` / crash lines).
  - Onboarding: Welcome → Permissions (Mic, Display-over-other-apps
    and Notifications already granted on the emulator; Screen
    Control granted via system Accessibility settings, "Allow" on
    the full-control dialog) → AI Setup. No API key was used:
    "Local Server" provider needs no key, so Finish Setup completed
    with it; home shows the expected "API not configured" banner
    for the chat provider (not the Live provider).
  - Home renders: slim robot avatar, four floating icons clear of
    it, "Listening… Online", "Hello, good morning. How can I help
    you?", suggestions, mic + send. No overflow.
  - Settings renders (grouped sections incl. Voice & Live, hands-free
    voice on, STT System, TTS System, ElevenLabs voice id
    `21m00Tcm4TlvDq8ikWAM`, 700 ms auto-send). No overflow.
  - **Bubble: appears.** Tapping the home minimise button
    backgrounded the app to the launcher and the slim glassy
    56px robot bubble showed at the right edge
    (`shot-15-bubble.png`).
  - **Bubble drag + edge half-hide: PROVEN on the emulator.**
    A fast swipe from the bubble (right edge) to the left edge
    moved it across the screen and it settled **half-hidden at
    the left edge — only the 16 dp sliver with a chevron visible**
    (`shot-16-bubble-dragged.png`). This is exactly the Phase 4
    behaviour (fling → nearest edge → half-hide).
  - Screenshots (all in
    `~/workspace/exports/rakib-assistant-v4/run-46376493676/`):
    `shot-01-launch.png` (onboarding), `shot-02-permissions.png`,
    `shot-03-a11y.png` … `shot-07-back.png` (all permissions
    green), `shot-08-aisetup.png` (key-required error),
    `shot-10-providers.png` (Ollama/Local Server), `shot-11-home.png`
    (validating), `shot-12-home2.png` (home), `shot-13-settings.png`,
    `shot-14-settings2.png` (Voice & Live), `shot-15-bubble.png`
    (bubble at right edge), `shot-16-bubble-dragged.png` (bubble
    half-hidden at left edge).

## 6. Not done / not tested

- **Real-key Live test: NOT done here — that is the coordinator's
  job** (debug hook in §2 + the adb command above). No real key was
  used or invented in this phase; the Live fixes are verified by
  unit tests + doc re-reads, not by a live call.
- **Real phone:** not tested on Rakibul's Infinix (RunCloud x86_64
  emulator only, same as Phase 3).
- **Release signing:** still debug-signed (no release keystore
  secret in the repo) — the release APK will NOT update over the
  Phase 1/2 install; uninstall first (same as Phase 1–3).
- Bubble drag on a real phone / real finger still needs Rakibul's
  phone; the emulator drag + half-hide is proven in §5, but a real
  finger drag (and tap-the-sliver to restore) has not been tried
  on hardware.

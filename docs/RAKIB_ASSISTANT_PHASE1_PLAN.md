# Rakib Assistant — Phase 1 Plan

> **Status:** Plan only. No code in this commit. Research date: 2026-11-29.
> **Base:** `main` @ `ce84a47` ("ci: keep release uploads manually signed"), app version
> `1.0.2+2021`, Flutter app `private_agent`, Android package `com.orailnoor.privateagent`.
> **Goal:** Rebrand the upstream "PrivateAgent" app (DeepSeek/OpenRouter + Android
> Accessibility agent, Telegram bot, voice) into **Rakib Assistant** — a hands-free,
> voice-first assistant with a cute animated avatar, a floating minimised mode, a
> smarter multi-step agent, themes, and a hardened Telegram bot — without breaking
> what already works.
> **App UI stays in English** (the original app is English). Chat with the user is in
> Bengali; that is out of scope for the code.
>
> Companion document: [`SECURITY_AUDIT.md`](SECURITY_AUDIT.md) — read it **before**
> writing any code. It contains mandatory fixes (Telegram allowlist, password-field
> filtering, plaintext secrets) that Phase 1 must ship.

## 0. What already exists (ground truth from the code)

Read the files, don't trust memory. All paths are relative to the repo root.

### 0.1 App skeleton

| Area | File(s) | What is there |
|---|---|---|
| Entry | `lib/main.dart` (173 lines) | `main()` + `overlayMain()` entry points; `themeNotifier` (`ThemeMode.system/light/dark`, persisted as `themeMode` in SharedPreferences); onboarding gate via `onboarding_completed`; light/dark `ThemeData` hardcoded (indigo `#4F46E5` / midnight `#0B0F19`). |
| Home | `lib/screens/home_screen.dart` (1,383 lines) | Chat UI, `chat`/`agent` mode switch (default `chat`), suggestion chips, streaming replies, mic button, new-chat, session save/load, overlay show/hide on backgrounding during tasks, overlay-history sync timer (500 ms). |
| Onboarding | `lib/screens/onboarding_screen.dart` (1,450 lines) | Provider picker (DeepSeek / Groq / local Ollama `http://10.0.2.2:11434/v1` / LM Studio `http://10.0.2.2:1234/v1`), API-key entry, permission pages (accessibility with "Restricted setting" dialog + App Info shortcut, microphone, notifications, contacts, phone, SMS, overlay — overlay gated behind the flag, see §0.2). |
| Settings | `lib/screens/settings_screen.dart` (1,098 lines) | **Auto-save already exists**: `_autoSave()` is wired to `TextEditingController` listeners (lines 72–76) and to `onChanged` handlers for API key, base URL, model, Telegram token, max steps, temperature, max tokens, screen-compression, system-prompt toggles. Theme `SegmentedButton` (System/Light/Dark) saves immediately (line ~434). Permission cards (Mic/Contacts/Phone/SMS/Notifications + overlay when flag on). Shizuku card. Task-history entry. **About card (lines ~825–880) with the old links — see §(j).** No voice section at all. |
| Task history | `lib/screens/task_history_screen.dart` (274 lines), `lib/services/task_history_logger.dart` | Local JSONL (`task_history.jsonl` in app docs dir) + local-only stats ("analytics" is computed on-device, not sent anywhere). |
| Models | `lib/models/agent_action.dart`, `chat_message.dart`, `saved_skill.dart` | `AgentAction{action, params, response}`; `ChatMessage{role, content, timestamp, actionResult}`; `SavedSkill{id, task, taskKeywords, successCount, failCount, lastUsed, steps}` with `isReliable` = `successCount >= 1 && failRate < 0.3`. |
| Widgets | `lib/widgets/message_bubble.dart` (153 lines) | Chat bubble used by both home and overlay. Reuse it in the overlay mini-panel. |
| CI | `.github/workflows/android-release.yml` | Runs on tags `v*` + manual dispatch: `flutter pub get` → `flutter test` → `flutter build apk --release` (universal) + `--split-per-abi`, SHA256SUMS, upload artifact. **No signing config**: `android/app/build.gradle.kts` uses `signingConfigs.getByName("debug")` for release. |
| Tests | `test/ai_service_test.dart` | Only 3 tests, all for the NVIDIA model filter. No widget/integration tests. |

### 0.2 Floating overlay — implemented, but DISABLED (the biggest Phase-1 trap)

- `lib/config/feature_flags.dart` (7 lines): `floatingOverlayEnabled = false`, with the
  comment *"Temporarily disabled while the floating-window implementation is being stabilized."*
  Disabled in commit `f07c03c` ("Stabilize Android setup, disable overlay, and add NVIDIA GLM (#7)").
  No reason beyond "stabilize" is recorded anywhere.
- `lib/overlay_main.dart` (597 lines) is a **complete** second Flutter entry point
  (`overlayMain()` in `lib/main.dart`): 56×56 circular bubble showing `assets/app-logo.png`,
  tap → expands to a 300×360 chat panel (header, message list reusing `MessageBubble`,
  text field, mic button using `speech_to_text` in `confirmation` mode, send button),
  drag via the plugin (`enableDrag: true`), position save/restore, "open main app" button,
  history sync **via files** (`ChatHistoryService.appendOverlayMessage` /
  `consumeOverlayMessages`, `overlay_chat_handoff/*.json`, polled every 500 ms from home),
  `OVERLAY_HISTORY` / `OVERLAY_RESET` / `OVERLAY_PROGRESS` / `OVERLAY_TASK_FINISHED`
  events over `FlutterOverlayWindow.overlayListener`, and it runs a full `TaskExecutor`
  in the overlay isolate.
- `local_plugins/flutter_overlay_window/` is a **vendored fork of `flutter_overlay_window`
  0.5.0** (path override in `pubspec.yaml`). Dart API: `showOverlay({height, width,
  alignment, flag, overlayTitle, overlayContent, enableDrag, positionGravity,
  startPosition})`, `isPermissionGranted()`, `requestPermission()`, `closeOverlay()`,
  `shareData()`, `overlayListener`, `updateFlag()`, `resizeOverlay()`, `moveOverlay()`,
  `getOverlayPosition()`, `isActive()`. Android side (`OverlayService.java`):
  `WindowManager` + `TYPE_APPLICATION_OVERLAY`, `startForeground()` with a persistent
  notification (`START_STICKY`), touch/drag handling in `onTouch` (move threshold,
  edge snap via `positionGravity`). Its own manifest declares `SYSTEM_ALERT_WINDOW` and
  `FOREGROUND_SERVICE`.
- **Why it is probably broken today — three concrete defects the implementer must verify
  first (do not just flip the flag):**
  1. `android/app/src/main/AndroidManifest.xml` declares
     `<uses-permission android:name="android.permission.SYSTEM_ALERT_WINDOW" tools:node="remove" />`
     — the permission is **explicitly stripped from the merged manifest**. The plugin's
     own declaration is removed by this. Flipping the flag alone changes nothing until
     this line is fixed.
  2. `BackgroundEngineReceiver` (`MainActivity.kt:237`) looks up a cached engine named
     `"myCachedEngine"` — **nothing in the codebase ever creates or caches an engine
     under that name** (grep finds no producer). The `REGISTER_BACKGROUND_CHANNELS`
     broadcast that `overlay_main.dart` sends at startup therefore logs
     `"Background engine myCachedEngine was not found"` and the accessibility
     `MethodChannel` is never registered on the overlay engine. This is very likely the
     "stabilization" failure that got the overlay disabled. Fix: create/cache the engine
     (e.g. in `MainActivity`/`Application.onCreate` or via the plugin's own engine
     handling) or register the channel in the overlay isolate another way, and prove it
     with a cold-start test (kill app → tap bubble → run a task).
  3. `AgentAccessibilityService.onAccessibilityEvent` forwards click/scroll events to
     `eventListener`, which is only set from the `com.privateagent/accessibility_events`
     `EventChannel` in `MainActivity` — **no Dart code anywhere listens to that channel**.
     Dead path today; either wire a consumer or delete it (it currently does nothing,
     but it is a live tap-text tap in native code — see audit §4).
- `home_screen.dart` already calls `FlutterOverlayWindow.showOverlay(...)` during tasks
  (lines ~246, ~436) and `closeOverlay()` when done, all gated by the flag; `settings_screen.dart`
  has an overlay permission tile (line ~935) and a test show/close overlay button
  (line ~727), also flag-gated; `onboarding_screen.dart` has `_requestOverlayPermission()`
  (line ~144) which early-returns when the flag is off.

### 0.3 Voice — one-shot only, nothing hands-free

- `lib/services/voice_service.dart` (75 lines): `speech_to_text` 7.0 + `flutter_tts` 4.2.
  `init()` hardcodes TTS language `en-US`, rate `0.5`, volume `1.0`, pitch `1.0`.
  `startListening()` uses `ListenMode.confirmation`, `partialResults: false`, fires once
  on `finalResult`, then stops. No continuous listening, no VAD, no partials, no language
  choice, no streaming TTS, no barge-in.
- `home_screen.dart`: `_toggleVoice()` (line ~303) is push-to-talk; `_sendMessage()`
  calls `_voiceService.speak(accumulated)` **only for plain-text replies** (line ~210) —
  action/task results are never spoken. Overlay mic (`overlay_main.dart` `_toggleListening`)
  is the same one-shot pattern.
- `speech_to_text` on Android uses the system `SpeechRecognizer` (usually Google) —
  **audio leaves the device to Google's servers on most devices**. See audit §5.

### 0.4 Agent — single linear loop, no plan, no verification

- `lib/services/task_executor.dart` (880 lines): goal → optional skill-memory replay →
  optional hardcoded navigation shortcut (`_getNavigationShortcut`: keyword map for
  dark-mode/Wi-Fi/Bluetooth + "open X" app patterns) → linear loop, one LLM call per
  step, `maxSteps` default 15 (999 if disabled). One retry on JSON parse failure.
  Loop guards: max 2× `press_enter`, max 3× scroll/swipe in a row, give up after
  5 consecutive failures, `RecoveryEngine` (wait / press_back / scroll / press_home
  by keyword heuristics on the screen dump). Cancel via `Completer` race. Saves
  successful runs to skill memory.
- `lib/services/skill_memory_service.dart` (119 lines): JSONL `skills_memory.jsonl`,
  keyword Jaccard similarity, replay threshold `> 0.6`, dedupe threshold `> 0.8`.
- `lib/services/recovery_engine.dart` (70 lines): keyword rules only, no model call.
- `lib/services/screen_automation_service.dart` (351 lines): `MethodChannel
  'com.privateagent/accessibility'` (3 s timeout per call), `dumpScreen()`,
  `getScreenDescription()` / `getCompressedScreenDescription(task)` (50-char truncation,
  keyword `*` highlighting, status-bar filtering), `clickByText`, `clickAt`,
  `typeText`, `pressEnter`, `scroll`, `swipe`, `pressBack/Home`, `showToast`,
  `openNotifications`, `getCurrentPackage`, `takeScreenshot()` (**dead code — no caller
  in Dart**; the native implementation exists and JPEG-compresses to base64).
- `lib/services/action_handler.dart` (188 lines): single-action dispatch
  (`open_app`, `launch_package`, `make_call`, `send_sms`, `search_contact`, `set_alarm`,
  `set_timer`, `set_volume`, `set_brightness`, `run_adb_command` via Shizuku,
  `send_email`, `open_url`, screen actions, `execute_task`). Note: `read_notifications`
  is listed in `AgentAction.availableActions` but has **no case** in the switch —
  falls through to `default` and returns `action.response`.
- `lib/services/ai_service.dart` (655 lines): OpenAI-compatible `/chat/completions`
  against a **user-configurable base URL** (default `https://api.deepseek.com`,
  model `deepseek-chat`; NVIDIA `https://integrate.api.nvidia.com/v1` with a curated
  free-model allowlist + GLM token-budget fix). `sendMessage` (non-streaming),
  `sendMessageStream` (SSE, strips `<think>` blocks), `sendTaskMessage` (4 retries,
  3 s × attempt backoff), in-memory history capped at 20 messages, `parseAction()`
  (tolerant JSON extraction, auto-closes a missing `}`). System prompts are hardcoded
  English strings. **Logs full request bodies and full API responses via
  `developer.log`** (see audit §6).
- Native: `AgentAccessibilityService.kt` (515 lines) — `dumpScreen()` via
  `traverseNode` (text, contentDescription, className, viewId, bounds, flags; skips
  invisible/zero-size nodes; **no password-field filtering**), `clickByText` (4-pass:
  exact/contains × skip-editable), `clickAt` via `dispatchGesture`, `typeText` via
  `ACTION_SET_TEXT`, `takeScreenshot()` (API 30+, JPEG q60 → base64).
  `MainActivity.kt` — the `com.privateagent/accessibility` channel (`ping`,
  `logToNative`, `isServiceRunning`, `checkOverlayPermission` /
  `requestOverlayPermission` (opens system overlay settings), `openAccessibilitySettings`,
  `dumpScreen`, `takeScreenshot`, click/type/scroll/swipe/back/home/toast/notifications/
  package). `checkOverlayPermission`/`requestOverlayPermission` exist natively but
  **no Dart service exposes them** — the Dart side uses the plugin's channel instead.

### 0.5 Telegram — works, but unsafe and fragile

- `lib/services/telegram_service.dart` (150 lines): `getUpdates` long-poll (30 s
  timeout) + 1 s `Timer` re-poll; `sendMessage` via `https://api.telegram.org`.
  **No sender allowlist — any Telegram user who finds the bot can command the phone
  (calls, SMS intents, Shizuku shell, screen control).** No foreground service (polling
  dies when the app is killed / Doze), no backoff (errors re-poll after the same 1 s),
  no persistent notification, no `timeout` on the HTTP calls, `_lastUpdateId` is
  memory-only (a restart re-fetches un-acked updates → commands can run twice),
  token in plaintext SharedPreferences, no `/start` handling, no command list.
  `_handleIncomingMessage` sends `🤖 Received…`, runs `AiService.sendMessage` +
  `ActionHandler.execute`, and forwards progress + final `result.details` back to the
  chat — **including contact search results (names + phone numbers + emails)**.
  Only `text` messages are handled; photos/files/voice are ignored.

### 0.6 Permissions, storage, misc

- Manifest permissions: `INTERNET`, `RECORD_AUDIO`, `READ_CONTACTS`, `CALL_PHONE`,
  `SEND_SMS`, `READ_PHONE_STATE`, `SET_ALARM`, `MODIFY_AUDIO_SETTINGS`,
  `WRITE_SETTINGS`, `POST_NOTIFICATIONS`, `QUERY_ALL_PACKAGES`,
  `SYSTEM_ALERT_WINDOW` (**removed**, see §0.2), `FOREGROUND_SERVICE`.
  **No** `READ_SMS`, `READ_CALL_LOG`, `ACCESS_FINE/COARSE_LOCATION`, or location API
  anywhere. `SEND_SMS` is declared but never used through `SmsManager` (see audit §2).
- Storage (all local, app-private, unencrypted): SharedPreferences
  (`api_key`, `api_base_url`, `api_model`, `api_max_steps`, `api_temperature`,
  `api_max_tokens`, `themeMode`, `onboarding_completed`, `telegram_bot_token`,
  `telegram_enabled`, …); `chat_history_sessions.json` (full sessions);
  `task_history.jsonl`; `skills_memory.jsonl`; `overlay_chat_handoff/*.json`.
- `lib/services/communication_service.dart` (94 lines): calls/SMS/email all via
  `url_launcher` intents (`tel:`, `sms:` with body, `mailto:`) — the user presses Send
  in the system app; the app never sends silently.
- `lib/services/contacts_service.dart` (57 lines): `FlutterContacts.getContacts(
  withProperties: true, withPhoto: false)` loads **all** contacts, then filters by
  name in Dart; `searchAndFormat` returns top 5 (name + first phone + first email).
- `lib/services/system_control_service.dart`, `alarm_service.dart`,
  `app_launcher_service.dart` (installed-apps cache, `openApp` by fuzzy name),
  `notification_service.dart` (single `task_completion_channel`), `shizuku_service.dart`
  (optional Shizuku binder; `runCommand` executes arbitrary shell).
- `local_plugins/agent_native/` — an unused scaffold plugin (v0.0.1, no references
  from `pubspec.yaml`/Dart/Kotlin). Dead code; delete or ignore.
- `assets/app-logo.png` is the current launcher icon + overlay bubble image
  (`flutter_launcher_icons`, `image_path: "assets/app-logo.png"`).

## 1. Phase-1 scope and non-goals

**In scope (items (a)–(k) from the brief):** rebrand + icon; attractive smart home;
permission manager incl. overlay permission before home; cute animated avatar
(draggable floating bubble on the existing overlay plugin); hands-free voice
(auto-voice ON, continuous mic + VAD, streaming TTS, barge-in, STT/TTS selectors);
floating minimised mode with live step/streaming mini-panel; smarter agent
(blackboard plan, parallel sub-tasks, better click grounding, no fake completion);
3–4 persisted themes; smarter Telegram (allowlist, foreground service, reconnect
backoff, persistent notification, same tools); About page rebrand; fix found issues
(settings auto-save gaps, crashes, navigation).

**Out of scope (do not start):** Phase-2 seeds — per-chat SQLite memory with
retrieval, audio/video/PDF understanding, reminders/proactive nudges, release
keystore setup (separate decision; note it in §9), iOS, Play Store listing.

**Hard rules for the implementer:**
1. Read `docs/SECURITY_AUDIT.md` first; its **P0/P1 fixes are part of Phase 1**,
   not optional polish (§2).
2. No new network destination without adding it to the audit's host table and
   getting it reviewed. No analytics/telemetry SDK, ever, without explicit user
   approval.
3. Never fake completion: if a step cannot be verified, say so (see §(g)).
4. Keep the app working end-to-end after **every** item — rebrand, avatar, voice,
   agent, Telegram are independently shippable. Commit per item, run
   `flutter analyze` + `flutter test` per commit.
5. Do not bundle large ML models in the APK. All offline STT/TTS models are
   **on-demand downloads** with explicit user consent, size shown, Wi-Fi-only
   option, and delete-from-Settings.

## 2. Security fixes that ship with Phase 1 (P0/P1 from the audit)

These are not "later". Implement them in the first code PRs, before the new
features that widen the same surfaces (especially Telegram + voice).

| # | Fix | Files | Acceptance |
|---|---|---|---|
| P0-1 | **Telegram sender allowlist.** Add `telegram_allowed_chat_id` (single id; allow a comma list later). `_handleIncomingMessage` must drop + optionally reply "not authorized" to anyone else, and **never execute** their message. Default: empty = bot refuses everyone until the owner sets it (safer than open). Provide "Use my chat id" helper: when the owner sends `/start` from their own Telegram, the bot replies with their chat id so they can paste it into Settings. | `lib/services/telegram_service.dart`, `lib/screens/settings_screen.dart` | Unknown chat id sends a command → nothing executes, no AI call, no action; log line only. |
| P0-2 | **Password-field filtering in screen dumps.** In `traverseNode`, skip `node.isPassword` (and nodes whose `inputType` has `TYPE_TEXT_VARIATION_PASSWORD` / `TYPE_TEXT_VARIATION_VISIBLE_PASSWORD` / `TYPE_NUMBER_VARIATION_PASSWORD`) — never put their text into the dump. Also redact in `getScreenDescription`/`getCompressedScreenDescription` as defence-in-depth (replace text with `••••••`). | `android/.../AgentAccessibilityService.kt`, `lib/services/screen_automation_service.dart` | Open a login screen, run a task → dumped text contains no password/OTP-field content; add a unit/widget test asserting the redaction helper. |
| P0-3 | **Do not send contact PII to Telegram.** `search_contact` results must not be forwarded wholesale to a Telegram chat. Either (a) send only "Found N contacts — open the app to see details", or (b) send full details **only** when the sender is the allowlisted owner AND a new setting `telegram_share_contact_details` is ON (default OFF). Same rule for any future action whose `details` contain a phone number/email. | `lib/services/telegram_service.dart`, `lib/services/contacts_service.dart` | Telegram `search_contact` with default settings → reply contains no phone number or email. |
| P1-1 | **Secrets out of plaintext SharedPreferences.** Move `api_key` and `telegram_bot_token` (and all future provider keys: Deepgram, ElevenLabs, etc.) to `flutter_secure_storage` (Android EncryptedSharedPreferences). Migrate on first run: read old value → write to secure storage → delete old key. Keep non-secret prefs where they are. | `pubspec.yaml`, `lib/services/ai_service.dart`, `lib/services/telegram_service.dart`, new `lib/services/secure_settings_service.dart` (or extend existing), `lib/screens/settings_screen.dart` | Fresh install + upgraded install both work; `grep` of SharedPreferences XML shows no `api_key`/`telegram_bot_token` values. |
| P1-2 | **Redact logs.** Remove `developer.log` of full request bodies / API responses / screen dumps (`ai_service.dart` `sendMessage`/`sendMessageStream`, `task_executor.dart` step logs, `screen_automation_service.dart` `getCompressedScreenDescription`). Log only: URL host, status code, step number, action name, truncated (≤120 chars) content. Gate verbose logging behind a `debug_logging` setting (default OFF). | `lib/services/ai_service.dart`, `lib/services/task_executor.dart`, `lib/services/screen_automation_service.dart` | `adb logcat` during a task shows no message text, contact, or screen content. |
| P1-3 | **Telegram restart replay.** Persist `_lastUpdateId` in SharedPreferences on every processed update; restore on `init()`. | `lib/services/telegram_service.dart` | Kill app mid-conversation, relaunch → already-processed commands do not re-run. |
| P1-4 | **Confirm before dangerous actions from Telegram / voice.** `run_adb_command`, `make_call`, `send_sms` via Telegram require an explicit per-action confirmation step (bot asks "Run `<cmd>`? Reply YES") unless the owner enables `telegram_trusted_mode` in Settings (default OFF, with a warning). Voice-triggered calls/SMS keep the existing behaviour (user is present) but the assistant must speak the number/name back before dialling. | `lib/services/telegram_service.dart`, `lib/services/action_handler.dart`, `lib/services/ai_service.dart` (system prompt) | Telegram `run_adb_command` with defaults → bot asks for confirmation and does nothing until YES. |
| P1-5 | **Fix the overlay permission manifest line.** Remove `tools:node="remove"` from the `SYSTEM_ALERT_WINDOW` declaration (or delete the whole element and rely on the plugin manifest). Verify merged manifest contains the permission (`aapt2 dump xmltree` / Android Studio Merged Manifest). | `android/app/src/main/AndroidManifest.xml` | Merged manifest lists `SYSTEM_ALERT_WINDOW`. |

## 3. Item (a) — Rebrand to Rakib Assistant + new icon

**Architecture choice:** pure rename + assets. No package rename in Phase 1
(`com.orailnoor.privateagent` stays — renaming the applicationId breaks updates for
existing installs and touches the accessibility-service identity; do it later only if
the user explicitly asks). In-app strings, app label, and icon change.

**Exact changes:**
- `lib/main.dart`: `title: 'PrivateAgent'` → `'Rakib Assistant'`; overlay
  `MaterialApp` theme unchanged.
- `android/app/src/main/AndroidManifest.xml`: `android:label="PrivateAgent"` →
  `"Rakib Assistant"`; accessibility service `android:label="PrivateAgent Screen Control"`
  → `"Rakib Assistant Screen Control"`.
- `lib/screens/home_screen.dart`, `lib/overlay_main.dart`, `lib/screens/settings_screen.dart`,
  `lib/screens/onboarding_screen.dart`, `lib/services/ai_service.dart` (system prompts:
  "You are PrivateAgent…" → "You are Rakib Assistant…", keep the tool contract identical),
  `lib/services/telegram_service.dart` (bot greeting), `lib/services/notification_service.dart`
  (channel name/description), `README.md`, `pubspec.yaml` (`description`), `.github`
  workflow artifact name (`private-agent-android` → `rakib-assistant-android`).
- Icon: replace `assets/app-logo.png` with the new Rakib Assistant icon (user-supplied
  or generated; 1024×1024 PNG, foreground-safe), rerun
  `dart run flutter_launcher_icons`, verify `android/app/src/main/res/mipmap-*/ic_launcher.png`.
  Keep the old file out of the repo (do not leave two icons). The overlay bubble uses the
  same asset today — after the avatar work (§(d)) the bubble shows the avatar, not the logo.
- `HTTP-Referer` / `X-Title` headers in `ai_service.dart` currently say
  `https://github.com/orailnoor/private-agent` / `PrivateAgent` — update to the new repo
  name **only if** the repo is renamed; otherwise leave the header pointing at the real
  repo (a wrong Referer is worse than an old name). Decide at implementation time and
  record the decision in the commit message.

**Acceptance:** fresh install shows "Rakib Assistant" everywhere (launcher, app bar,
onboarding, settings, accessibility service list, notifications, Telegram greeting);
`grep -ri "privateagent\|PrivateAgent\|orailnoor" lib/ android/app/src/main/ README.md`
returns only the package name, the (kept) repo URL if not renamed, and historical comments.

## 4. Item (b) — Attractive smart home

**Architecture choice:** restyle the existing `HomeScreen`, do not rewrite it. The
screen is already a chat; make it feel like a smart assistant home: avatar hero at top
(§(d) component), status line (listening/thinking/working/idle + current task step),
quick-action chips, recent tasks, and a clean message list. Keep the `chat`/`agent`
mode switch (default `chat`).

**Exact changes:**
- `lib/screens/home_screen.dart`: add a compact header card (avatar + name + status +
  mic state), quick-action chips row (replacing/augmenting the suggestion chips at
  line ~1133 — keep the mode-aware suggestions), recent-tasks section fed by
  `TaskHistoryLogger` (last 3, tap to re-run), keep the message list + input bar.
  Use the theme tokens from §(h) — no hardcoded colours in the screen.
- New `lib/widgets/assistant_avatar.dart` (shared with overlay, §(d)) and
  `lib/widgets/status_chip.dart` if needed.
- Keep `_saveSession()` behaviour (session auto-save already exists in home).

**Acceptance:** home shows avatar + live status + quick actions; light/dark still work;
no regression in send/stream/action flows; 360 dp-wide phone and tablet-width layouts
checked.

## 5. Item (c) — Permission manager before home

**Architecture choice:** extend the **existing** onboarding permission page and the
Settings permission cards; do not build a third permission UI. Onboarding already gates
home (`onboarding_completed`), so the permission step is the right place. Add the overlay
permission as a first-class row with a plain-language explanation and a settings shortcut.

**Exact changes:**
- `lib/screens/onboarding_screen.dart`: permission page — add the overlay row
  **unconditionally visible** (today it is hidden behind `floatingOverlayEnabled`):
  title "Display over other apps", explanation: "Lets Rakib Assistant float as a small
  bubble over other apps so you can talk to it and watch tasks without leaving what
  you're doing. You can turn it off anytime in Settings." Buttons: "Allow" (calls the
  existing `_requestOverlayPermission()` → `FlutterOverlayWindow.requestPermission()`,
  which opens the system overlay settings) + "Open settings" shortcut. Show live status
  (granted / not granted) and let the user continue without it (overlay is optional;
  accessibility is the only hard requirement). Also surface the existing permission rows
  with one-line "why" text each (mic → voice; contacts/phone/SMS → calls & messages;
  notifications → task-done alerts; accessibility → screen control). Re-check on resume
  (already done via `didChangeAppLifecycleState`).
- `lib/screens/settings_screen.dart`: same overlay row in `_buildPermissionTiles()`,
  remove the `FeatureFlags.floatingOverlayEnabled` gate around it; add a "why" subtitle
  per permission (reuse the onboarding strings — put them in one shared place, e.g.
  `lib/config/permission_info.dart`, so onboarding and settings cannot drift).
- `lib/config/feature_flags.dart`: delete the flag (or leave it `true` permanently and
  delete all `if (FeatureFlags…)` branches) once the overlay is proven — do not leave a
  dead flag gating user-visible UI.
- `android/app/src/main/AndroidManifest.xml`: fix the `SYSTEM_ALERT_WINDOW`
  `tools:node="remove"` line (P1-5, §2) — without this the permission row can never
  become granted.

**Acceptance:** fresh install → onboarding permission page shows the overlay row with
explanation; tapping Allow opens the system "Display over other apps" screen; returning
granted flips the row to Granted; user can finish onboarding without granting it;
Settings shows the same row and status.

## 6. Item (d) — Cute animated avatar (states, draggable, customisation)

**Architecture choice:** a single `AssistantAvatar` Flutter widget used in home,
overlay bubble, and settings preview. Pure Flutter animation (no Rive/Lottie asset
pipeline in Phase 1 — keeps the APK small and the build reliable). States:
`idle / listening / thinking / working / speaking`, driven by one `AvatarState`
value object fed from the voice service + task executor. Floating bubble reuses the
**existing vendored `flutter_overlay_window` plugin** (§0.2) — do not add another
overlay plugin unless the existing one fails the viability gate below.

### 6.1 Viability gate for the existing overlay plugin (do FIRST, before avatar UI)

1. Fix P1-5 (manifest) and the `myCachedEngine` channel registration (§0.2, defect 2).
2. Flip the flag on in a scratch build and test on a real device / emulator API 34+:
   show bubble → drag it → tap to expand → type a command → run a 2-step task →
   minimise → reopen main app → kill app → bubble survives (START_STICKY) and still
   runs a task.
3. **Go / no-go:** if the plugin crashes, loses the channel, or cannot survive process
   death after the two fixes, replace it with `floating_bubble_overlay` 1.1.0
   (Android-only, foreground-service based, tap/drag/close events) as the fallback,
   or `floaty_chatheads` 3.0 as second fallback. Do not vendor a third fork; use the
   pub.dev package. Record the decision + test evidence in the PR description.

### 6.2 Avatar widget

- New `lib/widgets/assistant_avatar.dart`: `AssistantAvatar({required AvatarState state,
  double size, VoidCallback? onTap, String? customImagePath})`. Cute face drawn with
  `CustomPainter` or composed widgets (big eyes, blush, smile) — no image asset needed
  for the default. Animations per state, all cheap (no heavy loops):
  - `idle`: slow breathing scale (1.00↔1.03, 2.4 s), occasional blink (every ~4 s).
  - `listening`: gentle pulse ring + eyes "open", mic-level bounce if a level is available.
  - `thinking`: eyes look side-to-side / dots cycle (…), slow spin of a small orbit dot.
  - `working`: faster bounce + progress ring showing current step (pass `progress 0..1`).
  - `speaking`: mouth open/close driven by TTS callbacks or a timed loop while speaking.
- New `lib/services/avatar_state_service.dart` (or a `ValueNotifier<AvatarState>` in a
  small controller): single source of truth; home, overlay, and voice/TTS writers update
  it; widgets listen. Keep it UI-only (no network, no storage except the customisation
  prefs below).
- `lib/overlay_main.dart`: replace the 56×56 logo bubble with `AssistantAvatar`
  (state from the overlay's own voice/task state), keep the 300×360 expanded panel and
  add the live step/streaming mini-panel (§(f)) inside it. Drag stays via the plugin's
  `enableDrag: true` + `positionGravity` snap (already implemented in `OverlayService`).

### 6.3 Avatar customisation in Settings

- New Settings section "Avatar": style picker (3–4 built-in faces: e.g. Classic, Cat,
  Robot, Blob — implemented as `AvatarStyle` enum switching painter parameters, not
  separate assets), colour picker (5 accent colours), "Use my photo" (pick from gallery
  via `image_picker`, store the path in SharedPreferences, show cropped circle), and a
  live preview (the same `AssistantAvatar` widget). Persist: `avatar_style`,
  `avatar_color`, `avatar_custom_image_path` in SharedPreferences.
- Dependency: `image_picker: ^1.1.2` (only for the custom photo; fallback: skip the
  photo option if it does not build — the built-in faces must work without it).

**Acceptance:** avatar animates differently in all five states (screen-recorded or
observed); bubble drags anywhere and snaps to edge; custom photo + colour + style
persist across restart; overlay bubble shows the avatar, not the logo.

## 7. Item (e) — Hands-free voice

This is the largest item. Build it as a new voice engine behind an interface, keeping
the old one-shot path working until the new engine passes its tests.

### 7.1 Architecture

- New `lib/services/voice_engine.dart`: owns the whole loop —
  `VoiceEngine{startHandsFree(), stopHandsFree(), speak(text), stopSpeaking(),
  ValueNotifier<VoiceState> state}` where `VoiceState = idle/listening/thinking/
  speaking/working`. It coordinates three replaceable parts:
  - `SttEngine` (abstract) — `Stream<SttEvent>` with partial + final results.
  - `TtsEngine` (abstract) — `speakSentence(String)`, `stop()`, `Stream<void> onDone`.
  - `VadService` — voice-activity detection over raw mic frames.
- Keep `VoiceService` (one-shot) as the fallback implementation of the same interfaces
  until the new engine is proven, then delete it. Home/overlay talk only to
  `VoiceEngine`.
- Loop (the required behaviour): mic stays open → VAD detects speech onset → STT
  partials update the avatar (`listening`) → **silence 600–800 ms** (configurable,
  default 700 ms) → auto-send final transcript → avatar `thinking` → LLM streams →
  **streaming TTS sentence-by-sentence** (split on `. ! ?` + `।` for Bengali, flush the
  tail at stream end) → avatar `speaking` → **barge-in**: while TTS is speaking, VAD
  keeps listening; speech onset → `stop()` TTS immediately → avatar `listening` →
  transcribe the interruption. Mic never closes between turns (unless the user taps
  the mic off or the app is backgrounded without overlay permission).
- Audio plumbing: use `record` (audio stream) or the STT plugin's raw audio where
  available for VAD; do **not** run two mic consumers at once. If the chosen STT
  plugin owns the mic, VAD must come from that plugin's partials/audio callback —
  decide per-engine in the implementation PR and document the choice.

### 7.2 STT selectors (Settings → Voice → Speech recognition)

| Option | Plugin / API | Notes |
|---|---|---|
| **Offline (default when downloaded): Vosk** | `vosk_flutter` (pub.dev) + model download | Apache 2.0; small EN model ~40 MB; streaming partials; check `vosk-model-small-bn` availability/quality for Bengali before promising it. |
| Offline alternative: sherpa-onnx | `sherpa_onnx` (pub.dev) + Silero VAD + Zipformer/Whisper-tiny | Apache 2.0; Silero VAD ~260K params, 512-sample 16 kHz frames; use if `vosk_flutter` fails to build or has no usable Bengali model. Pick **one** offline engine in the implementation PR after a build test; do not ship both. |
| Cloud: Groq Whisper | HTTPS `https://api.groq.com/openai/v1/audio/transcriptions`, key in Settings | Reuses the Groq provider the app already knows; Whisper large-v3, good Bengali. |
| Cloud: Deepgram | `https://api.deepgram.com/v1/listen` (streaming), key in Settings | $200 one-time free credit, no expiry, no card (re-check at implementation time). |
| Cloud: AssemblyAI | `https://api.assemblyai.com/v2/transcript`, key in Settings | $50 one-time free credit (re-check). |
| **Fallback (always available): system STT** | existing `speech_to_text` 7.0 | Android SpeechRecognizer — **not private/offline**; label it "System (Google)" in the UI so the user knows audio leaves the device. |

- **Models are never bundled.** Offline models download on demand from the Settings
  voice screen: show model name, language, size, progress, cancel, delete. Store under
  `getApplicationDocumentsDirectory()/voice_models/`; Wi-Fi-only toggle (default ON);
  verify checksum/size after download; refuse to start offline STT until the model is
  present. Download source: the official model hosts (Vosk: `alphacephei.com/vosk/models`;
  sherpa-onnx: Hugging Face `csukuangfj` releases) — hardcode the exact URLs in code
  after verifying them, and add them to the audit host table.
- Language: Bengali + English. STT language follows a `voice_language` setting
  (`bn` / `en` / auto). TTS language must match the reply language (see §7.3). Do not
  promise Bengali offline STT until it is tested on-device; keep the cloud fallback
  visible when the Bengali model is missing or scores poorly.

### 7.3 TTS selectors (Settings → Voice → Voice output)

| Option | Plugin / API | Notes |
|---|---|---|
| **Offline (default when downloaded): Piper** | `flutter_piper_tts` (MIT; ONNX via `ort`, neural g2p) | Voices from `huggingface.co/rhasspy/piper-voices`, 20–100 MB each; bundle **no** voice, download on demand (one small EN voice first; Bengali voice only if a usable Piper BN voice exists — verify before listing it). |
| Fallback offline: `piper_tts_plugin` | Android+Windows only | Use only if `flutter_piper_tts` does not build. |
| Cloud: ElevenLabs | `https://api.elevenlabs.io/v1/text-to-speech`, key in Settings | 10k credits/month free tier (re-check). |
| Cloud: Cartesia | `https://api.cartesia.ai/tts/bytes`, key in Settings | 20k credits/month renewable (re-check); Sonic TTS. |
| Cloud: Edge-TTS | `https://speech.platform.bing.com` (no key) | Free, 300+ voices, but cloud + unofficial endpoint — label "Free (Microsoft, no key)" and keep it optional, never default. |
| **Fallback (always available): system TTS** | existing `flutter_tts` 4.2 | On-device engine; language `en-US` today — set language from `voice_language` (`bn-BD` / `en-US`) and expose rate/pitch sliders. |

- Streaming TTS: as the LLM stream arrives, accumulate text; on each sentence boundary
  send the sentence to the TTS engine queue; play in order; on stream end flush the
  remainder. If the TTS engine cannot queue, speak sentences sequentially with
  `await`. Never wait for the full reply before speaking.
- Barge-in needs the TTS `stop()` to be immediate (<150 ms target) — test with Piper
  and with system TTS; if an engine cannot stop fast, disable barge-in for that engine
  and say so in Settings.

### 7.4 Settings UI + persistence

- New Settings section "Voice" (before/after the existing AI section): master switch
  **"Hands-free voice" (default ON)**; STT engine dropdown + language; TTS engine
  dropdown + voice picker (per-engine voices, loaded after the engine is chosen);
  cloud key fields (one per provider, stored via secure storage — P1-1); offline model
  manager (download/delete per language); VAD silence timeout slider (400–1200 ms,
  default 700 ms); TTS rate/pitch sliders; "Test voice" button (speaks a sample
  sentence); mic level indicator while testing.
- Persist in SharedPreferences: `voice_handsfree`, `voice_stt_engine`,
  `voice_tts_engine`, `voice_language`, `voice_vad_silence_ms`, `voice_tts_rate`,
  `voice_tts_pitch`, `voice_wifi_only_downloads`; keys in secure storage.
- Auto-voice ON means: after a plain-text reply is spoken, the mic re-arms automatically
  (it already stays open in the new loop); the home mic button becomes a mute/unmute
  toggle, not push-to-talk. Show a persistent "Listening…" indicator + a big Stop button.

**Dependencies to add (with fallbacks):**
- `vosk_flutter` — fallback `sherpa_onnx` (pick one offline STT after a build test).
- `flutter_piper_tts` — fallback `piper_tts_plugin`, then system `flutter_tts`.
- `record: ^5.x` — for raw mic audio/VAD if the STT plugin does not expose audio
  (fallback: VAD from STT partials only, with a note that barge-in latency may rise).
- `http` already present (cloud STT/TTS use it; add per-provider timeouts, 15 s).
- `path_provider` already present (model storage).

**Acceptance (all must pass on a real device):**
1. Hands-free ON, say "what time is it" → transcript auto-sends after ~700 ms silence
   without tapping anything; reply starts speaking before the full text arrives
   (first sentence < 2 s after stream start on a decent connection).
2. While the assistant is speaking, interrupt with "stop" → TTS stops within ~1 s,
   assistant listens and answers the interruption.
3. Three consecutive turns work with no mic restart and no tap.
4. Offline Vosk/Piper (once downloaded) work in airplane mode.
5. Bengali: speak Bengali → transcribed (cloud path at minimum) → reply spoken in
   Bengali with a Bengali voice (or system `bn-BD` voice if no Piper BN voice).
6. With no model downloaded and no cloud key, the UI says so and falls back to system
   STT/TTS with a visible "System (not private)" label — never silently degrades.
7. `flutter analyze` clean; no new network host not listed in the audit.

## 8. Item (f) — Floating minimised mode with live mini-panel

**Architecture choice:** extend the existing overlay expanded panel (§0.2); do not
build a second overlay. States: bubble (56–72 dp, avatar) → expanded (300×360 panel)
→ **mini-panel** (new intermediate state, ~300×140): avatar + current step text +
streaming reply snippet + progress bar + mic + close/minimise buttons.

- `lib/overlay_main.dart`: add `_OverlayMode { bubble, mini, full }`; `_toggleExpanded`
  becomes a 3-state cycle (or: tap bubble → mini; tap expand icon → full; tap minimise
  → bubble). Mini-panel shows: current `onProgress` step (from `TaskExecutor.onProgress`
  / `OVERLAY_PROGRESS` events), the latest streaming chunk (last ~2 lines), a progress
  indicator (step n / maxSteps when known), mic button (hands-free loop, §7), and a
  close button. Reuse `MessageBubble` styling, not a new design language.
- `lib/screens/home_screen.dart`: the "minimise to bubble" affordance — when a task is
  running and the user leaves the app (or taps a minimise button), show the overlay in
  mini mode if overlay permission is granted; if not granted, show a one-time prompt
  linking to the permission row (§(c)). The existing `_updateOverlayState()` /
  `_showTaskProgressOverlay()` logic is the hook — extend it, don't duplicate it.
- Data flow: overlay isolate already receives `OVERLAY_PROGRESS` / `OVERLAY_TASK_FINISHED`
  via `shareData` + history files; add the streaming text to the same channel (throttle
  to ~5 updates/sec so the 500 ms history poll doesn't jank). Keep the file handoff —
  it is the only bridge between isolates today.

**Acceptance:** start a task in the app → press Home → bubble appears in mini mode
showing live step text; tap → full panel with full history; minimise → bubble; close →
overlay gone and task keeps running in the app (or cancels cleanly — pick one and
document it; today closing the overlay does not cancel the task).

## 9. Item (g) — Smarter agent

### 9.1 Blackboard plan (replaces the single linear loop)

- New `lib/services/task_planner.dart` + `lib/models/task_plan.dart`:
  `TaskPlan{goal, steps: List<PlanStep>, state: Map<String, dynamic> blackboard}`.
  `PlanStep{id, description, actionHint, status: pending/running/done/failed/skipped,
  result, dependsOn: List<String>, verification: String}`.
- Flow: `TaskExecutor.executeTask` first asks the LLM (one call, `sendTaskMessage`,
  low temperature) to decompose the goal into 2–8 steps with a `verification` note per
  step ("how will you know this step worked — what should be on screen?"). The plan is
  shown to the user (home progress list + overlay mini-panel). Execution runs the existing
  per-step loop, but **each step is checked against its verification** by re-reading the
  screen after the step (see §9.3); a step that fails verification is retried once with a
  different action, then marked failed and the plan re-plans (one re-plan max) or stops
  with an honest "could not do X" message. The blackboard carries facts between steps
  (e.g. "found contact number = …", "already on the Settings page") so later steps don't
  re-derive them — pass a compact blackboard summary in the step prompt.
- Keep the existing skill-memory replay and navigation shortcuts as **plan sources**:
  if a reliable skill matches, the plan is the saved steps; if a shortcut matches, the
  plan is the shortcut steps. Otherwise LLM-decompose.
- Cap: plan ≤ 8 steps; total LLM steps still bounded by `maxSteps` (default 15).

### 9.2 Parallel sub-tasks (up to 4–5, only where safe)

- Parallelism is **not** parallel screen taps (the screen is single-user). It is:
  (a) parallel **independent read-only** work — e.g. fetch available models + check
  Shizuku + read current package concurrently with `Future.wait`; (b) parallel
  **independent sub-plans that run in different apps only when they do not touch the
  screen** (e.g. "set an alarm for 7 AM and lower brightness to 40%" — two independent
  device actions, no screen navigation); (c) parallel LLM calls for plan decomposition
  of independent sub-goals.
- Rule: a step may run in parallel only if it is marked `independent: true` by the
  planner AND it does not use `click/type/scroll` (screen actions are serialised
  through one executor). Implement with a tiny `lib/services/parallel_runner.dart`
  (`Future.wait` + per-task timeout + first-error collection). Anything involving the
  accessibility screen runs strictly sequentially.
- `ActionHandler.execute` stays single-action; parallel fan-out lives in the planner,
  not in the handler.

### 9.3 Better click grounding (text + bounds + coordinates, verify after tap)

- Prompt change (`_taskSystemPrompt` in `task_executor.dart`): the screen dump already
  carries `text`, `bounds`, and `center` per element (see §0.4). Require the model to
  return **all three** for clicks: `{"text": "…", "x": 540, "y": 960, "bounds": [l,t,r,b]}`
  — new action `click_element` (or extend `click_text`/`click_at` params; prefer one
  new action to avoid breaking skill-memory replay of old steps). Executor resolves in
  order: (1) exact text match at the given coordinates (re-dump, find element whose
  bounds contain (x,y) and whose text matches); (2) text match anywhere; (3) coordinates
  only (with a bounds sanity check — reject taps outside the screen or on the status
  bar). Log which path was used.
- **Verify after every tap:** re-dump the screen (debounced ~600 ms), compare with the
  pre-tap dump: success = package changed, or focused element changed, or the target
  text disappeared / a new expected element appeared (per the step's `verification`).
  If nothing changed, count it as a failed step (feeds the retry/recovery logic) instead
  of blindly continuing. This is the single most valuable agent fix in Phase 1.
- Native: `AgentAccessibilityService.clickByText` already does 4-pass matching; add a
  `clickAtBounds`/`findNodeAt(x, y)` helper returning the node actually hit, so the
  Dart side can log what was tapped. Keep `dispatchGesture` as the mechanism.
- **Circuit-design recipe** (the brief's phrase — read as: a repeatable recipe for
  reliable multi-step "circuits"): document in code (`task_executor.dart` header) and
  in this plan the fixed recipe every task follows — `decompose → verify preconditions
  (accessibility on, target app installed) → per step: act → wait (adaptive delay, already
  present) → re-read → verify → record blackboard → on failure: recover (existing
  `RecoveryEngine`) → retry once differently → re-plan once → stop honestly`. No task
  may skip the verify step.

### 9.4 Never fake completion

- `done` / `is_complete: true` is accepted **only** if the last verification passed.
  If the loop ends by `maxSteps`, by 5 consecutive failures, or by a failed verification
  with no retries left, the final message must say what was **not** done
  ("I opened Settings but could not find the Wi-Fi toggle") and offer the next step —
  never "Done." Add a `TaskOutcome{completed: bool, doneSteps, failedSteps, summary}`
  returned by `executeTask` (today it returns a bare `String`); home/overlay/Telegram
  render it. `TaskHistoryLogger` already records Success/Failed/Cancelled — wire the
  new outcome into it.
- Remove the prompt rule "If stuck after 3 attempts, set is_complete=true" (it teaches
  the model to lie); replace with "If stuck, set is_complete=false and explain what is
  blocking you."

**Acceptance:**
1. A 4-step task ("Open YouTube and search for cats") shows a 4-step plan with live
   statuses; each step is verified (screen changed) before the next starts.
2. A deliberately impossible tap (element not on screen) → one retry with a different
   action → honest failure message naming the step, no "Done".
3. Two independent device actions run concurrently and both complete; two screen
   actions never interleave (assert by log order).
4. Skill-memory replay still works (existing saved skills load; new `click_element`
   steps save/replay).
5. No regression in `flutter test`.

## 10. Item (h) — Themes (3–4, persisted)

**Architecture choice:** extend the existing `themeNotifier` + `themeMode` persistence
in `lib/main.dart`; do not add a theming package. A theme = a named `ThemeData` pair
(light+dark variants are one theme) + an accent colour used by the avatar.

- New `lib/config/app_themes.dart`: `AppTheme{id, name, light: ThemeData, dark: ThemeData,
  avatarAccent: Color}`. Four themes: **Midnight** (current dark/light indigo — the
  default, keep as-is), **Ocean** (teal/blue), **Sunset** (warm orange/rose), **Forest**
  (green). Build each from the existing `ThemeData` in `main.dart` by parameterising
  primary/secondary/scaffold/surface — extract the current two `ThemeData` literals
  into a builder function first (`buildTheme({required brightness, required primary,
  required secondary, …})`), then the four themes are four parameter sets.
- Persist `themeId` (default `midnight`) in SharedPreferences alongside `themeMode`;
  `themeNotifier` becomes a `ValueNotifier<AppThemeSelection>` or two notifiers
  (`themeModeNotifier` + `themeIdNotifier`) — pick the smaller diff at implementation
  time. Apply on startup before first frame (already the pattern in `main()`).
- Settings: replace/augment the existing Theme `SegmentedButton` (System/Light/Dark)
  with a theme grid (4 cards with preview swatches + names) + the existing
  light/dark/system segmented control underneath. Live-apply on tap (no restart).
- Avatar accent follows the theme accent unless the user picked a custom avatar colour
  (§6.3 — custom colour wins).

**Acceptance:** all 4 themes render home + settings + overlay panel correctly in both
light and dark mode; selection persists across restart; no hardcoded colour remains in
`home_screen.dart` / `overlay_main.dart` (grep for `Color(0xFF` in those files → only
theme tokens).

## 11. Item (i) — Telegram smarter

**Architecture choice:** keep long-polling (`getUpdates`); do **not** switch to webhooks
(no public server). Harden and extend the existing `TelegramService`; add a foreground
service so polling survives.

- **Allowlist + P0-3/P1-3/P1-4 fixes from §2 first.**
- **Foreground service + persistent notification:** add a native `TelegramPollService`
  (or reuse the overlay plugin's `OverlayService` pattern) — `startForeground()` with a
  low-priority persistent notification ("Rakib Assistant is listening on Telegram",
  tap → opens the app, action button "Stop"). Start it from `TelegramService.startPolling()`
  via a `MethodChannel` (new channel `com.privateagent/telegram` in `MainActivity.kt`
  or a small Kotlin service class); stop it in `stopPolling()`. Add
  `FOREGROUND_SERVICE` (already declared) + a foreground-service type if targeting
  API 34+ (`dataSync` or `remoteMessaging` — pick `remoteMessaging` and verify the
  manifest/service declaration). Needs `POST_NOTIFICATIONS` (already declared).
- **Reconnect with backoff:** replace the fixed 1 s timer with exponential backoff
  (1 s → 2 s → 4 s → 8 s → 16 s → 30 s cap, reset on success). Distinguish: network
  error → backoff; 401 (bad token) → stop polling, notify the user in-app, do not retry;
  409 (another getUpdates consumer) → backoff + warn. Add `.timeout()` to every HTTP
  call (long-poll 35 s to cover the 30 s server timeout; sendMessage 15 s).
- **Same tools via bot:** route Telegram messages through the **same** `AiService` +
  `ActionHandler` path the app uses (already the case) — the gap is that Telegram only
  gets plain-text results. Add: multi-step tasks work via bot (already via
  `execute_task`), progress messages (already sent), plus a small command set:
  `/start` (replies with chat id + help), `/help`, `/status` (accessibility on?,
  overlay on?, model, hands-free on?), `/cancel` (cancels the running task),
  `/voice <on|off>` (toggles hands-free). Unknown `/commands` get the help text.
- **Media (best-effort in Phase 1):** accept voice messages (download `file_id` →
  transcribe via the configured STT engine → handle as text) and photos (download →
  reply "I can see the image" only if an image path exists — **do not** claim vision
  support the model doesn't have; if the configured model is text-only, reply that
  photo understanding is not available yet). Keep this small; full file understanding
  is Phase 2.
- **Rate limits:** max 1 command at a time per chat (queue the second with "I'm still
  working on your last request"); ignore messages older than 60 s on startup
  (prevents replay storms after the P1-3 fix).

**Acceptance:** enable Telegram → persistent notification appears; kill the app →
polling continues (notification stays, bot still answers); revoke token → polling stops
with an in-app warning; non-allowlisted user → no execution; backoff visible in logs
after killing network for 30 s; `/status` and `/cancel` work; restart → no duplicate
execution.

## 12. Item (j) — About page

- `lib/screens/settings_screen.dart` About card (lines ~825–880): replace with —
  **Name: Rakibul**; **YouTube: Rakib BD1** (link `https://www.youtube.com/@rakibbd2`
  — verify this handle resolves; the channel id from the user's YouTube data is
  `UC2J1YUbLyEJ2eQoH66i4GLA`, handle `@rakibbd2`; use the handle URL, fall back to the
  channel URL `https://www.youtube.com/channel/UC2J1YUbLyEJ2eQoH66i4GLA` if the handle
  does not resolve); **Email: mr4425390@gmail.com** (mailto link); **Project repository**
  — keep the GitHub link only if the repo is public under the new name, otherwise drop
  it (do not link to `orailnoor/private-agent`); remove the "Orailnoor on YouTube" and
  "Tech Jarves on YouTube" rows entirely. Title: "About Rakib Assistant". Add app
  version (`1.0.2` → bump per release) in the About card.
- Same replacement in `README.md` (author/links section) and in any onboarding "about"
  text that names the old author (grep `orailnoor|techjarves|Orailnoor|Tech Jarves`).
- Do **not** change the Android package name or the accessibility-service identity
  (see §3).

**Acceptance:** no `orailnoor` / `techjarves` string remains in user-visible UI;
About shows Rakibul / Rakib BD1 / mr4425390@gmail.com; all three links open correctly.

## 13. Item (k) — Fix issues found during research

| # | Issue | Evidence | Fix |
|---|---|---|---|
| K-1 | Settings auto-save **already works** for current fields (listeners + `onChanged`, §0.1). Do not "fix" it blindly. | `settings_screen.dart:72–76, 148–177, 599–774` | Audit every field: confirm each control writes its pref (add a `debugPrint`/`log` on save in debug builds + a subtle "Saved ✓" indicator). Extend `_autoSave()` to every **new** Phase-1 field (voice, theme, avatar, Telegram allowlist). Add a regression test: set a field → reopen Settings → value persists. |
| K-2 | Overlay disabled + broken background channel (the two defects in §0.2). | `feature_flags.dart`, `MainActivity.kt:237`, manifest `tools:node="remove"` | Fix per §6.1 gate; do not ship the avatar bubble on a broken channel. |
| K-3 | `read_notifications` action listed but unimplemented. | `agent_action.dart:23` vs `action_handler.dart` switch | Either implement it (read notifications via `NotificationListenerService` — needs a new permission + service; **defer to Phase 2** if it needs a new service) or remove it from `availableActions` + the system prompt so the model never offers it. Prefer removal in Phase 1. |
| K-4 | `takeScreenshot()` dead code (native + Dart, no caller). | grep §0.4 | Delete it **or** wire it to the grounding verification (§9.3) only if a vision-capable model is configured. Default: delete the Dart method + channel case + native method in Phase 1 to shrink the sensitive surface; re-add deliberately later. (Screenshots of banking/OTP screens must never be sent to a text-only model.) |
| K-5 | `BackgroundEngineReceiver` / `myCachedEngine` dead path. | `MainActivity.kt:230–260` | Fix as part of K-2 or delete the receiver + manifest entry if the overlay engine is registered another way. |
| K-6 | `local_plugins/agent_native/` unused scaffold. | no references | Delete the directory. |
| K-7 | Accessibility click/scroll event forwarding has no Dart consumer. | `AgentAccessibilityService.kt` `onAccessibilityEvent` + no `EventChannel` listener in Dart | Delete the forwarding (and the `accessibility_events` channel) unless a Phase-1 feature needs it; if kept, document the consumer. |
| K-8 | Contact lookup loads **all** contacts then filters in Dart. | `contacts_service.dart` | Query with a name filter where the plugin supports it; at minimum cap the returned set and avoid `withProperties: true` for the search path (fetch properties only for the matched contact). Reduces over-collection (audit §3). |
| K-9 | Telegram `_lastUpdateId` in-memory; HTTP calls without timeouts; no 401 handling. | `telegram_service.dart` | Fixed by P1-3 + §11. |
| K-10 | Release APKs are debug-signed; no release keystore. | `build.gradle.kts` | **Out of Phase-1 code scope** (needs the user's keystore decision) — but the rebrand PR must not claim "release ready". Record in the release checklist (§14) and ask the user separately; do not invent a keystore. |
| K-11 | Only 3 unit tests (NVIDIA filter). | `test/ai_service_test.dart` | Add tests per item (listed in each acceptance block): plan decomposition parsing, click-resolution order, verification helper, redaction helper, allowlist, backoff delays, theme persistence. Target: `flutter test` green on every PR; no new feature without at least one test. |
| K-12 | Home `_sendMessage` 90 s stream timeout vs `AiService` 30 min HTTP timeout mismatch; overlay `_toggleListening` duplicates voice logic. | `home_screen.dart:120`, `ai_service.dart` | Align timeouts (stream timeout 120 s, document why); route overlay mic through `VoiceEngine` (§7) so there is one voice path. |
| K-13 | Navigation: overlay "open main app" uses an explicit intent to `MainActivity` (fine); home has no deep-link handling for the Telegram foreground notification tap. | `overlay_main.dart`, §11 | Notification tap opens `HomeScreen` via the existing launcher intent; verify singleTop behaviour (no duplicate home on back stack). |

## 14. Suggested implementation order (small, shippable PRs)

1. **P0/P1 security fixes** (§2) — allowlist, password redaction, contact-PII rule,
   secure storage, log redaction, update-id persistence, manifest permission line.
   Test: audit checklist re-run (see `SECURITY_AUDIT.md` §7).
2. **Rebrand + About** (§3, §12) + delete dead code (K-4, K-6, K-7) — visible win, low risk.
3. **Overlay repair gate** (§6.1) — flip flag only after the gate passes on a real device.
4. **Avatar widget + themes** (§6.2–6.3, §10) — pure UI, no new permissions.
5. **Permission manager** (§5) — onboarding + settings rows.
6. **Hands-free voice engine** (§7) — biggest item; land STT/TTS selectors + streaming
   TTS + barge-in behind the `VoiceEngine` interface, keep one-shot fallback.
7. **Floating mini-panel** (§8) — builds on (3) + (4) + (6).
8. **Smarter agent** (§9) — planner, grounding, verification, parallel runner.
9. **Telegram hardening + foreground service** (§11).
10. **Polish + tests + release checklist** — `flutter analyze`, `flutter test`,
    real-device pass (checklist below), version bump, tag.

**Release checklist (before any APK is shared):** `flutter analyze` clean;
`flutter test` green; real-device test on the user's phone class (Android 13+):
fresh install → onboarding → grant accessibility → run a 3-step task → hands-free
3-turn conversation → minimise to bubble → Telegram `/status` → kill app → bot still
answers; merged manifest contains `SYSTEM_ALERT_WINDOW`; `grep` for `orailnoor` /
`techjarves` in UI strings = 0; no secret in `git log -p` / SharedPreferences XML;
APK size noted (offline models are downloads, not bundled — verify the APK did not
grow by tens of MB).

## 15. Open questions for the implementer (do not ask the user — decide and document)

- Exact download URLs + checksums for Vosk/Piper models (verify at implementation
  time; providers move files). If a Bengali Piper voice does not exist, ship EN-only
  offline TTS and say so in Settings.
- Whether `vosk_flutter` or `sherpa_onnx` builds cleanly against the project's Flutter
  3.10 / AGP setup — build-test both in a scratch branch, keep the winner.
- Foreground-service type for the Telegram service on the target API level.
- Whether the GitHub repo is renamed (affects `HTTP-Referer` + About link).
- Release keystore (K-10) — separate user decision, not a code question.

## 16. Sources

- Codebase at `main` @ `ce84a47` (files cited inline with line numbers where stable).
- Prior research notes: `~/workspace/research/private-agent-rakib-assistant-research.md`
  (2026-11-29; STT/TTS provider free tiers — re-check pricing pages before shipping
  defaults; figures change).
- `flutter_overlay_window` 0.5.0 upstream: `https://github.com/X-SLAYER/flutter_overlay_window`
  (vendored fork in `local_plugins/flutter_overlay_window/`).

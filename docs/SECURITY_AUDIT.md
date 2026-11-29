# Security Audit — PrivateAgent (base for Rakib Assistant Phase 1)

> **Date:** 2026-11-29. **Auditor:** research pass (read-only).
> **Scope:** entire repo at `main` @ `ce84a47` — `lib/` (all Dart), `android/`
> (manifest, Kotlin, Gradle), `local_plugins/` (vendored `flutter_overlay_window`
> 0.5.0 + unused `agent_native` scaffold), `pubspec.yaml`, `.github/workflows/`.
> **Method:** `grep` for every `http(s)://` host, hardcoded key/token pattern,
> analytics/telemetry SDK, and every use of SMS / contacts / call log / location /
> accessibility screen data; then traced each data flow to its destination.
> **Bottom line is in §8. Mandatory fixes are in §7 and in the Phase-1 plan
> (`docs/RAKIB_ASSISTANT_PHASE1_PLAN.md` §2).**

## 1. Network destinations — complete host table

Every `http(s)://` literal found in `lib/`, `android/`, `local_plugins/` (excluding
`schemas.android.com`, `w3.org`, `flutter.dev`, `developer.android.com` doc links and
`dart.dev` lint links in `analysis_options.yaml` files). No other hosts exist in code.

| Host / URL | Where | What is sent | Verdict |
|---|---|---|---|
| `https://api.deepseek.com` (default base URL) | `lib/services/ai_service.dart:14`; `lib/screens/onboarding_screen.dart:38,161,1186`; `lib/screens/settings_screen.dart:475,509` | Chat + task prompts: user text, last 20 conversation messages, **full accessibility screen dumps every task step** (text, content descriptions, view IDs, bounds), contact search results only if the model asks and the user confirms the action result path (see §3). Auth: user API key (`Authorization: Bearer`). | **Expected, user-configured.** This is the app's AI brain. Risk is the *content* (screen dumps, §4), not the host. |
| `https://integrate.api.nvidia.com/v1` | `lib/services/ai_service.dart:16` | Same as above when the user picks the NVIDIA provider; model list fetched from `/models` and intersected with a hardcoded free-model allowlist. | Expected, user-configured. |
| `https://api.groq.com/openai/v1` | `lib/screens/onboarding_screen.dart:164`; `lib/screens/settings_screen.dart:514` | Same as above when the user picks Groq (a quick-select chip — the user still pastes their own key). | Expected, user-configured. |
| `http://10.0.2.2:11434/v1` (Ollama, emulator) and `http://10.0.2.2:1234/v1` (LM Studio) | `lib/screens/onboarding_screen.dart:170,173` | Same as above to a **local** model on the dev machine. Plain HTTP, but host is the emulator loopback — not the internet. | Expected; local-only. |
| `http://192.168.1.X:8080/v1` | `lib/screens/settings_screen.dart:491` | Placeholder example for a LAN Ollama server. | Example text only; user replaces it. Plain HTTP on LAN — acceptable for a local model, note it in Settings. |
| `https://ollama.com/v1` | `lib/screens/settings_screen.dart:499` | Quick-select chip for Ollama cloud. | User-configured if chosen. |
| `https://api.telegram.org` (`/bot<token>/getUpdates`, `/bot<token>/sendMessage`) | `lib/services/telegram_service.dart:62,133` | Bot token in the URL; incoming user messages; outgoing: acknowledgement, AI replies, task progress, **action result details (including contact search results — §3)**. | Expected for the Telegram feature, but **unauthenticated — see §6, finding F-1**. |
| `https://github.com/orailnoor/private-agent` | `lib/services/ai_service.dart:261,360,503` (as `HTTP-Referer` / `X-Title` headers); `lib/screens/settings_screen.dart:839` (About link, user tap only) | Only the repo URL as a header / a link the user taps. No user data. | Harmless. Update on rebrand (plan §3). |
| `https://www.youtube.com/orailnoor`, `https://www.youtube.com/techjarves` | `lib/screens/settings_screen.dart:854,869` | Links the user taps in About. No data sent by the app. | Harmless, but must be removed in the rebrand (plan §12). |
| `https://api.multiavatar.com/x-slayer.png` | `local_plugins/flutter_overlay_window/example/lib/overlays/true_caller_overlay.dart:72` | Example app only. | **Not compiled into the app.** Ignore. |
| `https://github.com/X-SLAYER/flutter_overlay_window` | `local_plugins/flutter_overlay_window/pubspec.yaml:4` | Package homepage metadata. | Harmless. |

**No other hosts.** In particular there is no crash-reporting, analytics, or
third-party SDK endpoint anywhere in the code.

## 2. Hardcoded secrets — none found

- `grep -riE "api[_-]?key\s*=\s*['\"][^'\"]{8,}|token\s*=\s*['\"][^'\"]{8,}|sk-[A-Za-z0-9]{8,}"`
  over `lib/`, `android/`, `local_plugins/` returns only the UI hint
  `'sk-xxxxxxxxxxxx'` (`lib/screens/onboarding_screen.dart:1167`) — a placeholder, not a key.
- No `Bearer <literal>` token, no embedded bot token, no keystore password, no private key.
- **But:** the user's real keys are stored in **plaintext SharedPreferences**
  (`api_key`, `telegram_bot_token` — see §6, finding F-5). That is a storage weakness,
  not a hardcoded secret.

## 3. Verdicts per data type

### 3.1 SMS — NOT exfiltrated; not even sent by the app

- Manifest declares `SEND_SMS` (`android/app/src/main/AndroidManifest.xml:9`), and
  Settings/Onboarding request the `Permission.sms` runtime permission.
- **However, the app never sends an SMS itself.** `lib/services/communication_service.dart`
  `sendSms()` builds an `sms:` URI and opens it with `url_launcher` — the system
  Messages app opens with the number/body prefilled and **the user presses Send**.
  There is no `SmsManager`, no `sendTextMessage`, no `READ_SMS`, no SMS receiver, no
  SMS content provider read anywhere in the codebase.
- Where SMS *content* can leave the device:
  1. The message text the user (or the AI, via `send_sms`) composes is part of the AI
     prompt → sent to the configured AI provider (`api.deepseek.com` / NVIDIA / Groq /
     user base URL). That is inherent to an LLM agent and is the user's own message.
  2. If the command came from Telegram, the acknowledgement echoes the text back to
     that Telegram chat (`telegram_service.dart` `_handleIncomingMessage`).
  3. If an SMS app is on screen during a task, its visible message text enters the
     accessibility screen dump → sent to the AI provider (§4).
- **Fixes:** none required for exfiltration. Recommend: either drop the unused
  `SEND_SMS` permission + permission row, or keep it only if direct sending is added
  later with an explicit confirmation UI. Do not add silent SMS sending without user
  approval.

### 3.2 Contacts — read on demand; LEAKS to Telegram in one path (finding F-2)

- Source: `lib/services/contacts_service.dart` (package `flutter_contacts` 1.1.9+2).
  `searchContacts()` requests permission, then calls `FlutterContacts.getContacts(
  withProperties: true, withPhoto: false)` — **loads the entire address book, then
  filters by name in Dart**. `searchAndFormat()` returns the top 5 matches as
  `"• Name - phone - email"`.
- Flows:
  1. **On-device use (safe):** `make_call` / `send_sms` look up one number and open a
     `tel:`/`sms:` intent. The number never leaves the device except to the dialer/
     Messages app.
  2. **`search_contact` in the app (safe-ish):** the formatted list is displayed in chat
     and saved to the local session file (`chat_history_sessions.json`). It is **not**
     fed back into the AI conversation history (home only displays `result.details`).
  3. **`search_contact` via Telegram (LEAK):** `telegram_service.dart` sends
     `'✅ ${result.details}'` to the Telegram chat — full names + phone numbers +
     emails to whoever messaged the bot. Combined with finding F-1 (no allowlist),
     **anyone who finds the bot can dump the user's contacts by messaging it
     "search for a"** (a single-letter query matches almost every contact; top 5 are
     returned per call, and repeated queries enumerate more). This is the most
     concrete privacy hole in the app.
- **Fixes:** F-2 (allowlist, §7) + F-3 (do not forward contact PII to Telegram, §7) +
  K-8 (query-side filtering / fetch properties only for the match, plan §13).

### 3.3 Screen / accessibility data — sent to the AI provider by design; password fields unfiltered (finding F-4)

- Source: `AgentAccessibilityService.kt` `dumpScreen()` / `traverseNode()` (lines
  ~86–170). Collects per node: `text`, `contentDescription`, `className`, `viewId`,
  `isClickable/Editable/Scrollable/Checkable/Checked/Focused`, `bounds`. Skips
  invisible and zero-size nodes; skips the app's own package. **No check for
  `node.isPassword` and no input-type filtering** — text from password fields, PIN
  fields, and OTP fields is included in the dump exactly like any other text.
  (Android usually masks password `getText()` in accessibility, but that is platform
  behaviour the code does not rely on or verify — and `contentDescription`/custom
  views can still expose it.)
- Flows:
  1. **To the AI provider (by design, every task step):** `task_executor.dart` calls
     `getScreenDescription()` / `getCompressedScreenDescription()` each step and sends
     the dump in the `sendTaskMessage` prompt to the configured base URL. This means
     **everything visible on screen during a task — messages, emails, banking balances,
     OTP codes, photos' captions — is sent to DeepSeek/NVIDIA/Groq/the user's server**.
     That is the app's core function and the user enables it knowingly, but it must be
     disclosed in-app (onboarding + a note in Settings) and minimised: password-field
     filtering (F-4), the existing 50-char truncation in compressed mode, and never
     sending screenshots to a text model.
  2. **To Telegram (partial):** task progress messages (`⏳ <step>`) and the final
     `result.details` go to the chat, but **not** the raw screen dump. Good.
  3. **To logcat:** screen dumps are logged with `developer.log` in
     `task_executor.dart` and `screen_automation_service.dart` (finding F-6).
  4. **Screenshots:** `takeScreenshot()` exists natively (JPEG q60 → base64) and in
     `screen_automation_service.dart`, but **has no caller** — screenshots currently
     never leave the device. Keep it that way (plan K-4: delete or gate behind a
     vision-capable model).
  5. **Click/scroll event forwarding:** `onAccessibilityEvent` forwards clicked text +
     coordinates to `eventListener` — but no Dart code listens to the
     `accessibility_events` channel, so today this goes nowhere. Dead path; delete it
     (plan K-7) so it cannot silently become a tap-logging channel later.

### 3.4 Location — none

- No location permission in the manifest, no `FusedLocationProviderClient`,
  `Geolocator`, `getLastKnownLocation`, or `ACCESS_FINE/COARSE_LOCATION` anywhere in
  `lib/` or `android/`. **Location data cannot leave the device because it is never
  collected.** (Note: a location *can* still appear inside a screen dump — e.g. Maps
  showing an address — and then it follows the §3.3 flow to the AI provider. That is
  screen content, not location tracking.)

### 3.5 Call log — none

- No `READ_CALL_LOG`, no `CallLog` content-provider read. `CALL_PHONE` +
  `READ_PHONE_STATE` are declared, but calls are placed via `tel:` intents only
  (`communication_service.dart`). No call history is read or sent anywhere.

### 3.6 Voice audio — leaves the device via system STT (finding: disclose, don't hide)

- `speech_to_text` 7.0 on Android delegates to the system `SpeechRecognizer`
  (normally Google's service) — **voice audio is sent to Google's servers on most
  devices**. `flutter_tts` 4.2 synthesis is on-device. The app records nothing itself
  and stores no audio files.
- Phase 1 must label the system engines honestly ("System (Google)") and make the
  offline Vosk/Piper path the private default once downloaded (plan §7). No code fix
  needed in the audit itself.

### 3.7 Chat / task history, skills — local only, unencrypted

- `chat_history_sessions.json` (full sessions incl. action results),
  `task_history.jsonl`, `skills_memory.jsonl`, `overlay_chat_handoff/*.json` — all in
  the app-private documents directory, never uploaded. Unencrypted at rest; readable
  on a rooted device or via backup. Acceptable for Phase 1; note it if a backup/
  encryption pass is ever scoped. The overlay handoff files contain chat text and are
  deleted on consume (`consumeOverlayMessages`).

## 4. Analytics / telemetry SDKs — none

- `grep -riE "firebase|crashlytics|analytics|sentry|mixpanel|amplitude|posthog|segment|bugsnag|telemetry"`
  returns only: the word "analytics" in local, on-device task-history stats
  (`task_history_logger.dart` `getAnalytics()`, `task_history_screen.dart` — computed
  from the local JSONL, never sent), an `Icons.analytics_rounded` icon in onboarding,
  and a `SegmentedButton` in settings. **No analytics SDK, no crash reporter, no
  advertising ID, no telemetry endpoint.** `pubspec.yaml` has no such dependency.
- The only dependency that can reach the network besides `http` is the app's own
  feature set (`url_launcher`, `share_plus`, `installed_apps`, `flutter_contacts`,
  `shizuku_api`, `flutter_overlay_window`, `volume_controller`, `screen_brightness`).

## 5. Other findings

- **F-7 — Shizuku arbitrary shell.** `action_handler.dart` exposes `run_adb_command`
  → `shizuku_service.dart` `runCommand()` executes arbitrary shell as the Shizuku
  process. The AI model can invoke it, and via Telegram anyone can invoke it (F-1).
  Treat as a privileged action: confirmation gate for Telegram/voice (plan P1-4),
  and consider removing it from the default system prompt.
- **F-8 — `QUERY_ALL_PACKAGES`.** Declared in the manifest; used by
  `installed_apps` to list apps for `openApp` fuzzy matching. Broad but functional;
  on Play Store this permission needs justification — not a data leak by itself.
  Revisit if the app is ever published (narrow to `<queries>` where possible).
- **F-9 — Debug-signed releases.** `android/app/build.gradle.kts` signs the release
  build with the debug keystore, and the CI uploads that APK. Anyone with the public
  debug keystore can sign a lookalike update. Needs a real release keystore before
  any APK is distributed (plan K-10 — user decision, not a code change here).
- **F-10 — Overlay permission stripped.** The manifest removes `SYSTEM_ALERT_WINDOW`
  (`tools:node="remove"`), which silently disables the floating bubble. Security-wise
  this is currently *protective* (no overlay can appear), but it is accidental — fix
  deliberately in Phase 1 (plan P1-5), not by accident.
- **F-11 — Dead/orphaned code with sensitive reach.** `local_plugins/agent_native/`
  (unused scaffold), `takeScreenshot()` (no caller), `BackgroundEngineReceiver` /
  `myCachedEngine` (no producer — the overlay background channel is broken),
  accessibility event forwarding (no consumer). None leaks data today, but dead code
  with sensitive reach is how leaks appear later. Delete or wire deliberately (plan §13).

## 6. Findings register

| ID | Severity | Finding | Evidence |
|---|---|---|---|
| F-1 | **P0 — critical** | Telegram bot has **no sender allowlist**: anyone who finds the bot can run phone commands (calls, SMS intents, Shizuku shell, screen control). | `lib/services/telegram_service.dart:118–150` — `chatId` is never checked. |
| F-2 | **P0 — critical** | Contact PII (names + phones + emails) is **sent to any Telegram chatter** via `search_contact` result forwarding, combined with F-1. | `lib/services/telegram_service.dart:140`; `lib/services/contacts_service.dart:44–57`. |
| F-3 | **P0** | Same forwarding pattern for any action `details` (screen text, etc.) to Telegram. | `telegram_service.dart:140,147`. |
| F-4 | **P0** | **Password/PIN/OTP field text is not filtered** from accessibility dumps sent to the AI provider. | `AgentAccessibilityService.kt` `traverseNode()` — no `isPassword` check; no redaction in `screen_automation_service.dart`. |
| F-5 | **P1 — high** | API key + Telegram bot token (and all future provider keys) in **plaintext SharedPreferences**. | `lib/services/ai_service.dart` `init()/saveSettings()`; `telegram_service.dart` `init()/saveSettings()`; prefs keys `api_key`, `telegram_bot_token`. |
| F-6 | **P1** | Full request bodies, API responses, and screen dumps written to logcat via `developer.log`. | `ai_service.dart` (request/response logs); `task_executor.dart` (`=== SCREEN DUMP ===`, `=== AI PROMPT ===`); `screen_automation_service.dart` (`Screen Dump Extracted`). |
| F-7 | **P1** | Telegram polling restarts re-process commands (`_lastUpdateId` memory-only); no HTTP timeouts; no 401 handling; fixed 1 s re-poll even on error; no foreground service (polling dies with the app). | `telegram_service.dart:19–21,62–100`. |
| F-8 | **P2 — medium** | `run_adb_command` (arbitrary Shizuku shell) reachable from the LLM and from Telegram with no confirmation. | `action_handler.dart` `run_adb_command`; `shizuku_service.dart` `runCommand()`. |
| F-9 | **P2** | Contact lookup loads the **entire** address book, then filters in Dart (over-collection). | `contacts_service.dart:8–16`. |
| F-10 | **P2** | `SEND_SMS` permission declared + requested but never used via `SmsManager` (SMS goes through a user-confirmed intent). | `AndroidManifest.xml:9`; `communication_service.dart:38–63`. |
| F-11 | **P2** | Release APKs are **debug-signed**; no release keystore in CI. | `android/app/build.gradle.kts` (release → debug signing config). |
| F-12 | **P3 — low** | `HTTP-Referer` header points at the old repo; `takeScreenshot()` dead code; `agent_native` scaffold; event forwarding with no consumer. | See §5 / plan §13. |

## 7. Required fixes (must ship in Phase 1 — see plan §2 for the implementation table)

1. **P0-1 — Telegram allowlist** (`telegram_allowed_chat_id`, default deny; `/start`
   helper that tells the owner their chat id).
2. **P0-2 — Password-field filtering** in `traverseNode` + Dart-side redaction.
3. **P0-3 — No contact PII to Telegram** by default (summary only; full details only
   for the allowlisted owner with an explicit opt-in).
4. **P1-1 — Secure storage** for all keys/tokens (`flutter_secure_storage`, migrate
   on first run).
5. **P1-2 — Log redaction** (no bodies/responses/dumps in logcat; verbose logging
   behind a default-off setting).
6. **P1-3 — Persist `_lastUpdateId`**; add HTTP timeouts; 401 handling; backoff.
7. **P1-4 — Confirmation gate** for `run_adb_command` / calls / SMS from Telegram.
8. **P1-5 — Fix the `SYSTEM_ALERT_WINDOW` manifest line** and verify the merged manifest.
9. **Disclosure:** add one honest paragraph in Onboarding + Settings: "Screen text you
   see during a task is sent to your chosen AI provider (DeepSeek/NVIDIA/Groq/your
   server) so it can decide the next tap. Voice (system recogniser) may go to Google.
   Nothing else leaves the device." Keep it accurate if providers change.
10. **Re-verify after fixes:** re-run the host grep (§1) and the checks in §8; no new
    host may appear without being added to the table in §1.

## 8. Verdict

**No hidden exfiltration was found.** The code sends data to exactly three classes of
destination, all of which are the app's stated features: (1) the user's chosen AI
provider (DeepSeek/NVIDIA/Groq/local server) — which receives prompts, conversation
history, and full accessibility screen dumps on every task step; (2) Telegram's Bot API
— which receives the bot's messages and replies; (3) the system dialer/Messages/mail
apps via intents. There are no analytics, crash-reporting, advertising, or other
third-party SDKs, no hardcoded keys or tokens, no SMS/call-log/location collection, and
no background upload of contacts, messages, or files. **SMS data specifically does not
leave the device except as the user's own message text inside an AI prompt or a
Telegram echo, and the app never reads or silently sends SMS.**

**That is not a clean bill of health.** The audit found two critical holes that must be
fixed before the Telegram bot or the rebrand ships: the bot accepts commands from
**anyone** (no allowlist), and through it an attacker can enumerate the user's contacts
(names, phone numbers, emails) and run arbitrary Shizuku shell commands; and password /
PIN / OTP field text is not filtered out of the screen dumps sent to the AI provider.
Fix those (P0-1…P0-3), move keys to secure storage, redact the logs, and the app's
privacy posture matches its name: data goes only to the AI provider the user chose,
to the Telegram chat the user allowlisted, and nowhere else.

# Rakib Assistant Phase 3 — Redesign + Live-model fix (2026-11-30)

Branch: `feature/rakib-assistant-v3` (off `feature/rakib-assistant-v2` 9227f21).
No secrets/keys/keystores in git. Package unchanged
`com.orailnoor.privateagent`. No Linux runnable.

## 1. Home redesign — the avatar is no longer fat

- `lib/widgets/assistant_avatar.dart` rewritten: the avatar is now a
  **slim, elegant, cute robot** — narrow rounded head (~0.68× wide),
  dark face-screen, cyan happy-arc eyes + smile, thin antenna with a
  glowing tip, small side ear-discs, a little body with a star emblem,
  soft glow halo, gentle idle bob + blink. The old big fat circle is
  gone (kept only as the explicit "Blob" style). Default style is now
  Robot everywhere (Home, overlay, Settings).
- `lib/screens/home_screen.dart`: hero card slimmed (40px avatar,
  tighter padding), centre avatar 150px → 112px, stage 190px → 160px,
  floating icons smaller (19px) and tidier, greeting 30px → 26px.
  Dark purple/blue theme kept (Jarvis reference
  `1000110699_1_rulh.png`).

## 2. Floating bubble + mini panel redesign

- `lib/overlay_main.dart`: bubble is now a **slim glassy 64×64 tile**
  (dark translucent purple, glowing purple border, slim robot inside,
  not a plain fat circle) with a status dot — green while a live
  session runs behind it, red while connecting.
- Mini panel (300×148): dark glass, slim 46px avatar, tidier type,
  glass-circle mic/minimise buttons.
- Full panel restyled to the same dark purple glass (was white).

## 3. Bubble tap = auto-connect to Live (compact screen)

- Tapping the bubble **automatically starts a live voice session**
  with the configured provider — no big panel first. What appears is
  a **compact 300×196 live screen**: small cute avatar, LIVE pill +
  provider/model, animated waveform (`lib/widgets/live_waveform.dart`),
  last transcript lines, End / Chat / minimise buttons.
- If Live is not configured (no key/model/agent id), the same compact
  screen shows a small clear message ("Live voice is not set up yet…")
  with an **Open Settings** shortcut — never a fake connection, never
  a huge panel.
- If the connect fails, the compact screen shows the plain-word error
  + a **Retry** button.
- Minimising the live screen keeps the session running behind the
  bubble (green dot); tapping the bubble returns to it.
- Exception: if a background task is running, bubble tap still opens
  the mini panel so the user can see task progress.
- Same compact live card exists on Home (`_buildLiveCard`): small
  avatar, LIVE pill, live voice + model actually in use, waveform,
  last transcript lines, one-tap End.

## 4. Gemini Live models fix (P0)

Verified 2026-11-30 from official docs (re-checked at implementation
time, not guessed):

| Model | Status | Source |
|---|---|---|
| `gemini-3.8-live` (**default**) | GA 2026-09-15, "Default Live API model for most low-latency voice agent experiences" | ai.google.dev/gemini-api/docs/models; docs.cloud.google.com Gemini 3.8 Live guide |
| `gemini-3.8-live-extended-thinking` | GA, high-reasoning Live model | same as above |
| `gemini-live-2.5-flash-native-audio` | GA (AI Studio) — fallback | same as above |
| `gemini-2.5-flash-native-audio-preview-12-2025` | AI Studio preview id — fallback | ai.google.dev (the Vertex name `gemini-live-2.5-flash-native-audio` has an AI Studio equivalent; Phase 2 used the Vertex name as the AI Studio default, very likely why the models "no longer exist") |
| `gemini-3.1-flash-live-preview` | Legacy preview — Google recommends updating to 3.8 Live; kept as last fallback, labelled Legacy in Settings | ai.google.dev |

- `LiveCatalog` (`lib/services/live_settings.dart`): new list above,
  `modelNote()` labels (GA — default / Legacy / AI Studio preview id),
  `fallbacksAfter()` ordering, `migrateStoredModel()` — stored Phase 2
  defaults (`gemini-live-2.5-flash-native-audio`) and the invalid id
  (`gemini-2.5-flash-native-audio`) migrate to `gemini-3.8-live` on
  load; unknown ids migrate to the provider default.
- `GeminiLiveSession` (`lib/services/live_providers.dart`): setup
  payload corrected for 3.8 Live — `responseModalities: [AUDIO]`,
  prebuilt-voice `speechConfig`, input/output transcription, plus
  `realtimeInputConfig.automaticActivityDetection` (server VAD; 3.8
  has VAD / affective dialogue / proactive audio on by default) and
  handling of the 3.8 `toolCallCancellation` message (async
  NON_BLOCKING tools — a cancelled call is never re-issued, so no
  double action). Audio stays 16 kHz PCM in / 24 kHz PCM out.
- Other providers re-verified 2026-11-30: OpenAI Realtime
  `gpt-realtime-2.1` / `gpt-realtime-2.1-mini` (OpenAI community
  announcement 2026-07-06); Deepgram Voice Agent listen `nova-3`,
  think `gpt-4o-mini`, speak `aura-2-<voice>-en`
  (developers.deepgram.com voice-agent guides, updated 2026-11-07).
  ElevenLabs Conversational AI signed-URL flow was verified in Phase 2
  and was NOT re-checked in Phase 3 (endpoint unchanged in code).
- This doc + `docs/PHASE2_ISSUES.md` updated: the stale
  "gemini-3.8-live unconfirmed" note is fixed.

## 5. Test Connection — honest + self-healing

- New `lib/services/live_errors.dart`: pure, unit-tested error
  classification (`notConfigured / invalidKey / modelNotFound /
  quota / network / permission / unknown`), plain-word explanations
  naming the provider, and `keyFormatHint()` (Google keys start
  `AIza`, OpenAI `sk-`…) — a mistyped key is called out.
- `testLiveConnectionDetailed()` (`lib/services/live_voice_controller.dart`):
  returns a structured `LiveTestResult` (success, plain-word message,
  kind, models tried, switched-to model, attempt count, raw detail).
  On model-not-found it **automatically retries with the next verified
  model** (max 3 attempts, 500ms backoff) and saves the working model
  as the new default; on auth errors it stops and says the key looks
  wrong (with the format hint); on quota/network it explains and stops.
  Never shows fake success; never swallows errors.
- `LiveVoiceController.start()` has the same fallback: a 404 on the
  configured model retries the next verified model before giving up.
- Settings > Voice & Live: the Test button now shows the structured
  result inline (message + what was tried + raw detail) with a
  **Retry** button, and the model dropdown shows the labels
  (e.g. "gemini-3.1-flash-live-preview — Legacy").
- Tests: `test/phase3_test.dart` — model list + default, migration
  (old default / invalid id / unknown id / valid non-default kept),
  fallback selection, error classification (404/401/429/network/
  not-configured/unknown), key-format hints. Phase 2 default-model
  expectation updated to `gemini-3.8-live`.

## 6. Live-connected UX

- While a live session is active, Home shows the compact live card
  (live voice + model + LIVE pill + one-tap End) and the ordinary
  hands-free mic buttons are **disabled** (hero mic does nothing with
  a tooltip saying the live session owns the mic; input-bar mic is
  disabled too). Text replies are **not spoken over the live session**
  (no TTS clash). Everything is restored on disconnect.
- The overlay bubble shows the live status dot while a session runs.

## What Phase 2 kept working (no regressions intended)

Voice persistence fix, Live-to-Text relay, background browser +
preview/takeover, editable system prompt (injected into live calls),
grouped Settings, per-chat memory, actions pipeline (incl.
verify-after-tap). Existing `test/phase2_test.dart` still runs (only
the default-model expectation changed, per item 4).

## Not done / not tested

- **Real phone:** NOT tested on Rakibul's Infinix — RunCloud
  x86_64 emulator only (install/launch/home/bubble/live-screen UI;
  live voice needs real API keys + a real mic, so only the
  not-configured / error paths are exercised there).
- **Live voice with real keys:** not verified end-to-end (no keys in
  this session). The self-heal path (model 404 → next model) is
  covered by unit tests on the pure helpers, not by a live call.
- **Release signing:** still debug-signed (no release keystore secret
  in the repo) — the release APK will NOT update over the Phase 1/2
  install; uninstall first (same as Phase 1/2).
- ElevenLabs live flow not re-verified in Phase 3 (see §4).
- Bubble drag + full-panel reopen on a real phone still need
  Rakibul's phone (same as Phase 2).

## RunCloud verification + fixes found by screenshots (2026-11-30)

Three RunCloud rounds (x86_64 Pixel, Android 16, debug dual-ABI build),
fresh install each time: onboarding → permissions (a11y granted in
system settings) → Local Server → Home. Zero FATAL in logs in all
rounds. RunCloud spend for Phase 3 ≈ $0.19 ($4.60 → $4.41).

Fixes found by looking at the screenshots (all in the v3 branch):
- `b35426b`: floating icons overlapped the robot (stage 160px too
  short for the 112px avatar + icons). Stage 160→190px, avatar
  112→104px, icons moved to the corners (43px clearance).
  Live-model label truncated to "Gemini Live · gem…" — live headers
  now show the model id only; live screen widened 300→320px.
- `f3e28bf`: Settings > Voice & Live showed overflow banners:
  Live-model field overflowed by 221px ("gemini-3.8-live — GA —
  default" in the closed field) and the STT field by 0.573px
  ("System (Google — not private)"). Closed Live-model field now
  shows the bare id via `selectedItemBuilder` (note stays in the
  open menu, ellipsised); STT field is `isExpanded` + ellipsised.

Verified on the final build (`f3e28bf`, CI 46361700578 green):
- Home in light AND dark (Appearance → Dark): slim robot, icons
  clear of the avatar, dark purple/blue Jarvis look — cute/premium.
- Bubble: slim glassy purple tile with the robot; tap → compact
  live screen (320x196) with "NOT LIVE" pill + "gemini-3.8-live" in
  full + "Live voice is not set up yet — add an API key in
  Settings > Voice & Live first." + Open Settings / Chat buttons.
  No fake connection, no huge panel.
- Settings > Voice & Live: provider "Google Gemini Live", model
  "gemini-3.8-live", voice "Puck", no overflow banners.
- "Test live connection" with no key: honest inline result
  ("Not configured — no Gemini Live API key in Settings > Voice &
  Live.") + same message as a SnackBar; no fake success.

Final artifacts (head `f3e28bf`):
- Debug APK, CI 46361700578: 172,619,304 B (name
  rakib-assistant-debug.apk), SHA-256
  3de616762210cf3cb4d9434f681875bebe9ca4808c17ee5dde23a4c07b227a51.
- Release APK (arm64-only, R8), CI 46362957206: 61,125,000 B
  (~58.3 MB), SHA-256
  b783666a6335e211a3383cbc6f97e9ec9481c68bbe2e0251cfa2706521f9df06.
  Release-mode but DEBUG-signed (no release keystore secret in the
  repo; workflow builds plain `flutter build apk --release`) — will
  NOT update over the Phase-1 install; uninstall first.

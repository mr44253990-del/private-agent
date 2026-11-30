# Rakib Assistant Phase 2 — Issue audit (2026-11-30)

Full hunt for bugs / missing things found while implementing Phase 2.
Status: **found / fixed / not fixed (with reason)**.

## P0 — fixed in Phase 2

### 1. Voice changes in Settings do not persist (voice persistence bug)
- **Found:** three compounding causes, not one:
  1. `SystemTtsEngine._configure()` ran exactly once per engine instance
     behind a `_configured` flag — language/rate/pitch set at first speak
     could never change afterwards.
  2. No code ever called `flutter_tts.setVoice`, and Settings had **no
     field at all** for a system voice or for the ElevenLabs voice id
     (only Cartesia had a field) — the choice could not even be expressed.
  3. Home loaded `VoiceSettings` once at startup and kept its own stale
     in-memory copy; Settings saved to prefs but Home's live
     `VoiceEngine` never re-read them, so the old voice returned on
     re-entering Home / after restart.
- **Fixed:** `VoiceSettings.systemTtsVoiceName` added + persisted;
  `SystemTtsEngine` re-applies language/rate/pitch/**voice on every
  speak**; `VoiceEngine.applySettings()` drops cached engines and
  restarts hands-free with fresh settings; Home reloads + applies on
  resume and after Settings returns; Settings gained a system-voice
  dropdown (from `getVoices`) and an ElevenLabs voice-id field.
- **Proof:** `test/phase2_test.dart` — "voice choice survives
  save -> restart -> read" and "second save overwrites the first".

### 2. Actions show as text but nothing happens / cannot go outside the app
- **Found:** four compounding causes:
  1. Home defaulted to `_mode == 'chat'`, whose system prompt says
     *"You cannot perform device actions"* — in the default mode the LLM
     was forbidden from emitting actions at all.
  2. `AiService.parseAction` only accepted a response that **was** pure
     JSON; models that wrap the JSON in a sentence produced plain chat.
  3. `ActionHandler.execute` hardcoded `success: true` — "Could not
     find…", "Cannot open…", "Error…" were all reported as completed.
  4. There was no `open_browser` action at all — "open Google" fell
     through to `open_url`/plain text.
- **Fixed:** Agent-only home (toggle removed, agent mode always);
  `parseAction` extracts the JSON object from anywhere in the reply;
  honest `success` (failure phrases + unknown actions fail loudly);
  `open_browser` action wired to the in-app browser; `click_element`
  now does verify-after-tap (screen snapshot before/after).

### 3. Minimise-to-bubble does not work
- **Found:** `_minimiseToBubble` only called `showOverlay` — it never
  backgrounded the app (so the app stayed in front and the bubble was
  never visible), never requested the overlay permission when missing,
  and had no error handling (failures were silent).
- **Fixed:** request permission if missing (with a message when denied),
  show overlay, then `moveTaskToBack` via a new native channel method
  in `MainActivity`; all wrapped in try/catch with a SnackBar on
  failure. The overlay isolate itself already had bubble → mini → full
  (`overlay_main.dart` `_toggleExpanded`); the break was on the Home side.

### 4. Hands-free ON did not look ON at launch
- **Found:** `_isListening` was never set in `_initServices`, so the mic
  button showed "off" on launch even while hands-free was running.
- **Fixed:** set `_isListening` from the engine after startup.

## P1 — fixed in Phase 2

### 5. No live voice at all
- **Fixed:** Gemini Live (AI Studio WS), OpenAI Realtime (GA,
  `gpt-realtime-2.1`), Deepgram Voice Agent, ElevenLabs Conversational
  AI — one `LiveSession` interface, one provider class each, Settings
  picks provider + model + voice, keys in secure storage, connection
  status + test button, partial transcripts, barge-in. A missing
  key/model reports "not configured", never a fake connection.
- **Not implemented:** Cartesia as a live provider — no verified
  single-WebSocket voice-agent API exists for it (it stays a TTS
  provider). Documented, not faked.

### 6. No background browser / preview / takeover
- **Fixed:** `BrowserService` (persistent tabs, agent-active state,
  takeover flag) + `BrowserScreen` (WebView, tabs, prev/next/new,
  takeover button) + home preview card shown **only** while the agent
  works in the browser. Cookies/storage persist in the WebView profile;
  tab state persists in SharedPreferences.

### 7. System prompt not editable / not shared
- **Fixed:** editable in Settings > System Prompt, persisted, injected
  into every text-LLM call (`AiService.effectiveAgentPrompt`) and every
  live-model call (`LiveSettings.effectiveSystemPrompt`).

### 8. Settings was one long ungrouped list
- **Fixed:** menu-style group headers (Avatar & Theme, Voice & Live,
  AI Engine, Telegram, Permissions, About) + new cards: Live Voice,
  Live-to-Text Relay, System Prompt, Browser. All controls auto-save,
  with a live connection-status indicator.

### 9. No per-chat memory
- **Fixed:** lightweight `ChatMemory` — "মনে রাখো …" / "remember …"
  saves a fact (JSONL, survives restart); retrieval injects only the
  top-5 keyword-relevant facts for the current message. No DB, no ML
  model, ~0 APK impact.

### 10. Live-to-text relay mode missing
- **Fixed:** Settings toggle (OFF by default), visible relay pill on
  Home, controller forwards live-model transcripts/actions through the
  assistant for execution.

## Checked and OK (no fix needed)

- **Voice provider keys loading:** Settings loads Groq/Deepgram/
  AssemblyAI/ElevenLabs/Cartesia keys from secure storage; Phase 2 adds
  Google Live + OpenAI + ElevenLabs agent id the same way. `AiService`
  still reads the text-LLM key on init.
- **Telegram still working:** untouched by Phase 2 except that Home now
  reloads settings on resume (Telegram service instance is unchanged).
- **Themes / avatar still working:** untouched; avatar prefs are now
  also reloaded on resume (same values, no behaviour change).
- **Overlay bubble → mini → full flow:** already implemented in
  `overlay_main.dart`; the break was the Home-side minimise (fixed, #3).
- **Screen automation / TaskExecutor:** verify-after-tap added at the
  `ActionHandler` level; the executor's own per-step verify loop was
  already present.
- **Crashfix base:** branch is built on `636348b` (vendored
  `dart_piper_tts`, arm64+x86_64 debug). Release APK is arm64-only
  (Piper native lib is arm64-only) — same constraint as Phase 1 release.

## RunCloud findings (2026-11-30, debug APK run 46345476395, emulator Pixel Android 16 x86_64)

- **Home profile-card overflow — FOUND + FIXED:** the hero header row
  (56px avatar + Online pill + three 48px IconButtons) overflowed by
  81px on a 411dp-wide phone (`RIGHT OVERFLOWED BY 81 PIXELS`, screenshot
  `24-wait2.png`). Fix: avatar 48px, Online moved into the status line
  as a green dot + text, three buttons shrunk to 36px `_heroIconButton`,
  name/status ellipsised. Re-verification on emulator pending (next
  session); CI analyze + tests are the gate in the meantime.
- **Onboarding models-fetch hang — FOUND + FIXED (pre-existing):**
  `AiService.fetchAvailableModels` had no timeout, so Finish Setup on
  the Local provider hung ~4 minutes against a dead
  `http://10.0.2.2:1234/v1` before reaching Home. Fix: 15s
  `.timeout()` on the request. (Local/Ollama still proceed with an
  empty model list, as before.)
- **Floating bubble did not appear — FOUND + FIXED + VERIFIED (P0, item 8):**
  tapping minimise backgrounded the app but no bubble showed and no
  overlay node appeared in the accessibility tree (RunCloud session 3,
  screenshots 31–32). Root cause: the vendored `flutter_overlay_window`
  plugin's manifest declares no service, and `OverlayService` is
  declared in NO manifest — `startService()` silently returns null,
  the Dart `showOverlay` call "succeeds", and nothing ever starts.
  Fix: declared the service in the app manifest with
  `foregroundServiceType="specialUse"` (required on API 34+ or
  `startForeground()` throws) + `FOREGROUND_SERVICE_SPECIAL_USE`
  permission. **Verified in RunCloud session 4 (screenshots 40–41):
  the purple avatar bubble appears at the right edge of the launcher,
  and tapping it expands the mini panel (avatar + "Rakib Assistant" +
  mic/minimise buttons).** Bubble → mini → full flow now works on the
  emulator; bubble drag + full-panel reopen still need a real phone.
- **RunCloud verified:** app installs, launches, zero FATAL lines;
  onboarding Welcome → Permissions (Mic/Overlay/Notifications ✓,
  Accessibility granted via Settings → Allow) → AI Setup (Local Server,
  no key) → new Jarvis Home renders (top bar, profile card, glowing
  Agent pill, centre avatar + floating icons, "Hello. How can I help
  you?", suggestions, mic + text field + send, honest "API not
  configured" banner); grouped Settings renders (Avatar & Theme,
  Appearance, Colour Theme, Assistant Avatar). Screenshots in
  `~/workspace/exports/rakib-assistant-v2/runcloud/` (01–25).
- **Not verified on emulator:** minimise-to-bubble tap, browser preview
  card (needs an agent browser task), live-voice connect (needs real
  keys), chat send (needs an AI key/server) — all need Rakibul's phone
  or keys.

## Not fixed / not verified (honest limits)

- **Real-phone testing:** NOT done — no Infinix in this session. The
  RunCloud x86_64 emulator test covers install/launch/home only (see
  parent report). Live-voice providers need real API keys + a real mic;
  only the connection-test path (honest failure without keys) is
  covered by tests. Barge-in, overlay-on-real-phone, accessibility
  clicks in third-party apps, and Telegram polling still need Rakibul's
  phone.
- **OpenAI Realtime input is upsampled 16 kHz → 24 kHz in Dart**
  (linear interpolation) — correct but not hi-fi; acceptable for voice.
- **ElevenLabs live voice override:** only applied when the chosen
  voice is not `agent-default`; the agent's own configured voice is
  otherwise used.
- **Deepgram think-model list** (`gpt-4o-mini` etc.) is the model
  Deepgram proxies to; if Deepgram changes its hosted-model list the
  Settings field accepts any typed value, but the dropdown may go stale
  — check Deepgram's `/v1/agent/settings/think/models` endpoint.
- **Gemini Live model list:** FIXED in Phase 3 (2026-11-30) — see
  docs/PHASE3_NOTES.md. Default is now the GA `gemini-3.8-live`
  (verified in ai.google.dev + docs.cloud.google.com); stored Phase 2
  defaults migrate to it on load; the old 2.5 ids remain as fallbacks.
  `gemini-3.8-live` is CONFIRMED (was "unconfirmed" above).
- **Release signing:** no release keystore secret exists in the repo, so
  the release APK is release-mode but debug-signed (same as Phase 1
  release) and will NOT update over the Phase-1 install — uninstall
  first.

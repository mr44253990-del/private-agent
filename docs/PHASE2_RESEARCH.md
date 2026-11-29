# Phase 2 research — Rakib Assistant (second update)

> Research only. Do NOT implement Phase 2 until Phase 1 is green and tested
> on a real phone. Date: 2026-11-29. Sources: web search + the Phase-1
> codebase (`main` @ `ce84a47` + Phase-1 branch `feature/rakib-assistant-v1`).

## 1. Memory system (per-chat + token-efficient retrieval)

**Goal:** the assistant remembers facts per chat and recalls them only when
relevant, without blowing up the token budget.

- **Storage:** per-chat SQLite (package `sqflite` / `drift`) — one table
  `memories(chat_id, key, value, embedding?, updated_at, source)`, plus a
  `chat_sessions` table replacing today's `chat_history_sessions.json`.
  SQLite is on-device, queryable, and survives app restarts; JSONL today is
  append-only and must be fully scanned.
- **Write path:** after each turn, a small extractor (one LLM call with a
  strict JSON schema, or regex rules for the obvious cases — name, likes,
  recurring tasks) proposes `key: value` facts; the user-visible ones are
  stored only after a confidence threshold; nothing sensitive (passwords,
  OTPs, card numbers) is ever stored — reuse the Phase-1 redaction helper.
- **Retrieval (token-efficient):** on each new user message, retrieve top-N
  (N=3–5) memories by keyword overlap first (cheap, no embedding model);
  embeddings only if a local embedder is added later (e.g. `onnx` MiniLM,
  ~25 MB, on-demand download like the voice models). Inject only the
  retrieved facts into the system prompt, with a one-line "memory" header,
  and cap injected memory text at ~400 tokens.
- **Cross-chat recall:** only when the user explicitly asks ("what did I
  tell you in the other chat?") — otherwise chats are isolated. Per-chat
  memory is the default; a separate opt-in "shared memory" toggle gates
  cross-chat retrieval.
- **Open questions:** embedding model choice + size; migration of the
  existing JSONL chat history into SQLite; memory editing UI (list/delete
  per fact).

## 2. Audio understanding

- **What:** send a voice note / audio file to the assistant (in-app or via
  Telegram) and get a transcript + summary; later, answer questions about
  the audio ("what did they say about the price?").
- **How:** reuse the Phase-1 cloud STT path (Groq Whisper is cheapest and
  already wired; AssemblyAI adds speaker diarisation on its paid tier).
  Offline: Whisper.cpp via `whisper_flutter` / sherpa-onnx — model tiny
  (39 MB) on-demand download; test Bengali accuracy before promising it.
- **Design:** audio files are transcribed in chunks (30 s), transcript is
  stored next to the file path in SQLite, and the LLM answers from the
  transcript only — never ship raw audio to the LLM. Cap: 10-minute files
  in Phase 2; longer files are chunked with a progress bar.
- **Privacy:** on-device transcription is the default when a model is
  downloaded; cloud transcription shows the same "not private" label as
  system STT.

## 3. Video watching

- **What:** the assistant watches a video file (or a short clip) and
  describes / answers questions about it.
- **How:** frame sampling — extract 1 frame every 2–5 s with `ffmpeg_kit`
  (or the platform `MediaMetadataRetriever` via a small MethodChannel),
  plus the audio track transcribed with Whisper. Frames + transcript go to
  a vision-capable model (OpenRouter free vision models, e.g. Qwen2-VL;
  check availability at implementation time). Text-only models must reply
  "I can't see video yet" — never hallucinate a description.
- **Limits:** local processing only for short clips (<2 min, <20 frames) in
  Phase 2; longer videos need a server-side job, out of scope.
- **Note:** the Phase-1 `takeScreenshot()` was deleted deliberately — any
  screenshot/frame path must be re-added with an explicit privacy review
  (never capture banking/OTP screens).

## 4. PDF edit / read

- **Read:** `pdf_text` extraction (package `syncfusion_flutter_pdf` is
  commercial — prefer `pdfx`/`pdf` + `pdfrx` for text extraction) chunked
  by page; the LLM answers from the requested pages only, with page
  citations. Large PDFs are indexed once into SQLite (page → text) so
  repeat questions are cheap.
- **Edit:** form filling and annotation via `pdf` package (write a new PDF
  with filled fields / added text); full visual editing is out of scope.
  Keep the original file untouched — always write a copy.
- **Telegram:** accept a PDF document message, download via the Bot API
  `getFile`, and handle it the same way as an in-app file.

## 5. Reminders / proactive nudges

- **What:** "remind me to call Mom at 7 PM", recurring reminders, and
  gentle nudges ("you asked about X yesterday — want to continue?").
- **How:** local scheduling only — `flutter_local_notifications` with exact
  alarms (`SCHEDULE_EXACT_ALARM` permission, Android 12+) + a small
  `reminders` table in SQLite (id, text, trigger_at, repeat, done). No
  server, no push. The main chat shows a pinned reminder card; tapping it
  opens the reminder.
- **Nudges:** computed on-device from task history + memory (e.g. an
  unfinished task from yesterday); at most 1 nudge/day, quiet hours
  respected, and a single toggle turns all nudges off.
- **Out of scope for Phase 2:** syncing reminders across devices.

## 6. More open-source skills

Candidates (all local-first, no new analytics):

| Skill | What | Notes |
|---|---|---|
| Local file search | find a file by name/content on device | Storage permission; index lazily, never upload names |
| Clipboard manager | history + smart actions (call a copied number) | On-device only; auto-expire after 24 h |
| Smart home (local) | Home Assistant local API | User's own server; token in secure storage |
| Offline translation | Argos Translate / Bergamot models | On-demand download, like voice models |
| Expense quick-add | "spent 500 on lunch" → local ledger | SQLite; export CSV; no cloud |
| App usage insights | which apps take the most time | UsageStats permission; on-device stats only |

Each new skill needs: a settings toggle (default OFF), a one-line privacy
note, and an entry in the audit host table if it adds a network host.

## 7. Things Phase 2 must NOT do without a separate decision

- Release keystore setup (Phase-1 plan K-10) — the user must provide or
  approve the keystore; never invent one.
- Play Store listing / `QUERY_ALL_PACKAGES` justification.
- Webhooks for Telegram (needs a public server; long-polling stays).
- Edge-TTS: evaluated in Phase 1 and dropped — it has no stable public
  REST API (unofficial WebSocket protocol). Revisit only if a maintained
  client library appears.
- Bengali offline STT/TTS quality claims — verify on-device before
  promising; cloud fallback stays visible.

## 8. Rough order (suggested)

1. SQLite memory (per-chat, top-N retrieval) — unlocks everything else.
2. Reminders (small, high user value).
3. PDF read (+ Telegram document handling).
4. Audio understanding (reuse Phase-1 STT).
5. Video watching (needs a vision model decision first).
6. Extra skills, one at a time, each behind a toggle.

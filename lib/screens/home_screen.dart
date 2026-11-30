import 'dart:async';
import 'dart:convert';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_themes.dart';
import '../models/chat_message.dart';
import '../models/task_plan.dart';
import '../services/ai_service.dart';
import '../services/action_handler.dart';
import '../services/app_log.dart';
import '../services/avatar_state_service.dart';
import '../services/browser_service.dart';
import '../services/chat_memory.dart';
import '../services/live_settings.dart';
import '../services/live_voice_controller.dart';
import '../services/task_history_logger.dart';
import '../services/voice_engine.dart';
import '../widgets/assistant_avatar.dart';
import '../widgets/live_waveform.dart';
import '../widgets/message_bubble.dart';
import '../widgets/neon_robot.dart';
import '../widgets/pink_theme.dart';
import '../widgets/zero_gravity_float.dart';
import '../services/native_assistant.dart';
import '../services/telegram_service.dart';
import '../services/chat_history_service.dart';
import '../services/notification_service.dart';
import 'browser_screen.dart';
import 'settings_screen.dart';
import 'task_history_screen.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import '../main.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final AiService _aiService = AiService();
  final ActionHandler _actionHandler = ActionHandler();
  final NotificationService _notificationService = NotificationService();
  late final TelegramService _telegramService;
  VoiceEngine? _voiceEngine;
  VoiceSettings _voiceSettings = VoiceSettings();
  TaskPlan? _currentPlan;
  List<Map<String, dynamic>> _recentTasks = [];
  AvatarStyle _avatarStyle = AvatarStyle.robot;
  Color _avatarAccent = AppThemes.midnight.avatarAccent;
  String? _avatarCustomImage;

  final List<ChatMessage> _messages = [];
  bool _isLoading = false;
  bool _isListening = false;

  // Phase 2: Agent-only home — there is no chat/agent toggle any more.
  // The old 'chat' mode used a system prompt that forbade device
  // actions, so in the default mode actions could never run.

  // Phase 2: live voice + browser + speech bubbles.
  LiveSettings _liveSettings = LiveSettings();
  LiveVoiceController? _liveController;
  bool _liveActive = false;
  bool _liveConnecting = false;
  String _liveStatus = '';
  String _livePartial = '';
  // Phase 3: last few live transcript lines for the compact live card.
  final List<String> _liveLines = [];
  final BrowserService _browser = BrowserService.instance;
  String _lastUserSpeech = '';
  String _lastAssistantSpeech = '';
  static const _nativeChannel = MethodChannel(
    'com.privateagent/accessibility',
  );

  // Chat Session state tracking
  String _sessionId = DateTime.now().millisecondsSinceEpoch.toString();
  String _sessionTitle = '';

  AppLifecycleState _appLifecycleState = AppLifecycleState.resumed;
  Timer? _overlayHistoryTimer;

  // Phase 4 home redesign: "See all" expands the Suggestions card to
  // show every suggestion pill (default: the two from the picture).
  bool _showAllSuggestions = false;

  // Phase 5: scroll collapse (item 10) — scrolling down hides the top
  // bar/profile card smoothly; scrolling back up brings them back.
  bool _headerCollapsed = false;
  // Phase 5 item 7: who is speaking in Live — drives the glow colour.
  LiveSpeaker _liveSpeaker = LiveSpeaker.none;
  // Phase 5 items 3+4: thinking watchdog + action progress card state.
  // _isLoading is ONLY the "thinking" phase (waiting for model text);
  // it is cleared the moment text arrives, before any action runs, so
  // it can never stick forever. The action itself is _actionInProgress.
  Timer? _thinkingWatchdog;
  bool _actionInProgress = false;
  String _actionLabel = '';
  // Phase 5 item 5: auto-connect Live once per launch (or on assistant
  // launch) when a key is configured.
  bool _autoConnectAttempted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _telegramService = TelegramService(_actionHandler, _aiService);
    _scrollController.addListener(() {
      if (!_scrollController.hasClients) return;
      final collapsed = _scrollController.offset > 90;
      if (collapsed != _headerCollapsed && mounted) {
        setState(() => _headerCollapsed = collapsed);
      }
    });
    _initServices();
    _startOverlayHistorySync();
    // Register as the handler for overlay bubble tasks
    onOverlayTask = (task) => _sendMessage(task);
  }

  Future<void> _initServices() async {
    await AppLog.load();
    await _aiService.init();
    await _notificationService.requestPermission();
    _voiceSettings = await VoiceSettings.load();
    _voiceEngine = VoiceEngine(_voiceSettings);
    _voiceEngine!.onTranscript = (text) {
      _sendMessage(text);
    };
    _voiceEngine!.onEngineUnavailable = (reason) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(reason)));
      }
    };
    await _telegramService.init();
    _telegramService.onCancelTask = () => _actionHandler.cancelTask();
    _telegramService.onVoiceToggle = (on) async {
      _voiceSettings.handsFree = on;
      await _voiceSettings.save();
      if (on) {
        await _voiceEngine?.startHandsFree();
        await _notificationService.showListeningNotification();
      } else {
        await _voiceEngine?.stopHandsFree();
        await _notificationService.cancelListeningNotification();
      }
      if (mounted) setState(() {});
    };
    _telegramService.onTokenInvalid = () {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Telegram bot token is invalid — polling stopped. Check Settings > Telegram.',
            ),
          ),
        );
      }
    };
    await _actionHandler.shizuku.checkAvailability();
    await _loadAvatarPrefs();
    await _loadRecentTasks();
    _liveSettings = await LiveSettings.load();
    await _browser.load();
    if (_voiceSettings.handsFree) {
      await _voiceEngine?.startHandsFree();
      // Phase 4 notifications: hands-free was already on at launch,
      // so the listening status notification comes back too.
      await _notificationService.showListeningNotification();
    }
    // Phase 2 audit: _isListening was never set here, so the mic button
    // showed "off" on launch even though hands-free was actually on.
    _isListening = _voiceEngine?.isHandsFree ?? false;

    if (mounted) {
      setState(() {});
    }

    // Phase 5 item 5+8: auto-connect Live when a key is configured
    // (e.g. just saved in Settings), and when the app was opened by
    // the default-assistant gesture (long-press home).
    final assistantLaunch = await NativeAssistant.consumeAssistantLaunch();
    unawaited(
      _maybeAutoConnectLive(fromAssistantLaunch: assistantLaunch),
    );
  }

  /// Phase 5 item 5 — auto-connect Live + turn voice ON automatically
  /// when the provider is configured. Runs once per launch (a manual
  /// stop is respected), plus on every assistant launch. Never runs
  /// without a key: an unconfigured provider is not retried, and a
  /// failed attempt reports its honest error in _toggleLive.
  Future<void> _maybeAutoConnectLive({bool fromAssistantLaunch = false}) async {
    if (_autoConnectAttempted && !fromAssistantLaunch) return;
    if (_liveActive || _liveConnecting) return;
    if (!_liveSettings.autoConnectLive && !fromAssistantLaunch) return;
    if (!await _liveSettings.isConfigured) return;
    _autoConnectAttempted = true;
    if (!_voiceSettings.handsFree) {
      _voiceSettings.handsFree = true;
      await _voiceSettings.save();
      await _voiceEngine?.startHandsFree();
      await _notificationService.showListeningNotification();
      if (mounted) setState(() => _isListening = true);
    }
    await _toggleLive();
  }

  /// Phase 5 item 3 — thinking watchdog: if "Thinking…" is still up
  /// after 90 s something is stuck (stream never closed / action never
  /// returned). Clear it, stop the task, and say so — the indicator
  /// must never spin forever.
  void _startThinkingWatchdog() {
    _cancelThinkingWatchdog();
    _thinkingWatchdog = Timer(const Duration(seconds: 90), () {
      if (!mounted || !_isLoading) return;
      _actionHandler.cancelTask();
      AvatarStateService.instance.idle();
      setState(() {
        _isLoading = false;
        _actionInProgress = false;
        _messages.add(
          ChatMessage(
            role: 'assistant',
            content:
                'That took too long — I stopped waiting. Please try again.',
          ),
        );
      });
      _scrollToBottom();
    });
  }

  void _cancelThinkingWatchdog() {
    _thinkingWatchdog?.cancel();
    _thinkingWatchdog = null;
  }

  Future<void> _loadAvatarPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    _avatarStyle = AvatarStyleLabel.fromId(prefs.getString('avatar_style'));
    final colorValue = prefs.getInt('avatar_color');
    if (colorValue != null) {
      _avatarAccent = Color(colorValue);
    } else {
      _avatarAccent = AppThemes.byId(
        prefs.getString('themeId'),
      ).avatarAccent;
    }
    _avatarCustomImage = prefs.getString('avatar_custom_image_path');
  }

  Future<void> _loadRecentTasks() async {
    final history = await TaskHistoryLogger.readHistory();
    _recentTasks = history.reversed.take(3).toList();
  }

  /// Phase 2 voice-persistence fix (Home side): Settings edits a
  /// different VoiceSettings instance and saves to prefs; Home used to
  /// keep its stale in-memory copy until the app restarted, so the old
  /// voice came back. Reload + apply on every resume and after Settings
  /// returns, together with avatar/theme/live settings.
  Future<void> _reloadAllSettings() async {
    final fresh = await VoiceSettings.load();
    _voiceSettings = fresh;
    await _voiceEngine?.applySettings(fresh);
    _liveSettings = await LiveSettings.load();
    await _loadAvatarPrefs();
    await _browser.load();
    if (mounted) setState(() {});
    // Phase 5 item 5: a key saved in Settings takes effect on the
    // whole home page immediately — Home auto-connects Live now.
    unawaited(_maybeAutoConnectLive());
  }

  /// Minimise to the floating avatar bubble (Phase 1 item (f)).
  ///
  /// Phase 2 fix: the old code only showed the overlay — it never
  /// backgrounded the app, never asked for the permission when missing,
  /// and had no error handling, so tapping minimise appeared to do
  /// nothing. Now: request permission if needed, show the overlay, then
  /// move this task to the background so the bubble is actually visible.
  Future<void> _minimiseToBubble() async {
    try {
      if (!await FlutterOverlayWindow.isPermissionGranted()) {
        final granted = await FlutterOverlayWindow.requestPermission();
        if (granted != true) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Allow "Display over other apps" in Settings to use the floating bubble.',
                ),
              ),
            );
          }
          return;
        }
      }
      if (!await FlutterOverlayWindow.isActive()) {
        await FlutterOverlayWindow.showOverlay(
          enableDrag: true,
          overlayTitle: 'Rakib Assistant',
          overlayContent: 'Floating Assistant',
          flag: OverlayFlag.focusPointer,
          alignment: OverlayAlignment.centerRight,
          visibility: NotificationVisibility.visibilitySecret,
          positionGravity: PositionGravity.auto,
          startPosition: const OverlayPosition(0, 200),
          width: 64,
          height: 64,
        );
      }
      // Background the app so the bubble shows on top of other apps.
      try {
        await _nativeChannel.invokeMethod('moveTaskToBack');
      } catch (_) {
        // Overlay is up; backgrounding is best-effort on some devices.
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not show the floating bubble: $e')),
        );
      }
    }
  }

  Future<void> _saveSession() async {
    if (_messages.isEmpty) return;

    // Set first user message as session title if not set
    if (_sessionTitle.isEmpty) {
      final firstUserMsg = _messages.firstWhere(
        (m) => m.isUser,
        orElse: () => ChatMessage(role: 'user', content: 'New Chat'),
      );
      _sessionTitle = firstUserMsg.content.length > 28
          ? '${firstUserMsg.content.substring(0, 25)}...'
          : firstUserMsg.content;
    }

    final session = ChatSession(
      id: _sessionId,
      title: _sessionTitle,
      timestamp: DateTime.now(),
      messages: _messages.map((m) => m.toJson()).toList(),
    );

    await ChatHistoryService.saveSession(session);
  }

  Future<void> _sendMessage(String text) async {
    if (text.trim().isEmpty) return;

    final clean = text.trim();
    // Phase 2 memory: "মনে রাখো …" / "remember …" saves a fact instead
    // of going to the LLM.
    if (ChatMemory.isRememberRequest(clean)) {
      await ChatMemory.instance.remember(clean, chatId: _sessionId);
      setState(() {
        _messages.add(ChatMessage(role: 'user', content: clean));
        _messages.add(
          ChatMessage(
            role: 'assistant',
            content: 'মনে রাখলাম। ✓',
          ),
        );
        _lastUserSpeech = clean;
        _lastAssistantSpeech = 'মনে রাখলাম। ✓';
      });
      await _saveSession();
      _scrollToBottom();
      return;
    }
    // Phase 2: token-efficient memory — only the top relevant facts.
    _aiService.extraSystemContext = await ChatMemory.instance.contextBlock(
      clean,
      chatId: _sessionId,
    );

    setState(() => _lastUserSpeech = clean);
    final userMessage = ChatMessage(role: 'user', content: clean);
    setState(() {
      _messages.add(userMessage);
      _isLoading = true;
    });
    _startThinkingWatchdog();
    _updateOverlayState();
    _textController.clear();
    _scrollToBottom();
    await _saveSession();

    // Add empty placeholder assistant message for streaming
    final assistantMessage = ChatMessage(role: 'assistant', content: '');
    setState(() {
      _messages.add(assistantMessage);
    });
    final assistantIndex = _messages.length - 1;

    try {
      final isAgent = true; // Phase 2: Agent-only home.
      AvatarStateService.instance.set(
        AvatarState.thinking,
        status: 'Thinking…',
      );
      final stream = _aiService
          .sendMessageStream(text.trim(), isAgentMode: isAgent)
          .timeout(
            const Duration(seconds: 120),
            onTimeout: (sink) {
              sink.addError(
                TimeoutException(
                  'The model did not return visible text within 120 seconds.',
                ),
              );
              sink.close();
            },
          );
      String accumulated = '';
      // Streaming TTS: feed chunks to the voice engine as they arrive so
      // the reply starts speaking before the full text arrives. If the
      // reply turns out to be an action JSON, stop feeding immediately.
      // Phase 3: never speak text replies over a live session — the
      // live model is already speaking.
      final ttsController = StreamController<String>();
      final handsFreeSpeaking = _voiceSettings.handsFree && !_liveActive;
      if (handsFreeSpeaking) {
        unawaited(_voiceEngine?.speakStream(ttsController.stream));
      }
      var looksLikeAction = false;

      await for (final chunk in stream) {
        accumulated += chunk;
        if (handsFreeSpeaking && !looksLikeAction) {
          if (accumulated.trimLeft().startsWith('{')) {
            looksLikeAction = true;
            await _voiceEngine?.stopSpeaking();
          } else {
            ttsController.add(chunk);
          }
        }
        if (mounted) {
          setState(() {
            _messages[assistantIndex] = ChatMessage(
              role: 'assistant',
              content: accumulated,
            );
          });
          _scrollToBottom();
        }
      }
      await ttsController.close();
      // Phase 5 item 3 — ROOT CAUSE of stuck "Thinking…": _isLoading
      // used to stay true through the whole (potentially long) action
      // execution, and the avatar stayed in "thinking" too. The model
      // has answered now, so thinking ends HERE, before any action
      // runs; the action gets its own progress card instead.
      _cancelThinkingWatchdog();
      AvatarStateService.instance.idle();
      if (mounted) {
        setState(() => _isLoading = false);
      }
      await _saveSession();
      if (mounted) {
        setState(() => _lastAssistantSpeech = accumulated.trim());
      }
      // Phase 2: the browser may have changed while the action ran.
      await _browser.load();

      // Check if it's an action
      final action = _aiService.parseAction(accumulated);

      if (action != null) {
        // If it's an action, we remove the raw JSON message from display
        // (Phase 5 item 4: raw JSON/code NEVER appears in chat).
        setState(() {
          _messages.removeAt(assistantIndex);
        });

        await _showTaskProgressOverlay('Starting: ${text.trim()}');

        // Phase 5 item 4: slim "doing X…" progress card while the
        // action runs; progress updates the card label, never the chat.
        final actionLabel = friendlyActionLabel(action.action, action.params);
        if (mounted) {
          setState(() {
            _actionInProgress = true;
            _actionLabel = actionLabel;
          });
        }

        // Execute the action (pass aiService for multi-step tasks)
        final result = await _actionHandler.execute(
          action,
          aiService: _aiService,
          onPlanUpdate: (plan) {
            if (mounted) {
              setState(() => _currentPlan = plan);
            }
          },
          onProgress: (msg) {
            AppLog.info('HomeScreen', 'Task progress', msg);
            _sendOverlayEvent('OVERLAY_PROGRESS', msg);
            if (mounted) {
              setState(() => _actionLabel = friendlyActionText(msg));
            }
          },
        );

        if (mounted) {
          setState(() => _actionInProgress = false);
        }
        // Phase 5 item 4: clean "✓ Done — <what happened>" result card.
        // action.response / result.details are stripped of any raw JSON.
        final friendlyDetail = result.success
            ? friendlyActionText(
                action.response.isNotEmpty
                    ? action.response
                    : result.details,
                fallback: 'Done.',
              )
            : friendlyActionText(
                result.details,
                fallback: 'Something went wrong.',
              );
        setState(() {
          _messages.add(
            ChatMessage(
              role: 'assistant',
              content: friendlyDetail,
              actionResult: result,
            ),
          );
        });
        _sendOverlayEvent(
          'OVERLAY_TASK_FINISHED',
          result.success
              ? (result.details ?? 'Task complete.')
              : 'Task failed: ${result.details ?? 'Unknown error'}',
        );
        if (action.action != 'execute_task') {
          await _notificationService.showTaskCompleteNotification(
            result.success ? 'Task Completed' : 'Task Failed',
            result.details ??
                (result.success
                    ? 'Agent finished its goal.'
                    : 'Agent could not complete the task.'),
          );
        }
        await _saveSession();
      } else {
        // Plain text response. Hands-free already spoke it sentence by
        // sentence while streaming; otherwise speak the full reply now
        // (auto-voice is ON by default). Never over a live session.
        if (!handsFreeSpeaking && !_liveActive) {
          await _voiceEngine?.speak(accumulated);
        }
        _loadRecentTasks();
      }
    } catch (e) {
      _cancelThinkingWatchdog();
      if (mounted) {
        setState(() {
          _actionInProgress = false;
          if (_messages.isNotEmpty && _messages.length > assistantIndex) {
            _messages.removeAt(assistantIndex);
          }
          _messages.add(
            ChatMessage(
              role: 'assistant',
              content: 'Error: ${e.toString().replaceFirst('Exception: ', '')}',
            ),
          );
        });
      }
    } finally {
      // Phase 5 item 3: thinking is ALWAYS cleared here — even if the
      // stream threw, the action failed, or the widget is mid-dispose
      // checks above. No path leaves "Thinking…" spinning.
      _cancelThinkingWatchdog();
      AvatarStateService.instance.idle();
      if (mounted) {
        setState(() {
          _isLoading = false;
          _actionInProgress = false;
        });
        _scrollToBottom();
        _updateOverlayState();
      }
    }
  }

  Future<void> _showTaskProgressOverlay(String message) async {
    if (!await FlutterOverlayWindow.isPermissionGranted()) return;

    // Never cover Rakib Assistant itself. The lifecycle observer will create the
    // overlay after an automated action moves this app to the background.
    if (_appLifecycleState != AppLifecycleState.paused) return;

    if (!await FlutterOverlayWindow.isActive()) {
      await FlutterOverlayWindow.showOverlay(
        enableDrag: true,
        overlayTitle: 'Rakib Assistant',
        overlayContent: 'Performing task...',
        flag: OverlayFlag.focusPointer,
        alignment: OverlayAlignment.centerRight,
        visibility: NotificationVisibility.visibilitySecret,
        positionGravity: PositionGravity.auto,
        startPosition: const OverlayPosition(0, 200),
        width: 64,
        height: 64,
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }

    // Keep the overlay minimized during automation. The user can still tap the
    // bubble to open the full conversation whenever they choose.
    _sendOverlayEvent('OVERLAY_TASK_STARTED', message);
  }

  void _sendOverlayEvent(String type, String message) {
    final safeMessage = message.replaceAll('|', ' ');
    unawaited(
      FlutterOverlayWindow.shareData(
        '$type|$safeMessage',
      ).timeout(const Duration(seconds: 2)).catchError((Object _) {}),
    );
  }

  Future<void> _sendOverlayHistorySnapshot() async {
    final history = base64Encode(
      utf8.encode(
        jsonEncode(_messages.map((message) => message.toJson()).toList()),
      ),
    );
    try {
      await FlutterOverlayWindow.shareData(
        'OVERLAY_HISTORY|$history',
      ).timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// Start / stop a live-voice session with the provider chosen in
  /// Settings > Voice & Live. Honest status: if the provider is not
  /// configured the session never pretends to be live — the error is
  /// shown instead.
  Future<void> _toggleLive() async {
    if (_liveActive) {
      await _liveController?.stop();
      // Phase 5 item 6: the always-on foreground service ends with
      // the session.
      await NativeAssistant.stopLiveForegroundService();
      // Phase 4 notifications: the live-session notification ends with
      // the session.
      await _notificationService.cancelLiveSessionNotification();
      NotificationService.onEndLiveRequested = null;
      setState(() {
        _liveActive = false;
        _liveConnecting = false;
        _liveStatus = 'Live stopped.';
        _livePartial = '';
        _liveSpeaker = LiveSpeaker.none;
      });
      return;
    }
    final controller = LiveVoiceController(
      settings: _liveSettings,
      actionHandler: _actionHandler,
      aiService: _aiService,
    );
    controller.onTranscript = (text, isFinal, isUser) {
      if (!mounted) return;
      // Phase 5 item 7: track who is speaking for the glow colour
      // (user = pink, assistant = cyan) + the transcript below.
      _liveSpeaker =
          isUser ? LiveSpeaker.user : LiveSpeaker.assistant;
      setState(() {
        if (isUser) {
          if (text.isNotEmpty) _lastUserSpeech = text;
          if (isFinal && text.isNotEmpty) _pushLiveLine('You: $text');
        } else {
          _livePartial = isFinal ? '' : text;
          if (isFinal && text.isNotEmpty) {
            _lastAssistantSpeech = text;
            _pushLiveLine(text);
          }
        }
      });
    };
    controller.onRelayText = (text) {
      if (!mounted) return;
      setState(() {
        _lastAssistantSpeech = text;
        _messages.add(ChatMessage(role: 'assistant', content: text));
      });
      _scrollToBottom();
    };
    controller.onRelayAction = (name, result) {
      if (!mounted) return;
      setState(() {
        _messages.add(
          ChatMessage(
            role: 'assistant',
            content: 'Live action $name: $result',
          ),
        );
      });
      _scrollToBottom();
      // Phase 4 notifications: every live action that finishes gets a
      // short completion notification (same Task Completions channel
      // family as task completion, separate title so it is distinct).
      unawaited(
        _notificationService.showActionCompleteNotification(
          'Action completed',
          'Live action $name: $result',
        ),
      );
    };
    controller.onStatus = (m) {
      if (mounted) {
        setState(() => _liveStatus = m);
        // Keep the ongoing live notification's status in step.
        if (_liveActive) {
          unawaited(
            _notificationService.showLiveSessionNotification(
              model: controller.activeModel ?? _liveSettings.model,
              status: m,
            ),
          );
        }
      }
    };
    controller.onError = (m) {
      if (mounted) {
        setState(() => _liveStatus = m);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(m)));
      }
    };
    _liveController = controller;
    setState(() {
      _liveStatus = 'Connecting…';
      _liveConnecting = true;
      _liveLines.clear();
    });
    try {
      await controller.start();
      if (mounted) {
        setState(() {
          _liveActive = true;
          _liveConnecting = false;
        });
        // Phase 5 item 6: Always-on Live — hold the session alive in
        // the background with a microphone foreground service, so
        // minimising the app never drops the conversation.
        if (_liveSettings.alwaysOnLive) {
          await NativeAssistant.startLiveForegroundService();
        }
        // Phase 4 notifications: ongoing live-session notification
        // (model + status, End button). The End action routes back
        // here through the service's static callback.
        NotificationService.onEndLiveRequested = () {
          if (mounted) unawaited(_toggleLive());
        };
        await _notificationService.showLiveSessionNotification(
          model: controller.activeModel ?? _liveSettings.model,
          status: 'Live — speak now',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _liveActive = false;
          _liveConnecting = false;
          _liveStatus = e.toString().replaceFirst('Exception: ', '');
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_liveStatus)),
        );
      }
    }
  }

  /// Keep only the last 3 live transcript lines for the live card.
  void _pushLiveLine(String line) {
    _liveLines.add(line);
    if (_liveLines.length > 3) _liveLines.removeAt(0);
  }

  /// Mic button is now a hands-free mute/unmute toggle (Phase 1 item (e)):
  /// the mic stays open between turns while hands-free is on.
  /// Phase 3: while a live session is active the live session owns the
  /// mic — the ordinary hands-free toggle is disabled, not left as a
  /// dead control.
  Future<void> _toggleVoice() async {
    if (_liveActive) return;
    final engine = _voiceEngine;
    if (engine == null) return;
    if (engine.isHandsFree) {
      await engine.stopHandsFree();
      _voiceSettings.handsFree = false;
      await _voiceSettings.save();
      // Phase 4 notifications: listening status notification ends
      // with hands-free.
      await _notificationService.cancelListeningNotification();
    } else {
      _voiceSettings.handsFree = true;
      await _voiceSettings.save();
      await engine.startHandsFree();
      // Phase 4 notifications: ongoing "Listening" status while
      // hands-free is on.
      await _notificationService.showListeningNotification();
    }
    if (mounted) {
      setState(() => _isListening = engine.isHandsFree);
    }
  }

  void _startNewChat() {
    setState(() {
      _sessionId = DateTime.now().millisecondsSinceEpoch.toString();
      _sessionTitle = '';
      _messages.clear();
      _aiService.clearHistory();
    });
  }

  void _loadChatSession(ChatSession session) {
    setState(() {
      _sessionId = session.id;
      _sessionTitle = session.title;
      _messages.clear();
      for (final m in session.messages) {
        _messages.add(ChatMessage.fromJson(m));
      }

      _aiService.clearHistory();
      for (final m in _messages) {
        if (m.actionResult != null) continue;
        _aiService.addHistoryMessage(m.role, m.content);
      }
    });
    _scrollToBottom();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _thinkingWatchdog?.cancel();
    _overlayHistoryTimer?.cancel();
    _textController.dispose();
    _scrollController.dispose();
    _voiceEngine?.dispose();
    _telegramService.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() {
      _appLifecycleState = state;
    });
    // Phase 5 item 6: Always-on Live (default ON) keeps the session
    // alive when the app is backed/minimised. With the toggle OFF the
    // app goes back to normal mode: minimising ends the live session.
    if (state == AppLifecycleState.paused &&
        _liveActive &&
        !_liveSettings.alwaysOnLive) {
      unawaited(_toggleLive());
    }
    if (state == AppLifecycleState.resumed) {
      _startOverlayHistorySync();
      unawaited(_handleAppForegrounded());
      // Phase 2: pick up any voice/theme/live change made in Settings.
      unawaited(_reloadAllSettings());
    } else {
      _overlayHistoryTimer?.cancel();
      _updateOverlayState();
    }
  }

  void _startOverlayHistorySync() {
    _overlayHistoryTimer?.cancel();
    unawaited(_importOverlayChatHistory());
    _overlayHistoryTimer = Timer.periodic(const Duration(milliseconds: 500), (
      _,
    ) {
      if (_appLifecycleState == AppLifecycleState.resumed) {
        unawaited(_importOverlayChatHistory());
      }
    });
  }

  Future<void> _handleAppForegrounded() async {
    await _updateOverlayState();
    await _importOverlayChatHistory();
  }

  Future<void> _importOverlayChatHistory() async {
    if (_importingOverlayHistory) return;
    _importingOverlayHistory = true;
    try {
      final handoff = await ChatHistoryService.consumeOverlayMessages();
      if (!mounted || handoff.isEmpty) return;

      final imported = handoff.map(ChatMessage.fromJson).toList();
      for (final message in imported) {
        if (message.actionResult == null) {
          _aiService.addHistoryMessage(message.role, message.content);
        }
      }
      setState(() {
        _messages.addAll(imported);
      });
      _scrollToBottom();
      await _saveSession();
    } finally {
      _importingOverlayHistory = false;
    }
  }

  int _overlayUpdateGeneration = 0;
  bool _importingOverlayHistory = false;

  Future<void> _updateOverlayState() async {
    final generation = ++_overlayUpdateGeneration;
    final isBackground = _appLifecycleState == AppLifecycleState.paused;
    final shouldBeActive = isBackground;

    bool granted = await FlutterOverlayWindow.isPermissionGranted();
    if (!granted || generation != _overlayUpdateGeneration) return;

    bool active = await FlutterOverlayWindow.isActive();
    if (generation != _overlayUpdateGeneration) return;
    if (shouldBeActive && !active) {
      await Future.delayed(const Duration(milliseconds: 200));
      if (generation != _overlayUpdateGeneration) return;
      if (_appLifecycleState != AppLifecycleState.paused) return;
      if (await FlutterOverlayWindow.isActive()) return;
      await FlutterOverlayWindow.showOverlay(
        enableDrag: true,
        overlayTitle: "Rakib Assistant",
        overlayContent: _isLoading
            ? "Performing task..."
            : "Floating Assistant",
        flag: OverlayFlag.focusPointer,
        alignment: OverlayAlignment.centerRight,
        visibility: NotificationVisibility.visibilitySecret,
        positionGravity: PositionGravity.auto,
        startPosition: const OverlayPosition(0, 200),
        width: 64,
        height: 64,
      );
      if (_isLoading && _appLifecycleState == AppLifecycleState.paused) {
        // Give the overlay isolate time to attach its listener, then send the
        // full active conversation. A second snapshot makes cold starts
        // reliable without duplicating messages because the overlay replaces
        // its list atomically.
        await Future<void>.delayed(const Duration(milliseconds: 250));
        await _sendOverlayHistorySnapshot();
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (_isLoading && _appLifecycleState == AppLifecycleState.paused) {
          await _sendOverlayHistorySnapshot();
        }
      }
    } else if (shouldBeActive && active && _isLoading) {
      await _sendOverlayHistorySnapshot();
    } else if (!shouldBeActive && active) {
      try {
        await FlutterOverlayWindow.shareData(
          'OVERLAY_RESET|',
        ).timeout(const Duration(milliseconds: 150));
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (generation != _overlayUpdateGeneration) return;
      if (_appLifecycleState == AppLifecycleState.paused) return;
      await FlutterOverlayWindow.closeOverlay();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Phase 4 home redesign: the home is ALWAYS the dark neon Jarvis
    // look from Rakibul's reference picture (deep black/purple, stars,
    // neon glows), regardless of the app theme setting — the picture
    // is the design. Other screens still follow the theme.
    const isDark = true;

    return Scaffold(
      backgroundColor: const Color(0xFF07030C),
      appBar: AppBar(
        systemOverlayStyle: SystemUiOverlayStyle.light,
        // Picture top bar: "Rakib" in purple gradient + "Assistant" in
        // white, sparkle, subtitle "I love developing apps ♡" with a
        // purple swash underline.
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    colors: [Color(0xFFF9A8D4), Color(0xFFEC4899)],
                  ).createShader(bounds),
                  child: const Text(
                    'Rakib',
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
                const Text(
                  'Assistant',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w400,
                    color: Colors.white,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(width: 3),
                const Icon(
                  Icons.auto_awesome_rounded,
                  size: 15,
                  color: Color(0xFFF9A8D4),
                ),
              ],
            ),
            const SizedBox(height: 1),
            const Text(
              'I love developing apps ♡',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: Color(0xFF9E9BAC),
              ),
            ),
            const SizedBox(height: 2),
            const SwashUnderline(width: 78),
          ],
        ),
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        leading: Builder(
          builder: (context) => IconButton(
            icon: const Icon(Icons.menu_rounded, color: Colors.white),
            tooltip: 'Menu',
            onPressed: () => Scaffold.of(context).openDrawer(),
          ),
        ),
        actions: [
          // Phase 5 picture: crown button top-right. It toggles
          // Always-on Live (the premium always-listening mode): pink
          // and glowing while ON, dim while OFF.
          Container(
            margin: const EdgeInsets.only(right: 4),
            decoration: BoxDecoration(
              color: _liveSettings.alwaysOnLive
                  ? PinkTheme.pink.withOpacity(0.25)
                  : Colors.white.withOpacity(0.07),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _liveSettings.alwaysOnLive
                    ? PinkTheme.pink.withOpacity(0.6)
                    : Colors.white.withOpacity(0.14),
              ),
            ),
            child: IconButton(
              icon: Icon(
                Icons.workspace_premium_rounded,
                color: _liveSettings.alwaysOnLive
                    ? PinkTheme.lightPink
                    : Colors.white70,
                size: 20,
              ),
              tooltip: _liveSettings.alwaysOnLive
                  ? 'Always-on Live ON — tap to turn off'
                  : 'Always-on Live OFF — tap to turn on',
              onPressed: () async {
                _liveSettings.alwaysOnLive = !_liveSettings.alwaysOnLive;
                await _liveSettings.save();
                if (mounted) setState(() {});
                if (!_liveSettings.alwaysOnLive && _liveActive) {
                  await NativeAssistant.stopLiveForegroundService();
                }
              },
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
            ),
          ),
          Container(
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.07),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withOpacity(0.14)),
            ),
            child: IconButton(
              icon: const Icon(
                Icons.add_comment_outlined,
                color: Colors.white,
                size: 20,
              ),
              tooltip: 'New chat',
              onPressed: _isLoading ? null : _startNewChat,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
            ),
          ),
          // Settings Action
          IconButton(
            icon: const Icon(Icons.settings_rounded, color: Colors.white),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => SettingsScreen(
                    aiService: _aiService,
                    shizukuService: _actionHandler.shizuku,
                    screenAutomationService: _actionHandler.screenAutomation,
                    telegramService: _telegramService,
                  ),
                ),
              );
              await _actionHandler.shizuku.checkAvailability();
              // Phase 2: pick up voice/theme/live changes from Settings.
              await _reloadAllSettings();
            },
          ),
        ],
      ),
      drawer: _buildDrawer(context, isDark),
      body: Stack(
        children: [
          // Background mesh glows
          _buildBackgroundGlows(isDark),

          Positioned.fill(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 100, sigmaY: 100),
              child: Container(color: Colors.transparent),
            ),
          ),

          Column(
            children: [
              // Phase 5 item 10: scrolling down collapses the top
              // elements (profile card + Agent pill) smoothly; scrolling
              // back up brings them back.
              AnimatedSize(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeInOut,
                child: _headerCollapsed
                    ? const SizedBox.shrink()
                    : Column(
                        children: [
                          // Hero: avatar + live status + quick actions (Phase 1 item (b))
                          _buildHeroHeader(isDark),

                          // Glowing Agent pill + relay/live status (Phase 2)
                          _buildModeSelector(isDark),
                        ],
                      ),
              ),

              // Phase 3 compact live card — only while a live session is
              // active or connecting: small avatar, LIVE pill, live
              // voice + model, waveform, transcript lines, one-tap End.
              if (_liveActive || _liveConnecting) _buildLiveCard(isDark),

              // Centre stage: big avatar, user speech above, assistant
              // voice bubble below (Phase 2 design reference)
              _buildAvatarStage(isDark),

              // Browser preview — only while the agent works in it
              _buildBrowserPreviewCard(isDark),

              // Live task plan (Phase 1 item (g))
              if (_currentPlan != null && _isLoading)
                _buildPlanCard(isDark),

              // API key warning banner (dark glass, Phase 4 home).
              if (!_aiService.isConfigured)
                Container(
                  margin: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2A1B0A).withOpacity(0.85),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: Colors.orangeAccent.withOpacity(0.45),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        color: Colors.orange,
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'API not configured. Tap Settings to add details.',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => SettingsScreen(
                                aiService: _aiService,
                                shizukuService: _actionHandler.shizuku,
                                screenAutomationService:
                                    _actionHandler.screenAutomation,
                                telegramService: _telegramService,
                              ),
                            ),
                          );
                          if (mounted) setState(() {});
                        },
                        child: const Text(
                          'Configure',
                          style: TextStyle(color: Color(0xFFFB923C)),
                        ),
                      ),
                    ],
                  ),
                ),

              // Chat content area
              Expanded(
                child: _messages.isEmpty
                    ? _buildEmptyState(isDark)
                    : ListView.builder(
                        controller: _scrollController,
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        itemCount: _messages.length,
                        itemBuilder: (context, index) {
                          return MessageBubble(message: _messages[index]);
                        },
                      ),
              ),

              // Phase 5 item 4: slim "doing X…" progress card while an
              // action runs (thinking is already over by then).
              if (_actionInProgress)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: ActionStatusCard(label: _actionLabel),
                ),

              // Think loading indicator
              if (_isLoading)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.start,
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            PinkTheme.hotPink,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'Thinking...',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF9E9BAC),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: () {
                          _actionHandler.cancelTask();
                          setState(() {
                            _isLoading = false;
                          });
                        },
                        icon: const Icon(
                          Icons.stop_circle_rounded,
                          size: 16,
                          color: Colors.redAccent,
                        ),
                        label: const Text(
                          'Stop',
                          style: TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ],
                  ),
                ),

              // Custom Input bar
              _buildInputBar(isDark),
            ],
          ),
        ],
      ),
    );
  }

  /// Phase 3 — compact live-conversation card. Small cute avatar, LIVE
  /// status pill, the live voice + model actually in use, waveform,
  /// last transcript lines, one-tap disconnect. While this is up the
  /// ordinary mic/TTS controls are disabled (see [_toggleVoice]).
  Widget _buildLiveCard(bool isDark) {
    final model = _liveController?.activeModel ?? _liveSettings.model;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isDark
                ? [const Color(0xFF3A0F28), const Color(0xFF1B1533)]
                : [const Color(0xFFF3EFFF), const Color(0xFFEDE9FE)],
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: PinkTheme.pink.withOpacity(0.55),
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFEC4899).withOpacity(0.25),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          children: [
            Row(
              children: [
                LiveAssistantAvatar(
                  size: 44,
                  style: _avatarStyle,
                  accent: _avatarAccent,
                  customImagePath: _avatarCustomImage,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.redAccent,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: const BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  _liveConnecting
                                      ? 'CONNECTING'
                                      : 'LIVE',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            // Phase 3 fix: model id only here — the
                            // provider + model together truncated to
                            // "gem…" on narrow screens (RunCloud).
                            child: Text(
                              model,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? const Color(0xFFF9A8D4)
                                    : const Color(0xFF6D28D9),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Voice ${_liveSettings.voice} · ${_liveConnecting ? 'Connecting…' : _liveStatus}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                LiveWaveform(active: _liveActive),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _toggleLive,
                  icon: const Icon(Icons.call_end_rounded, size: 16),
                  label: const Text('End'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.redAccent,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 0,
                    ),
                    minimumSize: const Size(0, 36),
                  ),
                ),
              ],
            ),
            if (_liveLines.isNotEmpty || _livePartial.isNotEmpty) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _livePartial.isNotEmpty
                      ? _livePartial
                      : _liveLines.last,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Jarvis-style profile card (Phase 2 design reference):
  /// avatar + "Rakib Assistant — Always with you…" + Online pill,
  /// plus hands-free mic, Live voice and minimise-to-bubble buttons.
  /// Phase 4 home redesign — profile card from the reference picture:
  /// dark glass rounded card with a neon blue/purple border, small robot
  /// avatar left, "Rakib Assistant ✓", "● Online · Ready to help" in
  /// green, three icons right (live voice, mic, minimise) with dividers.
  Widget _buildHeroHeader(bool isDark) {
    final svc = AvatarStateService.instance;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(1.2),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFF472B6), Color(0xFFEC4899), Color(0xFFF472B6)],
          ),
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFEC4899).withOpacity(0.45),
              blurRadius: 18,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF1A0B18), Color(0xFF2A0F24)],
            ),
            borderRadius: BorderRadius.circular(21),
          ),
          child: Row(
            children: [
              // Small robot avatar in a ring, with a green online dot.
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0xFFEC4899).withOpacity(0.7),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFEC4899).withOpacity(0.4),
                          blurRadius: 10,
                        ),
                      ],
                    ),
                    child: _avatarCustomImage != null
                        ? LiveAssistantAvatar(
                            size: 42,
                            style: _avatarStyle,
                            accent: _avatarAccent,
                            customImagePath: _avatarCustomImage,
                          )
                        : const NeonRobotFace(size: 42),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Colors.green,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xFF1A0B18),
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Flexible(
                          child: Text(
                            'Rakib Assistant',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.verified_rounded,
                          size: 18,
                          color: Colors.blueAccent,
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const CircleAvatar(
                          radius: 4,
                          backgroundColor: Colors.green,
                        ),
                        const SizedBox(width: 5),
                        const Text(
                          'Online',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Colors.green,
                          ),
                        ),
                        const Text(
                          ' · ',
                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                        ValueListenableBuilder<String>(
                          valueListenable: svc.statusText,
                          builder: (_, status, __) => Flexible(
                            child: Text(
                              status.isEmpty
                                  ? 'Ready to help'
                                  : status,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF94A3B8),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              _heroIconButton(
                icon: _liveActive
                    ? Icons.graphic_eq_rounded
                    : Icons.record_voice_over_rounded,
                color: _liveActive ? Colors.redAccent : Colors.white,
                tooltip: _liveActive
                    ? 'Stop live voice'
                    : 'Start live voice (Gemini Live / provider in Settings)',
                onPressed: _toggleLive,
              ),
              Container(
                width: 1,
                height: 26,
                color: Colors.white.withOpacity(0.16),
                margin: const EdgeInsets.symmetric(horizontal: 2),
              ),
              _heroIconButton(
                icon: _voiceSettings.handsFree
                    ? Icons.mic_rounded
                    : Icons.mic_off_rounded,
                color: _voiceSettings.handsFree
                    ? const Color(0xFFF9A8D4)
                    : Colors.white,
                tooltip: _liveActive
                    ? 'Live is on — the live session handles the mic'
                    : _voiceSettings.handsFree
                    ? 'Hands-free ON — tap to mute'
                    : 'Hands-free OFF — tap to listen',
                onPressed: _liveActive ? () {} : _toggleVoice,
              ),
              Container(
                width: 1,
                height: 26,
                color: Colors.white.withOpacity(0.16),
                margin: const EdgeInsets.symmetric(horizontal: 2),
              ),
              _heroIconButton(
                icon: Icons.crop_square_rounded,
                color: Colors.white,
                tooltip: 'Minimise to floating bubble',
                onPressed: _minimiseToBubble,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Small 36dp icon button for the hero header — a default IconButton is
  /// 48dp and three of them plus the Online pill overflowed the card
  /// by 81px on a 411dp-wide phone (RunCloud screenshot 24).
  Widget _heroIconButton({
    required IconData icon,
    Color? color,
    String? tooltip,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      icon: Icon(icon, size: 20, color: color),
      tooltip: tooltip,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
    );
  }

  Widget _buildPlanCard(bool isDark) {
    final plan = _currentPlan!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.list_alt_rounded, size: 16),
                  const SizedBox(width: 6),
                  const Text(
                    'Task plan',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  Text(
                    '${(plan.progress * 100).round()}%',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: plan.progress,
                borderRadius: BorderRadius.circular(4),
              ),
              const SizedBox(height: 8),
              ...plan.steps.map(
                (s) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Icon(
                        s.status == PlanStepStatus.done
                            ? Icons.check_circle_rounded
                            : s.status == PlanStepStatus.failed
                            ? Icons.error_rounded
                            : s.status == PlanStepStatus.running
                            ? Icons.autorenew_rounded
                            : Icons.radio_button_unchecked_rounded,
                        size: 16,
                        color: s.status == PlanStepStatus.done
                            ? Colors.green
                            : s.status == PlanStepStatus.failed
                            ? Colors.redAccent
                            : null,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s.description,
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark
                                ? const Color(0xFFCBD5E1)
                                : const Color(0xFF475569),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDrawer(BuildContext context, bool isDark) {
    final drawerBg = isDark ? const Color(0xFF0B0F19) : const Color(0xFFF8FAFC);
    final textStyle = TextStyle(
      color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
      fontWeight: FontWeight.w600,
      fontSize: 13.5,
    );
    final headerStyle = TextStyle(
      color: isDark ? Colors.white : const Color(0xFF2A0F24),
      fontSize: 17,
      fontWeight: FontWeight.w900,
      letterSpacing: -0.5,
    );

    return Drawer(
      backgroundColor: drawerBg,
      child: Column(
        children: [
          // Drawer Header
          Container(
            padding: const EdgeInsets.only(
              top: 60,
              bottom: 20,
              left: 24,
              right: 24,
            ),
            alignment: Alignment.centerLeft,
            child: Row(
              children: [
                Icon(
                  Icons.smart_toy_rounded,
                  color: Theme.of(context).primaryColor,
                  size: 26,
                ),
                const SizedBox(width: 12),
                Text('Rakib Assistant', style: headerStyle),
              ],
            ),
          ),

          // New Chat Button
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Theme.of(
                      context,
                    ).colorScheme.primary.withOpacity(0.2),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () {
                    Navigator.pop(context); // Close drawer
                    _startNewChat();
                  },
                  borderRadius: BorderRadius.circular(16),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.add_comment_rounded,
                          color: Colors.white,
                          size: 16,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'New Chat',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 13.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          const Divider(indent: 16, endIndent: 16, height: 20),

          // Section CHAT HISTORY
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'CHAT HISTORY',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: Theme.of(context).primaryColor,
                  letterSpacing: 1.5,
                ),
              ),
            ),
          ),

          // Chat Sessions List
          Expanded(
            child: FutureBuilder<List<ChatSession>>(
              future: ChatHistoryService.loadSessions(),
              builder: (context, snapshot) {
                if (!snapshot.hasData || snapshot.data!.isEmpty) {
                  return Center(
                    child: Text(
                      'No recent chats',
                      style: TextStyle(
                        color: isDark ? Colors.grey[800] : Colors.grey[400],
                        fontSize: 12,
                      ),
                    ),
                  );
                }

                final sessions = snapshot.data!;
                return ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  itemCount: sessions.length,
                  itemBuilder: (context, index) {
                    final session = sessions[index];
                    final isCurrent = session.id == _sessionId;

                    return Container(
                      margin: const EdgeInsets.symmetric(
                        vertical: 2,
                        horizontal: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? Theme.of(
                                context,
                              ).colorScheme.primary.withOpacity(0.08)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        border: isCurrent
                            ? Border.all(
                                color: Theme.of(
                                  context,
                                ).colorScheme.primary.withOpacity(0.15),
                              )
                            : null,
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 0,
                        ),
                        dense: true,
                        leading: Icon(
                          Icons.chat_bubble_outline_rounded,
                          size: 15,
                          color: isCurrent
                              ? Theme.of(context).colorScheme.primary
                              : (isDark ? Colors.grey[600] : Colors.grey[500]),
                        ),
                        title: Text(
                          session.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textStyle.copyWith(
                            fontWeight: isCurrent
                                ? FontWeight.bold
                                : FontWeight.w500,
                            color: isCurrent
                                ? (isDark
                                      ? Colors.white
                                      : const Color(0xFF2A0F24))
                                : null,
                          ),
                        ),
                        trailing: IconButton(
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 16,
                            color: Colors.redAccent.withOpacity(0.7),
                          ),
                          onPressed: () async {
                            await ChatHistoryService.deleteSession(session.id);
                            if (isCurrent) {
                              _startNewChat();
                            }
                            (context as Element)
                                .markNeedsBuild(); // Re-trigger build refresh
                          },
                        ),
                        onTap: () {
                          Navigator.pop(context);
                          _loadChatSession(session);
                        },
                      ),
                    );
                  },
                );
              },
            ),
          ),

          const Divider(indent: 16, endIndent: 16, height: 20),

          // Section TASKS & SETTINGS
          ListTile(
            horizontalTitleGap: 8,
            leading: Icon(
              Icons.history_rounded,
              color: isDark ? Colors.grey[400] : Colors.grey[600],
              size: 20,
            ),
            title: Text('Task History', style: textStyle),
            onTap: () {
              Navigator.pop(context);
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const TaskHistoryScreen()),
              );
            },
          ),
          ListTile(
            horizontalTitleGap: 8,
            leading: Icon(
              Icons.settings_rounded,
              color: isDark ? Colors.grey[400] : Colors.grey[600],
              size: 20,
            ),
            title: Text('Settings', style: textStyle),
            onTap: () {
              Navigator.pop(context);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => SettingsScreen(
                    aiService: _aiService,
                    shizukuService: _actionHandler.shizuku,
                    screenAutomationService: _actionHandler.screenAutomation,
                    telegramService: _telegramService,
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  /// Phase 4 home redesign: deep black/purple sky with a seeded
  /// starfield and soft purple/blue nebula glows (reference picture).
  Widget _buildBackgroundGlows(bool isDark) {
    return const Positioned.fill(
      child: Stack(
        children: [
          // Starfield (fixed seed: stable sky, no flicker).
          NeonStarfield(),
          // Purple nebula, top.
          _NebulaGlow(
            top: -140,
            left: -60,
            size: 420,
            color: Color(0xFFEC4899),
            opacity: 0.28,
          ),
          // Blue nebula, bottom right.
          _NebulaGlow(
            bottom: 40,
            right: -110,
            size: 380,
            color: Color(0xFFDB2777),
            opacity: 0.22,
          ),
          // Violet glow behind the robot stage.
          _NebulaGlow(
            top: 240,
            left: 60,
            size: 300,
            color: Color(0xFFF472B6),
            opacity: 0.14,
          ),
        ],
      ),
    );
  }

  /// Glowing "Agent" pill (Phase 2 design reference). Agent-only home —
  /// the old Chat/Agent toggle is gone. The relay-mode indicator lives
  /// here so the mode is always visible.
  /// Phase 4 home redesign: the picture's pill has a ">" chevron and
  /// purple orbit rings around it.
  Widget _buildModeSelector(bool isDark) {
    return Column(
      children: [
        Center(
          child: SizedBox(
            width: 260,
            height: 74,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const OrbitRing(width: 250, height: 34, tilt: -0.16),
                const OrbitRing(
                  width: 220,
                  height: 26,
                  tilt: 0.14,
                  color: Color(0xFFFF2E93),
                ),
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFEC4899), Color(0xFFF472B6)],
                    ),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(
                      color: Colors.white.withOpacity(0.35),
                      width: 1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFEC4899).withOpacity(0.65),
                        blurRadius: 22,
                        spreadRadius: 2,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.smart_toy_outlined,
                        color: Colors.white,
                        size: 20,
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Agent',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 17,
                        ),
                      ),
                      SizedBox(width: 10),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_liveSettings.relayMode)
          Container(
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.amber.withOpacity(0.15),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.amber.withOpacity(0.4)),
            ),
            child: const Text(
              'Relay mode ON — the live model decides, the assistant executes',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
            ),
          ),
        // Phase 3: live status lives in the compact live card below
        // (_buildLiveCard) — no duplicate status line here.
      ],
    );
  }

  /// Centre stage (Phase 2 design reference): big animated avatar with
  /// floating app icons around it, the user's last speech ABOVE it and
  /// the assistant's voice bubble BELOW it.
  Widget _buildAvatarStage(bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      child: Column(
        children: [
          if (_lastUserSpeech.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF2A0F24)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: const Color(0xFFEC4899).withOpacity(0.25),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.person_rounded,
                      size: 16,
                      color: Color(0xFFEC4899),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'You: $_lastUserSpeech',
                        style: const TextStyle(fontSize: 13.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          SizedBox(
            height: 246,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Phase 5: animated pink shimmer behind the robot.
                const PinkShimmerGlow(size: 300),
                // Pink orbit rings around the robot (reference picture).
                const OrbitRing(width: 300, height: 64, tilt: -0.18),
                const OrbitRing(
                  width: 260,
                  height: 50,
                  tilt: 0.16,
                  color: Color(0xFFFF2E93),
                ),
                // Phase 4 home redesign: the neon robot from the picture
                // (custom-painted, waving, glowing "R", platform). A
                // custom user photo still wins if one is set.
                // Phase 4: gentle zero-gravity drift — the avatar bobs
                // softly so the home feels alive (visuals unchanged).
                // Phase 5 item 7: live-voice glow — pink while the USER
                // speaks, cyan while the ASSISTANT speaks; the transcript
                // shows below in the voice bubble.
                VoiceGlow(
                  size: 210,
                  speaker: _liveSpeaker,
                  active: _liveActive,
                  child: ZeroGravityFloat(
                    amplitude: 3,
                    duration: const Duration(milliseconds: 3600),
                    child: _avatarCustomImage != null
                        ? LiveAssistantAvatar(
                            size: 150,
                            style: _avatarStyle,
                            accent: _avatarAccent,
                            customImagePath: _avatarCustomImage,
                          )
                        : ValueListenableBuilder<AvatarState>(
                            valueListenable:
                                AvatarStateService.instance.state,
                            builder: (_, state, __) =>
                                NeonRobot(size: 152, state: state),
                          ),
                  ),
                ),
                Positioned(
                  left: 6,
                  top: 18,
                  child: ZeroGravityFloat(
                    amplitude: 4,
                    duration: const Duration(milliseconds: 3000),
                    phase: 0.7,
                    child: _floatingAppIcon(
                      Icons.public_rounded,
                      Colors.blueAccent,
                      'Browser',
                      () async {
                        await _browser.load();
                        if (mounted) {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const BrowserScreen(),
                            ),
                          );
                          await _browser.load();
                          if (mounted) setState(() {});
                        }
                      },
                    ),
                  ),
                ),
                Positioned(
                  right: 6,
                  top: 22,
                  child: ZeroGravityFloat(
                    amplitude: 4,
                    duration: const Duration(milliseconds: 3400),
                    phase: 1.9,
                    child: _floatingAppIcon(
                      Icons.play_arrow_rounded,
                      Colors.redAccent,
                      'YouTube',
                      () => _sendMessage('Open YouTube'),
                    ),
                  ),
                ),
                Positioned(
                  left: 18,
                  bottom: 14,
                  child: ZeroGravityFloat(
                    amplitude: 4,
                    duration: const Duration(milliseconds: 3800),
                    phase: 3.1,
                    child: _floatingAppIcon(
                      Icons.search_rounded,
                      Colors.indigoAccent,
                      'Search',
                      () => _sendMessage('Open Google in the browser'),
                    ),
                  ),
                ),
                Positioned(
                  right: 18,
                  bottom: 18,
                  child: ZeroGravityFloat(
                    amplitude: 4,
                    duration: const Duration(milliseconds: 3200),
                    phase: 4.4,
                    child: _floatingAppIcon(
                      Icons.contacts_rounded,
                      Colors.tealAccent,
                      'Contacts',
                      () => _sendMessage('Show my contacts'),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_lastAssistantSpeech.isNotEmpty || _livePartial.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 12,
              ),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isDark
                      ? [const Color(0xFF3A0F28), const Color(0xFF1B1533)]
                      : [const Color(0xFFF3EFFF), const Color(0xFFEDE9FE)],
                ),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: const Color(0xFFEC4899).withOpacity(0.45),
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFFEC4899).withOpacity(0.25),
                    blurRadius: 16,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.graphic_eq_rounded,
                    color: Color(0xFFF472B6),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _livePartial.isNotEmpty
                          ? _livePartial
                          : _lastAssistantSpeech,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Phase 4 home redesign: floating glass tiles from the reference
  /// picture — dark translucent glass, coloured neon border + glow.
  Widget _floatingAppIcon(
    IconData icon,
    Color color,
    String label,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.07),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withOpacity(0.65), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: color.withOpacity(0.35),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Icon(icon, color: color, size: 23),
      ),
    );
  }

  /// Web Browser Preview card — shown ONLY while the agent works in the
  /// browser (Phase 2 design reference). Hidden otherwise.
  Widget _buildBrowserPreviewCard(bool isDark) {
    return StreamBuilder<void>(
      stream: _browser.changes.stream,
      builder: (context, _) {
        if (!_browser.agentActive || _browser.activeTab == null) {
          return const SizedBox.shrink();
        }
        final tab = _browser.activeTab!;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
          child: GestureDetector(
            onTap: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const BrowserScreen()),
              );
              await _browser.load();
              if (mounted) setState(() {});
            },
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1A0B18)
                    : const Color(0xFFF8F7FF),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: const Color(0xFFEC4899).withOpacity(0.4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.public_rounded,
                        color: Color(0xFFEC4899),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'Web Browser Preview',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const Spacer(),
                      Text(
                        'Active Tab: ${_browser.activeIndex + 1}/${_browser.tabCount}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        tooltip: 'Hide preview (browser keeps running)',
                        onPressed: () async {
                          await _browser.setAgentActive(false);
                          if (mounted) setState(() {});
                        },
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF0F0C22)
                          : Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.lock_rounded,
                          size: 14,
                          color: Colors.green,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            tab.url,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _previewButton('Previous', Icons.arrow_back_rounded,
                          () async {
                        await _browser.previousTab();
                        if (mounted) setState(() {});
                      }),
                      const SizedBox(width: 6),
                      _previewButton('Next', Icons.arrow_forward_rounded,
                          () async {
                        await _browser.nextTab();
                        if (mounted) setState(() {});
                      }),
                      const SizedBox(width: 6),
                      _previewButton('New Tab', Icons.add_rounded, () async {
                        await _browser.newTab();
                        if (mounted) setState(() {});
                      }),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: () async {
                          await _browser.requestTakeover();
                          if (mounted) {
                            setState(() {});
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const BrowserScreen(),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.pan_tool_rounded, size: 16),
                        label: const Text('Take over'),
                      ),
                    ],
                  ),
                  if (_browser.agentStatus.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.green.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.check_circle_rounded,
                            size: 16,
                            color: Colors.green,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              _browser.agentStatus,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _previewButton(
    String label,
    IconData icon,
    VoidCallback onPressed,
  ) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 12)),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
        minimumSize: const Size(0, 34),
      ),
    );
  }

  /// Phase 4 home redesign — greeting + Suggestions card from the
  /// reference picture: "Hello, good afternoon." (time-of-day word in
  /// purple, from the actual clock), "How can I help you?" bold with
  /// "I help you?" in purple + swash underline, then a dark glass
  /// Suggestions card with a lightbulb, "See all →", and the two
  /// picture pills (YouTube / Call Mom). Tapping a pill runs it.
  Widget _buildEmptyState(bool isDark) {
    final word = neonTimeOfDayWord(DateTime.now());
    // Phase 5 item 10: suggestions are context-aware (time of day,
    // recent tasks, live state) and always include the picture's three
    // pills — YouTube cats, Call Mom, Fun with AI.
    final suggestions = smartSuggestions(
      now: DateTime.now(),
      recentTasks: _recentTasks,
      liveActive: _liveActive,
    );

    return SingleChildScrollView(
      controller: _scrollController,
      physics: const BouncingScrollPhysics(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
        child: Column(
          children: [
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Built as a Row so the time-of-day word can be
                  // purple while the rest stays white.
                  Row(
                    children: [
                      const Text(
                        'Hello, good ',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w300,
                          color: Colors.white,
                          letterSpacing: -1.2,
                          height: 1.1,
                        ),
                      ),
                      if (word.isNotEmpty)
                        ShaderMask(
                          shaderCallback: (bounds) =>
                              const LinearGradient(
                                colors: [
                                  Color(0xFFF9A8D4),
                                  Color(0xFFF472B6),
                                ],
                              ).createShader(bounds),
                          child: Text(
                            '$word.',
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w400,
                              color: Colors.white,
                              letterSpacing: -1.2,
                              height: 1.1,
                            ),
                          ),
                        )
                      else
                        const Text(
                          '.',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w300,
                            color: Colors.white,
                            letterSpacing: -1.2,
                            height: 1.1,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  RichText(
                    text: const TextSpan(
                      style: TextStyle(
                        fontSize: 25,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1.2,
                        height: 1.2,
                      ),
                      children: [
                        TextSpan(
                          text: 'How can ',
                          style: TextStyle(color: Colors.white),
                        ),
                        TextSpan(
                          text: 'I help you?',
                          style: TextStyle(color: Color(0xFFF9A8D4)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  const SwashUnderline(width: 150),
                ],
              ),
            ),
            const SizedBox(height: 20),
            // Suggestions card (dark glass).
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.05),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: const Color(0xFFEC4899).withOpacity(0.35),
                ),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.lightbulb_rounded,
                        color: Colors.amber,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'Suggestions',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () => setState(
                          () => _showAllSuggestions = !_showAllSuggestions,
                        ),
                        child: Row(
                          children: [
                            Text(
                              _showAllSuggestions ? 'Show less' : 'See all',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFF9A8D4),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              _showAllSuggestions
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.arrow_forward_rounded,
                              size: 16,
                              color: const Color(0xFFF9A8D4),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // The picture's three pills in one row. The YouTube
                  // pill gets double flex: its label ("Open YouTube and
                  // search for cats") needs ~128dp of text width to fit
                  // on two lines; at equal flex it wrapped to 5 lines
                  // and truncated (RunCloud rounds 1-2).
                  Row(
                    children: [
                      for (int i = 0; i < 3 && i < suggestions.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Expanded(
                          flex: i == 0 ? 2 : 1,
                          child: _suggestionPill(
                            icon: suggestions[i].icon,
                            iconColor: suggestions[i].color,
                            label: suggestions[i].label,
                            onTap: () =>
                                _sendMessage(suggestions[i].command),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (_showAllSuggestions && suggestions.length > 3) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: suggestions
                          .sublist(3)
                          .map(
                            (s) => _suggestionPill(
                              icon: s.icon,
                              iconColor: s.color,
                              label: s.label,
                              onTap: () => _sendMessage(s.command),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ],
              ),
            ),
            if (_recentTasks.isNotEmpty) ...[
              const SizedBox(height: 24),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'RECENT TASKS',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.5,
                    color: Color(0xFF94A3B8),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ..._recentTasks.map(
                (task) => InkWell(
                  onTap: () => _sendMessage(
                    (task['goal'] as String?) ?? '',
                  ),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Icon(
                          (task['status'] as String?) == 'Success'
                              ? Icons.check_circle_rounded
                              : Icons.history_rounded,
                          size: 18,
                          color: (task['status'] as String?) == 'Success'
                              ? Colors.green
                              : const Color(0xFF94A3B8),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            (task['goal'] as String?) ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// One dark-glass suggestion pill (picture style): icon + label.
  Widget _suggestionPill({
    required IconData icon,
    required Color iconColor,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.07),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withOpacity(0.12)),
        ),
        child: Row(
          children: [
            Icon(icon, color: iconColor, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                // Phase 5 fix (RunCloud round 2): the picture's "Open
                // YouTube and search for cats" label wraps to 4 lines
                // in a ~121dp pill ("Open" / "YouTube" / "and search
                // for" / "cats") — maxLines 3 still cut it to
                // "and sear…". The first-row YouTube pill now gets
                // double flex (~128dp of text width) so the label fits
                // on two lines; 3 lines covers the other pills.
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                  height: 1.2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Phase 4 home redesign — bottom bar from the reference picture:
  /// one dark glass rounded bar holding a big glowing purple mic
  /// button, the centre "Listening..." pill with a live waveform, and
  /// a glowing purple send button. Same behaviour as before (mic
  /// toggles hands-free, field types a command, send sends it).
  Widget _buildInputBar(bool isDark) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.06),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(
          color: const Color(0xFFEC4899).withOpacity(0.35),
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFEC4899).withOpacity(0.25),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          // Glowing purple mic button.
          Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: _isListening
                    ? [Colors.redAccent, const Color(0xFFDC2626)]
                    : [const Color(0xFFF472B6), const Color(0xFFEC4899)],
              ),
              boxShadow: [
                BoxShadow(
                  color: (_isListening
                          ? Colors.redAccent
                          : const Color(0xFFEC4899))
                      .withOpacity(0.55),
                  blurRadius: 16,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: IconButton(
              icon: Icon(
                _isListening ? Icons.mic_rounded : Icons.mic_none_rounded,
                color: Colors.white,
              ),
              // Phase 3: disabled while live — the live session owns
              // the mic. The tooltip says so instead of failing silently.
              onPressed: (_isLoading || _liveActive) ? null : _toggleVoice,
              tooltip: 'Hands-free voice',
            ),
          ),
          const SizedBox(width: 8),

          // Centre pill: type a command, or "Listening..." + waveform.
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.05),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.white.withOpacity(0.10)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      style: const TextStyle(
                        fontSize: 14,
                        color: Colors.white,
                      ),
                      decoration: InputDecoration(
                        hintText: _isListening
                            ? 'Listening...'
                            : 'Type a command...',
                        hintStyle: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF9E9BAC),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        border: InputBorder.none,
                      ),
                      textInputAction: TextInputAction.send,
                      onSubmitted: _isLoading
                          ? null
                          : (text) => _sendMessage(text),
                    ),
                  ),
                  if (_isListening)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: LiveWaveform(
                        active: true,
                        height: 20,
                        color: const Color(0xFF22D3EE),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),

          // Glowing purple send button.
          Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                colors: [Color(0xFFF472B6), Color(0xFFEC4899)],
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFEC4899).withOpacity(0.55),
                  blurRadius: 14,
                  spreadRadius: 1,
                ),
              ],
            ),
            child: IconButton(
              icon: const Icon(
                Icons.send_rounded,
                size: 18,
                color: Colors.white,
              ),
              onPressed: _isLoading
                  ? null
                  : () => _sendMessage(_textController.text),
              tooltip: 'Send',
            ),
          ),
        ],
      ),
    );
  }
}

/// Phase 4 home redesign: a soft radial colour glow positioned over the
/// dark home background (nebula blobs in the reference picture).
class _NebulaGlow extends StatelessWidget {
  final double? top;
  final double? left;
  final double? bottom;
  final double? right;
  final double size;
  final Color color;
  final double opacity;

  const _NebulaGlow({
    this.top,
    this.left,
    this.bottom,
    this.right,
    required this.size,
    required this.color,
    required this.opacity,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: top,
      left: left,
      bottom: bottom,
      right: right,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              color.withOpacity(opacity),
              color.withOpacity(0),
            ],
          ),
        ),
      ),
    );
  }
}

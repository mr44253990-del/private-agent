import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'package:flutter/material.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:android_intent_plus/android_intent.dart';
import 'package:android_intent_plus/flag.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'config/app_themes.dart';
import 'models/chat_message.dart';
import 'models/task_plan.dart';
import 'services/action_handler.dart';
import 'services/ai_service.dart';
import 'services/app_log.dart';
import 'services/avatar_state_service.dart';
import 'services/bubble_physics.dart';
import 'services/live_settings.dart';
import 'services/live_voice_controller.dart';
import 'services/notification_service.dart';
import 'services/task_executor.dart';
import 'services/screen_automation_service.dart';
import 'services/app_launcher_service.dart';
import 'services/shizuku_service.dart';
import 'services/chat_history_service.dart';
import 'services/voice_engine.dart';
import 'widgets/assistant_avatar.dart';
import 'widgets/live_waveform.dart';
import 'widgets/message_bubble.dart';
import 'widgets/neon_robot.dart';
import 'widgets/pink_theme.dart';

class OverlayApp extends StatefulWidget {
  const OverlayApp({super.key});

  @override
  State<OverlayApp> createState() => _OverlayAppState();
}

enum _OverlayMode { bubble, mini, full, live }

class _OverlayAppState extends State<OverlayApp> {
  _OverlayMode _mode = _OverlayMode.bubble;
  final TextEditingController _taskController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _isSent = false;
  bool _isListening = false;
  final List<ChatMessage> _messages = [];
  VoiceEngine? _voiceEngine;
  VoiceSettings _voiceSettings = VoiceSettings();
  String _currentStep = '';
  String _streamingSnippet = '';
  TaskPlan? _currentPlan;
  AvatarStyle _avatarStyle = AvatarStyle.robot;
  Color _avatarAccent = AppThemes.midnight.avatarAccent;
  String? _avatarCustomImage;

  // Phase 3 — tap-the-bubble auto-connects a live voice session and
  // shows a COMPACT live screen (never a huge panel first).
  late final ActionHandler _actionHandler;
  LiveSettings _liveSettings = LiveSettings();
  LiveVoiceController? _liveController;
  bool _liveActive = false;
  bool _liveConnecting = false;
  // Phase 5 item 7: who is speaking — same pink/cyan glow as Home.
  LiveSpeaker _liveSpeaker = LiveSpeaker.none;
  String _liveStatus = '';
  String _liveError = '';
  String _livePartial = '';
  final List<String> _liveLines = [];
  // Phase 4 notifications: the overlay isolate shows the same ongoing
  // live-session notification as Home (same id, so it replaces
  // Home's — one live notification, never two).
  final NotificationService _notificationService = NotificationService();

  late final AiService _aiService;
  late final ScreenAutomationService _screenService;
  late final AppLauncherService _appLauncher;
  late final ShizukuService _shizukuService;
  late final Future<void> _servicesReady;
  StreamSubscription<dynamic>? _overlaySubscription;
  TaskExecutor? _executor;
  Future<void> _overlayHistoryWrite = Future<void>.value();

  // Phase 4 — bubble drag physics: the native overlay drag (already
  // enabled) moves the window and snaps it to the nearest edge; this
  // side watches the position and, once a drag has settled, glides
  // the bubble to its half-hidden rest position. See _pollBubblePosition.
  Timer? _bubbleSettleTimer;
  bool _bubblePolling = false;
  bool _bubbleSettling = false;
  bool _bubbleHalfHidden = false;
  BubbleEdge? _bubbleHalfHiddenEdge;
  bool _bubbleMovedSinceShown = false;
  int _bubbleStableSamples = 0;
  double? _lastBubbleScreenX;
  DateTime? _lastBubbleSampleAt;
  double _lastBubbleVelocity = 0;

  @override
  void initState() {
    super.initState();
    _actionHandler = ActionHandler();
    _initVoice();

    _aiService = AiService();
    _screenService = ScreenAutomationService();
    _appLauncher = AppLauncherService();
    _shizukuService = ShizukuService();
    _servicesReady = _initializeServices();
    _overlaySubscription = FlutterOverlayWindow.overlayListener.listen(
      _handleMainAppEvent,
    );
    // Phase 4: watch the bubble position while it is shown so a drag
    // can settle into its half-hidden rest position (cheap 4 Hz poll,
    // bubble mode only — the tick is a no-op in every other mode).
    _bubbleSettleTimer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => unawaited(_pollBubblePosition()),
    );

    // Welcome message
    _messages.add(
      ChatMessage(
        role: 'assistant',
        content:
            'Hi! I am Rakib Assistant. Ask me to perform any task on your screen.',
      ),
    );
  }

  @override
  void dispose() {
    _bubbleSettleTimer?.cancel();
    _overlaySubscription?.cancel();
    _voiceEngine?.dispose();
    unawaited(_liveController?.stop());
    _taskController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _initVoice() async {
    try {
      _voiceSettings = await VoiceSettings.load();
      _liveSettings = await LiveSettings.load();
      _voiceEngine = VoiceEngine(_voiceSettings)
        ..onTranscript = (text) => _sendTask(text);
      final prefs = await SharedPreferences.getInstance();
      _avatarStyle = AvatarStyleLabel.fromId(prefs.getString('avatar_style'));
      final colorValue = prefs.getInt('avatar_color');
      if (colorValue != null) _avatarAccent = Color(colorValue);
      _avatarCustomImage = prefs.getString('avatar_custom_image_path');
      if (_voiceSettings.handsFree) {
        await _voiceEngine?.startHandsFree();
      }
      if (mounted) setState(() {});
    } catch (_) {
      // Overlay isolate: voice is best-effort; text input still works.
    }
  }

  void _handleMainAppEvent(dynamic event) {
    if (event is! String || !event.startsWith('OVERLAY_')) return;

    final separator = event.indexOf('|');
    final type = separator == -1 ? event : event.substring(0, separator);
    final message = separator == -1 ? '' : event.substring(separator + 1);

    if (type == 'OVERLAY_HISTORY') {
      try {
        final decoded = jsonDecode(utf8.decode(base64Decode(message))) as List;
        final history = decoded
            .map(
              (item) =>
                  ChatMessage.fromJson(Map<String, dynamic>.from(item as Map)),
            )
            .toList();
        if (!mounted) return;
        setState(() {
          _messages
            ..clear()
            ..addAll(history);
          _isSent = true;
          _scrollToBottom();
        });
      } catch (error) {
        log('Overlay history sync failed: $error');
      }
      return;
    }

    if (type == 'OVERLAY_RESET') {
      if (!mounted) return;
      setState(() {
        _mode = _OverlayMode.bubble;
        _isSent = false;
      });
      return;
    }

    if (message.isEmpty || !mounted) return;
    setState(() {
      _isSent = type != 'OVERLAY_TASK_FINISHED';
      _messages.add(ChatMessage(role: 'assistant', content: message));
      _scrollToBottom();
    });
  }

  Future<void> _initializeServices() async {
    // 1. Register the accessibility channel on this (overlay) engine.
    // The vendored plugin caches this engine under 'myCachedEngine', and
    // BackgroundEngineReceiver registers the channel on it — but only once
    // the plugin has attached in the main app, so retry a few times and
    // verify with a ping before trusting the bridge.
    for (var attempt = 0; attempt < 3; attempt++) {
      const intent = AndroidIntent(
        action: 'com.orailnoor.privateagent.REGISTER_BACKGROUND_CHANNELS',
        package: 'com.orailnoor.privateagent',
      );
      try {
        await intent.sendBroadcast();
      } catch (e) {
        log('Broadcast error: $e');
      }
      await Future.delayed(const Duration(milliseconds: 300));
      if (await _screenService.waitUntilReady()) break;
      if (attempt == 2) {
        AppLog.info(
          'Overlay',
          'Background accessibility bridge did not answer after retries',
        );
      }
    }

    // 3. Initialize AI Service settings
    await _aiService.init();

    // 4. Safely query Shizuku without locking startup
    try {
      await _shizukuService.checkAvailability();
    } catch (e) {
      log("Shizuku check error: $e");
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _persistOverlayMessage(ChatMessage message) {
    _overlayHistoryWrite = _overlayHistoryWrite
        .then((_) => ChatHistoryService.appendOverlayMessage(message.toJson()))
        .catchError((Object error) {
          log('Overlay history handoff failed: $error');
        });
  }

  /// Overlay mic is the same hands-free VoiceEngine as Home (K-12):
  /// one voice path, continuous listening, auto-send on silence.
  Future<void> _toggleListening() async {
    final engine = _voiceEngine;
    if (engine == null) return;
    if (engine.isHandsFree) {
      await engine.stopHandsFree();
      setState(() => _isListening = false);
    } else {
      setState(() => _isListening = true);
      await engine.startHandsFree();
    }
  }

  // ------------------------------------------------------------------
  // Phase 3 — bubble tap = auto-connect to Live (compact live screen).
  // ------------------------------------------------------------------

  /// Tap on the floating bubble: if a live session is already running,
  /// show its compact screen; otherwise auto-connect to the configured
  /// live provider — no big panel first. If Live is not configured, a
  /// small clear message with a shortcut to Settings appears instead
  /// of a fake connection or a huge panel.
  Future<void> _onBubbleTap() async {
    // Phase 4: a half-hidden bubble's visible sliver is a "come back"
    // handle — the first tap restores it fully on-screen instead of
    // starting Live (a tap on a sliver is almost never meant as Live).
    if (_bubbleHalfHidden) {
      await _restoreBubbleFromHalfHide();
      return;
    }
    // A task is running in the background: show its progress (mini
    // panel) instead of starting Live — that is what the user tapped
    // to see.
    if (_isSent || _currentStep.isNotEmpty) {
      await _showMini();
      return;
    }
    if (_liveActive) {
      await _showLiveScreen();
      return;
    }
    if (_liveConnecting) {
      await _showLiveScreen();
      return;
    }
    _liveSettings = await LiveSettings.load();
    if (!await _liveSettings.isConfigured) {
      setState(() {
        _liveError = 'Live is not set up yet.';
        _liveStatus = '';
      });
      await _showLiveScreen();
      return;
    }
    await _showLiveScreen();
    await _startLive();
  }

  Future<void> _showMini() async {
    _bubbleHalfHidden = false;
    _bubbleHalfHiddenEdge = null;
    _savedBubblePosition = await FlutterOverlayWindow.getOverlayPosition();
    final initialPosition = OverlayPosition(
      10,
      _savedBubblePosition?.y ?? 300,
    );
    await FlutterOverlayWindow.moveOverlay(initialPosition);
    await FlutterOverlayWindow.resizeOverlay(300, 148, false);
    if (mounted) setState(() => _mode = _OverlayMode.mini);
  }

  Future<void> _showLiveScreen() async {
    _bubbleHalfHidden = false;
    _bubbleHalfHiddenEdge = null;
    _savedBubblePosition = await FlutterOverlayWindow.getOverlayPosition();
    final initialPosition = OverlayPosition(
      10,
      _savedBubblePosition?.y ?? 300,
    );
    await FlutterOverlayWindow.moveOverlay(initialPosition);
    await FlutterOverlayWindow.resizeOverlay(320, 196, false);
    if (mounted) setState(() => _mode = _OverlayMode.live);
  }

  Future<void> _startLive() async {
    final controller = LiveVoiceController(
      settings: _liveSettings,
      actionHandler: _actionHandler,
      aiService: _aiService,
    );
    controller.onTranscript = (text, isFinal, isUser) {
      if (!mounted) return;
      _liveSpeaker = isUser ? LiveSpeaker.user : LiveSpeaker.assistant;
      setState(() {
        if (isUser) {
          if (isFinal && text.isNotEmpty) _pushLiveLine('You: $text');
        } else {
          _livePartial = isFinal ? '' : text;
          if (isFinal && text.isNotEmpty) _pushLiveLine(text);
        }
      });
    };
    controller.onStatus = (m) {
      if (!mounted) return;
      setState(() {
        _liveStatus = m;
        if (m.contains('disconnected') && _liveActive) {
          _liveActive = false;
          _liveError = 'Live disconnected. Tap Retry to reconnect.';
        }
      });
      // Phase 4 notifications: keep the live notification's status
      // in step (no-op while not yet live).
      if (_liveActive) {
        unawaited(
          _notificationService.showLiveSessionNotification(
            model: controller.activeModel ?? _liveSettings.model,
            status: m,
          ),
        );
      }
    };
    controller.onError = (m) {
      if (!mounted) return;
      setState(() {
        _liveError = m;
        _liveConnecting = false;
      });
    };
    _liveController = controller;
    setState(() {
      _liveConnecting = true;
      _liveError = '';
      _liveStatus = 'Connecting…';
      _liveLines.clear();
      _livePartial = '';
    });
    try {
      await controller.start();
      if (mounted) {
        setState(() {
          _liveActive = true;
          _liveConnecting = false;
          _liveError = '';
        });
        // Phase 4 notifications: ongoing live-session notification
        // (model + status, End button). The End action routes back
        // here through the service's static callback.
        NotificationService.onEndLiveRequested = () {
          if (mounted) unawaited(_endLiveToBubble());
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
          _liveError = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _stopLive() async {
    await _liveController?.stop();
    _liveController = null;
    // Phase 4 notifications: the live-session notification ends with
    // the session.
    await _notificationService.cancelLiveSessionNotification();
    NotificationService.onEndLiveRequested = null;
    if (mounted) {
      setState(() {
        _liveActive = false;
        _liveConnecting = false;
        _liveStatus = 'Live stopped.';
        _livePartial = '';
        _liveSpeaker = LiveSpeaker.none;
      });
    }
  }

  /// End the live session and go back to the slim bubble.
  Future<void> _endLiveToBubble() async {
    await _stopLive();
    await _minimiseToBubble();
  }

  void _pushLiveLine(String line) {
    _liveLines.add(line);
    if (_liveLines.length > 3) _liveLines.removeAt(0);
  }

  Future<void> _sendTask(String task) async {
    if (task.trim().isEmpty || _isSent) return;

    final userTask = task.trim();
    final userMessage = ChatMessage(role: 'user', content: userTask);
    setState(() {
      _isSent = true;
      _messages.add(userMessage);
      _scrollToBottom();
    });
    _persistOverlayMessage(userMessage);

    _taskController.clear(); // Clear immediately for responsive UX feedback

    await _servicesReady;
    if (!await _screenService.waitUntilReady()) {
      if (mounted) {
        final errorMessage = ChatMessage(
          role: 'assistant',
          content:
              'The background accessibility bridge did not respond. '
              'Close and reopen the floating overlay, then try again.',
        );
        setState(() {
          _isSent = false;
          _messages.add(errorMessage);
          _scrollToBottom();
        });
        _persistOverlayMessage(errorMessage);
      }
      return;
    }

    try {
      // Execute the task directly in the overlay isolate!
      _executor = TaskExecutor(
        aiService: _aiService,
        screenService: _screenService,
        appLauncher: _appLauncher,
        shizukuService: _shizukuService,
        onPlanUpdate: (plan) {
          if (mounted) setState(() => _currentPlan = plan);
        },
        onProgress: (msg) {
          AppLog.info('Overlay', 'Task progress', msg);
          if (mounted) {
            final progressMessage = ChatMessage(
              role: 'assistant',
              content: msg,
            );
            setState(() {
              _currentStep = msg;
              _streamingSnippet = msg;
              _messages.add(progressMessage);
              _scrollToBottom();
            });
            _persistOverlayMessage(progressMessage);
          }
        },
      );

      _executor!
          .executeTask(userTask)
          .then((res) {
            log("Overlay Task Finished");
            if (mounted) {
              final resultMessage = ChatMessage(
                role: 'assistant',
                content: res,
              );
              setState(() {
                _isSent = false;
                _messages.add(resultMessage);
                _scrollToBottom();
              });
              _persistOverlayMessage(resultMessage);
            }
          })
          .catchError((e) {
            log("Overlay Task Error: $e");
            if (mounted) {
              final errorMessage = ChatMessage(
                role: 'assistant',
                content: 'I could not complete that task. Please try again.',
              );
              setState(() {
                _isSent = false;
                _messages.add(errorMessage);
                _scrollToBottom();
              });
              _persistOverlayMessage(errorMessage);
            }
          });
    } catch (e) {
      log("Overlay Task Execution Exception: $e");
      if (mounted) {
        final errorMessage = ChatMessage(
          role: 'assistant',
          content: 'I could not complete that task. Please try again.',
        );
        setState(() {
          _isSent = false;
          _messages.add(errorMessage);
          _scrollToBottom();
        });
        _persistOverlayMessage(errorMessage);
      }
    }
  }

  OverlayPosition? _savedBubblePosition;

  /// Bubble (56x56 slim glass avatar) -> mini panel (300x148) ->
  /// full panel (300x360) -> bubble. (Phase 1 item (f).)
  /// Phase 3: tapping the bubble itself no longer opens the mini
  /// panel — it auto-connects Live (see [_onBubbleTap]). This cycle is
  /// for the mini/full panels' own buttons.
  Future<void> _toggleExpanded() async {
    if (_mode == _OverlayMode.bubble) {
      // Reached only from a non-tap path — keep the tap behaviour.
      await _onBubbleTap();
      return;
    }
    if (_mode == _OverlayMode.live) {
      // Leave the live session running, back to the slim bubble.
      await _minimiseToBubble();
      return;
    }
    if (_mode == _OverlayMode.mini) {
      await FlutterOverlayWindow.resizeOverlay(300, 360, false);
      setState(() {
        _mode = _OverlayMode.full;
        _scrollToBottom();
      });
    } else {
      await _minimiseToBubble();
    }
  }

  Future<void> _minimiseToBubble() async {
    // Phase 4: bubble is 56x56 (was 64x64 in Phase 3).
    await FlutterOverlayWindow.resizeOverlay(56, 56, true);
    if (_savedBubblePosition != null) {
      await FlutterOverlayWindow.moveOverlay(_savedBubblePosition!);
    }
    // Fully visible again — a drag must happen before it half-hides.
    _bubbleHalfHidden = false;
    _bubbleHalfHiddenEdge = null;
    _bubbleMovedSinceShown = false;
    _bubbleStableSamples = 0;
    _lastBubbleScreenX = null;
    setState(() => _mode = _OverlayMode.bubble);
  }

  // ------------------------------------------------------------------
  // Phase 4 — bubble drag physics: settle + half-hide + tap-to-restore.
  //
  // The native overlay drag (enableDrag, positionGravity auto) already
  // moves the window with the finger and snaps it to the nearest edge
  // on release; Dart gets no drag-end callback, so this side samples
  // the window position at 4 Hz while the bubble is shown. When the
  // position has been stable for two samples AND the bubble actually
  // moved since it was shown (a fresh bubble must stay fully visible
  // until the user drags it), the last measured release velocity is
  // used for a short momentum glide, then the bubble animates to its
  // half-hidden rest position (only a 16 dp sliver visible). While a
  // live session is running or connecting the bubble stays put — the
  // status dot must stay visible. Tapping the sliver restores it
  // (see _onBubbleTap); the physics itself is pure Dart in
  // lib/services/bubble_physics.dart and unit-tested.
  // ------------------------------------------------------------------

  Future<void> _pollBubblePosition() async {
    if (_bubblePolling || _bubbleSettling) return;
    if (!mounted || _mode != _OverlayMode.bubble) return;
    if (_bubbleHalfHidden || _liveActive || _liveConnecting) return;
    _bubblePolling = true;
    try {
      final pos = await FlutterOverlayWindow.getOverlayPosition();
      final screen = await FlutterOverlayWindow.getScreenSize();
      if (screen == null || !mounted || _mode != _OverlayMode.bubble) {
        return;
      }
      final screenX = BubblePhysics.screenXFromLayoutX(pos.x, screen.width);
      final now = DateTime.now();
      if (_lastBubbleScreenX != null && _lastBubbleSampleAt != null) {
        final dt = now.difference(_lastBubbleSampleAt!).inMilliseconds / 1000;
        final dx = screenX - _lastBubbleScreenX!;
        if (dt > 0) _lastBubbleVelocity = dx / dt;
        if (dx.abs() > 4) {
          _bubbleMovedSinceShown = true;
          _bubbleStableSamples = 0;
        } else if (_bubbleMovedSinceShown) {
          _bubbleStableSamples++;
          if (_bubbleStableSamples >= 2) {
            _bubbleStableSamples = 0;
            _bubbleMovedSinceShown = false;
            await _settleBubble(screenX, pos.y, screen.width);
          }
        }
      }
      _lastBubbleScreenX = screenX;
      _lastBubbleSampleAt = now;
    } catch (_) {
      // Overlay isolate, best-effort: a failed sample just skips a tick.
    } finally {
      _bubblePolling = false;
    }
  }

  /// Glide with the release momentum, then animate to half-hidden.
  Future<void> _settleBubble(
    double screenX,
    double y,
    double screenWidth,
  ) async {
    if (!mounted || _mode != _OverlayMode.bubble || _bubbleHalfHidden) return;
    _bubbleSettling = true;
    try {
      final pos = await FlutterOverlayWindow.getOverlayPosition();
      final targetLayoutX = BubblePhysics.settleLayoutX(
        screenX: screenX,
        velocityDpPerSec: _lastBubbleVelocity.abs() >=
                BubblePhysics.flingMinVelocity
            ? _lastBubbleVelocity
            : 0,
        screenWidth: screenWidth,
      );
      if ((pos.x - targetLayoutX).abs() < 2) {
        _bubbleHalfHidden = true;
        _bubbleHalfHiddenEdge =
            BubblePhysics.nearestEdge(
              screenX + BubblePhysics.bubbleSize / 2,
              screenWidth,
            );
        if (mounted) setState(() {});
        return;
      }
      await _animateBubbleLayoutX(pos.x, targetLayoutX, y);
      if (!mounted || _mode != _OverlayMode.bubble) return;
      _bubbleHalfHidden = true;
      _bubbleHalfHiddenEdge = BubblePhysics.nearestEdge(
        BubblePhysics.screenXFromLayoutX(targetLayoutX, screenWidth) +
            BubblePhysics.bubbleSize / 2,
        screenWidth,
      );
      setState(() {});
    } catch (_) {
      // Best-effort: the bubble simply stays where the native snap
      // left it (fully visible at the edge).
    } finally {
      _bubbleSettling = false;
    }
  }

  /// Bring a half-hidden bubble fully back on-screen (same edge).
  Future<void> _restoreBubbleFromHalfHide() async {
    if (!_bubbleHalfHidden) return;
    _bubbleSettling = true;
    try {
      final pos = await FlutterOverlayWindow.getOverlayPosition();
      final screen = await FlutterOverlayWindow.getScreenSize();
      if (screen == null) return;
      final screenX = BubblePhysics.screenXFromLayoutX(pos.x, screen.width);
      final edge = BubblePhysics.nearestEdge(
        screenX + BubblePhysics.bubbleSize / 2,
        screen.width,
      );
      final targetLayoutX = BubblePhysics.layoutXFromScreenX(
        BubblePhysics.edgeScreenX(edge, screen.width),
        screen.width,
      );
      await _animateBubbleLayoutX(pos.x, targetLayoutX, pos.y);
      if (mounted) {
        setState(() {
          _bubbleHalfHidden = false;
          _bubbleHalfHiddenEdge = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _bubbleHalfHidden = false;
          _bubbleHalfHiddenEdge = null;
        });
      }
    } finally {
      _bubbleSettling = false;
    }
  }

  /// Smooth ~300 ms stepped move of the overlay window (ease-out).
  Future<void> _animateBubbleLayoutX(
    double fromX,
    double toX,
    double y,
  ) async {
    const steps = 12;
    for (var i = 1; i <= steps; i++) {
      if (!mounted || _mode != _OverlayMode.bubble) return;
      final t = i / steps;
      final eased = 1 - (1 - t) * (1 - t);
      final x = fromX + (toX - fromX) * eased;
      try {
        await FlutterOverlayWindow.moveOverlay(OverlayPosition(x, y));
      } catch (_) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }

  Future<void> _openMainApp() async {
    if (mounted) {
      setState(() {
        _mode = _OverlayMode.bubble;
        _isSent = false;
      });
    }
    await _overlayHistoryWrite;
    const intent = AndroidIntent(
      action: 'android.intent.action.MAIN',
      category: 'android.intent.category.LAUNCHER',
      package: 'com.orailnoor.privateagent',
      componentName: 'com.orailnoor.privateagent.MainActivity',
      flags: <int>[
        Flag.FLAG_ACTIVITY_NEW_TASK,
        Flag.FLAG_ACTIVITY_REORDER_TO_FRONT,
      ],
    );
    await intent.launch();
    await FlutterOverlayWindow.closeOverlay();
  }

  Widget _miniGlassButton({
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.10),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withOpacity(0.18)),
        ),
        child: Icon(icon, color: color, size: 18),
      ),
    );
  }

  /// Phase 3 — COMPACT live-conversation screen (320x196): small cute
  /// avatar, LIVE pill + provider/model, waveform, last transcript
  /// lines, mic note + End button. If Live is not configured, a small
  /// clear message with a shortcut to Settings — never a fake
  /// connection, never a huge panel. Chat button opens the mini panel
  /// (the live session keeps running behind the bubble).
  Widget _buildLiveScreen() {
    final model = _liveController?.activeModel ?? _liveSettings.model;
    final notConfigured = _liveError == 'Live is not set up yet.';
    return Container(
      width: 320,
      height: 196,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xF22A1B52), Color(0xF21B1533)],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: const Color(0xFF7C3AED).withOpacity(0.55),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF7C3AED).withOpacity(0.35),
            blurRadius: 16,
            spreadRadius: 1,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Phase 5 item 7: same voice glow as Home, even minimised.
              VoiceGlow(
                size: 58,
                speaker: _liveSpeaker,
                active: _liveActive,
                child: LiveAssistantAvatar(
                  size: 46,
                  style: _avatarStyle,
                  accent: _avatarAccent,
                  customImagePath: _avatarCustomImage,
                ),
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
                            color: _liveActive
                                ? Colors.redAccent
                                : Colors.orange,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            _liveActive
                                ? 'LIVE'
                                : _liveConnecting
                                ? 'CONNECTING'
                                : 'NOT LIVE',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          // Phase 3 fix: model id only — provider +
                          // model together truncated to "gem…" (RunCloud).
                          child: Text(
                            model,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFC4B5FD),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _liveConnecting
                          ? 'Connecting…'
                          : _liveActive
                          ? 'Speak now — I am listening'
                          : _liveStatus.isEmpty
                          ? 'Tap Retry to connect'
                          : _liveStatus,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              LiveWaveform(active: _liveActive),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: notConfigured
                ? const Text(
                    'Live voice is not set up yet — add an API key in Settings > Voice & Live first.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: Colors.white),
                  )
                : _liveError.isNotEmpty && !_liveActive
                ? Text(
                    _liveError,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFFFCA5A5),
                    ),
                  )
                : Text(
                    _livePartial.isNotEmpty
                        ? _livePartial
                        : _liveLines.isNotEmpty
                        ? _liveLines.last
                        : 'Say something…',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
          ),
          Row(
            children: [
              if (notConfigured)
                _liveButton(
                  label: 'Open Settings',
                  icon: Icons.settings_rounded,
                  color: const Color(0xFFEC4899),
                  onTap: _openMainApp,
                )
              else if (!_liveActive && _liveError.isNotEmpty)
                _liveButton(
                  label: 'Retry',
                  icon: Icons.refresh_rounded,
                  color: const Color(0xFFEC4899),
                  onTap: () async {
                    setState(() => _liveError = '');
                    await _startLive();
                  },
                )
              else if (_liveActive)
                _liveButton(
                  label: 'End',
                  icon: Icons.call_end_rounded,
                  color: Colors.redAccent,
                  onTap: _endLiveToBubble,
                ),
              const SizedBox(width: 8),
              _liveButton(
                label: 'Chat',
                icon: Icons.chat_bubble_outline_rounded,
                color: const Color(0xFF4C3A8C),
                onTap: _showMini,
              ),
              const Spacer(),
              GestureDetector(
                // Minimise keeps a running live session alive behind
                // the bubble (green dot) — tap the bubble to return.
                onTap: _minimiseToBubble,
                child: Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.10),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withOpacity(0.18),
                    ),
                  ),
                  child: const Icon(
                    Icons.remove,
                    color: Colors.white70,
                    size: 16,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _liveButton({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: Colors.white),
            const SizedBox(width: 5),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Center(child: _buildContent()),
    );
  }

  Widget _buildContent() {
    if (_mode == _OverlayMode.bubble) {
      // Phase 3 — slim glassy bubble: dark translucent purple, thin
      // glowing border, the slim robot inside (not a plain fat circle).
      // Phase 4: 56x56 (was 64x64) — same style, just a bit smaller
      // and prettier. A green dot means a live session is running
      // behind it; red means it is connecting. When half-hidden after
      // a drag, a small chevron on the visible sliver invites a tap
      // to bring the bubble back.
      // Phase 4 (home redesign): the bubble is the same neon robot
      // face from the reference picture — small robot face in a
      // glassy dark tile with a purple glow border. A custom user
      // photo still wins if one is set.
      return GestureDetector(
        onTap: _onBubbleTap,
        child: SizedBox.expand(
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xE61A1030), Color(0xE60D0724)],
                  ),
                  border: Border.all(
                    color: const Color(0xFFA855F7).withOpacity(0.8),
                    width: 1.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFA855F7).withOpacity(0.55),
                      blurRadius: 14,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(4),
                child: _avatarCustomImage != null
                    ? LiveAssistantAvatar(
                        size: 48,
                        style: _avatarStyle,
                        accent: _avatarAccent,
                        customImagePath: _avatarCustomImage,
                      )
                    : const NeonRobotFace(size: 48),
              ),
              if (_bubbleHalfHidden)
                Positioned(
                  right: _bubbleHalfHiddenEdge == BubbleEdge.left ? 2 : null,
                  left: _bubbleHalfHiddenEdge == BubbleEdge.right ? 2 : null,
                  child: Icon(
                    _bubbleHalfHiddenEdge == BubbleEdge.left
                        ? Icons.chevron_right_rounded
                        : Icons.chevron_left_rounded,
                    color: Colors.white70,
                    size: 14,
                  ),
                ),
              if (_liveActive || _liveConnecting)
                Positioned(
                  right: 3,
                  top: 3,
                  child: Container(
                    width: 11,
                    height: 11,
                    decoration: BoxDecoration(
                      color: _liveActive ? Colors.green : Colors.redAccent,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    if (_mode == _OverlayMode.live) {
      return _buildLiveScreen();
    }

    if (_mode == _OverlayMode.mini) {
      // Phase 3 mini panel: dark glass, slim avatar, tidier type.
      final plan = _currentPlan;
      return GestureDetector(
        onTap: _toggleExpanded,
        child: Container(
          width: 300,
          height: 148,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xF22A1B52), Color(0xF21B1533)],
            ),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: const Color(0xFF7C3AED).withOpacity(0.55),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF7C3AED).withOpacity(0.35),
                blurRadius: 16,
                spreadRadius: 1,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              // Phase 5 item 7: same voice glow as Home, even minimised.
              VoiceGlow(
                size: 58,
                speaker: _liveSpeaker,
                active: _liveActive,
                child: LiveAssistantAvatar(
                  size: 46,
                  style: _avatarStyle,
                  accent: _avatarAccent,
                  customImagePath: _avatarCustomImage,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _currentStep.isEmpty
                          ? 'Rakib Assistant'
                          : _currentStep,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    if (_streamingSnippet.isNotEmpty &&
                        _streamingSnippet != _currentStep)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          _streamingSnippet,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFFC4B5FD),
                          ),
                        ),
                      ),
                    if (plan != null) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: plan.progress,
                          backgroundColor: Colors.white.withOpacity(0.15),
                          color: const Color(0xFFA855F7),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _miniGlassButton(
                    icon: _isListening ? Icons.mic : Icons.mic_none,
                    color: _isListening ? Colors.redAccent : Colors.white,
                    onTap: _toggleListening,
                  ),
                  const SizedBox(height: 8),
                  _miniGlassButton(
                    icon: Icons.remove,
                    color: Colors.white70,
                    onTap: _minimiseToBubble,
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    // Full Chat Interface Panel — Phase 3: dark purple glass, like the
    // rest of the overlay, instead of the old white panel.
    return OverflowBox(
      minWidth: 300,
      maxWidth: 300,
      minHeight: 360,
      maxHeight: 360,
      alignment: Alignment.center,
      child: Container(
        width: 300,
        height: 360,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xF22A1B52), Color(0xF21B1533)],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: const Color(0xFF7C3AED).withOpacity(0.55),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF7C3AED).withOpacity(0.35),
              blurRadius: 16,
              spreadRadius: 1,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          children: [
            // Header Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: const BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: Color(0xFF3B2D6B), width: 1),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      AssistantAvatar(
                        state: AvatarState.idle,
                        size: 22,
                        style: _avatarStyle,
                        accent: _avatarAccent,
                        customImagePath: _avatarCustomImage,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'Rakib Assistant',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Semantics(
                        button: true,
                        label: 'Open Rakib Assistant',
                        child: GestureDetector(
                          onTap: () => unawaited(_openMainApp()),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: Icon(
                              Icons.open_in_new_rounded,
                              color: Colors.white70,
                              size: 18,
                            ),
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: _toggleExpanded,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.10),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.remove,
                            color: Colors.white70,
                            size: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Message Log List
            Expanded(
              child: Container(
                color: Colors.transparent,
                child: ListView.builder(
                  controller: _scrollController,
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _messages.length,
                  itemBuilder: (context, index) =>
                      MessageBubble(message: _messages[index]),
                ),
              ),
            ),

            // Input Controller Area
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: const BoxDecoration(
                color: Colors.transparent,
                border: Border(
                  top: BorderSide(color: Color(0xFF3B2D6B), width: 1),
                ),
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(24),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: Colors.white.withOpacity(0.15),
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _taskController,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.white,
                              ),
                              decoration: const InputDecoration(
                                hintText: 'Type a command...',
                                hintStyle: TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xFF94A3B8),
                                ),
                                border: InputBorder.none,
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  vertical: 6,
                                ),
                              ),
                              onSubmitted: (val) => _sendTask(val),
                            ),
                          ),
                          if (!_isSent)
                            GestureDetector(
                              onTap: _toggleListening,
                              child: Icon(
                                _isListening ? Icons.mic : Icons.mic_none,
                                color: _isListening
                                    ? Colors.red
                                    : Theme.of(context).colorScheme.primary,
                                size: 16,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _isSent
                      ? const SizedBox(
                          width: 28,
                          height: 28,
                          child: Padding(
                            padding: EdgeInsets.all(6),
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                        )
                      : GestureDetector(
                          onTap: () => _sendTask(_taskController.text),
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: const BoxDecoration(
                              color: Color(0xFF4F46E5),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.send_rounded,
                              color: Colors.white,
                              size: 14,
                            ),
                          ),
                        ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

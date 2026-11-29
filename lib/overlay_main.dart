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
import 'services/ai_service.dart';
import 'services/app_log.dart';
import 'services/avatar_state_service.dart';
import 'services/task_executor.dart';
import 'services/screen_automation_service.dart';
import 'services/app_launcher_service.dart';
import 'services/shizuku_service.dart';
import 'services/chat_history_service.dart';
import 'services/voice_engine.dart';
import 'widgets/assistant_avatar.dart';
import 'widgets/message_bubble.dart';

class OverlayApp extends StatefulWidget {
  const OverlayApp({super.key});

  @override
  State<OverlayApp> createState() => _OverlayAppState();
}

enum _OverlayMode { bubble, mini, full }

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
  AvatarStyle _avatarStyle = AvatarStyle.classic;
  Color _avatarAccent = AppThemes.midnight.avatarAccent;
  String? _avatarCustomImage;

  late final AiService _aiService;
  late final ScreenAutomationService _screenService;
  late final AppLauncherService _appLauncher;
  late final ShizukuService _shizukuService;
  late final Future<void> _servicesReady;
  StreamSubscription<dynamic>? _overlaySubscription;
  TaskExecutor? _executor;
  Future<void> _overlayHistoryWrite = Future<void>.value();

  @override
  void initState() {
    super.initState();
    _initVoice();

    _aiService = AiService();
    _screenService = ScreenAutomationService();
    _appLauncher = AppLauncherService();
    _shizukuService = ShizukuService();
    _servicesReady = _initializeServices();
    _overlaySubscription = FlutterOverlayWindow.overlayListener.listen(
      _handleMainAppEvent,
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
    _overlaySubscription?.cancel();
    _voiceEngine?.dispose();
    _taskController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _initVoice() async {
    try {
      _voiceSettings = await VoiceSettings.load();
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

  /// Bubble (72x72 avatar) -> mini panel (300x140, live step + streaming
  /// text) -> full panel (300x360) -> bubble. (Phase 1 item (f).)
  Future<void> _toggleExpanded() async {
    if (_mode == _OverlayMode.bubble) {
      _savedBubblePosition = await FlutterOverlayWindow.getOverlayPosition();
      final initialPosition = OverlayPosition(
        10,
        _savedBubblePosition?.y ?? 300,
      );
      await FlutterOverlayWindow.moveOverlay(initialPosition);
      await FlutterOverlayWindow.resizeOverlay(300, 140, false);
      setState(() => _mode = _OverlayMode.mini);
    } else if (_mode == _OverlayMode.mini) {
      await FlutterOverlayWindow.resizeOverlay(300, 360, false);
      setState(() {
        _mode = _OverlayMode.full;
        _scrollToBottom();
      });
    } else {
      await FlutterOverlayWindow.resizeOverlay(72, 72, true);
      if (_savedBubblePosition != null) {
        await FlutterOverlayWindow.moveOverlay(_savedBubblePosition!);
      }
      setState(() => _mode = _OverlayMode.bubble);
    }
  }

  Future<void> _minimiseToBubble() async {
    await FlutterOverlayWindow.resizeOverlay(72, 72, true);
    if (_savedBubblePosition != null) {
      await FlutterOverlayWindow.moveOverlay(_savedBubblePosition!);
    }
    setState(() => _mode = _OverlayMode.bubble);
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

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Center(child: _buildContent()),
    );
  }

  Widget _buildContent() {
    if (_mode == _OverlayMode.bubble) {
      return GestureDetector(
        onTap: _toggleExpanded,
        child: SizedBox.expand(
          child: LiveAssistantAvatar(
            size: 72,
            style: _avatarStyle,
            accent: _avatarAccent,
            customImagePath: _avatarCustomImage,
          ),
        ),
      );
    }

    if (_mode == _OverlayMode.mini) {
      // Mini panel: avatar + live step + streaming text + progress.
      final plan = _currentPlan;
      return GestureDetector(
        onTap: _toggleExpanded,
        child: Container(
          width: 300,
          height: 140,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFEAEAEA), width: 1),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.15),
                blurRadius: 12,
                spreadRadius: 2,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              LiveAssistantAvatar(
                size: 52,
                style: _avatarStyle,
                accent: _avatarAccent,
                customImagePath: _avatarCustomImage,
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
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.black87,
                      ),
                    ),
                    if (_streamingSnippet.isNotEmpty &&
                        _streamingSnippet != _currentStep)
                      Text(
                        _streamingSnippet,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                    if (plan != null) ...[
                      const SizedBox(height: 6),
                      LinearProgressIndicator(
                        value: plan.progress,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ],
                  ],
                ),
              ),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  GestureDetector(
                    onTap: _toggleListening,
                    child: Icon(
                      _isListening ? Icons.mic : Icons.mic_none,
                      color: _isListening
                          ? Colors.red
                          : const Color(0xFF4F46E5),
                      size: 20,
                    ),
                  ),
                  const SizedBox(height: 10),
                  GestureDetector(
                    onTap: _minimiseToBubble,
                    child: const Icon(
                      Icons.remove,
                      color: Colors.black54,
                      size: 18,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    // Full Chat Interface Panel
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
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFFEAEAEA), width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.15),
              blurRadius: 12,
              spreadRadius: 2,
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
                  bottom: BorderSide(color: Color(0xFFF2F2F2), width: 1),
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
                          color: Colors.black87,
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
                              color: Colors.black45,
                              size: 18,
                            ),
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: _toggleExpanded,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: const BoxDecoration(
                            color: Color(0xFFF2F2F5),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.remove,
                            color: Colors.black54,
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
                color: const Color(0xFFF8FAFC),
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
                color: Colors.white,
                border: Border(
                  top: BorderSide(color: Color(0xFFF2F2F2), width: 1),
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
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: Theme.of(
                            context,
                          ).colorScheme.onSurface.withValues(alpha: 0.08),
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
                                color: Colors.black87,
                              ),
                              decoration: const InputDecoration(
                                hintText: 'Type a command...',
                                hintStyle: TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.grey,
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
                              color: Colors.black,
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

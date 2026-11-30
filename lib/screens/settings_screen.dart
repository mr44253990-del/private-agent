import 'dart:async';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_themes.dart';
import '../config/permission_info.dart';
import '../main.dart';
import '../services/ai_service.dart';
import '../services/app_log.dart';
import '../services/avatar_state_service.dart';
import '../services/browser_service.dart';
import '../services/live_errors.dart';
import '../services/live_settings.dart';
import '../services/live_voice_controller.dart';
import '../services/native_assistant.dart';
import '../services/secure_settings_service.dart';
import '../services/shizuku_service.dart';
import '../services/screen_automation_service.dart';
import '../services/telegram_service.dart';
import '../services/voice_engine.dart';
import '../services/voice_model_manager.dart';
import '../widgets/assistant_avatar.dart';
import 'browser_screen.dart';
import 'task_history_screen.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';

class SettingsScreen extends StatefulWidget {
  final AiService aiService;
  final ShizukuService shizukuService;
  final ScreenAutomationService screenAutomationService;
  final TelegramService telegramService;

  const SettingsScreen({
    super.key,
    required this.aiService,
    required this.shizukuService,
    required this.screenAutomationService,
    required this.telegramService,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  late TextEditingController _apiKeyController;
  late TextEditingController _baseUrlController;
  late TextEditingController _modelController;
  late TextEditingController _telegramTokenController;
  bool _obscureKey = true;
  bool _telegramEnabled = false;
  double _maxSteps = 15;
  bool _disableMaxSteps = false;
  late TextEditingController _maxTokensController;
  double _temperature = 1.0;
  bool _useScreenCompression = true;
  bool _useSystemPrompt = true;
  bool _floatingIconEnabled = false;
  bool _isOverlayPermissionGranted = false;

  // Phase 1: voice, avatar, theme, Telegram hardening (all auto-saved).
  VoiceSettings _voiceSettings = VoiceSettings();
  // Phase 2: live voice, relay mode, system prompt, browser.
  LiveSettings _liveSettings = LiveSettings();
  late TextEditingController _googleLiveKeyController;
  late TextEditingController _openAiKeyController;
  late TextEditingController _elevenLabsAgentController;
  late TextEditingController _elevenLabsVoiceController;
  late TextEditingController _systemPromptController;
  String _liveStatus = '';
  bool _liveTesting = false;
  // Phase 3: last structured live-connection test result (message +
  // kind + detail + what was tried), so the UI can show a Retry button
  // and the plain-word reason instead of a one-line SnackBar.
  LiveTestResult? _liveTestResult;
  // Phase 5 item 5: auto-test when a Live key is SAVED (debounced, so
  // typing does not fire a test per keystroke). The last tested key is
  // remembered so only a CHANGED key triggers a new auto-test.
  Timer? _liveAutoTestTimer;
  String _lastAutoTestedKey = '';
  bool _prefsLoaded = false;
  // Phase 5 item 8: default-assistant status (RoleManager, real check).
  bool _isDefaultAssistant = false;
  // Phase 5 item 9: all-files access status (File Manager).
  bool _allFilesGranted = false;
  List<String> _systemTtsVoices = [];
  late TextEditingController _telegramAllowlistController;
  late TextEditingController _groqKeyController;
  late TextEditingController _deepgramKeyController;
  late TextEditingController _assemblyAiKeyController;
  late TextEditingController _elevenLabsKeyController;
  late TextEditingController _cartesiaKeyController;
  late TextEditingController _cartesiaVoiceController;
  bool _telegramShareContactDetails = false;
  bool _telegramTrustedMode = false;
  bool _debugLogging = false;
  AvatarStyle _avatarStyle = AvatarStyle.robot;
  Color _avatarAccent = AppThemes.midnight.avatarAccent;
  String? _avatarCustomImage;
  String _themeId = AppThemes.midnight.id;
  final Map<String, double> _modelProgress = {};
  final Set<String> _modelDownloading = {};
  bool _modelCancelRequested = false;

  final Map<String, PermissionStatus> _permissions = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _apiKeyController = TextEditingController(text: widget.aiService.apiKey);
    _baseUrlController = TextEditingController(text: widget.aiService.baseUrl);
    _modelController = TextEditingController(text: widget.aiService.model);
    _telegramTokenController = TextEditingController(
      text: widget.telegramService.botToken,
    );
    _telegramEnabled = widget.telegramService.isEnabled;
    _maxSteps = widget.aiService.rawMaxSteps.toDouble();
    _disableMaxSteps = widget.aiService.disableMaxSteps;
    _temperature = widget.aiService.temperature;
    _maxTokensController = TextEditingController(
      text: widget.aiService.maxTokens.toString(),
    );
    _useScreenCompression = widget.aiService.useScreenCompression;
    _useSystemPrompt = widget.aiService.useSystemPrompt;

    _telegramAllowlistController = TextEditingController();
    _groqKeyController = TextEditingController();
    _deepgramKeyController = TextEditingController();
    _assemblyAiKeyController = TextEditingController();
    _elevenLabsKeyController = TextEditingController();
    _cartesiaKeyController = TextEditingController();
    _cartesiaVoiceController = TextEditingController();
    _googleLiveKeyController = TextEditingController();
    _openAiKeyController = TextEditingController();
    _elevenLabsAgentController = TextEditingController();
    _elevenLabsVoiceController = TextEditingController();
    _systemPromptController = TextEditingController();
    _loadPhase1Prefs();

    // Auto-save listeners
    _apiKeyController.addListener(_autoSave);
    _baseUrlController.addListener(_autoSave);
    _modelController.addListener(_autoSave);
    _telegramTokenController.addListener(_autoSave);
    _maxTokensController.addListener(_autoSave);
    _telegramAllowlistController.addListener(_autoSave);
    _groqKeyController.addListener(_autoSave);
    _deepgramKeyController.addListener(_autoSave);
    _assemblyAiKeyController.addListener(_autoSave);
    _elevenLabsKeyController.addListener(_autoSave);
    _cartesiaKeyController.addListener(_autoSave);
    _cartesiaVoiceController.addListener(_autoSave);
    _googleLiveKeyController.addListener(_autoSave);
    _openAiKeyController.addListener(_autoSave);
    _elevenLabsAgentController.addListener(_autoSave);
    _elevenLabsVoiceController.addListener(_autoSave);
    _systemPromptController.addListener(_autoSave);

    _checkPermissions();
    _checkOverlayStatus();
  }

  Future<void> _checkOverlayStatus() async {
    bool isActive = await FlutterOverlayWindow.isActive();
    bool isGranted = await FlutterOverlayWindow.isPermissionGranted();
    if (mounted) {
      setState(() {
        _floatingIconEnabled = isActive;
        _isOverlayPermissionGranted = isGranted;
      });
    }
  }

  Future<void> _loadPhase1Prefs() async {
    _voiceSettings = await VoiceSettings.load();
    final prefs = await SharedPreferences.getInstance();
    _telegramAllowlistController.text =
        prefs.getString('telegram_allowed_chat_id') ?? '';
    _telegramShareContactDetails =
        prefs.getBool('telegram_share_contact_details') ?? false;
    _telegramTrustedMode = prefs.getBool('telegram_trusted_mode') ?? false;
    _debugLogging = prefs.getBool('debug_logging') ?? false;
    _avatarStyle = AvatarStyleLabel.fromId(prefs.getString('avatar_style'));
    final colorValue = prefs.getInt('avatar_color');
    if (colorValue != null) _avatarAccent = Color(colorValue);
    _avatarCustomImage = prefs.getString('avatar_custom_image_path');
    _themeId = prefs.getString('themeId') ?? AppThemes.midnight.id;
    _groqKeyController.text =
        await SecureSettingsService.read(SecureSettingsService.groqApiKeyKey) ??
        '';
    _deepgramKeyController.text =
        await SecureSettingsService.read(
          SecureSettingsService.deepgramApiKeyKey,
        ) ??
        '';
    _assemblyAiKeyController.text =
        await SecureSettingsService.read(
          SecureSettingsService.assemblyAiApiKeyKey,
        ) ??
        '';
    _elevenLabsKeyController.text =
        await SecureSettingsService.read(
          SecureSettingsService.elevenLabsApiKeyKey,
        ) ??
        '';
    _cartesiaKeyController.text =
        await SecureSettingsService.read(
          SecureSettingsService.cartesiaApiKeyKey,
        ) ??
        '';
    _cartesiaVoiceController.text = _voiceSettings.cartesiaVoiceId;
    _elevenLabsVoiceController.text = _voiceSettings.elevenLabsVoiceId;
    // Phase 2: live settings + system prompt + system TTS voices.
    _liveSettings = await LiveSettings.load();
    _systemPromptController.text = _liveSettings.systemPrompt;
    _googleLiveKeyController.text =
        await SecureSettingsService.read(
          SecureSettingsService.googleLiveApiKeyKey,
        ) ??
        '';
    _openAiKeyController.text =
        await SecureSettingsService.read(SecureSettingsService.openAiApiKeyKey) ??
        '';
    _elevenLabsAgentController.text =
        await SecureSettingsService.read(
          SecureSettingsService.elevenLabsAgentIdKey,
        ) ??
        '';
    _liveStatus = await _liveSettings.configurationStatus();
    _lastAutoTestedKey = _googleLiveKeyController.text.trim();
    _isDefaultAssistant = await NativeAssistant.isDefaultAssistant();
    _allFilesGranted = await NativeAssistant.isAllFilesAccessGranted();
    _prefsLoaded = true;
    _systemTtsVoices = await SystemTtsEngine.fetchVoiceNames();
    if (mounted) setState(() {});
  }

  /// Phase 3: run the structured live-connection test (self-healing
  /// model fallback, plain-word errors, Retry). The result stays on
  /// screen; the status line also updates.
  Future<void> _runLiveTest() async {
    _lastAutoTestedKey = _googleLiveKeyController.text.trim();
    setState(() {
      _liveTesting = true;
      _liveStatus = 'Testing connection…';
    });
    final result = await testLiveConnectionDetailed(_liveSettings);
    if (!mounted) return;
    setState(() {
      _liveTesting = false;
      _liveTestResult = result;
      _liveStatus = result.message;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message)),
    );
  }

  @override
  void dispose() {
    _liveAutoTestTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _apiKeyController.removeListener(_autoSave);
    _baseUrlController.removeListener(_autoSave);
    _modelController.removeListener(_autoSave);
    _telegramTokenController.removeListener(_autoSave);
    _maxTokensController.removeListener(_autoSave);
    _telegramAllowlistController.removeListener(_autoSave);
    _groqKeyController.removeListener(_autoSave);
    _deepgramKeyController.removeListener(_autoSave);
    _assemblyAiKeyController.removeListener(_autoSave);
    _elevenLabsKeyController.removeListener(_autoSave);
    _cartesiaKeyController.removeListener(_autoSave);
    _cartesiaVoiceController.removeListener(_autoSave);
    _googleLiveKeyController.removeListener(_autoSave);
    _openAiKeyController.removeListener(_autoSave);
    _elevenLabsAgentController.removeListener(_autoSave);
    _elevenLabsVoiceController.removeListener(_autoSave);
    _systemPromptController.removeListener(_autoSave);
    _apiKeyController.dispose();
    _baseUrlController.dispose();
    _modelController.dispose();
    _telegramTokenController.dispose();
    _maxTokensController.dispose();
    _telegramAllowlistController.dispose();
    _groqKeyController.dispose();
    _deepgramKeyController.dispose();
    _assemblyAiKeyController.dispose();
    _elevenLabsKeyController.dispose();
    _cartesiaKeyController.dispose();
    _cartesiaVoiceController.dispose();
    _googleLiveKeyController.dispose();
    _openAiKeyController.dispose();
    _elevenLabsAgentController.dispose();
    _elevenLabsVoiceController.dispose();
    _systemPromptController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkPermissions();
      _checkOverlayStatus();
      unawaited(_refreshAssistantStatus());
    }
  }

  /// Phase 5 item 8: re-read the real default-assistant + all-files
  /// status (the user may have just changed it in system Settings).
  Future<void> _refreshAssistantStatus() async {
    final isDefault = await NativeAssistant.isDefaultAssistant();
    final allFiles = await NativeAssistant.isAllFilesAccessGranted();
    if (mounted) {
      setState(() {
        _isDefaultAssistant = isDefault;
        _allFilesGranted = allFiles;
      });
    }
  }

  Future<void> _checkPermissions() async {
    final perms = {
      'Microphone': Permission.microphone,
      'Contacts': Permission.contacts,
      'Phone': Permission.phone,
      'SMS': Permission.sms,
      'Notifications': Permission.notification,
      // Phase 5 item 9: Photos/Media so the agent can see and use
      // images and videos when asked.
      'Photos': Permission.photos,
      'Media videos': Permission.videos,
    };

    for (final entry in perms.entries) {
      _permissions[entry.key] = await entry.value.status;
    }
    final overlayGranted = await FlutterOverlayWindow.isPermissionGranted();
    if (mounted) {
      setState(() {
        _isOverlayPermissionGranted = overlayGranted;
      });
    }
  }

  Future<void> _requestPermission(String name, Permission permission) async {
    final status = await permission.request();
    setState(() => _permissions[name] = status);
  }

  void _autoSave() {
    // Phase 5 item 5: when the Google Live key is SAVED (changed),
    // auto-test the connection after the user stops typing (1.5 s
    // debounce). The key is already persisted to secure storage below
    // (it survives restarts); a successful test also arms Home's
    // auto-connect (autoConnectLive), so Live + voice come on by
    // themselves when the user goes back to Home.
    if (_prefsLoaded) {
      final keyNow = _googleLiveKeyController.text.trim();
      if (keyNow.isNotEmpty && keyNow != _lastAutoTestedKey) {
        _liveAutoTestTimer?.cancel();
        _liveAutoTestTimer = Timer(const Duration(milliseconds: 1500), () {
          if (!mounted || _liveTesting) return;
          _liveSettings.autoConnectLive = true;
          unawaited(_liveSettings.save());
          unawaited(_runLiveTest());
        });
      }
    }
    widget.aiService.saveSettings(
      apiKey: _apiKeyController.text.trim(),
      baseUrl: _baseUrlController.text.trim(),
      model: _modelController.text.trim(),
    );

    widget.aiService.saveMaxSteps(_maxSteps.toInt());
    widget.aiService.saveDisableMaxSteps(_disableMaxSteps);
    widget.aiService.saveAdvancedSettings(
      temperature: _temperature,
      maxTokens: int.tryParse(_maxTokensController.text) ?? 1024,
      useScreenCompression: _useScreenCompression,
      useSystemPrompt: _useSystemPrompt,
    );

    // Phase 1 fields — every control on this screen auto-saves (K-1).
    _voiceSettings.cartesiaVoiceId = _cartesiaVoiceController.text.trim();
    _voiceSettings.elevenLabsVoiceId =
        _elevenLabsVoiceController.text.trim();
    unawaited(_voiceSettings.save());
    // Phase 2: live settings + keys + system prompt auto-save too.
    _liveSettings.systemPrompt = _systemPromptController.text;
    unawaited(_liveSettings.save());
    unawaited(
      widget.aiService.saveSystemPrompt(
        _systemPromptController.text,
        _liveSettings.useCustomSystemPrompt,
      ),
    );
    unawaited(
      SecureSettingsService.write(
        SecureSettingsService.googleLiveApiKeyKey,
        _googleLiveKeyController.text.trim(),
      ),
    );
    unawaited(
      SecureSettingsService.write(
        SecureSettingsService.openAiApiKeyKey,
        _openAiKeyController.text.trim(),
      ),
    );
    unawaited(
      SecureSettingsService.write(
        SecureSettingsService.elevenLabsAgentIdKey,
        _elevenLabsAgentController.text.trim(),
      ),
    );
    unawaited(
      SecureSettingsService.write(
        SecureSettingsService.groqApiKeyKey,
        _groqKeyController.text.trim(),
      ),
    );
    unawaited(
      SecureSettingsService.write(
        SecureSettingsService.deepgramApiKeyKey,
        _deepgramKeyController.text.trim(),
      ),
    );
    unawaited(
      SecureSettingsService.write(
        SecureSettingsService.assemblyAiApiKeyKey,
        _assemblyAiKeyController.text.trim(),
      ),
    );
    unawaited(
      SecureSettingsService.write(
        SecureSettingsService.elevenLabsApiKeyKey,
        _elevenLabsKeyController.text.trim(),
      ),
    );
    unawaited(
      SecureSettingsService.write(
        SecureSettingsService.cartesiaApiKeyKey,
        _cartesiaKeyController.text.trim(),
      ),
    );
    widget.telegramService.saveSettings(
      botToken: _telegramTokenController.text.trim(),
      isEnabled: _telegramEnabled,
      allowedChatId: _telegramAllowlistController.text.trim(),
      shareContactDetails: _telegramShareContactDetails,
      trustedMode: _telegramTrustedMode,
    );
    unawaited(AppLog.setVerbose(_debugLogging));
    unawaited(_saveAvatarPrefs());
  }

  Future<void> _saveAvatarPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('avatar_style', _avatarStyle.name);
    await prefs.setInt('avatar_color', _avatarAccent.value);
    if (_avatarCustomImage != null) {
      await prefs.setString('avatar_custom_image_path', _avatarCustomImage!);
    } else {
      await prefs.remove('avatar_custom_image_path');
    }
  }

  Future<void> _pickAvatarPhoto() async {
    final picker = ImagePicker();
    final file = await picker.pickImage(source: ImageSource.gallery);
    if (file == null) return;
    setState(() => _avatarCustomImage = file.path);
    _autoSave();
  }

  Future<void> _fetchModels() async {
    final baseUrl = _baseUrlController.text.trim();
    final apiKey = _apiKeyController.text.trim();

    if (baseUrl.isEmpty || apiKey.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter Base URL and API Key first.'),
        ),
      );
      return;
    }

    // Show loading
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(child: CircularProgressIndicator()),
    );

    final models = await widget.aiService.fetchAvailableModels(baseUrl, apiKey);

    // Hide loading
    if (mounted) Navigator.pop(context);

    if (models.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No models found or error fetching models.'),
          ),
        );
      }
      return;
    }

    if (mounted) {
      final isNvidia = AiService.isNvidiaBaseUrl(baseUrl);
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            isNvidia ? 'Select a Free NVIDIA Model' : 'Select a Model',
          ),
          content: SizedBox(
            width: double.maxFinite,
            height: 300,
            child: ListView.builder(
              itemCount: models.length,
              itemBuilder: (context, index) {
                return ListTile(
                  title: Text(models[index]),
                  onTap: () {
                    setState(() {
                      _modelController.text = models[index];
                    });
                    Navigator.pop(context);
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          ],
        ),
      );
    }
  }

  Widget _buildModelRow(OfflineModel model, bool isDark) {
    return FutureBuilder<bool>(
      future: VoiceModelManager.isDownloaded(model),
      builder: (context, snapshot) {
        final downloaded = snapshot.data ?? false;
        final downloading = _modelDownloading.contains(model.id);
        final progress = _modelProgress[model.id];
        return ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(model.name),
          subtitle: Text(
            downloading
                ? 'Downloading… ${((progress ?? 0) * 100).round()}%'
                : '${model.sizeLabel} • ${downloaded ? 'Downloaded' : 'Not downloaded'}',
          ),
          trailing: downloading
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : TextButton(
                  onPressed: () async {
                    if (downloaded) {
                      await VoiceModelManager.delete(model);
                      if (mounted) setState(() {});
                      return;
                    }
                    setState(() {
                      _modelDownloading.add(model.id);
                      _modelCancelRequested = false;
                    });
                    try {
                      await VoiceModelManager.download(
                        model,
                        onProgress: (value) {
                          if (mounted) {
                            setState(
                              () => _modelProgress[model.id] = value,
                            );
                          }
                        },
                        isCancelled: () => _modelCancelRequested,
                      );
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('${model.name} downloaded.'),
                          ),
                        );
                      }
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Download failed: $e')),
                        );
                      }
                    } finally {
                      if (mounted) {
                        setState(() {
                          _modelDownloading.remove(model.id);
                          _modelProgress.remove(model.id);
                        });
                      }
                    }
                  },
                  child: Text(downloaded ? 'Delete' : 'Download'),
                ),
        );
      },
    );
  }

  /// Phase 2: menu-style grouped Settings — one header per group.
  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 12),
      child: Row(
        children: [
          Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.5,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(width: 8),
          const Expanded(child: Divider(height: 1)),
        ],
      ),
    );
  }

  Widget _buildSettingsCard({
    required IconData icon,
    required String title,
    String? subtitle,
    required List<Widget> children,
    required bool isDark,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 20),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).primaryColor.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    icon,
                    color: Theme.of(context).primaryColor,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF475569),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            ...children,
          ],
        ),
      ),
    );
  }

  InputDecoration _buildInputDecoration({
    required String labelText,
    required String hintText,
    Widget? prefixIcon,
    Widget? suffixIcon,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InputDecoration(
      labelText: labelText,
      hintText: hintText,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      labelStyle: TextStyle(
        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      hintStyle: TextStyle(
        color: isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8),
        fontSize: 13,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
          width: 1.2,
        ),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
          width: 1.2,
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: Theme.of(context).colorScheme.primary,
          width: 1.8,
        ),
      ),
      floatingLabelBehavior: FloatingLabelBehavior.auto,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Settings',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
        children: [
          _buildSectionHeader('Avatar & Theme'),
          // 1. Appearance Card
          _buildSettingsCard(
            icon: Icons.palette_outlined,
            title: 'Appearance',
            subtitle: 'Choose your preferred color theme',
            isDark: isDark,
            children: [
              ValueListenableBuilder<ThemeMode>(
                valueListenable: themeNotifier,
                builder: (context, currentMode, _) {
                  return SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<ThemeMode>(
                      style: SegmentedButton.styleFrom(
                        selectedBackgroundColor: Theme.of(
                          context,
                        ).colorScheme.primary,
                        selectedForegroundColor: Colors.white,
                        backgroundColor: isDark
                            ? const Color(0xFF1E293B)
                            : Colors.white,
                        foregroundColor: isDark ? Colors.white : Colors.black87,
                        side: BorderSide(
                          color: isDark
                              ? const Color(0xFF334155)
                              : const Color(0xFFE2E8F0),
                        ),
                      ),
                      segments: [
                        ButtonSegment(
                          value: ThemeMode.system,
                          label: const Text(
                            'System',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                          icon: const Icon(Icons.brightness_auto, size: 16),
                        ),
                        ButtonSegment(
                          value: ThemeMode.light,
                          label: const Text(
                            'Light',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                          icon: const Icon(Icons.light_mode, size: 16),
                        ),
                        ButtonSegment(
                          value: ThemeMode.dark,
                          label: const Text(
                            'Dark',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                          icon: const Icon(Icons.dark_mode, size: 16),
                        ),
                      ],
                      selected: {currentMode},
                      onSelectionChanged: (Set<ThemeMode> newSelection) async {
                        final mode = newSelection.first;
                        themeNotifier.value = mode;
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setString('themeMode', mode.name);
                      },
                    ),
                  );
                },
              ),
            ],
          ),

          // 1b. Colour theme (Phase 1 item (h)) — 4 themes, live-applied.
          _buildSettingsCard(
            icon: Icons.palette_outlined,
            title: 'Colour Theme',
            subtitle: 'Applied everywhere instantly, saved automatically',
            isDark: isDark,
            children: [
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 2.4,
                ),
                itemCount: AppThemes.all.length,
                itemBuilder: (context, index) {
                  final theme = AppThemes.all[index];
                  final selected = _themeId == theme.id;
                  return InkWell(
                    onTap: () async {
                      setState(() => _themeId = theme.id);
                      await setAppTheme(theme.id);
                    },
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: selected
                              ? theme.primary
                              : (isDark
                                    ? const Color(0xFF334155)
                                    : const Color(0xFFE2E8F0)),
                          width: selected ? 2 : 1,
                        ),
                        color: isDark ? theme.darkSurface : Colors.white,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: theme.primary,
                            ),
                            child: selected
                                ? const Icon(
                                    Icons.check,
                                    size: 16,
                                    color: Colors.white,
                                  )
                                : null,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            theme.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),

          // 1c. Avatar (Phase 1 item (d)) — style, colour, custom photo.
          _buildSettingsCard(
            icon: Icons.face_retouching_natural_outlined,
            title: 'Assistant Avatar',
            subtitle: 'Shown on Home and as the floating bubble',
            isDark: isDark,
            children: [
              Center(
                child: AssistantAvatar(
                  state: AvatarState.idle,
                  size: 84,
                  style: _avatarStyle,
                  accent: _avatarAccent,
                  customImagePath: _avatarCustomImage,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Style',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: AvatarStyle.values.map((style) {
                  return ChoiceChip(
                    label: Text(style.label),
                    selected: _avatarStyle == style,
                    onSelected: (_) {
                      setState(() => _avatarStyle = style);
                      _autoSave();
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              const Text(
                'Colour',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 10,
                children:
                    [
                      AppThemes.midnight.avatarAccent,
                      AppThemes.ocean.avatarAccent,
                      AppThemes.sunset.avatarAccent,
                      AppThemes.forest.avatarAccent,
                      const Color(0xFF7C3AED),
                    ].map((color) {
                      final selected = _avatarAccent.value == color.value;
                      return GestureDetector(
                        onTap: () {
                          setState(() => _avatarAccent = color);
                          _autoSave();
                        },
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: color,
                            border: selected
                                ? Border.all(color: Colors.white, width: 3)
                                : null,
                            boxShadow: selected
                                ? [
                                    BoxShadow(
                                      color: color.withOpacity(0.5),
                                      blurRadius: 8,
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                      );
                    }).toList(),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: _pickAvatarPhoto,
                    icon: const Icon(Icons.photo_rounded, size: 18),
                    label: const Text('Use my photo'),
                  ),
                  if (_avatarCustomImage != null) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () {
                        setState(() => _avatarCustomImage = null);
                        _autoSave();
                      },
                      child: const Text('Remove photo'),
                    ),
                  ],
                ],
              ),
            ],
          ),

          _buildSectionHeader('Voice & Live'),
          // 1d. Voice — hands-free engine (Phase 1 item (e)).
          _buildSettingsCard(
            icon: Icons.record_voice_over_outlined,
            title: 'Voice',
            subtitle: 'Hands-free talking, speech engines, offline models',
            isDark: isDark,
            children: [
              SwitchListTile(
                title: const Text('Hands-free voice'),
                subtitle: const Text(
                  'Mic stays on; silence auto-sends, replies are spoken, and you can interrupt while it speaks.',
                ),
                value: _voiceSettings.handsFree,
                onChanged: (val) {
                  setState(() => _voiceSettings.handsFree = val);
                  _autoSave();
                },
                contentPadding: EdgeInsets.zero,
              ),
              DropdownButtonFormField<SttEngineId>(
                value: _voiceSettings.sttEngine,
                // Phase 3 fix: the "System (Google — not private)" label
                // overflowed by 0.573px on a 411dp phone (RunCloud) —
                // expand + ellipsize instead of overflowing.
                isExpanded: true,
                decoration: _buildInputDecoration(
                  labelText: 'Speech recognition (STT)',
                  hintText: 'Choose how speech is recognised',
                  prefixIcon: const Icon(Icons.mic_rounded, size: 18),
                ),
                items: SttEngineId.values
                    .map(
                      (e) => DropdownMenuItem(
                        value: e,
                        child: Text(
                          e.label,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (val) {
                  if (val == null) return;
                  setState(() => _voiceSettings.sttEngine = val);
                  _autoSave();
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<TtsEngineId>(
                value: _voiceSettings.ttsEngine,
                decoration: _buildInputDecoration(
                  labelText: 'Voice output (TTS)',
                  hintText: 'Choose how replies are spoken',
                  prefixIcon: const Icon(Icons.volume_up_rounded, size: 18),
                ),
                items: TtsEngineId.values
                    .map(
                      (e) => DropdownMenuItem(value: e, child: Text(e.label)),
                    )
                    .toList(),
                onChanged: (val) {
                  if (val == null) return;
                  setState(() => _voiceSettings.ttsEngine = val);
                  _autoSave();
                },
              ),
              const SizedBox(height: 12),
              // Phase 2: system TTS voice picker. This field did not exist
              // before — there was no way to choose a system voice, and the
              // engine never called setVoice, so voice changes could not
              // persist. The choice is saved in VoiceSettings and applied
              // on every speak.
              DropdownButtonFormField<String>(
                value: _voiceSettings.systemTtsVoiceName.isEmpty
                    ? null
                    : (_systemTtsVoices.contains(
                          _voiceSettings.systemTtsVoiceName,
                        )
                        ? _voiceSettings.systemTtsVoiceName
                        : null),
                decoration: _buildInputDecoration(
                  labelText: 'System voice',
                  hintText: 'Device default voice',
                  prefixIcon: const Icon(Icons.record_voice_over_rounded, size: 18),
                ),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('Device default voice'),
                  ),
                  ..._systemTtsVoices.map(
                    (v) => DropdownMenuItem(value: v, child: Text(v)),
                  ),
                ],
                onChanged: (val) {
                  setState(
                    () => _voiceSettings.systemTtsVoiceName = val ?? '',
                  );
                  _autoSave();
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _elevenLabsVoiceController,
                decoration: _buildInputDecoration(
                  labelText: 'ElevenLabs voice id',
                  hintText: 'e.g. 21m00Tcm4TlvDq8ikWAM (Rachel)',
                  prefixIcon: const Icon(Icons.person_rounded, size: 18),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: _voiceSettings.language,
                decoration: _buildInputDecoration(
                  labelText: 'Language',
                  hintText: 'English or Bengali',
                  prefixIcon: const Icon(Icons.language_rounded, size: 18),
                ),
                items: const [
                  DropdownMenuItem(value: 'en', child: Text('English')),
                  DropdownMenuItem(value: 'bn', child: Text('Bengali (বাংলা)')),
                ],
                onChanged: (val) {
                  if (val == null) return;
                  setState(() => _voiceSettings.language = val);
                  _autoSave();
                },
              ),
              const SizedBox(height: 8),
              Text(
                'Silence before auto-send: ${_voiceSettings.vadSilenceMs} ms',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Slider(
                value: _voiceSettings.vadSilenceMs.toDouble(),
                min: 400,
                max: 1200,
                divisions: 8,
                label: '${_voiceSettings.vadSilenceMs} ms',
                onChanged: (val) {
                  setState(
                    () => _voiceSettings.vadSilenceMs = val.round(),
                  );
                  _autoSave();
                },
              ),
              Text(
                'Speech rate: ${_voiceSettings.ttsRate.toStringAsFixed(2)}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Slider(
                value: _voiceSettings.ttsRate,
                min: 0.25,
                max: 1.5,
                label: _voiceSettings.ttsRate.toStringAsFixed(2),
                onChanged: (val) {
                  setState(() => _voiceSettings.ttsRate = val);
                  _autoSave();
                },
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () async {
                  final engine = VoiceEngine(_voiceSettings);
                  await engine.testVoice();
                },
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('Test voice'),
              ),
              const SizedBox(height: 16),
              const Text(
                'Cloud provider keys (stored securely, never in plain text)',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _groqKeyController,
                decoration: _buildInputDecoration(
                  labelText: 'Groq API key (Whisper STT)',
                  hintText: 'gsk-...',
                  prefixIcon: const Icon(Icons.key_rounded, size: 18),
                ),
                obscureText: true,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _deepgramKeyController,
                decoration: _buildInputDecoration(
                  labelText: 'Deepgram API key (STT)',
                  hintText: 'Deepgram key',
                  prefixIcon: const Icon(Icons.key_rounded, size: 18),
                ),
                obscureText: true,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _assemblyAiKeyController,
                decoration: _buildInputDecoration(
                  labelText: 'AssemblyAI API key (STT)',
                  hintText: 'AssemblyAI key',
                  prefixIcon: const Icon(Icons.key_rounded, size: 18),
                ),
                obscureText: true,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _elevenLabsKeyController,
                decoration: _buildInputDecoration(
                  labelText: 'ElevenLabs API key (TTS)',
                  hintText: 'sk-...',
                  prefixIcon: const Icon(Icons.key_rounded, size: 18),
                ),
                obscureText: true,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _cartesiaKeyController,
                decoration: _buildInputDecoration(
                  labelText: 'Cartesia API key (TTS)',
                  hintText: 'Cartesia key',
                  prefixIcon: const Icon(Icons.key_rounded, size: 18),
                ),
                obscureText: true,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _cartesiaVoiceController,
                decoration: _buildInputDecoration(
                  labelText: 'Cartesia voice id',
                  hintText: 'Paste a voice id from cartesia.ai',
                  prefixIcon: const Icon(Icons.person_rounded, size: 18),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Offline models (downloaded on demand, never bundled)',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              const Text(
                'Vosk = offline speech recognition. Piper = offline voice. '
                'Downloads are large; Wi-Fi is recommended.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              ...VoiceModelManager.availableModels.map(
                (model) => _buildModelRow(model, isDark),
              ),
            ],
          ),

          // 1e. Live Voice (Phase 2) — Gemini Live + other live providers.
          _buildSettingsCard(
            icon: Icons.graphic_eq_rounded,
            title: 'Live Voice',
            subtitle: 'Real-time speech-to-speech: Gemini Live, OpenAI Realtime, Deepgram, ElevenLabs',
            isDark: isDark,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _liveStatus.startsWith('Configured')
                      ? Colors.green.withOpacity(0.12)
                      : Colors.orange.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      _liveStatus.startsWith('Configured')
                          ? Icons.check_circle_rounded
                          : Icons.info_rounded,
                      color: _liveStatus.startsWith('Configured')
                          ? Colors.green
                          : Colors.orange,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _liveStatus.isEmpty
                            ? 'Loading status…'
                            : _liveStatus,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<LiveProviderId>(
                value: _liveSettings.provider,
                decoration: _buildInputDecoration(
                  labelText: 'Live provider',
                  hintText: 'Choose a live-voice provider',
                  prefixIcon: const Icon(Icons.cell_tower_rounded, size: 18),
                ),
                items: LiveProviderId.values
                    .map(
                      (p) => DropdownMenuItem(value: p, child: Text(p.label)),
                    )
                    .toList(),
                onChanged: (val) async {
                  if (val == null) return;
                  setState(() => _liveSettings.provider = val);
                  _autoSave();
                  _liveStatus = await _liveSettings.configurationStatus();
                  if (mounted) setState(() {});
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: LiveCatalog.models[_liveSettings.provider]!.contains(
                  _liveSettings.model,
                )
                    ? _liveSettings.model
                    : null,
                decoration: _buildInputDecoration(
                  labelText: 'Live model',
                  hintText: 'Choose a model',
                  prefixIcon: const Icon(Icons.smart_toy_rounded, size: 18),
                ),
                // Phase 3 fix: the menu items show "id — note" (e.g.
                // "gemini-3.8-live — GA — default"), which overflowed the
                // closed field by 221px on a 411dp phone (RunCloud).
                // The closed field shows the bare model id (ellipsised);
                // the full note stays visible in the open menu.
                isExpanded: true,
                selectedItemBuilder: (context) =>
                    LiveCatalog.models[_liveSettings.provider]!
                        .map(
                          (m) => Text(
                            m,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: const TextStyle(fontSize: 13),
                          ),
                        )
                        .toList(),
                items: LiveCatalog.models[_liveSettings.provider]!
                    .map(
                      (m) {
                        final note = LiveCatalog.modelNote(
                          _liveSettings.provider,
                          m,
                        );
                        return DropdownMenuItem(
                          value: m,
                          child: Text(
                            note.isEmpty ? m : '$m — $note',
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: const TextStyle(fontSize: 13),
                          ),
                        );
                      },
                    )
                    .toList(),
                onChanged: (val) {
                  if (val == null) return;
                  setState(
                    () => _liveSettings.models[_liveSettings.provider] = val,
                  );
                  _autoSave();
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: LiveCatalog.voices[_liveSettings.provider]!.contains(
                  _liveSettings.voice,
                )
                    ? _liveSettings.voice
                    : null,
                decoration: _buildInputDecoration(
                  labelText: 'Live voice',
                  hintText: 'Choose a voice',
                  prefixIcon: const Icon(Icons.record_voice_over_rounded, size: 18),
                ),
                items: LiveCatalog.voices[_liveSettings.provider]!
                    .map(
                      (v) => DropdownMenuItem(value: v, child: Text(v)),
                    )
                    .toList(),
                onChanged: (val) {
                  if (val == null) return;
                  setState(
                    () => _liveSettings.voices[_liveSettings.provider] = val,
                  );
                  _autoSave();
                },
              ),
              const SizedBox(height: 12),
              if (_liveSettings.provider == LiveProviderId.google) ...[
                TextField(
                  controller: _googleLiveKeyController,
                  decoration: _buildInputDecoration(
                    labelText: 'Google AI Studio API key (Gemini Live)',
                    hintText: 'AIza…',
                    prefixIcon: const Icon(Icons.key_rounded, size: 18),
                  ),
                  obscureText: true,
                ),
                // Phase 5: the model version is shown right below the key
                // field, so the user always sees which Live model the key
                // will connect with (and its GA/legacy note).
                const SizedBox(height: 6),
                Text(
                  'Model: ${_liveSettings.model}'
                  '${LiveCatalog.modelNote(_liveSettings.provider, _liveSettings.model).isEmpty ? '' : ' — ${LiveCatalog.modelNote(_liveSettings.provider, _liveSettings.model)}'}'
                  ' · Voice: ${_liveSettings.voice}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (_liveSettings.provider == LiveProviderId.openAi) ...[
                TextField(
                  controller: _openAiKeyController,
                  decoration: _buildInputDecoration(
                    labelText: 'OpenAI API key (Realtime)',
                    hintText: 'sk-…',
                    prefixIcon: const Icon(Icons.key_rounded, size: 18),
                  ),
                  obscureText: true,
                ),
                const SizedBox(height: 6),
                Text(
                  'Model: ${_liveSettings.model}'
                  '${LiveCatalog.modelNote(_liveSettings.provider, _liveSettings.model).isEmpty ? '' : ' — ${LiveCatalog.modelNote(_liveSettings.provider, _liveSettings.model)}'}'
                  ' · Voice: ${_liveSettings.voice}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (_liveSettings.provider == LiveProviderId.deepgram)
                const Text(
                  'Deepgram key is the "Deepgram API key (STT)" field in the Voice card above — the Voice Agent uses the same key.',
                  style: TextStyle(fontSize: 12),
                ),
              if (_liveSettings.provider == LiveProviderId.elevenLabs) ...[
                TextField(
                  controller: _elevenLabsAgentController,
                  decoration: _buildInputDecoration(
                    labelText: 'ElevenLabs Conversational AI agent ID',
                    hintText: 'agent_…',
                    prefixIcon: const Icon(Icons.badge_rounded, size: 18),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'ElevenLabs API key is the "ElevenLabs API key (TTS)" field in the Voice card above — it is used only to get a signed URL.',
                  style: TextStyle(fontSize: 12),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _liveTesting ? null : _runLiveTest,
                icon: _liveTesting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.wifi_tethering_rounded, size: 18),
                label: const Text('Test live connection'),
              ),
              // Phase 3: structured test result — plain-word reason,
              // what was tried, raw detail, and a Retry button. Shown
              // inline (not just a SnackBar) so the user can read it.
              if (_liveTestResult != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _liveTestResult!.success
                        ? Colors.green.withOpacity(0.12)
                        : Colors.red.withOpacity(0.10),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _liveTestResult!.success
                          ? Colors.green.withOpacity(0.4)
                          : Colors.red.withOpacity(0.4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            _liveTestResult!.success
                                ? Icons.check_circle_rounded
                                : Icons.error_rounded,
                            color: _liveTestResult!.success
                                ? Colors.green
                                : Colors.redAccent,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _liveTestResult!.message,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_liveTestResult!.attemptedModels.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'Tried (${_liveTestResult!.attempts} attempt${_liveTestResult!.attempts == 1 ? '' : 's'}): ${_liveTestResult!.attemptedModels.join(', ')}',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
                      if (_liveTestResult!.detail != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            _liveTestResult!.detail!,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
                      if (!_liveTestResult!.success) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: _liveTesting ? null : _runLiveTest,
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text('Retry'),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              const Text(
                'If the key or model is missing, live voice honestly reports "not configured" — it never fakes a connection.',
                style: TextStyle(fontSize: 12),
              ),
              // Phase 5 item 6: Always-on Live — stays connected (voice
              // on) even when the app is backed/minimised, held alive
              // by a microphone foreground service. OFF = normal mode.
              SwitchListTile(
                title: const Text('Always-on Live'),
                subtitle: const Text(
                  'ON (default): Live stays connected when the app is minimised, so you can keep talking. OFF: minimising ends the live session.',
                ),
                value: _liveSettings.alwaysOnLive,
                onChanged: (val) {
                  setState(() => _liveSettings.alwaysOnLive = val);
                  _autoSave();
                },
                contentPadding: EdgeInsets.zero,
              ),
              // Phase 5 item 5: auto-connect — when a Live key is saved,
              // Home auto-connects Live and turns voice on by itself.
              SwitchListTile(
                title: const Text('Auto-connect Live when a key is saved'),
                subtitle: const Text(
                  'ON (default): saving a provider key auto-tests the connection and connects Live + voice on the home page.',
                ),
                value: _liveSettings.autoConnectLive,
                onChanged: (val) {
                  setState(() => _liveSettings.autoConnectLive = val);
                  _autoSave();
                },
                contentPadding: EdgeInsets.zero,
              ),
            ],
          ),

          // 1f. Live-to-Text Relay (Phase 2).
          _buildSettingsCard(
            icon: Icons.swap_horiz_rounded,
            title: 'Live-to-Text Relay',
            subtitle: 'The live model decides; the assistant executes',
            isDark: isDark,
            children: [
              SwitchListTile(
                title: const Text('Relay mode'),
                subtitle: const Text(
                  'OFF by default. When ON, your live speech goes to the connected live model, that model decides and speaks, its speech is played back live, and its text/actions are executed by the assistant. When OFF, the assistant works normally.',
                ),
                value: _liveSettings.relayMode,
                onChanged: (val) {
                  setState(() => _liveSettings.relayMode = val);
                  _autoSave();
                },
                contentPadding: EdgeInsets.zero,
              ),
            ],
          ),

          // Phase 5 item 8: Default Assistant — make Rakib Assistant
          // the system default assistant (long-press home opens it
          // minimised, voice auto-on, Live auto-connect). Android only
          // lets the user pick this in system Settings, so the app
          // opens that screen and shows the REAL status (RoleManager) —
          // never faked.
          _buildSettingsCard(
            icon: Icons.assistant_rounded,
            title: 'Default Assistant',
            subtitle: 'Long-press home opens Rakib Assistant',
            isDark: isDark,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  _isDefaultAssistant
                      ? Icons.check_circle_rounded
                      : Icons.info_rounded,
                  color: _isDefaultAssistant ? Colors.green : Colors.orange,
                ),
                title: Text(
                  _isDefaultAssistant
                      ? 'Rakib Assistant IS the default assistant'
                      : 'Rakib Assistant is NOT the default assistant yet',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  'When set, long-pressing home opens it minimised with voice on and Live auto-connecting. Pick "Rakib Assistant" on the system screen.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: () async {
                      await NativeAssistant.openVoiceInputSettings();
                    },
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('Choose default assistant'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _refreshAssistantStatus,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Check status'),
                  ),
                ],
              ),
            ],
          ),

          // 1g. System Prompt (Phase 2) — editable, injected everywhere.
          _buildSettingsCard(
            icon: Icons.terminal_rounded,
            title: 'System Prompt',
            subtitle: 'Sent to the text LLM and to every live model',
            isDark: isDark,
            children: [
              SwitchListTile(
                title: const Text('Use my custom system prompt'),
                subtitle: const Text(
                  'OFF = the built-in Rakib Assistant prompt. ON = the text below is used instead.',
                ),
                value: _liveSettings.useCustomSystemPrompt,
                onChanged: (val) {
                  setState(() => _liveSettings.useCustomSystemPrompt = val);
                  _autoSave();
                },
                contentPadding: EdgeInsets.zero,
              ),
              TextField(
                controller: _systemPromptController,
                maxLines: 8,
                decoration: _buildInputDecoration(
                  labelText: 'Custom system prompt',
                  hintText: 'You are Rakib Assistant…',
                  prefixIcon: const Icon(Icons.edit_note_rounded, size: 18),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _systemPromptController.text =
                            LiveSettings.defaultSystemPrompt;
                        _liveSettings.useCustomSystemPrompt = true;
                      });
                      _autoSave();
                    },
                    icon: const Icon(Icons.restart_alt_rounded, size: 18),
                    label: const Text('Reset to default prompt'),
                  ),
                ],
              ),
            ],
          ),

          // 1h. Browser (Phase 2).
          _buildSettingsCard(
            icon: Icons.public_rounded,
            title: 'Browser',
            subtitle: 'In-app background browser the agent can drive',
            isDark: isDark,
            children: [
              const Text(
                'Tabs and logins persist across restarts — the browser keeps its own cookies and storage, and tab state is saved after every change. The home preview card appears only while the agent is working in the browser, and you can take over at any time.',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: () async {
                      await BrowserService.instance.load();
                      if (mounted) {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const BrowserScreen(),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                    label: const Text('Open browser'),
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: () async {
                      final service = BrowserService.instance;
                      await service.load();
                      service.tabs.clear();
                      await service.newTab();
                      await service.setAgentActive(false);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Browser tabs reset to Google.'),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('Reset tabs'),
                  ),
                ],
              ),
            ],
          ),

          _buildSectionHeader('AI Engine'),
          // 2. AI Engine Config Card
          _buildSettingsCard(
            icon: Icons.psychology_outlined,
            title: 'AI Engine Configuration',
            subtitle: 'Supports any OpenAI-compatible API endpoint',
            isDark: isDark,
            children: [
              TextField(
                controller: _apiKeyController,
                decoration: _buildInputDecoration(
                  labelText: 'API Key',
                  hintText: 'sk-...',
                  prefixIcon: const Icon(Icons.key_rounded, size: 18),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureKey ? Icons.visibility_off : Icons.visibility,
                      size: 18,
                    ),
                    onPressed: () => setState(() => _obscureKey = !_obscureKey),
                  ),
                ),
                obscureText: _obscureKey,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _baseUrlController,
                decoration: _buildInputDecoration(
                  labelText: 'API Base URL',
                  hintText: 'https://api.deepseek.com',
                  prefixIcon: const Icon(Icons.dns_rounded, size: 18),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ActionChip(
                    label: const Text(
                      'Local Server',
                      style: TextStyle(fontSize: 11),
                    ),
                    tooltip: 'For local Llama.cpp or LM Studio',
                    onPressed: () =>
                        _baseUrlController.text = 'http://192.168.1.X:8080/v1',
                  ),
                  ActionChip(
                    label: const Text(
                      'Ollama Cloud',
                      style: TextStyle(fontSize: 11),
                    ),
                    onPressed: () {
                      _baseUrlController.text = 'https://ollama.com/v1';
                      _modelController.text = 'gemma3:4b';
                    },
                  ),
                  ActionChip(
                    label: const Text(
                      'DeepSeek',
                      style: TextStyle(fontSize: 11),
                    ),
                    onPressed: () =>
                        _baseUrlController.text = 'https://api.deepseek.com',
                  ),
                  ActionChip(
                    label: const Text('Groq', style: TextStyle(fontSize: 11)),
                    onPressed: () => _baseUrlController.text =
                        'https://api.groq.com/openai/v1',
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.memory_rounded, size: 16),
                    label: const Text('NVIDIA', style: TextStyle(fontSize: 11)),
                    tooltip: 'NVIDIA NIM free endpoints',
                    onPressed: () {
                      _baseUrlController.text = AiService.nvidiaBaseUrl;
                      _modelController.text = AiService.nvidiaDefaultModel;
                    },
                  ),
                  ActionChip(
                    label: const Text('Custom', style: TextStyle(fontSize: 11)),
                    tooltip: 'Clear fields',
                    onPressed: () {
                      _baseUrlController.clear();
                      _apiKeyController.clear();
                      _modelController.clear();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _modelController,
                      decoration: _buildInputDecoration(
                        labelText: 'Model',
                        hintText: 'deepseek-chat',
                        prefixIcon: const Icon(
                          Icons.smart_toy_rounded,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _fetchModels,
                    icon: const Icon(
                      Icons.cloud_download,
                      size: 18,
                      color: Colors.white,
                    ),
                    label: const Text(
                      'Fetch',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 14,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),

          // 3. Parameters & Tuning Card
          _buildSettingsCard(
            icon: Icons.tune_outlined,
            title: 'Tuning & Boundaries',
            subtitle: 'Configure LLM agent parameters',
            isDark: isDark,
            children: [
              SwitchListTile(
                title: const Text('Disable Maximum Steps'),
                subtitle: const Text(
                  '⚠️ Can cause infinite loops.',
                  style: TextStyle(color: Colors.orange, fontSize: 12),
                ),
                value: _disableMaxSteps,
                onChanged: (bool value) {
                  setState(() {
                    _disableMaxSteps = value;
                  });
                  _autoSave();
                },
                contentPadding: EdgeInsets.zero,
              ),
              if (!_disableMaxSteps) ...[
                const SizedBox(height: 8),
                Text(
                  'Maximum Steps Per Task: ${_maxSteps.toInt()}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w500,
                    fontSize: 13,
                  ),
                ),
                Slider(
                  value: _maxSteps,
                  min: 5,
                  max: 50,
                  divisions: 45,
                  label: _maxSteps.toInt().toString(),
                  onChanged: (value) {
                    setState(() {
                      _maxSteps = value;
                    });
                  },
                  onChangeEnd: (value) {
                    _autoSave();
                  },
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _maxTokensController,
                keyboardType: TextInputType.number,
                decoration: _buildInputDecoration(
                  labelText: 'Context Limit (Max Tokens)',
                  hintText: '1024',
                  prefixIcon: const Icon(Icons.token_rounded, size: 18),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Temperature: ${_temperature.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontWeight: FontWeight.w500,
                  fontSize: 13,
                ),
              ),
              Slider(
                value: _temperature,
                min: 0.0,
                max: 2.0,
                divisions: 20,
                label: _temperature.toStringAsFixed(2),
                onChanged: (value) {
                  setState(() {
                    _temperature = value;
                  });
                },
                onChangeEnd: (value) {
                  _autoSave();
                },
              ),
            ],
          ),

          // 4. Behavior & Extensions Card
          _buildSettingsCard(
            icon: Icons.extension_outlined,
            title: 'Behavior & Extensions',
            subtitle: 'Additional feature flags and overlay options',
            isDark: isDark,
            children: [
              SwitchListTile(
                title: const Text('Use Screen Compression'),
                subtitle: const Text(
                  'Removes duplicate elements to save tokens',
                ),
                value: _useScreenCompression,
                onChanged: (bool value) {
                  setState(() {
                    _useScreenCompression = value;
                  });
                  _autoSave();
                },
                contentPadding: EdgeInsets.zero,
              ),
              SwitchListTile(
                title: const Text('Send System Prompt'),
                subtitle: const Text('Turn off for custom LoRA fine-tunes'),
                value: _useSystemPrompt,
                onChanged: (bool value) {
                  setState(() {
                    _useSystemPrompt = value;
                  });
                  _autoSave();
                },
                contentPadding: EdgeInsets.zero,
              ),
              SwitchListTile(
                  title: const Text('Enable Floating Agent Icon'),
                  subtitle: const Text('Assign tasks without opening the app'),
                  value: _floatingIconEnabled,
                  onChanged: (val) async {
                    if (val) {
                      bool? isGranted =
                          await FlutterOverlayWindow.isPermissionGranted();
                      if (isGranted != true) {
                        bool? result =
                            await FlutterOverlayWindow.requestPermission();
                        if (result != true) {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Permission to draw over other apps is required.',
                                ),
                              ),
                            );
                          }
                          return;
                        }
                      }
                      if (await FlutterOverlayWindow.isActive() == false) {
                        await FlutterOverlayWindow.showOverlay(
                          enableDrag: true,
                          overlayTitle: "Rakib Assistant",
                          overlayContent: "Floating Assistant",
                          flag: OverlayFlag.focusPointer,
                          alignment: OverlayAlignment.centerRight,
                          visibility: NotificationVisibility.visibilitySecret,
                          positionGravity: PositionGravity.auto,
                          startPosition: const OverlayPosition(0, 200),
                          width: 56,
                          height: 56,
                        );
                      }
                    } else {
                      if (await FlutterOverlayWindow.isActive() == true) {
                        await FlutterOverlayWindow.closeOverlay();
                      }
                    }
                    setState(() => _floatingIconEnabled = val);
                    _autoSave();
                  },
                  contentPadding: EdgeInsets.zero,
                ),
            ],
          ),

          _buildSectionHeader('Telegram'),
          // 5. Telegram Remote Access Card
          _buildSettingsCard(
            icon: Icons.send_and_archive_outlined,
            title: 'Telegram Remote Access',
            subtitle: 'Control your agent remotely from anywhere',
            isDark: isDark,
            children: [
              TextField(
                controller: _telegramTokenController,
                decoration: _buildInputDecoration(
                  labelText: 'Telegram Bot Token',
                  hintText: '123456:ABC-DEF1234ghIkl-zyx57W2v1u123ew11',
                  prefixIcon: const Icon(Icons.send_rounded, size: 18),
                ),
              ),
              SwitchListTile(
                title: const Text('Enable Telegram Bot'),
                subtitle: const Text('Allows remote control via Telegram chat'),
                value: _telegramEnabled,
                onChanged: (val) {
                  setState(() => _telegramEnabled = val);
                  _autoSave();
                },
                contentPadding: EdgeInsets.zero,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _telegramAllowlistController,
                decoration: _buildInputDecoration(
                  labelText: 'Allowed chat id (required)',
                  hintText: 'e.g. 123456789',
                  prefixIcon: const Icon(Icons.shield_rounded, size: 18),
                ),
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 6),
              const Text(
                'Only this Telegram chat can command the assistant. '
                'Send /start to the bot and it will reply with your chat id. '
                'Empty = the bot refuses everyone.',
                style: TextStyle(fontSize: 12),
              ),
              SwitchListTile(
                title: const Text('Share contact details to Telegram'),
                subtitle: const Text(
                  'OFF by default: Telegram only gets "Found N contacts". '
                  'Turn on to send names/numbers to the allowlisted chat.',
                ),
                value: _telegramShareContactDetails,
                onChanged: (val) {
                  setState(() => _telegramShareContactDetails = val);
                  _autoSave();
                },
                contentPadding: EdgeInsets.zero,
              ),
              SwitchListTile(
                title: const Text('Telegram trusted mode'),
                subtitle: const Text(
                  'OFF by default: calls, SMS and shell commands from '
                  'Telegram need a YES reply first. Only enable if you '
                  'understand the risk.',
                ),
                value: _telegramTrustedMode,
                onChanged: (val) {
                  setState(() => _telegramTrustedMode = val);
                  _autoSave();
                },
                contentPadding: EdgeInsets.zero,
              ),
            ],
          ),

          _buildSectionHeader('Permissions'),
          // 6. Accessibility Screen Control Card
          _buildSettingsCard(
            icon: Icons.visibility_outlined,
            title: 'Screen Control (Accessibility)',
            subtitle: 'Required to read screen and perform automated clicks',
            isDark: isDark,
            children: [_buildAccessibilityCard()],
          ),

          // 7. System Permissions Card
          _buildSettingsCard(
            icon: Icons.security_outlined,
            title: 'App Permissions',
            subtitle: 'Required for automation, microphone, and contacts',
            isDark: isDark,
            children: _buildPermissionTiles(),
          ),

          // 8. Task History Card
          _buildSettingsCard(
            icon: Icons.history_outlined,
            title: 'Execution logs',
            subtitle: 'View history of tasks and token analytics',
            isDark: isDark,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('View Task History'),
                subtitle: const Text(
                  'Access complete trace of execution steps',
                ),
                trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const TaskHistoryScreen(),
                    ),
                  );
                },
              ),
            ],
          ),

          // 8b. Privacy + diagnostics card (audit §7 item 9).
          _buildSettingsCard(
            icon: Icons.privacy_tip_outlined,
            title: 'Privacy',
            subtitle: 'What leaves your device',
            isDark: isDark,
            children: [
              const Text(PermissionInfo.privacyDisclosure),
              SwitchListTile(
                title: const Text('Verbose debug logging'),
                subtitle: const Text(
                  'OFF by default. When on, short status lines are written '
                  'to logcat — never message text, contacts or screen dumps.',
                ),
                value: _debugLogging,
                onChanged: (val) {
                  setState(() => _debugLogging = val);
                  _autoSave();
                },
                contentPadding: EdgeInsets.zero,
              ),
            ],
          ),

          _buildSectionHeader('About'),
          // 9. About / Links Card
          _buildSettingsCard(
            icon: Icons.info_outline_rounded,
            title: 'About Rakib Assistant',
            subtitle: 'Resources and repository access',
            isDark: isDark,
            children: [
              const ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Rakibul'),
                subtitle: Text('Creator of Rakib Assistant'),
                leading: Icon(Icons.person_rounded),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Rakib BD1 on YouTube'),
                subtitle: const Text('youtube.com/@rakibbd2'),
                leading: const Icon(
                  Icons.play_circle_fill_rounded,
                  color: Colors.red,
                ),
                onTap: () {
                  launchUrl(
                    Uri.parse('https://www.youtube.com/@rakibbd2'),
                    mode: LaunchMode.externalApplication,
                  );
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('mr4425390@gmail.com'),
                subtitle: const Text('Email'),
                leading: const Icon(Icons.email_rounded),
                onTap: () {
                  launchUrl(Uri.parse('mailto:mr4425390@gmail.com'));
                },
              ),
              const ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Version 2.0.0'),
                subtitle: Text('Rakib Assistant — Phase 2 (live voice, browser, relay mode)'),
                leading: Icon(Icons.info_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _buildPermissionTiles() {
    final permissionMap = {
      'Microphone': Permission.microphone,
      'Contacts': Permission.contacts,
      'Phone': Permission.phone,
      'SMS': Permission.sms,
      'Notifications': Permission.notification,
    };

    final icons = {
      'Microphone': Icons.mic,
      'Contacts': Icons.contacts,
      'Phone': Icons.phone,
      'SMS': Icons.sms,
      'Notifications': Icons.notifications,
      'Photos': Icons.photo_library,
      'Media videos': Icons.video_library,
    };

    final whyByName = {
      for (final info in PermissionInfo.all) info.title.split(' (').first: info.why,
    };
    final list = permissionMap.entries.map((entry) {
      final status = _permissions[entry.key];
      final isGranted = status?.isGranted ?? false;

      final statusText = isGranted
          ? 'Granted'
          : (status?.isDenied ?? true
                ? 'Not granted'
                : 'Denied permanently');
      return ListTile(
        leading: Icon(icons[entry.key]),
        title: Text(entry.key),
        subtitle: Text(
          '${whyByName[entry.key] ?? ''} ($statusText)',
          style: const TextStyle(fontSize: 12),
        ),
        trailing: isGranted
            ? Icon(
                Icons.check_circle,
                color: Theme.of(context).colorScheme.primary,
              )
            : TextButton(
                onPressed: () => _requestPermission(entry.key, entry.value),
                child: const Text('Grant'),
              ),
      );
    }).toList();

    // Phase 5 item 9: File Manager (all-files access) — the agent
    // needs it to read/write files for tasks. Granted in system
    // Settings (Android does not allow a runtime prompt for this).
    list.add(
      ListTile(
        leading: const Icon(Icons.folder_rounded),
        title: const Text('File Manager (all files)'),
        subtitle: Text(
          _allFilesGranted
              ? 'Granted — the agent can read and write files.'
              : 'Not granted — needed for file tasks (open, save, attach).',
          style: const TextStyle(fontSize: 12),
        ),
        trailing: _allFilesGranted
            ? Icon(
                Icons.check_circle,
                color: Theme.of(context).colorScheme.primary,
              )
            : TextButton(
                onPressed: () async {
                  await NativeAssistant.openAllFilesSettings();
                  await _refreshAssistantStatus();
                },
                child: const Text('Grant'),
              ),
      ),
    );

    list.add(
      ListTile(
        leading: const Icon(Icons.layers),
        title: const Text('Display Over Other Apps (Floating Bubble)'),
          trailing: _isOverlayPermissionGranted
              ? Icon(
                  Icons.check_circle,
                  color: Theme.of(context).colorScheme.primary,
                )
              : TextButton(
                  onPressed: () async {
                    await FlutterOverlayWindow.requestPermission();
                    final granted =
                        await FlutterOverlayWindow.isPermissionGranted();
                    setState(() {
                      _isOverlayPermissionGranted = granted;
                    });
                  },
                  child: const Text('Grant'),
                ),
        subtitle: Text(
          _isOverlayPermissionGranted ? 'Granted' : 'Not granted',
          style: TextStyle(
            color: _isOverlayPermissionGranted
                ? Theme.of(context).colorScheme.primary
                : Colors.orange,
            fontSize: 12,
          ),
        ),
      ),
    );

    return list;
  }

  Widget _buildAccessibilityCard() {
    return FutureBuilder<bool>(
      future: widget.screenAutomationService.isServiceRunning(),
      builder: (context, snapshot) {
        final isRunning = snapshot.data ?? false;

        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isRunning ? Icons.visibility : Icons.visibility_off,
                      color: isRunning ? Colors.green : Colors.grey,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      isRunning
                          ? 'Screen Control is active'
                          : 'Screen Control is disabled',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: isRunning ? Colors.green : Colors.grey,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (!isRunning) ...[
                  const Text(
                    'Tap below to open Accessibility Settings, then find "Rakib Assistant Screen Control" and enable it.',
                    style: TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await widget.screenAutomationService
                          .openAccessibilitySettings();
                    },
                    icon: const Icon(Icons.settings),
                    label: const Text('Open Accessibility Settings'),
                  ),
                ] else ...[
                  Text(
                    'Can read screen, tap, scroll, and type in other apps',
                    style: TextStyle(color: Colors.green[700], fontSize: 13),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

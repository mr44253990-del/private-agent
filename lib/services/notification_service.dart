import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Phase 4 — richer, smarter notifications.
///
/// Channels (grouped sensibly, stable ids — never rename an id, users
/// may have changed its settings):
/// - [liveSessionChannelId] "Live Sessions": the ongoing live-voice
///   session (model + status, End button). High importance, ongoing.
/// - [listeningChannelId] "Listening": hands-free listening status.
///   Low importance, ongoing while hands-free is on.
/// - [taskCompletionChannelId] "Task Completions": task AND individual
///   action completions (kept from Phase 1–3 — same id, so existing
///   user settings survive). Max importance, grouped.
///
/// Android 16: POST_NOTIFICATIONS is declared in the manifest and
/// requested at runtime (onboarding + [requestPermission]); every show
/// method no-ops gracefully when permission is denied. The plugin
/// version (flutter_local_notifications ^18) supports Android 16.
///
/// The live notification's End button routes back to whoever owns the
/// live session through [onEndLiveRequested] — Home sets it when it
/// starts a session, the overlay isolate sets its own. Tapping the
/// notification body itself just opens the app (default behaviour).
class NotificationService {
  static const String liveSessionChannelId = 'live_session_channel';
  static const String listeningChannelId = 'listening_channel';
  static const String taskCompletionChannelId = 'task_completion_channel';

  /// Ongoing-notification ids (fixed, so updates replace, never stack).
  static const int liveSessionNotificationId = 100;
  static const int listeningNotificationId = 101;

  /// Set by the owner of the current live session (Home or the
  /// overlay isolate). Called when the user taps "End" on the live
  /// notification. Cleared when the session ends.
  static VoidCallback? onEndLiveRequested;

  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;
  bool? _notificationsAllowed;
  int _nextNotificationId = 1000;

  Future<void> init() async {
    if (_initialized) return;

    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const InitializationSettings initializationSettings =
        InitializationSettings(android: initializationSettingsAndroid);

    await _notificationsPlugin.initialize(
      initializationSettings,
      onDidReceiveNotificationResponse: _onNotificationResponse,
    );
    _initialized = true;
  }

  static void _onNotificationResponse(NotificationResponse response) {
    // The End button on the live-session notification.
    if (response.actionId == 'end_live' || response.payload == 'end_live') {
      onEndLiveRequested?.call();
    }
    // Every other tap just opens the app (default behaviour).
  }

  Future<bool> requestPermission() async {
    if (!_initialized) await init();
    if (_notificationsAllowed != null) return _notificationsAllowed!;

    final android = _notificationsPlugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final granted = await android?.requestNotificationsPermission();
    _notificationsAllowed = granted ?? true;
    return _notificationsAllowed!;
  }

  /// Android 13+ runtime state (null = unknown / pre-13 behaviour).
  Future<bool?> areNotificationsEnabled() async {
    if (!_initialized) await init();
    final android = _notificationsPlugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return android?.areNotificationsEnabled();
  }

  // ------------------------------------------------------------------
  // Live session (ongoing, End button)
  // ------------------------------------------------------------------

  /// Show (or update — same id, so it never stacks) the ongoing
  /// live-session notification: model actually in use + live status,
  /// with an End button. Call again with a new [status] to update it
  /// in place; updates do not re-alert ([onlyAlertOnce]).
  Future<void> showLiveSessionNotification({
    required String model,
    required String status,
  }) async {
    if (!_initialized) await init();
    if (!await requestPermission()) return;

    final androidDetails = AndroidNotificationDetails(
      liveSessionChannelId,
      'Live Sessions',
      channelDescription:
          'Ongoing live voice session — model, status, End button',
      importance: Importance.high,
      priority: Priority.high,
      ongoing: true,
      autoCancel: false,
      showWhen: false,
      onlyAlertOnce: true,
      category: AndroidNotificationCategory.status,
      styleInformation: BigTextStyleInformation('$status\nModel: $model'),
      actions: const [
        AndroidNotificationAction(
          'end_live',
          'End',
          showsUserInterface: false,
          cancelNotification: false,
        ),
      ],
    );

    await _notificationsPlugin.show(
      liveSessionNotificationId,
      'Live session — $model',
      status,
      NotificationDetails(android: androidDetails),
      payload: 'live_session',
    );
  }

  Future<void> cancelLiveSessionNotification() async {
    if (!_initialized) await init();
    await _notificationsPlugin.cancel(liveSessionNotificationId);
  }

  // ------------------------------------------------------------------
  // Listening / hands-free status (ongoing, low importance)
  // ------------------------------------------------------------------

  /// Ongoing "Listening" status while hands-free is on. Low
  /// importance on purpose: it is a status, not an alert.
  Future<void> showListeningNotification() async {
    if (!_initialized) await init();
    if (!await requestPermission()) return;

    const androidDetails = AndroidNotificationDetails(
      listeningChannelId,
      'Listening',
      channelDescription: 'Hands-free listening status',
      importance: Importance.low,
      priority: Priority.low,
      ongoing: true,
      autoCancel: false,
      showWhen: false,
      onlyAlertOnce: true,
      category: AndroidNotificationCategory.status,
    );

    await _notificationsPlugin.show(
      listeningNotificationId,
      'Rakib Assistant is listening',
      'Hands-free is on — speak any time. Tap to open.',
      const NotificationDetails(android: androidDetails),
      payload: 'listening',
    );
  }

  Future<void> cancelListeningNotification() async {
    if (!_initialized) await init();
    await _notificationsPlugin.cancel(listeningNotificationId);
  }

  // ------------------------------------------------------------------
  // Task / action completions (grouped)
  // ------------------------------------------------------------------

  Future<void> showTaskCompleteNotification(String title, String body) async {
    if (!_initialized) await init();
    if (!await requestPermission()) return;

    final AndroidNotificationDetails androidPlatformChannelSpecifics =
        AndroidNotificationDetails(
          taskCompletionChannelId,
          'Task Completions',
          channelDescription:
              'Notifications for when a task or action completes',
          importance: Importance.max,
          priority: Priority.high,
          playSound: true,
          enableVibration: true,
          category: AndroidNotificationCategory.status,
          groupKey: 'rakib_assistant_tasks',
          styleInformation: BigTextStyleInformation(body),
        );

    final NotificationDetails platformChannelSpecifics = NotificationDetails(
      android: androidPlatformChannelSpecifics,
    );

    await _notificationsPlugin.show(
      _nextNotificationId++,
      title,
      body,
      platformChannelSpecifics,
    );
  }

  /// A single action that finished (e.g. a live-session tool action).
  /// Same channel + group as task completion, so the user manages one
  /// "completions" channel; the title keeps actions distinct from
  /// whole tasks.
  Future<void> showActionCompleteNotification(String title, String body) async {
    if (!_initialized) await init();
    if (!await requestPermission()) return;

    final androidDetails = AndroidNotificationDetails(
      taskCompletionChannelId,
      'Task Completions',
      channelDescription: 'Notifications for when a task or action completes',
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.status,
      groupKey: 'rakib_assistant_tasks',
      styleInformation: BigTextStyleInformation(body),
    );

    await _notificationsPlugin.show(
      _nextNotificationId++,
      title,
      body,
      NotificationDetails(android: androidDetails),
    );
  }
}

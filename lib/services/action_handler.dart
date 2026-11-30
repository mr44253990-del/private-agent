import '../models/agent_action.dart';
import '../models/chat_message.dart';
import '../models/task_plan.dart';
import 'app_launcher_service.dart';
import 'browser_service.dart';
import 'contacts_service.dart';
import 'communication_service.dart';
import 'alarm_service.dart';
import 'system_control_service.dart';
import 'shizuku_service.dart';
import 'screen_automation_service.dart';
import 'task_executor.dart';
import 'ai_service.dart';

class ActionHandler {
  final AppLauncherService _appLauncher = AppLauncherService();
  final ContactsService _contacts = ContactsService();
  final CommunicationService _communication = CommunicationService();
  final AlarmService _alarm = AlarmService();
  final SystemControlService _systemControl = SystemControlService();
  final ShizukuService _shizuku = ShizukuService();
  final ScreenAutomationService _screenAutomation = ScreenAutomationService();

  ShizukuService get shizuku => _shizuku;
  ScreenAutomationService get screenAutomation => _screenAutomation;

  /// The currently running task executor, if any
  TaskExecutor? _currentExecutor;

  static const Set<String> _knownActions = {
    'open_app',
    'launch_package',
    'make_call',
    'send_sms',
    'search_contact',
    'set_alarm',
    'set_timer',
    'set_volume',
    'set_brightness',
    'run_adb_command',
    'send_email',
    'open_url',
    'open_browser',
    'read_screen',
    'click_element',
    'type_on_screen',
    'scroll_screen',
    'press_back',
    'execute_task',
  };

  /// Execute an action and return the result
  Future<AgentActionResult> execute(
    AgentAction action, {
    AiService? aiService,
    void Function(String)? onProgress,
    void Function(TaskPlan plan)? onPlanUpdate,
  }) async {
    try {
      String result;

      switch (action.action) {
        case 'open_app':
          result = await _appLauncher.openApp(
            action.params['app_name'] as String? ?? '',
          );
          break;

        case 'launch_package':
          final packageName = action.params['package_name'] as String? ?? '';
          result = await _appLauncher.openPackage(packageName);
          break;

        case 'make_call':
          result = await _communication.makeCall(
            contactName: action.params['contact_name'] as String?,
            phoneNumber: action.params['phone_number'] as String?,
          );
          break;

        case 'send_sms':
          result = await _communication.sendSms(
            contactName: action.params['contact_name'] as String?,
            phoneNumber: action.params['phone_number'] as String?,
            message: action.params['message'] as String? ?? '',
          );
          break;

        case 'search_contact':
          result = await _contacts.searchAndFormat(
            action.params['query'] as String? ?? '',
          );
          break;

        case 'set_alarm':
          result = await _alarm.setAlarm(
            hour: (action.params['hour'] as num?)?.toInt() ?? 0,
            minute: (action.params['minute'] as num?)?.toInt() ?? 0,
            label: action.params['label'] as String?,
          );
          break;

        case 'set_timer':
          result = await _alarm.setTimer(
            seconds: (action.params['seconds'] as num?)?.toInt() ?? 60,
            label: action.params['label'] as String?,
          );
          break;

        case 'set_volume':
          result = await _systemControl.setVolume(
            (action.params['level'] as num?)?.toInt() ?? 50,
          );
          break;

        case 'set_brightness':
          result = await _systemControl.setBrightness(
            (action.params['level'] as num?)?.toInt() ?? 50,
          );
          break;

        case 'run_adb_command':
          result = await _shizuku.runCommand(
            action.params['command'] as String? ?? '',
          );
          break;

        case 'send_email':
          result = await _communication.sendEmail(
            to: action.params['to'] as String? ?? '',
            subject: action.params['subject'] as String?,
            body: action.params['body'] as String?,
          );
          break;

        case 'open_url':
          result = await _appLauncher.openUrl(
            action.params['url'] as String? ?? '',
          );
          break;

        case 'open_browser':
          // Phase 2: open a page in the assistant's own background
          // browser (tabs + login persist). Previously there was no such
          // action at all — "open Google" fell through to open_url or to
          // plain text, so nothing happened inside the app.
          final browserUrl = action.params['url'] as String? ?? '';
          if (browserUrl.isEmpty) {
            result = 'No URL given to open in the browser.';
            break;
          }
          await BrowserService.instance.load();
          await BrowserService.instance.openUrl(browserUrl, asAgent: true);
          result = 'Opened $browserUrl in the assistant browser.';
          break;

        // ─── Screen Automation Actions ────────────────────────

        case 'read_screen':
          result = await _screenAutomation.getScreenDescription();
          break;

        case 'click_element':
          // Phase 2: verify-after-tap — snapshot the screen before the
          // tap, re-read it after, and only report success if something
          // actually changed. A tap that silently did nothing used to be
          // reported as success.
          final beforeClick = await _screenAutomation.getScreenDescription();
          final used = await _screenAutomation.clickElement(
            text: action.params['text'] as String?,
            x: (action.params['x'] as num?)?.toDouble(),
            y: (action.params['y'] as num?)?.toDouble(),
            bounds: (action.params['bounds'] as List?)
                ?.map((e) => (e as num).toInt())
                .toList(),
          );
          if (used == null) {
            result = 'Could not find "${action.params['text']}" to click';
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 500));
          final afterClick = await _screenAutomation.getScreenDescription();
          result = afterClick != beforeClick
              ? 'Clicked via $used (screen changed afterwards)'
              : 'Clicked via $used but the screen did not change — the tap may not have worked';
          break;

        case 'type_on_screen':
          final text = action.params['text'] as String? ?? '';
          final hint = action.params['field_hint'] as String?;
          final success = await _screenAutomation.typeText(text, fieldHint: hint);
          result = success ? 'Typed "$text"' : 'Could not type into field';
          break;

        case 'scroll_screen':
          final direction = action.params['direction'] as String? ?? 'down';
          final success = await _screenAutomation.scroll(direction);
          result = success ? 'Scrolled $direction' : 'Could not scroll';
          break;

        case 'press_back':
          final success = await _screenAutomation.pressBack();
          result = success ? 'Pressed back' : 'Could not press back';
          break;

        // ─── Multi-Step Task Execution ────────────────────────

        case 'execute_task':
          final goal = action.params['goal'] as String? ?? action.response;
          if (aiService == null) {
            result = 'AI service not available for task execution.';
            break;
          }
          _currentExecutor = TaskExecutor(
            aiService: aiService,
            screenService: _screenAutomation,
            appLauncher: _appLauncher,
            shizukuService: _shizuku,
            onProgress: onProgress,
            onPlanUpdate: onPlanUpdate,
          );
          result = await _currentExecutor!.executeTask(goal);
          _currentExecutor = null;
          break;

        default:
          result = action.response;
      }

      // Phase 2: success used to be hardcoded `true` — a "Could not
      // find…", "Cannot open…" or "Error…" result was still reported as
      // a completed task, which is why actions looked done while nothing
      // happened. Failure phrases now mean failure, and an action name
      // the assistant does not support is a failure, not a silent chat.
      final lower = result.toLowerCase();
      final failed =
          lower.startsWith('could not') ||
          lower.startsWith('cannot') ||
          lower.startsWith('error') ||
          lower.startsWith('failed') ||
          lower.contains('did not change') ||
          lower.contains('not available') ||
          lower.contains('no url given') ||
          (!_knownActions.contains(action.action) &&
              action.action != 'general_query');
      return AgentActionResult(
        actionType: action.action,
        success: !failed,
        details: failed && !_knownActions.contains(action.action)
            ? 'Unknown action "${action.action}" — the assistant cannot do that yet.'
            : result,
      );
    } catch (e) {
      return AgentActionResult(
        actionType: action.action,
        success: false,
        details: 'Error: $e',
      );
    }
  }

  /// Cancel the currently running task
  void cancelTask() {
    _currentExecutor?.cancel();
  }
}

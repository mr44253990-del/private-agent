import 'package:flutter_test/flutter_test.dart';
import 'package:private_agent/config/app_themes.dart';
import 'package:private_agent/config/permission_info.dart';
import 'package:private_agent/models/task_plan.dart';
import 'package:private_agent/services/app_log.dart';
import 'package:private_agent/services/parallel_runner.dart';
import 'package:private_agent/services/screen_automation_service.dart';
import 'package:private_agent/services/voice_engine.dart';

void main() {
  group('P0-2 redaction helper', () {
    test('redacts a password-like editable node', () {
      final out = ScreenAutomationService.redactSensitiveText('hunter2', {
        'className': 'EditText',
        'viewId': 'com.example:id/password',
        'isEditable': true,
      });
      expect(out, '••••••');
    });

    test('redacts a 6-digit OTP-looking value in an editable field', () {
      final out = ScreenAutomationService.redactSensitiveText('483920', {
        'className': 'EditText',
        'viewId': 'com.example:id/otp',
        'isEditable': true,
      });
      expect(out, '••••••');
    });

    test('leaves normal visible text alone', () {
      final out = ScreenAutomationService.redactSensitiveText('Hello world', {
        'className': 'TextView',
        'viewId': '',
        'isEditable': false,
      });
      expect(out, 'Hello world');
    });
  });

  group('Task plan / blackboard', () {
    test('progress counts done + skipped steps', () {
      final plan = TaskPlan(
        goal: 'test',
        steps: [
          PlanStep(
            id: '1',
            description: 'a',
            actionHint: '',
            verification: '',
            status: PlanStepStatus.done,
          ),
          PlanStep(
            id: '2',
            description: 'b',
            actionHint: '',
            verification: '',
            status: PlanStepStatus.pending,
          ),
        ],
      );
      expect(plan.progress, 0.5);
      expect(plan.currentStep?.id, '2');
      plan.blackboard['contact'] = 'Mom 555-1234';
      expect(plan.blackboardSummary, contains('contact = Mom 555-1234'));
    });

    test('PlanStep round-trips through JSON', () {
      final step = PlanStep(
        id: '1',
        description: 'Open YouTube',
        actionHint: 'open_app YouTube',
        verification: 'YouTube is visible',
        dependsOn: const [],
        independent: false,
      );
      final restored = PlanStep.fromJson(step.toJson());
      expect(restored.description, 'Open YouTube');
      expect(restored.verification, 'YouTube is visible');
    });
  });

  group('Parallel runner', () {
    test('collects results and keeps failures isolated', () async {
      final results = await ParallelRunner.runCollect<String>([
        () async => 'ok-1',
        () async => throw Exception('boom'),
        () async => 'ok-3',
      ]);
      expect(results.length, 3);
      expect(results[0].succeeded, isTrue);
      expect(results[0].value, 'ok-1');
      expect(results[1].succeeded, isFalse);
      expect(results[2].value, 'ok-3');
    });
  });

  group('Themes', () {
    test('four themes exist and unknown ids fall back to Midnight', () {
      expect(AppThemes.all.length, 4);
      expect(AppThemes.byId('ocean').name, 'Ocean');
      expect(AppThemes.byId('nope').id, 'midnight');
    });
  });

  group('Voice engine ids', () {
    test('unknown engine ids fall back to system', () {
      expect(SttEngineIdLabel.fromId('vosk'), SttEngineId.vosk);
      expect(SttEngineIdLabel.fromId('bogus'), SttEngineId.system);
      expect(TtsEngineIdLabel.fromId('piper'), TtsEngineId.piper);
      expect(TtsEngineIdLabel.fromId('bogus'), TtsEngineId.system);
    });

    test('system STT is labelled as not private', () {
      expect(SttEngineId.system.label, contains('not private'));
    });
  });

  group('Piper ABI gate (crashfix 2026-11-30)', () {
    test('Piper native lib is arm64-only, so it is unsupported here', () {
      // The test host is Linux x86_64, not androidArm64 — the gate must
      // report unsupported and isAvailable must be false without
      // touching FFI or the filesystem.
      expect(PiperTtsEngine.piperNativeSupported, isFalse);
      expect(
        PiperTtsEngine().unavailableReason,
        contains('arm64-only'),
      );
    });

    test('Piper reports unavailable on a non-arm64 ABI', () async {
      expect(await PiperTtsEngine().isAvailable, isFalse);
    });
  });

  group('Logging', () {
    test('truncateForLog caps at 120 chars', () {
      final long = 'x' * 500;
      expect(truncateForLog(long).length, 121);
      expect(truncateForLog('short'), 'short');
    });
  });

  group('Permission info', () {
    test('every permission has a why text and the disclosure is present', () {
      expect(PermissionInfo.all.length, greaterThanOrEqualTo(7));
      for (final info in PermissionInfo.all) {
        expect(info.why.isNotEmpty, isTrue);
      }
      expect(PermissionInfo.privacyDisclosure, contains('Password'));
    });
  });
}

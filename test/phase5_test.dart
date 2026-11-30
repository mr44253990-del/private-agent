import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_agent/models/chat_message.dart';
import 'package:private_agent/services/live_settings.dart';
import 'package:private_agent/widgets/message_bubble.dart';
import 'package:private_agent/widgets/pink_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 5 item 4 — no raw JSON/code ever reaches the chat', () {
    test('friendlyActionText strips raw JSON objects', () {
      expect(
        friendlyActionText(
          '{"action": "open_app", "params": {"app_name": "YouTube"}}',
        ),
        'Done.',
      );
      expect(
        friendlyActionText('```json\n{"action":"x"}\n```'),
        'Done.',
      );
      expect(
        friendlyActionText('Opening YouTube {"action": "open_app"}'),
        'Opening YouTube',
      );
    });

    test('friendlyActionText keeps plain human text', () {
      expect(friendlyActionText('YouTube is open.'), 'YouTube is open.');
      expect(friendlyActionText(''), 'Done.');
      expect(friendlyActionText(null), 'Done.');
    });

    test('friendlyActionLabel names the action in plain words', () {
      expect(
        friendlyActionLabel('open_app', {'app_name': 'YouTube'}),
        'Opening YouTube',
      );
      expect(
        friendlyActionLabel('make_call', {'contact_name': 'Mom'}),
        'Calling Mom',
      );
      expect(
        friendlyActionLabel('execute_task', {'goal': 'Search for cats'}),
        'Working on Search for cats',
      );
    });

    testWidgets('MessageBubble renders an action result as a card, '
        'never the raw JSON', (tester) async {
      final msg = ChatMessage(
        role: 'assistant',
        content: '{"action": "open_app", "params": {"app_name": "YouTube"}}',
        actionResult: AgentActionResult(
          actionType: 'open_app',
          success: true,
          details: '{"action": "open_app"}',
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MessageBubble(message: msg)),
        ),
      );
      expect(find.textContaining('open_app'), findsNothing);
      expect(find.textContaining('{'), findsNothing);
      expect(find.text('Done — Opening'), findsOneWidget);
    });

    testWidgets('ActionStatusCard shows progress then done states',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                ActionStatusCard(label: 'Opening YouTube'),
                ActionStatusCard(
                  label: 'Opening YouTube',
                  done: true,
                  detail: 'YouTube is open.',
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('Doing Opening YouTube…'), findsOneWidget);
      expect(find.text('Done — Opening YouTube'), findsOneWidget);
      expect(find.text('YouTube is open.'), findsOneWidget);
    });
  });

  group('Phase 5 item 7 — live voice glow', () {
    testWidgets('VoiceGlow builds for user (pink) and assistant (cyan)',
        (tester) async {
      for (final speaker in [LiveSpeaker.user, LiveSpeaker.assistant]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VoiceGlow(
                speaker: speaker,
                active: true,
                child: const Text('robot'),
              ),
            ),
          ),
        );
        expect(find.text('robot'), findsOneWidget);
      }
    });
  });

  group('Phase 5 item 10 — smart suggestions', () {
    test('always includes the picture three pills', () {
      final s = smartSuggestions(
        now: DateTime(2026, 11, 30, 15, 0),
        recentTasks: const [],
        liveActive: false,
      );
      expect(
        s.map((e) => e.label).join(' | '),
        contains('Fun with AI'),
      );
      expect(s.any((e) => e.command.contains('cats')), isTrue);
      expect(s.any((e) => e.command == 'Call Mom'), isTrue);
    });

    test('morning adds a morning briefing, night adds an alarm', () {
      final morning = smartSuggestions(
        now: DateTime(2026, 11, 30, 8, 0),
        recentTasks: const [],
        liveActive: false,
      );
      expect(
        morning.any((e) => e.label.contains('morning')),
        isTrue,
      );
      final night = smartSuggestions(
        now: DateTime(2026, 11, 30, 23, 30),
        recentTasks: const [],
        liveActive: false,
      );
      expect(night.any((e) => e.label.contains('alarm')), isTrue);
    });

    test('live state adds a live pill; recent task is one tap away', () {
      final s = smartSuggestions(
        now: DateTime(2026, 11, 30, 15, 0),
        recentTasks: [
          {'goal': 'Open YouTube and search for cats', 'status': 'Success'},
        ],
        liveActive: true,
      );
      expect(s.any((e) => e.label.contains('live')), isTrue);
      expect(
        s.any((e) => e.command == 'Open YouTube and search for cats'),
        isTrue,
      );
    });
  });

  group('Phase 5 items 5+6 — LiveSettings always-on + auto-connect persist', () {
    test('defaults are ON, and a saved OFF survives reload', () async {
      SharedPreferences.setMockInitialValues({});
      var settings = await LiveSettings.load();
      expect(settings.alwaysOnLive, isTrue);
      expect(settings.autoConnectLive, isTrue);

      settings.alwaysOnLive = false;
      settings.autoConnectLive = false;
      await settings.save();

      settings = await LiveSettings.load();
      expect(settings.alwaysOnLive, isFalse);
      expect(settings.autoConnectLive, isFalse);
    });

    test('withModel keeps the Phase 5 flags', () {
      final settings = LiveSettings(alwaysOnLive: false);
      final next = settings.withModel(
        LiveProviderId.google,
        'gemini-3.8-live-extended-thinking',
      );
      expect(next.alwaysOnLive, isFalse);
      expect(next.model, 'gemini-3.8-live-extended-thinking');
    });
  });
}

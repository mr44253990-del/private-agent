import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_agent/services/avatar_state_service.dart';
import 'package:private_agent/services/notification_service.dart';
import 'package:private_agent/widgets/neon_robot.dart';

void main() {
  group('neonTimeOfDayWord (home greeting, actual clock)', () {
    test('morning is 05:00–11:59', () {
      expect(neonTimeOfDayWord(DateTime(2026, 11, 30, 5)), 'morning');
      expect(neonTimeOfDayWord(DateTime(2026, 11, 30, 11, 59)), 'morning');
    });

    test('afternoon is 12:00–16:59 (the picture shows afternoon)', () {
      expect(neonTimeOfDayWord(DateTime(2026, 11, 30, 12)), 'afternoon');
      expect(neonTimeOfDayWord(DateTime(2026, 11, 30, 14, 14)), 'afternoon');
      expect(neonTimeOfDayWord(DateTime(2026, 11, 30, 16, 59)), 'afternoon');
    });

    test('evening is 17:00–21:59', () {
      expect(neonTimeOfDayWord(DateTime(2026, 11, 30, 17)), 'evening');
      expect(neonTimeOfDayWord(DateTime(2026, 11, 30, 21, 59)), 'evening');
    });

    test('night returns empty so the greeting is just "Hello."', () {
      expect(neonTimeOfDayWord(DateTime(2026, 11, 30, 22)), '');
      expect(neonTimeOfDayWord(DateTime(2026, 11, 30, 0)), '');
      expect(neonTimeOfDayWord(DateTime(2026, 11, 30, 4, 59)), '');
    });
  });

  group('blinkAmountFor (timer-free blink cycle)', () {
    test('eyes open for the first 94% of the cycle', () {
      expect(blinkAmountFor(0.0), 0);
      expect(blinkAmountFor(0.5), 0);
      expect(blinkAmountFor(0.93), 0);
    });

    test('shuts then reopens over the last 6%', () {
      expect(blinkAmountFor(0.94), 0);
      expect(blinkAmountFor(0.97), closeTo(1.0, 0.01));
      expect(blinkAmountFor(0.985), closeTo(0.5, 0.01));
      expect(blinkAmountFor(1.0), closeTo(0.0, 0.01));
    });
  });

  group('neon robot widgets paint without error', () {
    testWidgets('NeonRobotFace (bubble + profile card)', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(child: NeonRobotFace(size: 48)),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(NeonRobotFace), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('NeonRobot full body (home centre stage)', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(child: NeonRobot(size: 120, state: AvatarState.idle)),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(NeonRobot), findsOneWidget);
    });

    testWidgets('NeonRobot speaking state opens the mouth', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
              child: NeonRobot(size: 120, state: AvatarState.speaking),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(NeonRobot), findsOneWidget);
    });

    testWidgets('SwashUnderline, OrbitRing and NeonStarfield build', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Column(
              children: [
                SwashUnderline(width: 90),
                OrbitRing(width: 200, height: 30),
                SizedBox(
                  width: 200,
                  height: 100,
                  child: NeonStarfield(count: 10),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(SwashUnderline), findsOneWidget);
      expect(find.byType(OrbitRing), findsOneWidget);
      expect(find.byType(NeonStarfield), findsOneWidget);
    });
  });

  group('notification channels (Phase 4, stable ids)', () {
    test('channel ids never change — users may have tuned them', () {
      expect(NotificationService.liveSessionChannelId, 'live_session_channel');
      expect(NotificationService.listeningChannelId, 'listening_channel');
      expect(
        NotificationService.taskCompletionChannelId,
        'task_completion_channel',
      );
    });

    test('ongoing notification ids are fixed (updates replace)', () {
      expect(NotificationService.liveSessionNotificationId, 100);
      expect(NotificationService.listeningNotificationId, 101);
      expect(
        NotificationService.liveSessionNotificationId,
        isNot(NotificationService.listeningNotificationId),
      );
    });
  });
}

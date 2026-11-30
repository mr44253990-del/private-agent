import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_agent/services/bubble_physics.dart';
import 'package:private_agent/services/live_errors.dart';
import 'package:private_agent/services/live_providers.dart';
import 'package:private_agent/services/live_settings.dart';
import 'package:private_agent/widgets/zero_gravity_float.dart';

void main() {
  group('Phase 4 — Gemini Live setup JSON shape (P0)', () {
    test('setup has model "models/<id>", AUDIO modality, prebuilt voice',
        () {
      final setup = buildGeminiSetup(
        model: 'gemini-3.8-live',
        voice: 'Puck',
        systemPrompt: 'Be helpful.',
      );
      expect(setup['model'], 'models/gemini-3.8-live');
      final gen = setup['generationConfig'] as Map<String, dynamic>;
      expect(gen['responseModalities'], ['AUDIO']);
      final speech = gen['speechConfig'] as Map<String, dynamic>;
      final voiceConfig = speech['voiceConfig'] as Map<String, dynamic>;
      final prebuilt =
          voiceConfig['prebuiltVoiceConfig'] as Map<String, dynamic>;
      expect(prebuilt['voiceName'], 'Puck');
      final instruction = setup['systemInstruction'] as Map<String, dynamic>;
      final parts = instruction['parts'] as List;
      expect((parts.first as Map)['text'], 'Be helpful.');
    });

    test('transcriptions are on and VAD config uses the real enum values',
        () {
      final setup = buildGeminiSetup(
        model: 'gemini-3.8-live-extended-thinking',
        voice: 'Kore',
        systemPrompt: 'x',
      );
      expect(setup, containsPair('inputAudioTranscription', {}));
      expect(setup, containsPair('outputAudioTranscription', {}));
      final vad =
          (setup['realtimeInputConfig'] as Map<String, dynamic>)['automaticActivityDetection']
              as Map<String, dynamic>;
      expect(vad['disabled'], isFalse);
      // Phase 3 sent bare "HIGH" — not a valid enum value. The
      // reference values are START_SENSITIVITY_HIGH / END_SENSITIVITY_HIGH.
      expect(vad['startOfSpeechSensitivity'], 'START_SENSITIVITY_HIGH');
      expect(vad['endOfSpeechSensitivity'], 'END_SENSITIVITY_HIGH');
      expect(vad['prefixPaddingMs'], 20);
      expect(vad['silenceDurationMs'], 500);
    });

    test('setup carries the tool declarations', () {
      final setup = buildGeminiSetup(
        model: 'gemini-3.8-live',
        voice: 'Puck',
        systemPrompt: 'x',
      );
      final tools = setup['tools'] as List;
      expect(tools, isNotEmpty);
      final decls =
          (tools.first as Map<String, dynamic>)['functionDeclarations']
              as List;
      expect(
        decls.map((d) => (d as Map)['name']),
        contains('open_app'),
      );
    });
  });

  group('Phase 4 — Gemini Live auth URL (?key=, never a header)', () {
    test('URL is the documented wss endpoint with ?key=', () {
      final uri = geminiLiveWsUri('DUMMY_KEY_FOR_TEST_ONLY');
      expect(uri.scheme, 'wss');
      expect(
        uri.toString(),
        startsWith(
          'wss://generativelanguage.googleapis.com/ws/'
          'google.ai.generativelanguage.v1beta.'
          'GenerativeService.BidiGenerateContent?key=',
        ),
      );
      expect(uri.queryParameters['key'], 'DUMMY_KEY_FOR_TEST_ONLY');
    });

    test('a key with URL-special characters is encoded and round-trips',
        () {
      const tricky = 'AIzaSyA+B/C=123';
      final uri = geminiLiveWsUri(tricky);
      expect(uri.queryParameters['key'], tricky);
      expect(uri.toString(), isNot(contains('key=AIzaSyA+B/C=123')));
    });
  });

  group('Phase 4 — Gemini toolResponse carries the server id', () {
    test('id is included when the server supplied one', () {
      final msg = buildGeminiToolResponse(
        name: 'open_app',
        id: 'call_abc123',
        result: 'Done.',
      );
      final fn =
          ((msg['toolResponse'] as Map)['functionResponses'] as List).first
              as Map<String, dynamic>;
      expect(fn['id'], 'call_abc123');
      expect(fn['name'], 'open_app');
      expect((fn['response'] as Map)['result'], 'Done.');
    });

    test('id is omitted — never fabricated — when the server gave none',
        () {
      final msg = buildGeminiToolResponse(
        name: 'open_app',
        result: 'Done.',
      );
      final fn =
          ((msg['toolResponse'] as Map)['functionResponses'] as List).first
              as Map<String, dynamic>;
      expect(fn.containsKey('id'), isFalse);
      expect(fn['name'], 'open_app');
    });
  });

  group('Phase 4 — error classification still works (Retry + fallback)',
      () {
    test('invalid key is never retried as a model problem', () {
      expect(
        classifyLiveFailure(Exception('401 Unauthorized')),
        LiveErrorKind.invalidKey,
      );
      expect(
        classifyLiveFailure(Exception('API key not valid')),
        LiveErrorKind.invalidKey,
      );
    });

    test('model-not-found (404) selects the next verified model', () {
      expect(
        classifyLiveFailure(Exception('404 Not Found')),
        LiveErrorKind.modelNotFound,
      );
      final fallbacks = LiveCatalog.fallbacksAfter(
        LiveProviderId.google,
        'gemini-3.8-live',
      );
      expect(fallbacks.first, 'gemini-3.8-live-extended-thinking');
      expect(fallbacks, isNot(contains('gemini-3.8-live')));
    });

    test('network and quota stay distinct from model-not-found', () {
      expect(
        classifyLiveFailure(Exception('SocketException: Failed host lookup')),
        LiveErrorKind.network,
      );
      expect(
        classifyLiveFailure(Exception('429 Too Many Requests')),
        LiveErrorKind.quota,
      );
      expect(
        classifyLiveFailure(Exception('RESOURCE_EXHAUSTED')),
        LiveErrorKind.quota,
      );
    });

    test('other verified provider ids are unchanged', () {
      expect(
        LiveCatalog.defaultModel(LiveProviderId.openAi),
        'gpt-realtime-2.1',
      );
      expect(
        LiveCatalog.models[LiveProviderId.deepgram]!.first,
        'gpt-4o-mini',
      );
    });
  });

  group('Phase 4 — bubble physics (pure math, no platform)', () {
    const screenWidth = 1080.0;

    test('nearest edge is picked by bubble centre', () {
      expect(
        BubblePhysics.nearestEdge(100, screenWidth),
        BubbleEdge.left,
      );
      expect(
        BubblePhysics.nearestEdge(980, screenWidth),
        BubbleEdge.right,
      );
      // Dead centre goes left (deterministic tie-break).
      expect(
        BubblePhysics.nearestEdge(screenWidth / 2, screenWidth),
        BubbleEdge.left,
      );
    });

    test('half-hide leaves exactly the sliver visible on each edge', () {
      // Left: bubble left edge sits (size - sliver) off-screen.
      expect(
        BubblePhysics.halfHiddenScreenX(BubbleEdge.left, screenWidth),
        -(BubblePhysics.bubbleSize - BubblePhysics.visibleSliver),
      );
      // Right: bubble right edge sits `sliver` inside the screen.
      expect(
        BubblePhysics.halfHiddenScreenX(BubbleEdge.right, screenWidth),
        screenWidth - BubblePhysics.visibleSliver,
      );
      expect(BubblePhysics.visibleSliver, 16);
      expect(BubblePhysics.bubbleSize, 56);
    });

    test('fully-visible edge positions are on-screen', () {
      expect(
        BubblePhysics.edgeScreenX(BubbleEdge.left, screenWidth),
        0,
      );
      expect(
        BubblePhysics.edgeScreenX(BubbleEdge.right, screenWidth),
        screenWidth - BubblePhysics.bubbleSize,
      );
    });

    test('layout-x conversion matches the right-aligned overlay gravity',
        () {
      // Overlay alignment is centerRight, so layout x is measured
      // from the right edge: layoutX = availableWidth - screenX.
      const available = screenWidth - BubblePhysics.bubbleSize;
      expect(
        BubblePhysics.layoutXFromScreenX(0, screenWidth),
        available,
      );
      expect(
        BubblePhysics.layoutXFromScreenX(
          screenWidth - BubblePhysics.bubbleSize,
          screenWidth,
        ),
        0,
      );
      expect(
        BubblePhysics.screenXFromLayoutX(0, screenWidth),
        screenWidth - BubblePhysics.bubbleSize,
      );
      // Round-trip.
      for (final sx in [0.0, 200.0, 540.0, 1024.0]) {
        expect(
          BubblePhysics.screenXFromLayoutX(
            BubblePhysics.layoutXFromScreenX(sx, screenWidth),
            screenWidth,
          ),
          closeTo(sx, 0.001),
        );
      }
    });

    test('a fling travels with momentum and stops at the edge', () {
      // A fast swipe covers real distance; a slow drag barely moves.
      final fast = BubblePhysics.flingTravel(1200, screenWidth);
      final slow = BubblePhysics.flingTravel(150, screenWidth);
      expect(fast, greaterThan(slow));
      expect(fast, greaterThan(100));
      // Never overshoots the whole screen.
      expect(
        BubblePhysics.flingTravel(10000, screenWidth),
        lessThanOrEqualTo(screenWidth),
      );
      // Direction is preserved by the caller (signed velocity).
      expect(BubblePhysics.flingTravel(-1200, screenWidth), equals(fast));
    });

    test('settle target: fling toward an edge half-hides there', () {
      final target = BubblePhysics.settleLayoutX(
        screenX: 300,
        velocityDpPerSec: 1500,
        screenWidth: screenWidth,
      );
      // Fast rightward fling from x=300 ends half-hidden on the right.
      expect(
        target,
        BubblePhysics.layoutXFromScreenX(
          BubblePhysics.halfHiddenScreenX(BubbleEdge.right, screenWidth),
          screenWidth,
        ),
      );
      final leftTarget = BubblePhysics.settleLayoutX(
        screenX: 700,
        velocityDpPerSec: -1500,
        screenWidth: screenWidth,
      );
      expect(
        leftTarget,
        BubblePhysics.layoutXFromScreenX(
          BubblePhysics.halfHiddenScreenX(BubbleEdge.left, screenWidth),
          screenWidth,
        ),
      );
    });
  });

  group('Phase 4 — zero-gravity float widget', () {
    testWidgets('avatar bobs gently and continuously', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ZeroGravityFloat(
              amplitude: 4,
              duration: Duration(milliseconds: 3600),
              child: SizedBox(width: 40, height: 40),
            ),
          ),
        ),
      );
      final first = _floatOffset(tester);
      await tester.pump(const Duration(milliseconds: 900));
      final moved = _floatOffset(tester);
      // A quarter-period in, the bob has moved from its start.
      expect(moved.dy, isNot(closeTo(first.dy, 0.01)));
      expect(moved.dy.abs(), lessThanOrEqualTo(4.01));
      // Still animating later (continuous, not one-shot).
      await tester.pump(const Duration(milliseconds: 1800));
      final later = _floatOffset(tester);
      expect(later.dy, isNot(closeTo(moved.dy, 0.01)));
    });
  });
}

/// Vertical offset applied by the ZeroGravityFloat under test.
Offset _floatOffset(WidgetTester tester) {
  final transform = tester.widget<Transform>(
    find.byType(Transform).first,
  );
  final matrix = transform.transform;
  return Offset(matrix.getTranslation().x, matrix.getTranslation().y);
}

import 'dart:convert';
import '../models/task_plan.dart';
import 'ai_service.dart';

/// Decomposes a goal into a 2-8 step plan with a verification note per step
/// (Phase 1 item (g) §9.1). Falls back to a single-step plan when the LLM
/// cannot decompose (no fake plan is invented).
class TaskPlanner {
  final AiService _aiService;
  TaskPlanner(this._aiService);

  static const String _plannerPrompt = '''
You decompose a phone task into a short plan. Reply with ONLY a JSON object:
{"steps": [{"id": "1", "description": "...", "actionHint": "open_app YouTube", "verification": "YouTube home screen is visible", "dependsOn": [], "independent": false}]}
Rules:
- 2 to 8 steps. Keep descriptions short (under 12 words).
- "verification" must say what should be visible on screen after the step, so the executor can check it worked.
- "independent": true ONLY for device actions that do not touch the screen at all (set alarm, set volume, set brightness). Screen taps, typing and scrolling are NEVER independent.
- "dependsOn": ids of steps that must finish first (usually the previous step).
- Do not include steps that are impossible on a phone.
''';

  Future<TaskPlan> plan(String goal) async {
    try {
      final res = await _aiService.sendTaskMessage(
        _plannerPrompt,
        'Decompose this task into steps:\n$goal',
      );
      final raw = res.content;
      final start = raw.indexOf('{');
      final end = raw.lastIndexOf('}');
      if (start == -1 || end <= start) throw const FormatException('no json');
      final decoded = jsonDecode(raw.substring(start, end + 1));
      final list = decoded['steps'] as List?;
      if (list == null || list.isEmpty) throw const FormatException('no steps');
      final steps = list
          .map((e) => PlanStep.fromJson(Map<String, dynamic>.from(e as Map)))
          .where((s) => s.description.isNotEmpty)
          .take(8)
          .toList();
      if (steps.isEmpty) throw const FormatException('empty plan');
      return TaskPlan(goal: goal, steps: steps);
    } catch (_) {
      // Fallback: single-step plan; the executor loop still verifies per step.
      return TaskPlan(
        goal: goal,
        steps: [
          PlanStep(
            id: '1',
            description: goal,
            actionHint: '',
            verification: 'The goal is visibly done on screen.',
          ),
        ],
      );
    }
  }
}

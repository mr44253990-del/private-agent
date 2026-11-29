/// Task plan / blackboard (Phase 1 item (g) §9.1).
///
/// Every multi-step task is first decomposed into a small plan (2-8 steps).
/// Each step carries a `verification` note: what should be true on screen
/// after the step. The blackboard carries facts between steps so later
/// steps do not re-derive them (e.g. "contact number = …").
enum PlanStepStatus { pending, running, done, failed, skipped }

class PlanStep {
  final String id;
  final String description;
  final String actionHint;
  final String verification;
  final List<String> dependsOn;
  final bool independent;
  PlanStepStatus status;
  String? result;

  PlanStep({
    required this.id,
    required this.description,
    required this.actionHint,
    required this.verification,
    this.dependsOn = const [],
    this.independent = false,
    this.status = PlanStepStatus.pending,
    this.result,
  });

  factory PlanStep.fromJson(Map<String, dynamic> json) => PlanStep(
    id: json['id'] as String? ?? '',
    description: json['description'] as String? ?? '',
    actionHint: json['actionHint'] as String? ?? '',
    verification: json['verification'] as String? ?? '',
    dependsOn:
        (json['dependsOn'] as List?)?.map((e) => e.toString()).toList() ??
        const [],
    independent: json['independent'] as bool? ?? false,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'description': description,
    'actionHint': actionHint,
    'verification': verification,
    'dependsOn': dependsOn,
    'independent': independent,
    'status': status.name,
    'result': result,
  };
}

class TaskPlan {
  final String goal;
  final List<PlanStep> steps;
  final Map<String, dynamic> blackboard = {};

  TaskPlan({required this.goal, required this.steps});

  double get progress {
    if (steps.isEmpty) return 0;
    final done = steps
        .where(
          (s) =>
              s.status == PlanStepStatus.done ||
              s.status == PlanStepStatus.skipped,
        )
        .length;
    return done / steps.length;
  }

  PlanStep? get currentStep {
    for (final s in steps) {
      if (s.status == PlanStepStatus.running ||
          s.status == PlanStepStatus.pending) {
        return s;
      }
    }
    return null;
  }

  /// Compact blackboard summary for the step prompt (keeps tokens low).
  String get blackboardSummary {
    if (blackboard.isEmpty) return 'none yet';
    return blackboard.entries.map((e) => '${e.key} = ${e.value}').join('; ');
  }
}

/// Honest outcome of a task — never report "Done" unless the last
/// verification passed (Phase 1 §9.4).
class TaskOutcome {
  final bool completed;
  final List<String> doneSteps;
  final List<String> failedSteps;
  final String summary;

  const TaskOutcome({
    required this.completed,
    required this.doneSteps,
    required this.failedSteps,
    required this.summary,
  });
}

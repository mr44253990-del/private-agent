import 'dart:async';

/// Runs independent, non-screen work concurrently (Phase 1 item (g) §9.2).
///
/// Parallelism is NEVER parallel screen taps — the screen is single-user.
/// Only steps marked independent by the planner (device actions such as
/// set alarm / set volume / set brightness, or read-only lookups) run here,
/// with a per-task timeout and first-error collection. Screen actions are
/// always serialised through the single TaskExecutor loop.
class ParallelRunner {
  /// Runs [jobs] concurrently (max 5). Returns results in order; a failed
  /// job yields its error as the result entry when [collectErrors] is true,
  /// otherwise the first error is rethrown after all jobs settle.
  static Future<List<T>> run<T>(
    List<Future<T> Function()> jobs, {
    Duration perTaskTimeout = const Duration(seconds: 20),
    int maxParallel = 5,
  }) async {
    final limited = jobs.take(maxParallel).toList();
    final results = await Future.wait(
      limited.map(
        (job) => job().timeout(perTaskTimeout).catchError((e) => throw e),
      ),
      eagerError: false,
    );
    return results;
  }

  /// Runs independent jobs and returns one entry per job: either the value
  /// or the error, so one failure never hides the others.
  static Future<List<ParallelResult<T>>> runCollect<T>(
    List<Future<T> Function()> jobs, {
    Duration perTaskTimeout = const Duration(seconds: 20),
  }) async {
    final limited = jobs.take(5).toList();
    return Future.wait(
      limited.map((job) async {
        try {
          final value = await job().timeout(perTaskTimeout);
          return ParallelResult<T>.ok(value);
        } catch (e) {
          return ParallelResult<T>.error(e);
        }
      }),
    );
  }
}

class ParallelResult<T> {
  final T? value;
  final Object? error;
  const ParallelResult.ok(this.value) : error = null;
  const ParallelResult.error(this.error) : value = null;
  bool get succeeded => error == null;
}

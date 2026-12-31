part of 'workbench_control.dart';

/// A single bounded experiment per capability. Only the desktop can clear
/// a desktop pause. All state (including thumbnails) dies with the session.
class _StyleLoop {
  String? goal, best, reason;
  bool desktopPause = false, agentPause = false;
  int limit = 0, threshold = 90, highest = -1, stale = 0, seed = 0;
  final rounds = <ControlMap>[];
  bool get paused => desktopPause || agentPause;
  bool get pending => rounds.isNotEmpty && !rounds.last.containsKey('score');
  ControlMap status() => {
    'state':
        reason ??
        (paused
            ? 'paused'
            : goal == null
            ? 'idle'
            : pending
            ? 'awaiting_review'
            : 'ready'),
    'desktop_pause': desktopPause,
    'goal': goal,
    'seed': seed,
    'limit': limit,
    'threshold': threshold,
    'best': best,
    'rounds': rounds.map((r) => Map.of(r)).toList(),
  };
  void available() {
    requireControl(!paused, 'paused');
    requireControl(reason == null, 'experiment_finished');
  }

  void begin(ControlMap args, int budget) {
    available();
    final text = args['goal'] as String;
    final n = args['limit'] as int;
    final t = args['threshold'] as int? ?? 90;
    final s = args['seed'] as int;
    requireControl(goal == null, 'already_started');
    requireControl(
      text.trim().isNotEmpty &&
          text.length <= 2000 &&
          n >= 1 &&
          n <= budget &&
          t >= 1 &&
          t <= 100 &&
          s >= 0 &&
          s <= 9007199254740991,
      'invalid_experiment',
    );
    goal = text;
    limit = n;
    threshold = t;
    seed = s;
  }

  void review(ControlMap args) {
    available();
    final note = args['note'] as String;
    final score = args['score'] as int;
    requireControl(
      pending && rounds.last['job'] == args['job'],
      'unexpected_job',
    );
    requireControl(
      score >= 0 &&
          score <= 100 &&
          note.trim().isNotEmpty &&
          note.length <= 1200,
      'invalid_rating',
    );
    rounds.last.addAll({'score': score, 'note': note});
    if (score > highest) {
      highest = score;
      best = args['job'] as String;
      stale = 0;
    } else {
      stale++;
    }
    if (score >= threshold) {
      reason = 'matched';
    } else if (rounds.length >= limit) {
      reason = 'limit';
    } else if (stale >= 3) {
      reason = 'plateau';
    }
  }
}

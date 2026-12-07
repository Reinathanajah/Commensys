import 'dart:async';

class WsBackoffPolicy {
  final List<Duration> delays;
  int _attempt = 0;

  WsBackoffPolicy({
    this.delays = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 15),
    ],
  });

  int get attemptCount => _attempt;

  void reset() {
    _attempt = 0;
  }

  Duration nextDelay() {
    if (delays.isEmpty) return const Duration(seconds: 1);
    final idx = _attempt < delays.length ? _attempt : delays.length - 1;
    _attempt += 1;
    return delays[idx];
  }

  Timer schedule(VoidCallback action) {
    return Timer(nextDelay(), action);
  }
}

typedef VoidCallback = void Function();

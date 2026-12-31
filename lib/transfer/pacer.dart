import 'dart:math';

/// Spreads chunks over time to stay under a speed limit.
class Pacer {
  final Stopwatch _clock = Stopwatch()..start();
  double _next = 0; // seconds

  /// Small enough that a slow transfer still moves smoothly.
  static int chunkSize(int normal, int? bytesPerSecond) =>
      bytesPerSecond == null
      ? normal
      : min(normal, max(16 * 1024, bytesPerSecond ~/ 10));

  /// Waits until [bytes] may go. [check] runs meanwhile and may throw.
  Future<void> wait(
    int bytes,
    int? bytesPerSecond,
    void Function() check,
  ) async {
    if (bytesPerSecond == null) return;
    double now() => _clock.elapsedMicroseconds / 1e6;
    // Time lost to a slow moment may be caught up, but only a little.
    _next = max(_next, now() - 0.2);
    while (_next > now()) {
      final left = ((_next - now()) * 1000).ceil();
      await Future<void>.delayed(Duration(milliseconds: min(left, 100)));
      check();
    }
    _next += bytes / bytesPerSecond;
  }
}

import 'dart:math' as math;
import 'dart:ui' show Offset;

/// Smooths the live document quad between frames (pure Dart, no OpenCV).
/// - EMA per corner: new = old + alpha * (raw - old)
/// - If the biggest corner shift is larger than [jumpFraction], jump straight
///   to the raw position (no smoothing).
/// - On a missing detection the last quad is held; after [maxMisses] misses
///   in a row it is dropped (returns null).
class CornerSmoother {
  CornerSmoother({
    this.alpha = 0.6,
    this.jumpFraction = 0.15,
    this.maxMisses = 6,
    this.aspect = 1.33,
  });

  final double alpha;
  final double jumpFraction;
  final int maxMisses;

  /// height / width of the area the normalized points live in, so a shift in
  /// y is measured in the same units as a shift in x.
  final double aspect;

  List<Offset>? _current;
  int _misses = 0;

  void reset() {
    _current = null;
    _misses = 0;
  }

  /// [raw] is the new detection (4 points) or null. Returns the quad to draw.
  List<Offset>? update(List<Offset>? raw) {
    final cur = _current;
    if (raw == null || raw.length != 4) {
      if (cur == null) return null;
      _misses++;
      if (_misses >= maxMisses) {
        reset();
        return null;
      }
      return cur;
    }
    _misses = 0;
    if (cur == null) {
      return _current = List<Offset>.of(raw);
    }
    var maxShift = 0.0;
    for (var i = 0; i < 4; i++) {
      final dx = raw[i].dx - cur[i].dx;
      final dy = (raw[i].dy - cur[i].dy) * aspect;
      maxShift = math.max(maxShift, math.sqrt(dx * dx + dy * dy));
    }
    if (maxShift > jumpFraction) {
      return _current = List<Offset>.of(raw);
    }
    return _current = [
      for (var i = 0; i < 4; i++) Offset.lerp(cur[i], raw[i], alpha)!,
    ];
  }
}

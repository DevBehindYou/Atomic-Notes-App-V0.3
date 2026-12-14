import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui';

/// Bounded frame timings from the device-acceptance entry point only.
class AcceptanceFrameWindow {
  static const int capacity = 1200;

  final _frames = Queue<FrameTiming>();
  int _dropped = 0;

  void record(List<FrameTiming> timings) {
    for (final timing in timings) {
      if (_frames.length == capacity) {
        _frames.removeFirst();
        _dropped++;
      }
      _frames.addLast(timing);
    }
  }

  void reset() {
    _frames.clear();
    _dropped = 0;
  }

  Map<String, Object> snapshot({bool includeSamples = false}) {
    final build = _frames.map((f) => f.buildDuration.inMicroseconds).toList()
      ..sort();
    final raster = _frames.map((f) => f.rasterDuration.inMicroseconds).toList()
      ..sort();
    final total = _frames.map((f) => f.totalSpan.inMicroseconds).toList()
      ..sort();

    int percentile(List<int> sorted, double fraction) {
      if (sorted.isEmpty) return 0;
      return sorted[math.max(0, (sorted.length * fraction).ceil() - 1)];
    }

    return {
      'frames': _frames.length,
      'dropped_frames': _dropped,
      'build_p95_us': percentile(build, .95),
      'raster_p95_us': percentile(raster, .95),
      'total_p50_us': percentile(total, .5),
      'total_p95_us': percentile(total, .95),
      'total_p99_us': percentile(total, .99),
      'over_16667us_reference': total.where((us) => us > 16667).length,
      'over_32000us': total.where((us) => us > 32000).length,
      if (includeSamples)
        'samples': [
          for (final timing in _frames)
            {
              'frame_number': timing.frameNumber,
              'vsync_start_us':
                  timing.timestampInMicroseconds(FramePhase.vsyncStart),
              'raster_finish_us':
                  timing.timestampInMicroseconds(FramePhase.rasterFinish),
              'ui_us': timing.buildDuration.inMicroseconds,
              'raster_us': timing.rasterDuration.inMicroseconds,
              'span_us': timing.totalSpan.inMicroseconds,
            },
        ],
    };
  }
}

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/ux_frame_window.dart';

FrameTiming frame(int id, int span) {
  final start = 1000000 + id * 100000;
  return FrameTiming(
    vsyncStart: start,
    buildStart: start + 100,
    buildFinish: start + 200,
    rasterStart: start + 300,
    rasterFinish: start + span,
    rasterFinishWallTime: 1,
    frameNumber: id,
  );
}

void main() {
  test('preserves summary keys and exports samples only when requested', () {
    final window = AcceptanceFrameWindow()
      ..record([frame(10, 16667), frame(11, 32000), frame(12, 32001)]);
    final summary = window.snapshot();
    expect(summary['frames'], 3);
    expect(summary['dropped_frames'], 0);
    expect(summary['build_p95_us'], 100);
    expect(summary['raster_p95_us'], 31701);
    expect(summary['total_p50_us'], 32000);
    expect(summary['total_p95_us'], 32001);
    expect(summary['over_16667us_reference'], 2);
    expect(summary['over_32000us'], 1);
    expect(summary, isNot(contains('samples')));
    final samples = window.snapshot(includeSamples: true)['samples'] as List;
    expect(samples[0], {
      'frame_number': 10,
      'vsync_start_us': 2000000,
      'raster_finish_us': 2016667,
      'ui_us': 100,
      'raster_us': 16367,
      'span_us': 16667,
    });
    expect(samples.map((e) => e['frame_number']), [10, 11, 12]);
  });

  test('distinguishes a complete full buffer from an overflow and resets both',
      () {
    const capacity = AcceptanceFrameWindow.capacity;
    final window = AcceptanceFrameWindow()
      ..record(List.generate(capacity, (i) => frame(i, 16000)));
    expect(window.snapshot()['frames'], capacity);
    expect(window.snapshot()['dropped_frames'], 0);

    window.record([frame(capacity, 33000), frame(capacity + 1, 34000)]);
    final snapshot = window.snapshot(includeSamples: true);
    expect(snapshot['frames'], capacity);
    expect(snapshot['dropped_frames'], 2);
    final samples = snapshot['samples'] as List;
    expect(samples.first['frame_number'], 2);
    expect(samples.last['frame_number'], capacity + 1);

    window.reset();
    final empty = window.snapshot(includeSamples: true);
    expect(empty['frames'], 0);
    expect(empty['dropped_frames'], 0);
    expect(empty['total_p99_us'], 0);
    expect(empty['samples'], isEmpty);
  });
}

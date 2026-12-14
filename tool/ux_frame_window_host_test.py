"""Capacity checks for timelines produced by the optional profile entry point."""

import unittest

from ux_runtime_acceptance import FRAME_RING_CAPACITY, analyze_frame_window


class FrameCapacityTest(unittest.TestCase):
    def test_explicit_drops_and_legacy_saturation(self):
        capacity = FRAME_RING_CAPACITY
        events = [
            dict(frame_id=str(i), ts_us=1000 + i, ui_us=1, raster_us=2, span_us=3)
            for i in range(capacity)
        ]
        kwargs = dict(
            window_start_us=1000, window_end_us=5000, refresh_hz=60,
            active_streams=["Dart", "Embedder", "GC"],
            alignment_samples=[(100, 300), (101, 300)],
            expected_frame_ids={event["frame_id"] for event in events},
        )
        full = {"mode": "profile", "frames": capacity}
        cases = [
            (full, "BUFFER_OVERFLOW_RETRY"),
            ({**full, "dropped_frames": 0}, "OK"),
            ({**full, "dropped_frames": 1}, "BUFFER_OVERFLOW_RETRY"),
            ({**full, "frames": capacity + 1, "dropped_frames": 0}, "BUFFER_OVERFLOW_RETRY"),
            ({**full, "frames": 1, "dropped_frames": 1}, "BUFFER_OVERFLOW_RETRY"),
            ({**full, "dropped_frames": -1}, "INVALID_OVERFLOW_COUNT"),
            ({**full, "dropped_frames": True}, "INVALID_OVERFLOW_COUNT"),
        ]
        for payload, status in cases:
            with self.subTest(payload=payload):
                result = analyze_frame_window(payload, events, **kwargs)
                self.assertEqual(result["status"], status)
        mismatch = analyze_frame_window(
            {**full, "dropped_frames": 0}, events[:-1], **kwargs,
        )
        self.assertEqual(mismatch["status"], "INCOMPLETE_TIMELINE_CAPTURE")


if __name__ == "__main__":
    unittest.main()

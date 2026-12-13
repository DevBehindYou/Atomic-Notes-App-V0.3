import base64
import hashlib
import json
import sys
import tempfile
from pathlib import Path
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ux_runtime_acceptance as acc  # noqa: E402


JPEG = base64.b64decode(
    "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0a"
    "HBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIy"
    "MjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAABAAEDASIA"
    "AhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAj/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEB"
    "AAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AJ/AB//Z"
)


class UxRuntimeAcceptanceAmendedTest(unittest.TestCase):
    def test_ci_inventory_correlation_and_var_restoration(self):
        runs = [
            {"id": 10, "name": "CI", "status": "completed", "event": "push"},
            {"id": 11, "name": "Other", "status": "waiting", "event": "pull_request"},
            {"id": 12, "name": "Release", "status": "action_required", "event": "workflow_dispatch"},
        ]
        blocking = acc.find_blocking_nonterminal_runs(runs)
        self.assertEqual([b["id"] for b in blocking], [11, 12])

        prior, unrelated = acc.capture_variable_snapshot([
            {"name": "KEEP_ME", "value": "preserve"},
        ])
        self.assertIsNone(prior)
        receipt = acc.verify_restoration_receipt(
            prior, unrelated, [{"name": "KEEP_ME", "value": "preserve"}]
        )
        self.assertTrue(receipt["ready_for_adb"])
        with self.assertRaises(RuntimeError):
            acc.verify_restoration_receipt(
                prior, unrelated, [
                    {"name": "ATOMIC_ANDROID_PACKAGING", "value": "enabled"},
                    {"name": "KEEP_ME", "value": "preserve"},
                ]
            )
        with self.assertRaises(RuntimeError):
            acc.verify_restoration_receipt(prior, unrelated, [])

        correlated = acc.correlate_dispatch_runs(
            {"6fc081b7": 101, "01126a9b": 102},
            [{"id": 101, "status": "completed"}, {"id": 102, "status": "completed"}],
        )
        self.assertEqual(correlated["6fc081b7"]["artifact_dir"], "6fc081b7/run_101")
        self.assertEqual(correlated["01126a9b"]["artifact_dir"], "01126a9b/run_102")

        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / "app-profile.apk"
            apk.write_bytes(b"fake-apk")
            prov = Path(tmp) / "acceptance-provenance-profile.json"
            prov.write_text(json.dumps({
                "package": "com.notes.atomic",
                "versionCode": 2010,
                "mode": "profile",
                "sourceCommit": "01126a9b",
                "trustedWorkflowCommit": "wsha123",
                "runId": "102",
                "signerCountIsOne": True,
                "apkSha256": hashlib.sha256(b"fake-apk").hexdigest(),
            }))
            parsed = acc.verify_downloaded_artifact_provenance(
                apk, prov,
                expected_source_commit="01126a9b",
                expected_mode="profile",
                expected_run_id="102",
                expected_workflow_commit="wsha123",
            )
            self.assertEqual(parsed["runId"], "102")

    def test_one_workflow_run_cannot_represent_both_builds(self):
        with self.assertRaises(RuntimeError):
            acc.correlate_dispatch_runs(
                {"6fc081b7": 101, "01126a9b": 101},
                [{"id": 101, "status": "completed"}],
            )

    def test_uncertain_package_list_never_reports_a_free_slot(self):
        for line in (
            "package:/data/app/atomic/base.apk=com.notes.atomic",
            "package:com.notes.atomic:invalid",
            "package:com.notes.\tatomic",
            "package:com..atomic",
        ):
            with self.subTest(line=line), self.assertRaises(RuntimeError):
                acc.assert_acceptance_slot_available(
                    "package:com.notes.atomic.staging\n" + line
                )

    def test_exact_package_slot_staging_only_vs_occupied_or_uncertain(self):
        staging_only = acc.assert_acceptance_slot_available(
            "package:com.android.chrome\npackage:com.notes.atomic.staging\n"
        )
        self.assertEqual(staging_only, {"acceptance_slot_free": True, "staging_present": True})
        with self.assertRaises(RuntimeError):
            acc.assert_acceptance_slot_available(
                "package:com.notes.atomic.staging\npackage:com.notes.atomic\n"
            )
        with self.assertRaises(RuntimeError):
            acc.assert_acceptance_slot_available("", exit_code=0)
        with self.assertRaises(RuntimeError):
            acc.assert_acceptance_slot_available("package:com.notes.atomic.staging\n", exit_code=1)

    def test_non_rebinding_adb_and_ownership_verified_cleanup(self):
        req = acc.AdbMapping("5ff095c7f80a", "reverse", "tcp:24139", "tcp:41234")
        with self.assertRaises(RuntimeError):
            acc.plan_non_rebinding_adb_setup("UsbFfs tcp:24139 tcp:9999\n", req)
        cmd = acc.plan_non_rebinding_adb_setup("UsbFfs tcp:8888 tcp:9999\n", req)
        self.assertEqual(cmd, [
            "adb", "-s", "5ff095c7f80a", "reverse", "--no-rebind",
            "tcp:24139", "tcp:41234",
        ])

        owned_rev = acc.AdbMapping("5ff095c7f80a", "reverse", "tcp:24139", "tcp:41234")
        owned_fwd = acc.AdbMapping("5ff095c7f80a", "forward", "tcp:51234", "tcp:61234")
        cmds, preserved = acc.plan_verified_adb_cleanup(
            {
                ("5ff095c7f80a", "reverse"): ("UsbFfs tcp:24139 tcp:99999\n", 0),  # replaced -> preserve!
                ("5ff095c7f80a", "forward"): ("5ff095c7f80a tcp:51234 tcp:61234\n", 0),  # still owned -> remove!
            },
            [owned_rev, owned_fwd],
        )
        self.assertEqual(cmds, [["adb", "-s", "5ff095c7f80a", "forward", "--remove", "tcp:51234"]])
        self.assertEqual(len(preserved), 1)
        self.assertEqual(preserved[0]["reason"], "replaced_or_absent_preserved")

    def test_measurement_bounds_duplicates_delays_and_missing_milestones(self):
        base_kwargs = dict(
            window_start_us=1000,
            window_end_us=5000,
            refresh_hz=90.0,
            active_streams=["Dart", "Embedder", "GC"],
            alignment_samples=[(100, 300), (200, 400)],
        )
        # Missing, duplicate, out-of-window frames do not inflate captured denominator
        events_with_noise = [
            {"frame_id": "f0", "ts_us": 500, "ui_us": 2000, "raster_us": 3000, "span_us": 4000},   # out-of-window
            {"frame_id": "f1", "ts_us": 1500, "ui_us": 4000, "raster_us": 7000, "span_us": 10000}, # valid
            {"frame_id": "f1", "ts_us": 1600, "ui_us": 4000, "raster_us": 7000, "span_us": 10000}, # duplicate
            {"frame_id": "f2", "ts_us": 2500, "ui_us": 12000, "raster_us": 24000, "span_us": 33000}, # valid
        ]
        incomplete = acc.analyze_frame_window({"mode": "profile", "frames": 3}, events_with_noise, **base_kwargs)
        self.assertEqual(incomplete["status"], "INCOMPLETE_TIMELINE_CAPTURE")
        self.assertEqual(incomplete["duplicates_dropped"], 1)
        self.assertEqual(incomplete["out_of_window_dropped"], 1)

        delayed = acc.analyze_frame_window(
            {"mode": "profile", "frames": 2},
            events_with_noise,
            window_start_us=1000,
            window_end_us=5000,
            refresh_hz=90.0,
            active_streams=["Dart", "Embedder", "GC"],
            alignment_samples=[(100, 1500), (1200, 1600)],  # 1100 + 1600 = 2700 > 2000
        )
        self.assertEqual(delayed["status"], "CLOCK_ALIGNMENT_UNVERIFIED")

        pending = acc.analyze_frame_window(
            {"mode": "profile", "frames": 2},
            events_with_noise,
            required_milestones=("atomic_usable_home_frame",),
            found_milestones=set(),
            **base_kwargs,
        )
        self.assertEqual(pending["status"], "PENDING_SYMMETRIC_INSTRUMENTATION")

        valid = acc.analyze_frame_window(
            {"mode": "profile", "frames": 2}, events_with_noise, expected_frame_ids={"f1", "f2"},
            **base_kwargs,
        )
        self.assertEqual(valid["status"], "OK")
        self.assertEqual(valid["frames_denominator"], 2)
        self.assertEqual(valid["ui"]["over_1x_count"], 1)
        self.assertEqual(valid["raster"]["over_2x_count"], 1)
        self.assertEqual(valid["total_span"]["over_32ms_count"], 1)

    def test_forward_setup_requires_unused_port_and_uses_no_rebind(self):
        binding = acc.AdbMapping("target", "forward", "tcp:51234", "tcp:61234")
        with self.assertRaisesRegex(RuntimeError, "pre-existing adb forward"):
            acc.plan_non_rebinding_adb_setup("other tcp:51234 tcp:40000\n", binding)
        command = acc.plan_non_rebinding_adb_setup("", binding)
        self.assertEqual(command, [
            "adb", "-s", "target", "forward", "--no-rebind",
            "tcp:51234", "tcp:61234",
        ])

    def test_cleanup_preserves_a_mapping_on_another_device(self):
        binding = acc.AdbMapping("target", "forward", "tcp:51234", "tcp:61234")
        commands, preserved = acc.plan_verified_adb_cleanup(
            {("target", "forward"): ("other tcp:51234 tcp:61234\n", 0)}, [binding],
        )
        self.assertEqual(commands, [])
        self.assertEqual(preserved[0]["reason"], "replaced_or_absent_preserved")

    def test_frame_capture_refuses_extra_frames_and_count_only_identity(self):
        window = dict(
            window_start_us=1000,
            window_end_us=5000,
            refresh_hz=90.0,
            active_streams=["Dart", "Embedder", "GC"],
            alignment_samples=[(100, 300), (200, 400)],
        )
        frame = {"frame_id": "expected", "ts_us": 1500, "ui_us": 4000,
                 "raster_us": 7000, "span_us": 10000}
        unexpected = {**frame, "frame_id": "unrelated", "ts_us": 1600}
        extra = acc.analyze_frame_window({"mode": "profile", "frames": 1}, [frame, unexpected], **window)
        count_only = acc.analyze_frame_window({"mode": "profile", "frames": 1}, [frame], **window)
        self.assertEqual(extra["status"], "AMBIGUOUS_TIMELINE_CAPTURE")
        self.assertEqual(count_only["status"], "FRAME_IDENTITY_UNVERIFIED")
        substituted = acc.analyze_frame_window(
            {"mode": "profile", "frames": 1}, [unexpected], expected_frame_ids={"expected"}, **window,
        )
        self.assertEqual(substituted["status"], "FRAME_IDENTITY_MISMATCH")
        self.assertEqual(substituted["missing_frames"], 1)
        self.assertEqual(substituted["unexpected_frames"], 1)

    def test_frame_capture_rejects_debug_and_invalid_durations(self):
        window = dict(
            window_start_us=1000, window_end_us=5000, refresh_hz=60,
            active_streams=["Dart", "Embedder", "GC"],
            alignment_samples=[(100, 300), (200, 400)],
            expected_frame_ids={"a"},
        )
        frame = dict(frame_id="a", ts_us=1100, ui_us=20, raster_us=10, span_us=40)
        for mode in ("debug", None, "release"):
            result = acc.analyze_frame_window(dict(mode=mode, frames=1), [frame], **window)
            self.assertEqual(result["status"], "PROFILE_REQUIRED")
        for key in ("ui_us", "raster_us", "span_us"):
            for invalid in (-1, True, 1.5, None, "123"):
                result = acc.analyze_frame_window(
                    dict(mode="profile", frames=1), [{**frame, key: invalid}], **window,
                )
                self.assertEqual(result["status"], "INVALID_FRAME_DURATION")

    def test_rich_images_follow_app_decoder_and_total_budget(self):
        def image(size):
            # Pad a real 1x1 JPEG with a legal comment segment.
            length = size - len(JPEG) - 2
            comment = bytes.fromhex("fffe") + length.to_bytes(2, "big") + bytes(length - 2)
            encoded = base64.b64encode(JPEG[:2] + comment + JPEG[2:]).decode()
            return dict(image=encoded, text="", checklist=False, done=False, styles=[])

        def validate(blocks):
            acc.validate_note_wire_row(dict(
                title="Rich note", enc_v=0, payload=None,
                items=[dict(t="atomic-notes:rich-document:v2", d=False)],
                body=json.dumps(dict(v=2, tags=[], blocks=blocks)),
            ))

        validate([image(60000)] * 3)
        validate([image(61440)])  # A legacy attachment remains readable.
        for blocks in ([image(60001), image(60000), image(60000)], [image(61441)],
                       [image(400)] * 4, [dict(image(400), text="hi")],
                       [dict(image(400), image="bad!")], [dict(image(400), image="YWJj")]):
            with self.assertRaises(ValueError):
                validate(blocks)

    def test_pull_rejects_invalid_wire_types_dates_and_incomplete_evidence(self):
        page = {"cursor": "2026-12-07T03:00:00.123Z", "nextCursor": 1,
                "hasMore": False, "rows": [{"id": "1"}]}
        self.assertEqual(acc.verify_paginated_pull_readback([page], {"1"}, 1)["pages"], 1)
        for change in ({"cursor": "T"}, {"cursor": "2026-02-30T03:00:00Z"},
                       {"cursor": "2026-12-07T03:00:00"}, {"nextCursor": True},
                       {"rows": [{"id": 1}]}, {"rows": None}, {"hasMore": 0}):
            with self.subTest(change=change), self.assertRaises(RuntimeError):
                acc.verify_paginated_pull_readback([{**page, **change}], {"1"}, 1)
        with self.assertRaises(RuntimeError):
            acc.verify_paginated_pull_readback([], set(), 0)
        with self.assertRaises(RuntimeError):
            acc.verify_paginated_pull_readback([page], {"1"}, True)
        for more in (None, "true", 1, True):
            with self.subTest(more=more), self.assertRaises(RuntimeError):
                acc.verify_paginated_pull_readback(
                    [{**page, "hasMore": more, "rows": [], "nextCursor": 0}, page], {"1"}, 1)

    def test_paginated_pull_cursor_pending_counts_and_logout_isolation(self):
        pages = [
            {"cursor": "2026-12-07T03:00:00Z", "nextCursor": 10, "hasMore": True, "rows": [{"id": "id-1"}]},
            {"cursor": "2026-12-07T03:00:01Z", "nextCursor": 20, "hasMore": False, "rows": [{"id": "id-2"}]},
        ]
        res = acc.verify_paginated_pull_readback(pages, {"id-1", "id-2"}, reported_count=2)
        self.assertEqual(res["remote_synced_count"], 2)
        self.assertEqual(res["final_cursor"], 20)

        non_advancing = [
            {"cursor": "2026-12-07T03:00:00Z", "nextCursor": 10, "hasMore": True, "rows": [{"id": "id-1"}]},
            {"cursor": "2026-12-07T03:00:01Z", "nextCursor": 10, "hasMore": False, "rows": [{"id": "id-2"}]},
        ]
        with self.assertRaises(RuntimeError):
            acc.verify_paginated_pull_readback(non_advancing, {"id-1", "id-2"}, reported_count=2)

        counts = acc.verify_pending_trial_precondition(
            remote_synced_count=96, expected_remote=96, local_visible_count=98, expected_pending=2, app_limit=100
        )
        self.assertEqual(counts, {"remote_synced": 96, "local_pending": 2, "app_limit": 100})

        scenarios = acc.default_logout_scenarios()
        self.assertEqual(len(scenarios), 3)
        self.assertTrue(all(s.fresh_fixture and s.fresh_install_slot for s in scenarios))


if __name__ == "__main__":
    unittest.main(verbosity=2)

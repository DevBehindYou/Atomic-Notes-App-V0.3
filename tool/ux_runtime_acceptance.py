"""Host-only runtime acceptance collector and fixture/CI-window controller.

Separates pure validation, pagination, provenance, ADB-ownership, and window
parsers (unit-tested with zero ADB/network side effects) from gated live
execution entrypoints.
"""
from __future__ import annotations

import base64
from dataclasses import dataclass
from datetime import datetime
import hashlib
import json
import math
import os
from pathlib import Path
import re
import uuid

MAX_SERVER_WIRE_BYTES = 400_000
MAX_SERVER_BODY_CHARS = 262_144
MAX_NOTE_IMAGE_BYTES = 180_000
MAX_LEGACY_JPEG_BYTES = 60 * 1024
FRAME_RING_CAPACITY = 1200
ACCEPTANCE_DEVICE_PORT = 24139
PACKAGE_SLOT = "com.notes.atomic"
STAGING_PACKAGE = "com.notes.atomic.staging"
PACKAGING_VAR = "ATOMIC_ANDROID_PACKAGING"
REQUIRED_TIMELINE_STREAMS = ("Dart", "Embedder", "GC")
NONTERMINAL_RUN_STATUSES = frozenset({
    "queued", "in_progress", "waiting", "requested", "pending", "action_required",
})


def refresh_budget_us(refresh_hz: float) -> int:
    if not math.isfinite(refresh_hz) or refresh_hz <= 0:
        raise ValueError(f"Invalid refresh rate: {refresh_hz}")
    return round(1_000_000.0 / refresh_hz)


def percentile_us(values: list[int], fraction: float) -> int:
    if not values:
        return 0
    ordered = sorted(values)
    idx = max(0, math.ceil(len(ordered) * fraction) - 1)
    return ordered[idx]


# ---- CI run inventory & packaging-variable restoration ---------------------

def find_blocking_nonterminal_runs(runs: list[dict]) -> list[dict]:
    """Filter paginated GitHub workflow runs across all nonterminal states."""
    blocking: list[dict] = []
    for run in runs:
        status = str(run.get("status", "")).lower()
        if status in NONTERMINAL_RUN_STATUSES:
            blocking.append({
                "id": run.get("id"),
                "name": run.get("name"),
                "status": status,
                "event": run.get("event"),
                "head_branch": run.get("head_branch"),
                "head_sha": run.get("head_sha"),
            })
    return blocking


def capture_variable_snapshot(variables: list[dict]) -> tuple[str | None, dict[str, str]]:
    """Record prior packaging variable value and unrelated repo variables cleanly."""
    prior: str | None = None
    unrelated: dict[str, str] = {}
    for item in variables:
        name = str(item.get("name", ""))
        value = str(item.get("value", ""))
        if not name:
            continue
        if name == PACKAGING_VAR:
            prior = value
        else:
            unrelated[name] = value
    return prior, unrelated


def correlate_dispatch_runs(
    expected_dispatches: dict[str, int],
    observed_runs: list[dict],
) -> dict[str, dict]:
    """Bind each source SHA explicitly to its unique run_id before wait/download."""
    if len(set(expected_dispatches.values())) != len(expected_dispatches):
        raise RuntimeError("Each source commit needs a distinct workflow run")
    correlated: dict[str, dict] = {}
    by_id = {int(r["id"]): r for r in observed_runs if "id" in r}
    for source_sha, run_id in expected_dispatches.items():
        if run_id not in by_id:
            raise RuntimeError(f"Missing correlated run_id {run_id} for source {source_sha}")
        run = by_id[run_id]
        correlated[source_sha] = {
            "run_id": run_id,
            "source_sha": source_sha,
            "status": run.get("status"),
            "conclusion": run.get("conclusion"),
            "artifact_dir": f"{source_sha}/run_{run_id}",
        }
    return correlated


def verify_restoration_receipt(
    prior_value: str | None,
    unrelated_before: dict[str, str],
    variables_after: list[dict],
) -> dict:
    """Ensure ATOMIC_ANDROID_PACKAGING returned to prior state and unrelated vars stayed intact."""
    after_val, unrelated_after = capture_variable_snapshot(variables_after)
    if unrelated_after != unrelated_before:
        raise RuntimeError("Unrelated repository variables mutated during packaging window")
    if after_val != prior_value:
        raise RuntimeError(
            f"Packaging variable not restored (expected {prior_value!r}, found {after_val!r})"
        )
    return {
        "packaging_var": PACKAGING_VAR,
        "prior_value": prior_value,
        "restored_value": after_val,
        "unrelated_vars_preserved": len(unrelated_after),
        "ready_for_adb": True,
    }


def verify_downloaded_artifact_provenance(
    apk_path: Path,
    provenance_path: Path,
    *,
    expected_source_commit: str,
    expected_mode: str,
    expected_run_id: str,
    expected_workflow_commit: str,
) -> dict:
    """Confirm local downloaded APK matches CI provenance before installation."""
    prov = json.loads(provenance_path.read_text(encoding="utf-8"))
    if prov.get("package") != PACKAGE_SLOT:
        raise RuntimeError(f"Unexpected provenance package: {prov.get('package')!r}")
    if prov.get("versionCode") != 2010:
        raise RuntimeError(f"Unexpected versionCode: {prov.get('versionCode')!r}")
    if prov.get("mode") != expected_mode:
        raise RuntimeError(f"Unexpected mode: {prov.get('mode')!r}")
    if prov.get("sourceCommit") != expected_source_commit:
        raise RuntimeError("Provenance sourceCommit mismatch")
    if prov.get("trustedWorkflowCommit") != expected_workflow_commit:
        raise RuntimeError("Provenance trustedWorkflowCommit mismatch")
    if str(prov.get("runId")) != str(expected_run_id):
        raise RuntimeError("Provenance runId mismatch")
    if prov.get("signerCountIsOne") is not True:
        raise RuntimeError("APK must have exactly one signer")
    actual_sha = hashlib.sha256(apk_path.read_bytes()).hexdigest()
    if actual_sha != prov.get("apkSha256"):
        raise RuntimeError(f"APK SHA-256 mismatch: {actual_sha} != {prov.get('apkSha256')}")
    return prov


# ---- Package slot & ownership-checked ADB mapping guards -------------------

@dataclass(frozen=True)
class AdbMapping:
    serial: str
    direction: str  # "reverse" | "forward"
    source: str     # e.g. "tcp:24139"
    destination: str  # e.g. "tcp:40123"


def parse_exact_packages(pm_output: str, *, exit_code: int = 0) -> set[str]:
    """Parse exact package names from `adb shell pm list packages --user <uid>`.

    Fails closed (`SLOT_STATUS_UNCERTAIN`) on non-zero exit, empty output, or
    unrecognized non-empty lines instead of trusting substring filters.
    """
    if exit_code != 0:
        raise RuntimeError("SLOT_STATUS_UNCERTAIN: pm command failed")
    packages: set[str] = set()
    saw_valid_line = False
    for raw in pm_output.splitlines():
        line = raw.strip()
        if not line:
            continue
        if not line.startswith("package:"):
            raise RuntimeError(f"SLOT_STATUS_UNCERTAIN: unexpected pm line {line!r}")
        # Only plain package names are expected. With pm -f the left side
        # of "=" is a path, which can hide an occupied acceptance slot.
        pkg = line[len("package:"):]
        if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]*(?:[.][A-Za-z][A-Za-z0-9_]*)*", pkg):
            raise RuntimeError(f"SLOT_STATUS_UNCERTAIN: malformed package line {line!r}")
        packages.add(pkg)
        saw_valid_line = True
    if not saw_valid_line:
        raise RuntimeError("SLOT_STATUS_UNCERTAIN: empty package list output")
    return packages


def assert_acceptance_slot_available(pm_output: str, *, exit_code: int = 0) -> dict[str, bool]:
    """Stop if com.notes.atomic is installed or slot state is uncertain; allow staging-only."""
    packages = parse_exact_packages(pm_output, exit_code=exit_code)
    if PACKAGE_SLOT in packages:
        raise RuntimeError(f"STOP: protected slot {PACKAGE_SLOT} already installed")
    return {
        "acceptance_slot_free": True,
        "staging_present": STAGING_PACKAGE in packages,
    }


def parse_adb_mappings(output: str, *, direction: str, serial: str, exit_code: int = 0) -> list[AdbMapping]:
    if exit_code != 0:
        raise RuntimeError(f"ADB_MAPPING_UNCERTAIN: `adb {direction} --list` failed")
    mappings: list[AdbMapping] = []
    for raw in output.splitlines():
        line = raw.strip()
        if not line:
            continue
        parts = line.split()
        if len(parts) != 3 or ":" not in parts[1] or ":" not in parts[2]:
            raise RuntimeError(f"ADB_MAPPING_UNCERTAIN: malformed line {line!r}")
        # Forward lists host-wide bindings with the owning serial. A reverse
        # list is scoped by adb -s and reports a transport label in column one.
        mapping_serial = parts[0] if direction == "forward" else serial
        mappings.append(AdbMapping(mapping_serial, direction, parts[1], parts[2]))
    return mappings


def plan_non_rebinding_adb_setup(
    existing_output: str,
    requested: AdbMapping,
    *,
    exit_code: int = 0,
) -> list[str]:
    """Refuse to create/overwrite a mapping when source is already bound."""
    existing = parse_adb_mappings(
        existing_output, direction=requested.direction, serial=requested.serial, exit_code=exit_code
    )
    for m in existing:
        if m.source == requested.source:
            raise RuntimeError(
                f"STOP: pre-existing adb {requested.direction} binding on {requested.source} -> {m.destination}"
            )
    return [
        "adb", "-s", requested.serial, requested.direction, "--no-rebind",
        requested.source, requested.destination,
    ]


def plan_verified_adb_cleanup(
    live_outputs: dict[tuple[str, str], tuple[str, int]],
    owned_mappings: list[AdbMapping],
) -> tuple[list[list[str]], list[dict]]:
    """Remove only mappings still matching exact (serial, direction, source, destination)."""
    remove_cmds: list[list[str]] = []
    preserved_notices: list[dict] = []
    for owned in owned_mappings:
        out, rc = live_outputs.get((owned.serial, owned.direction), ("", 1))
        try:
            live = parse_adb_mappings(out, direction=owned.direction, serial=owned.serial, exit_code=rc)
        except RuntimeError as exc:
            preserved_notices.append({"mapping": owned, "reason": str(exc)})
            continue
        if owned in live:
            remove_cmds.append(["adb", "-s", owned.serial, owned.direction, "--remove", owned.source])
        else:
            preserved_notices.append({"mapping": owned, "reason": "replaced_or_absent_preserved"})
    return remove_cmds, preserved_notices


# ---- Measurement validity, clock alignment & missing-data handling ---------

def validate_window_clock_alignment(
    samples_with_rtt_us: list[tuple[int, int]],
    *,
    max_uncertainty_us: int = 2000,
) -> dict:
    """Align trace clock per window using (offset_us, half_rtt_us) and bound uncertainty."""
    if len(samples_with_rtt_us) < 2:
        raise ValueError("Need >= 2 alignment samples per window")
    offsets = [off for off, _ in samples_with_rtt_us]
    half_rtts = [rtt for _, rtt in samples_with_rtt_us]
    if any(r < 0 for r in half_rtts):
        raise ValueError("Negative RTT sample")
    spread_us = max(offsets) - min(offsets)
    worst_half_rtt_us = max(half_rtts)
    uncertainty_us = spread_us + worst_half_rtt_us
    if uncertainty_us > max_uncertainty_us:
        raise RuntimeError(
            f"clock_uncertainty_exceeded: spread({spread_us}) + half_rtt({worst_half_rtt_us}) = {uncertainty_us}us > {max_uncertainty_us}us"
        )
    return {
        "median_offset_us": sorted(offsets)[len(offsets) // 2],
        "spread_us": spread_us,
        "max_half_rtt_us": worst_half_rtt_us,
        "uncertainty_us": uncertainty_us,
    }


def analyze_frame_window(
    ext_payload: dict,
    timeline_events: list[dict],
    *,
    window_start_us: int,
    window_end_us: int,
    refresh_hz: float,
    active_streams: list[str],
    alignment_samples: list[tuple[int, int]],
    required_milestones: tuple[str, ...] = (),
    found_milestones: set[str] | None = None,
    expected_frame_ids: set[str] | None = None,
) -> dict:
    """Require independent frame identities for an accepted timing window."""
    if window_end_us <= window_start_us:
        raise ValueError("Invalid window bounds")
    missing_streams = [s for s in REQUIRED_TIMELINE_STREAMS if s not in active_streams]
    if missing_streams:
        return {"status": "MISSING_TIMELINE_STREAMS", "missing_streams": missing_streams}

    try:
        clock = validate_window_clock_alignment(alignment_samples)
    except (ValueError, RuntimeError) as exc:
        return {"status": "CLOCK_ALIGNMENT_UNVERIFIED", "detail": str(exc)}

    if ext_payload.get("mode") != "profile":
        return {"status": "PROFILE_REQUIRED"}
    ext_count = ext_payload.get("frames", 0)
    if type(ext_count) is not int:
        return {"status": "INVALID_FRAME_COUNT"}
    if ext_count <= 0:
        return {"status": "MISSING_FRAME_DATA", "frames": ext_count}
    dropped = ext_payload.get("dropped_frames", 0)
    if type(dropped) is not int or dropped < 0:
        return {"status": "INVALID_OVERFLOW_COUNT"}
    if dropped or ext_count > FRAME_RING_CAPACITY or (
        ext_count == FRAME_RING_CAPACITY and "dropped_frames" not in ext_payload
    ):
        return {"status": "BUFFER_OVERFLOW_RETRY", "frames": ext_count}

    seen_ids: set[str] = set()
    in_window: list[dict] = []
    duplicate_count = 0
    out_of_window_count = 0
    for ev in timeline_events:
        fid = str(ev.get("frame_id", ""))
        ts = int(ev.get("ts_us", -1))
        if not fid or fid in seen_ids:
            duplicate_count += 1
            continue
        if ts < window_start_us or ts > window_end_us:
            out_of_window_count += 1
            continue
        for key in ("ui_us", "raster_us", "span_us"):
            duration = ev.get(key)
            if type(duration) is not int or duration < 0:
                return {"status": "INVALID_FRAME_DURATION", "field": key}
        seen_ids.add(fid)
        in_window.append(ev)

    if len(in_window) < ext_count:
        return {
            "status": "INCOMPLETE_TIMELINE_CAPTURE",
            "ext_frames": ext_count,
            "valid_in_window_frames": len(in_window),
            "duplicates_dropped": duplicate_count,
            "out_of_window_dropped": out_of_window_count,
        }

    if len(in_window) > ext_count:
        return {
            "status": "AMBIGUOUS_TIMELINE_CAPTURE",
            "ext_frames": ext_count,
            "valid_in_window_frames": len(in_window),
        }

    found = found_milestones or set()
    missing_milestones = [m for m in required_milestones if m not in found]
    if missing_milestones:
        return {
            "status": "PENDING_SYMMETRIC_INSTRUMENTATION",
            "missing_milestones": missing_milestones,
            "valid_in_window_frames": len(in_window),
        }

    if expected_frame_ids is None:
        return {"status": "FRAME_IDENTITY_UNVERIFIED", "frames": ext_count}
    if seen_ids != expected_frame_ids:
        return {
            "status": "FRAME_IDENTITY_MISMATCH",
            "missing_frames": len(expected_frame_ids - seen_ids),
            "unexpected_frames": len(seen_ids - expected_frame_ids),
        }

    budget = refresh_budget_us(refresh_hz)
    ui_us = [f["ui_us"] for f in in_window]
    raster_us = [f["raster_us"] for f in in_window]
    span_us = [f["span_us"] for f in in_window]
    n = len(in_window)
    return {
        "status": "OK",
        "clock": clock,
        "refresh_hz": refresh_hz,
        "budget_us": budget,
        "frames_denominator": n,
        "duplicates_dropped": duplicate_count,
        "out_of_window_dropped": out_of_window_count,
        "ui": {
            "p50_us": percentile_us(ui_us, 0.50),
            "p95_us": percentile_us(ui_us, 0.95),
            "p99_us": percentile_us(ui_us, 0.99),
            "over_1x_count": sum(1 for x in ui_us if x > budget),
            "over_2x_count": sum(1 for x in ui_us if x > 2 * budget),
            "over_32ms_count": sum(1 for x in ui_us if x > 32_000),
        },
        "raster": {
            "p50_us": percentile_us(raster_us, 0.50),
            "p95_us": percentile_us(raster_us, 0.95),
            "p99_us": percentile_us(raster_us, 0.99),
            "over_1x_count": sum(1 for x in raster_us if x > budget),
            "over_2x_count": sum(1 for x in raster_us if x > 2 * budget),
            "over_32ms_count": sum(1 for x in raster_us if x > 32_000),
        },
        "total_span": {
            "p50_us": percentile_us(span_us, 0.50),
            "p95_us": percentile_us(span_us, 0.95),
            "p99_us": percentile_us(span_us, 0.99),
            "over_32ms_count": sum(1 for x in span_us if x > 32_000),
            "over_2x_refresh_count": sum(1 for x in span_us if x > 2 * budget),
        },
    }


# ---- Server 49435d21 DTOs, paginated pull verification & logout/pending ----

def _jpeg_bytes(block: dict) -> int:
    """Mirror NoteImageContent.decode for synthetic and saved rich notes."""
    value = block["image"]
    if (not isinstance(value, str) or block.get("text") != "" or
            block.get("checklist") is not False or block.get("done") is not False or
            block.get("styles") != []):
        raise ValueError("Invalid image block")
    data = base64.b64decode(value, validate=True)
    if (base64.b64encode(data).decode("ascii") != value or
            not 12 <= len(data) <= MAX_LEGACY_JPEG_BYTES or
            not data.startswith(b"\xff\xd8") or not data.endswith(b"\xff\xd9")):
        raise ValueError("Invalid JPEG payload")

    offset = 2
    while offset < len(data) - 2 and data[offset] == 0xff:
        while offset < len(data) and data[offset] == 0xff:
            offset += 1
        if offset >= len(data):
            break
        marker = data[offset]
        offset += 1
        if marker in (0xda, 0xd9):
            break
        if marker == 1 or 0xd0 <= marker <= 0xd7:
            continue
        length = int.from_bytes(data[offset:offset + 2], "big")
        if length < 2 or offset + length > len(data):
            break
        if 0xc0 <= marker <= 0xcf and marker not in (0xc4, 0xc8, 0xcc):
            if length < 8:
                break
            height = int.from_bytes(data[offset + 3:offset + 5], "big")
            width = int.from_bytes(data[offset + 5:offset + 7], "big")
            if 1 <= min(width, height) and max(width, height) <= 4096 and width * height <= 4194304:
                return len(data)
            break
        offset += length
    raise ValueError("Invalid JPEG dimensions")


def validate_note_wire_row(row: dict) -> None:
    body = row["body"]
    if len(body) > MAX_SERVER_BODY_CHARS:
        raise ValueError(f"Body exceeds {MAX_SERVER_BODY_CHARS} chars")
    encoded = json.dumps({
        "title": row["title"],
        "body": body,
        "items": row["items"],
        "encV": row["enc_v"],
        "payload": row["payload"],
    }).encode("utf-8")
    if len(encoded) > MAX_SERVER_WIRE_BYTES:
        raise ValueError(f"Wire row exceeds {MAX_SERVER_WIRE_BYTES} bytes")
    if row["enc_v"] == 0 and row["items"] and row["items"][0].get("t") == "atomic-notes:rich-document:v2":
        parsed = json.loads(body)
        images = [block for block in parsed["blocks"] if "image" in block]
        if len(images) > 3 or sum(map(_jpeg_bytes, images)) > MAX_NOTE_IMAGE_BYTES:
            raise ValueError("Rich note exceeds the three-image or 180,000-byte budget")


def verify_paginated_pull_readback(pages: list[dict], expected_ids: set[str], reported_count: int) -> dict:
    """Validate advancing numeric nextCursor, unique IDs, and exact Server count match."""
    if not pages:
        raise RuntimeError("Missing terminal pull page")
    if type(reported_count) is not int or reported_count != len(expected_ids):
        raise RuntimeError(f"Count mismatch: /count={reported_count} != expected={len(expected_ids)}")
    collected_ids: set[str] = set()
    prev_next_cursor: int | None = None
    for idx, page in enumerate(pages):
        if not isinstance(page, dict) or type(page.get("hasMore")) is not bool:
            raise RuntimeError(f"Page {idx} missing boolean hasMore")
        if not isinstance(page.get("rows"), list) or (page["hasMore"] and not page["rows"]):
            raise RuntimeError(f"Page {idx} invalid rows")
        cursor = page.get("cursor")
        if not isinstance(cursor, str) or not re.fullmatch(
            r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:[.][0-9]{3})?Z", cursor
        ):
            raise RuntimeError(f"Page {idx} missing UTC timestamp cursor")
        try:
            datetime.fromisoformat(cursor[:-1])
        except ValueError as exc:
            raise RuntimeError(f"Page {idx} invalid date") from exc
        next_cursor = page.get("nextCursor")
        if type(next_cursor) is not int or next_cursor < 0:
            raise RuntimeError(f"Page {idx} nextCursor must be non-negative int: {next_cursor!r}")
        if prev_next_cursor is not None and next_cursor <= prev_next_cursor:
            raise RuntimeError(f"Page {idx} nextCursor did not advance: {next_cursor} <= {prev_next_cursor}")
        prev_next_cursor = next_cursor
        for row in page["rows"]:
            if not isinstance(row, dict) or not isinstance(row.get("id"), str) or not row["id"]:
                raise RuntimeError(f"Page {idx} invalid note id")
            rid = row["id"]
            if rid in collected_ids:
                raise RuntimeError(f"Duplicate note id across paginated pull: {rid}")
            collected_ids.add(rid)
        if page.get("hasMore") is False:
            if idx != len(pages) - 1:
                raise RuntimeError("Extra pages returned after hasMore=false")
        elif idx == len(pages) - 1:
            raise RuntimeError("Final page still reports hasMore=true")
    if collected_ids != expected_ids:
        raise RuntimeError(
            f"Read-back mismatch: missing={len(expected_ids - collected_ids)}, extra={len(collected_ids - expected_ids)}"
        )
    return {"remote_synced_count": len(collected_ids), "pages": len(pages), "final_cursor": prev_next_cursor}


def verify_pending_trial_precondition(
    *,
    remote_synced_count: int,
    expected_remote: int,
    local_visible_count: int,
    expected_pending: int,
    app_limit: int,
) -> dict[str, int]:
    """Keep synced and pending counts distinct; fail closed if an earlier run drained them."""
    pending_count = local_visible_count - remote_synced_count
    if remote_synced_count != expected_remote:
        raise RuntimeError(f"Remote synced count drifted: expected {expected_remote}, got {remote_synced_count}")
    if pending_count != expected_pending:
        raise RuntimeError(
            f"Pending count drifted: expected {expected_pending}, observed {pending_count}; restore clean {expected_remote}+{expected_pending} state"
        )
    if local_visible_count >= app_limit:
        raise RuntimeError(f"Local count {local_visible_count} reaches app limit {app_limit}")
    return {"remote_synced": remote_synced_count, "local_pending": pending_count, "app_limit": app_limit}


@dataclass(frozen=True)
class LogoutScenarioPlan:
    name: str
    logout_sync_flag: bool
    arm_fail_writes: bool
    fresh_fixture: bool = True
    fresh_install_slot: bool = True
    expected_capability: bool = True


def default_logout_scenarios() -> tuple[LogoutScenarioPlan, ...]:
    return (
        LogoutScenarioPlan("L1_enabled_success", logout_sync_flag=True, arm_fail_writes=False, expected_capability=True),
        LogoutScenarioPlan("L2_enabled_write_fault_abort", logout_sync_flag=True, arm_fail_writes=True, expected_capability=True),
        LogoutScenarioPlan("L3_disabled_control", logout_sync_flag=False, arm_fail_writes=False, expected_capability=False),
    )


def build_energy_upgrade_sequence(owner_id: str) -> tuple[dict, list[dict]]:
    admin_req = {
        "user_id": owner_id,
        "request_id": str(uuid.uuid4()),
        "coins_delta": 60,
        "energy_delta": 0,
        "note": "UX-00-frames 100-tier synthetic quota",
    }
    tier_reqs = [{"from_limit": cur, "request_id": str(uuid.uuid4())} for cur in (30, 40, 50)]
    return admin_req, tier_reqs

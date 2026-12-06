#!/usr/bin/env bash
# Self-test for tool/check_pr_scope.sh. Builds throwaway Git repositories in a
# temporary directory and checks pass, fail and operational-error results for
# every label, including the adversarial cases from the 11 November review.
# Touches nothing outside the temporary directory.
#
# Usage: tool/test_check_pr_scope.sh

set -euo pipefail

checker="$(cd "$(dirname "$0")" && pwd)/check_pr_scope.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Never let Git discovery escape the temporary directory (on some machines a
# parent directory, such as the home directory, is itself a repository).
export GIT_CEILING_DIRECTORIES=$work

passed=0
failed=0

git_t() { git -c user.name=scope-test -c user.email=scope-test@example.invalid -c core.autocrlf=false "$@"; }

# Fresh repository: the given paths plus README.seed committed and tagged "base".
new_repo() {
  local dir p
  dir=$(mktemp -d "$work/repo.XXXXXX")
  git_t -C "$dir" init -q
  for p in "$@"; do
    mkdir -p "$dir/$(dirname "$p")"
    echo seed >"$dir/$p"
  done
  echo seed >"$dir/README.seed"
  git_t -C "$dir" add -A
  git_t -C "$dir" commit -q -m base
  git_t -C "$dir" tag base
  echo "$dir"
}

# expect <name> <expected-exit> <dir> <checker args...>
expect() {
  local name=$1 want=$2 dir=$3 got=0
  shift 3
  (cd "$dir" && "$checker" "$@" >/dev/null 2>&1) || got=$?
  if [[ $got == "$want" ]]; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    echo "FAIL: $name (expected exit $want, got $got)"
  fi
}

# stage <dir> <path...>: create or change each path and stage it.
stage() {
  local dir=$1 p
  shift
  for p in "$@"; do
    mkdir -p "$dir/$(dirname "$p")"
    echo change >>"$dir/$p"
    git_t -C "$dir" add -- "$p"
  done
}

# put <dir> <path> <content>: write exact content and stage it.
put() {
  mkdir -p "$1/$(dirname "$2")"
  printf '%s' "$3" >"$1/$2"
  git_t -C "$1" add -- "$2"
}

# case_staged <name> <label> <expected-exit> <path...>
case_staged() {
  local name=$1 label=$2 want=$3 dir
  shift 3
  dir=$(new_repo)
  stage "$dir" "$@"
  expect "$name" "$want" "$dir" "$label" base
}

# case_manifest <name> <label> <expected-exit> <manifest-lines> <path...>
case_manifest() {
  local name=$1 label=$2 want=$3 lines=$4 dir
  shift 4
  dir=$(new_repo)
  stage "$dir" "$@"
  printf '%s\n' "$lines" >"$dir.manifest"
  expect "$name" "$want" "$dir" "$label" base --allow-file "$dir.manifest"
}

# ---- allowed paths pass --------------------------------------------------------

case_staged 'foundation theme+fonts+tests' foundation 0 lib/theme/atomic_colors.dart assets/fonts/Figtree-Regular.ttf test/theme/atomic_colors_test.dart
case_staged 'foundation appearance startup' foundation 0 lib/appearance/appearance_controller.dart lib/utility/startup_sequence.dart test/startup_sequence_test.dart test/support/themed.dart
case_staged 'foundation icon generator' foundation 0 tool/generate_atomic_icons.py
case_staged 'component ui' component 0 lib/ui/buttons/atomic_button.dart test/ui/atomic_button_test.dart lib/main.dart
case_staged 'state named tests' state 0 lib/database/note.dart lib/database/notes_source.dart lib/state/notes/notes_bloc.dart test/notes_bloc_test.dart test/support/fake_notes_source.dart
case_staged 'page home' page 0 lib/page/home_page.dart lib/utility/component/notes_builder.dart lib/ui/cards/note_card.dart test/ui/note_card_test.dart
case_staged 'page gated views' page 0 lib/profile/guest_workspace_page.dart lib/recovery/recovery_page.dart lib/recovery/import_preview_view.dart lib/platform/browser_preview_gate.dart
case_staged 'page editor views' page 0 lib/editor/editor_popup.dart lib/editor/note_image_viewer.dart lib/editor/rich_selection_toolbar.dart lib/page/notes_editor_page.dart
case_staged 'legacy removal' legacy 0 lib/theme/editorial.dart pubspec.yaml pubspec.lock assets/fonts/BebasNeue-Regular.ttf
case_staged 'verify docs' verify 0 docs/ux/measurement.md
case_staged 'gate files' gate 0 tool/check_pr_scope.sh tool/test_check_pr_scope.sh
case_staged 'save-ack exact paths' save-ack 0 lib/state/notes/notes_event.dart lib/state/notes/notes_bloc.dart lib/page/home_page.dart lib/page/notes_editor_page.dart test/editor_save_ack_test.dart test/notes_editor_page_test.dart test/home_editor_save_layout_test.dart test/notes_bloc_test.dart
case_staged 'owned-save exact paths' owned-save 0 lib/state/notes/notes_event.dart lib/state/notes/notes_bloc.dart lib/page/home_page.dart lib/page/notes_editor_page.dart test/editor_save_ack_test.dart test/notes_editor_page_test.dart test/home_editor_save_layout_test.dart test/notes_bloc_test.dart lib/database/notes_source.dart lib/database/notes_repository.dart test/editor_owned_save_test.dart test/notes_repository_editor_save_test.dart
case_staged 'path with spaces' page 0 'lib/page/endpage/a b_page.dart'
case_staged 'leading dash basename' page 0 'lib/page/-odd_page.dart'
case_manifest 'page test via manifest' page 0 'test/home_page_test.dart' lib/page/home_page.dart test/home_page_test.dart
case_manifest 'rename test via manifest' rename 0 $'# reviewed\ntest/widget_test.dart' lib/utility/component/notes_builder.dart test/widget_test.dart
case_manifest 'verify tool via manifest' verify 0 'tool/ux_frame_timing.py' docs/m.md tool/ux_frame_timing.py

# ---- forbidden paths fail ------------------------------------------------------

case_staged 'foundation touches page' foundation 1 lib/theme/atomic_colors.dart lib/page/home_page.dart
case_staged 'foundation touches lockfile' foundation 1 pubspec.lock
case_staged 'foundation CI proof tool' foundation 1 tool/run_web_compile_proof.py
case_staged 'foundation touches gate' foundation 1 tool/check_pr_scope.sh
case_staged 'verify CI scanner tool' verify 1 tool/scan_ci_artifacts.py
case_staged 'verify unlisted tool' verify 1 tool/ux_frame_timing.py
case_staged 'gate touches lib' gate 1 tool/check_pr_scope.sh lib/theme/a.dart
case_staged 'save-ack touches notes state' save-ack 1 lib/state/notes/notes_bloc.dart lib/state/notes/notes_state.dart
case_staged 'save-ack touches the repository' save-ack 1 lib/page/notes_editor_page.dart lib/database/notes_repository.dart
case_staged 'save-ack touches another page' save-ack 1 lib/page/home_page.dart lib/page/settings_page.dart
case_staged 'save-ack touches guest workspace' save-ack 1 lib/profile/guest_workspace_page.dart
case_staged 'save-ack touches a shared test helper' save-ack 1 test/notes_bloc_test.dart test/support/fake_notes_source.dart
case_staged 'save-ack mascot is banned' save-ack 1 lib/mascot/mascot_view.dart
case_staged 'save-ack still refuses the repository' save-ack 1 lib/database/notes_repository.dart
case_staged 'owned-save touches notes state' owned-save 1 lib/database/notes_repository.dart lib/state/notes/notes_state.dart
case_staged 'owned-save touches another database file' owned-save 1 lib/database/notes_source.dart lib/database/note.dart
case_staged 'owned-save touches the sync preservation test' owned-save 1 lib/database/notes_repository.dart test/sync_conflict_preservation_test.dart
case_staged 'owned-save touches a shared test helper' owned-save 1 test/notes_repository_editor_save_test.dart test/support/fake_notes_source.dart
case_staged 'owned-save touches another page' owned-save 1 lib/page/home_page.dart lib/page/settings_page.dart
case_staged 'owned-save touches guest workspace' owned-save 1 lib/profile/guest_workspace_page.dart
case_staged 'owned-save mascot is banned' owned-save 1 lib/mascot/mascot_view.dart
case_staged 'component touches page' component 1 lib/ui/x.dart lib/page/settings_page.dart
case_staged 'component other test helper' component 1 lib/ui/x.dart test/support/fake_other.dart
case_staged 'state unrelated test' state 1 lib/state/notes/notes_bloc.dart test/energy_test.dart
case_staged 'state touches page' state 1 lib/state/notes/notes_bloc.dart lib/page/home_page.dart
case_staged 'state touches other cubit' state 1 lib/state/energy/energy_cubit.dart
case_staged 'state touches sync policy' state 1 lib/database/sync_policy.dart
case_staged 'page touches state' page 1 lib/page/home_page.dart lib/state/notes/notes_state.dart
case_staged 'page test without manifest' page 1 lib/page/home_page.dart test/home_page_test.dart
case_staged 'page touches pubspec' page 1 lib/page/home_page.dart pubspec.yaml
case_staged 'page new editor logic file' page 1 lib/editor/new_logic.dart
case_staged 'page touches recovery logic' page 1 lib/recovery/restore_coordinator.dart
case_staged 'page touches recovery panel file' page 1 lib/recovery/recovery_diagnostics.dart
case_staged 'page touches profile store' page 1 lib/profile/profile_store.dart
case_staged 'mascot is banned' page 1 lib/mascot/mascot_view.dart
case_staged 'mascot banned for rename' rename 1 lib/mascot/mascot_view.dart
case_staged 'security is banned' foundation 1 lib/security/vault.dart
case_staged 'api is banned' page 1 lib/api/api_client.dart
case_staged 'editor logic is banned' page 1 lib/editor/rich_text_controller.dart
case_staged 'auth services banned' page 1 lib/authentication/auth_services/session_guard.dart
case_staged 'registrants banned' foundation 1 windows/flutter/generated_plugin_registrant.cc
case_staged 'workflow banned' verify 1 .github/workflows/ux-gates.yml
case_staged 'cred banned' foundation 1 lib/theme/cred.dart
case_staged 'verify touches lib' verify 1 lib/theme/atomic_colors.dart
case_manifest 'manifest cannot unban' state 1 'test/sync_conflict_preservation_test.dart' test/sync_conflict_preservation_test.dart

# ---- manifest misuse is an error -----------------------------------------------

case_manifest 'manifest wildcard' page 2 'test/*' lib/page/home_page.dart
case_manifest 'manifest outside test' page 2 'lib/state/notes/notes_bloc.dart' lib/page/home_page.dart
case_manifest 'manifest CI tool for verify' verify 2 'tool/scan_ci_artifacts.py' docs/m.md
case_manifest 'gate refuses manifest' gate 2 'test/a_test.dart' tool/check_pr_scope.sh
case_manifest 'save-ack refuses manifest' save-ack 2 'test/a_test.dart' lib/page/home_page.dart
case_manifest 'owned-save refuses manifest' owned-save 2 'test/a_test.dart' lib/database/notes_source.dart
dir=$(new_repo)
expect 'manifest missing file' 2 "$dir" page base --allow-file "$work/no-such-manifest"

# ---- deletions, renames, history -----------------------------------------------

dir=$(new_repo lib/state/notes/notes_event.dart)
git_t -C "$dir" rm -q lib/state/notes/notes_event.dart
expect 'page deletes state file' 1 "$dir" page base

dir=$(new_repo lib/page/old_page.dart)
mkdir -p "$dir/lib/database"
git_t -C "$dir" mv lib/page/old_page.dart lib/database/old_page.dart
expect 'rename into database' 1 "$dir" page base

dir=$(new_repo)
stage "$dir" lib/page/home_page.dart
git_t -C "$dir" commit -q -m one
stage "$dir" lib/state/notes/notes_bloc.dart
git_t -C "$dir" commit -q -m two
expect 'committed out-of-scope since base' 1 "$dir" page base

# ---- work tree mode --------------------------------------------------------------

dir=$(new_repo)
stage "$dir" lib/theme/atomic_type.dart
mkdir -p "$dir/lib/page"
echo draft >"$dir/lib/page/home_page.dart"
expect 'untracked ignored without --worktree' 0 "$dir" foundation base
expect 'untracked caught with --worktree' 1 "$dir" foundation base --worktree

dir=$(new_repo lib/state/notes/notes_bloc.dart)
stage "$dir" lib/state/notes/notes_bloc.dart
git_t -C "$dir" show base:lib/state/notes/notes_bloc.dart >"$dir/lib/state/notes/notes_bloc.dart"
expect 'staged forbidden + unstaged revert' 1 "$dir" page base --worktree
expect 'staged forbidden, index mode' 1 "$dir" page base

# ---- entry types and unusual names -----------------------------------------------

dir=$(new_repo)
blob=$(printf 'target' | git_t -C "$dir" hash-object -w --stdin)
git_t -C "$dir" update-index --add --cacheinfo "120000,$blob,lib/ui/link.dart"
expect 'symlink entry rejected' 1 "$dir" component base

dir=$(new_repo)
head=$(git_t -C "$dir" rev-parse HEAD)
git_t -C "$dir" update-index --add --cacheinfo "160000,$head,lib/ui/sub"
expect 'submodule entry rejected' 1 "$dir" component base

# Git for Windows refuses tabs and newlines in paths unless NTFS protection is
# off; Linux Git allows them. These index-only entries never reach the disk.
dir=$(new_repo)
git_t -C "$dir" config core.protectNTFS false
blob=$(printf 'x' | git_t -C "$dir" hash-object -w --stdin)
git_t -C "$dir" update-index --add --cacheinfo "100644,$blob,lib/ui/a"$'\t'"b.dart"
expect 'tab in allowed name' 0 "$dir" component base

dir=$(new_repo)
git_t -C "$dir" config core.protectNTFS false
blob=$(printf 'x' | git_t -C "$dir" hash-object -w --stdin)
git_t -C "$dir" update-index --add --cacheinfo "100644,$blob,lib/ui/ok.dart"
git_t -C "$dir" update-index --add --cacheinfo "100644,$blob,lib/api/x"$'\n'"y.dart"
expect 'newline in forbidden name' 1 "$dir" component base

# ---- region rules: NotesRepository.visible() and pubspec fonts --------------------

repo_src='class NotesRepository {
  int get count => 0;

  /// Live notes.
  @override
  List<Note> visible({NoteFilter filter = NoteFilter.newest}) {
    final list = <Note>[];
    if (filter == NoteFilter.oldest) {
      list.sort((a, b) => a.compareTo(b)); // "}" in a comment
    }
    return list;
  }

  int get pendingCount => 0;
}
'
region_repo() {
  local dir
  dir=$(mktemp -d "$work/repo.XXXXXX")
  git_t -C "$dir" init -q
  put "$dir" lib/database/notes_repository.dart "$repo_src"
  put "$dir" pubspec.yaml 'name: app
dependencies:
  flutter:
    sdk: flutter
flutter:
  uses-material-design: true
  assets:
    - assets/
  fonts:
    - family: Old
      fonts:
        - asset: assets/fonts/Old.ttf
'
  git_t -C "$dir" commit -q -m base
  git_t -C "$dir" tag base
  echo "$dir"
}

# edit_repo <dir> <literal-text> <replacement>: rewrite the fixture repository.
edit_repo() {
  put "$1" lib/database/notes_repository.dart "${repo_src/"$2"/"$3"}"
}

# The first submission inserts a reader immediately before the existing delete.
bin_base='class NotesRepository {
  int get count => 0;

  Future<int> deleteForever(Iterable<String> ids) async => 0;

  int get pendingCount => 0;
}'
bin_fixed='class NotesRepository {
  int get count => 0;

  Object binPurgeConsent(Iterable<String> ids) => ids;

  Future<int> deleteForever(Iterable<String> ids) async => 1;

  int get pendingCount => 0;
}'
bin_region_case() {
  local title=$1 expected=$2 source=$3 dir
  dir=$(new_repo)
  put "$dir" lib/database/notes_repository.dart "$bin_base"
  git_t -C "$dir" commit -q -m 'bin base'
  git_t -C "$dir" tag -f base >/dev/null
  put "$dir" lib/database/notes_repository.dart "$source"
  expect "$title" "$expected" "$dir" bin-purge base
}
bin_region_case 'bin gate grants two adjacent members' 0 "$bin_fixed"
bin_region_case 'bin gate rejects a changed adjacent member' 1 "${bin_fixed/count => 0/count => 1}"
bin_region_case 'bin gate rejects a changed class name' 1 "${bin_fixed/NotesRepository/OtherRepository}"
bin_region_case 'bin gate rejects missing consent reader' 1 "$bin_base "
bin_region_case 'bin gate rejects a new member between the grants' 1 "${bin_fixed/Future<int> deleteForever/$'int outside() => 1;\n\n  Future<int> deleteForever'}"
bin_region_case 'bin gate rejects a duplicate declaration' 1 "${bin_fixed/Future<int> deleteForever/$'Object binPurgeConsent() => 0;\n\n  Future<int> deleteForever'}"
case_staged 'bin gate rejects an unrelated file' bin-purge 1 lib/database/note.dart
case_manifest 'bin gate refuses manifest' bin-purge 2 'test/a_test.dart' lib/database/notes_source.dart

# ---- Option B: RecoveryStatusPanel extraction gate (recovery-panel) -----------

rp_base="import 'dart:convert';

import 'package:atomic_notes/recovery/record_integrity.dart';
import 'package:atomic_notes/theme/app_tokens.dart';
import 'package:flutter/material.dart';

/// Actionable recovery diagnostics (C20).

enum RecoveryAction { unlockVault, retrySync, none }

class RecoveryFacts {
  const RecoveryFacts({this.vaultLocked = false, this.pendingWrites = 0});
  final bool vaultLocked;
  final int pendingWrites;
}

abstract final class RecoveryDiagnostics {
  static List<String> diagnose(RecoveryFacts f) => [
        if (f.vaultLocked) 'vault_locked',
      ];

  static String redactedReport(RecoveryFacts f) => jsonEncode({'v': 1});
}

/// Shows each issue with its next step.
class RecoveryStatusPanel extends StatefulWidget {
  const RecoveryStatusPanel({required this.facts, super.key});
  final RecoveryFacts facts;
  @override
  State<RecoveryStatusPanel> createState() => _RecoveryStatusPanelState();
}

class _RecoveryStatusPanelState extends State<RecoveryStatusPanel> {
  @override
  Widget build(BuildContext context) => const SizedBox();
}
"

rp_extracted="import 'dart:convert';

import 'package:atomic_notes/recovery/record_integrity.dart';
export 'package:atomic_notes/recovery/recovery_status_panel.dart'
    show RecoveryStatusPanel;

/// Actionable recovery diagnostics (C20).

enum RecoveryAction { unlockVault, retrySync, none }

class RecoveryFacts {
  const RecoveryFacts({this.vaultLocked = false, this.pendingWrites = 0});
  final bool vaultLocked;
  final int pendingWrites;
}

abstract final class RecoveryDiagnostics {
  static List<String> diagnose(RecoveryFacts f) => [
        if (f.vaultLocked) 'vault_locked',
      ];

  static String redactedReport(RecoveryFacts f) => jsonEncode({'v': 1});
}
"

rp_panel="import 'package:flutter/material.dart';
import 'package:atomic_notes/recovery/recovery_diagnostics.dart';

class RecoveryStatusPanel extends StatefulWidget {
  const RecoveryStatusPanel(
      {required this.facts, required this.onAction, super.key});
  final RecoveryFacts facts;
  final Future<void> Function(RecoveryAction action) onAction;
  @override
  State<RecoveryStatusPanel> createState() => _RecoveryStatusPanelState();
}

class _RecoveryStatusPanelState extends State<RecoveryStatusPanel> {
  @override
  Widget build(BuildContext context) => const SizedBox();
}
"

rp_repo() {
  local dir
  dir=$(mktemp -d "$work/repo.XXXXXX")
  git_t -C "$dir" init -q
  put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_base"
  put "$dir" test/recovery/recovery_diagnostics_test.dart "import 'package:atomic_notes/recovery/recovery_diagnostics.dart'; void main() { RecoveryStatusPanel(facts: const RecoveryFacts(), onAction: (_) async {}); }"
  git_t -C "$dir" commit -q -m base
  git_t -C "$dir" tag base
  echo "$dir"
}

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "$rp_panel"
put "$dir" test/recovery/recovery_diagnostics_test.dart "import 'package:atomic_notes/recovery/recovery_diagnostics.dart'; void main() { RecoveryStatusPanel(facts: const RecoveryFacts(), onAction: (_) async {}); /* updated */ }"
expect 'recovery-panel grants exact extraction and presentation export (index)' 0 "$dir" recovery-panel base
expect 'recovery-panel extraction worktree mode' 0 "$dir" recovery-panel base --worktree
expect 'page still rejects valid recovery_diagnostics extraction' 1 "$dir" page base
printf '%s\n' 'test/recovery/recovery_diagnostics_test.dart' >"$dir.rp.manifest"
expect 'page manifest still cannot touch recovery_diagnostics' 1 "$dir" page base --allow-file "$dir.rp.manifest"
git_t -C "$dir" commit -qm 'valid extract'
expect 'recovery-panel grants valid extraction in committed view' 0 "$dir" recovery-panel base

# Supports StatelessWidget / inline typed signature refactoring with exact Future<void> Function(RecoveryAction) contract
dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "import 'package:flutter/material.dart';
import 'package:atomic_notes/recovery/recovery_diagnostics.dart';
class RecoveryStatusPanel extends StatelessWidget {
  const RecoveryStatusPanel({required RecoveryFacts facts, required Future<void> Function(RecoveryAction) onAction, super.key});
  @override
  Widget build(BuildContext context) => const SizedBox();
}"
expect 'recovery-panel grants StatelessWidget destination with supported constructor' 0 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/ui/recovery/panel.dart "$rp_panel"
git_t -C "$dir" commit -qm 'ui dest pre-existing'
git_t -C "$dir" tag -f base >/dev/null
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/"export 'package:atomic_notes/recovery/recovery_status_panel.dart'"/$'import \'package:atomic_notes/ui/recovery/panel.dart\';\nexport \'package:atomic_notes/ui/recovery/panel.dart\''}"
expect 'recovery-panel grants presentation ui import and export when ui destination provides widget' 0 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/"export 'package:atomic_notes/recovery/recovery_status_panel.dart'"/$'export \'package:atomic_notes/ui/recovery/panel.dart\''}"
put "$dir" lib/recovery/recovery_status_panel.dart "$rp_panel"
expect 'recovery-panel rejects ui export when exported ui destination is missing' 1 "$dir" recovery-panel base

# Incomplete extraction regressions (Codex 5 December probe cases):
# 1. Missing public re-export
dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/$'\nexport \'package:atomic_notes/recovery/recovery_status_panel.dart\'\n    show RecoveryStatusPanel;'/}"
put "$dir" lib/recovery/recovery_status_panel.dart "$rp_panel"
expect 'recovery-panel rejects missing re-export in index' 1 "$dir" recovery-panel base
expect 'recovery-panel rejects missing re-export in worktree' 1 "$dir" recovery-panel base --worktree
git_t -C "$dir" commit -qm 'missing export'
expect 'recovery-panel rejects missing re-export in committed' 1 "$dir" recovery-panel base

# 2. Import instead of export
dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/"export 'package:atomic_notes/recovery/recovery_status_panel.dart'"/"import 'package:atomic_notes/recovery/recovery_status_panel.dart'"}"
put "$dir" lib/recovery/recovery_status_panel.dart "$rp_panel"
expect 'recovery-panel rejects import without public export' 1 "$dir" recovery-panel base

# 3. Export present but destination missing
dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
expect 'recovery-panel rejects missing destination in index' 1 "$dir" recovery-panel base
expect 'recovery-panel rejects missing destination in worktree' 1 "$dir" recovery-panel base --worktree
git_t -C "$dir" commit -qm 'missing dest'
expect 'recovery-panel rejects missing destination in committed' 1 "$dir" recovery-panel base

# 4. Delete-only: widget removed with neither re-export nor destination
dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/$'\nexport \'package:atomic_notes/recovery/recovery_status_panel.dart\'\n    show RecoveryStatusPanel;'/}"
expect 'recovery-panel rejects delete-only removal in index' 1 "$dir" recovery-panel base
expect 'recovery-panel rejects delete-only removal in worktree' 1 "$dir" recovery-panel base --worktree
git_t -C "$dir" commit -qm 'missing both'
expect 'recovery-panel rejects delete-only removal in committed' 1 "$dir" recovery-panel base

# 5. Destination exists without providing RecoveryStatusPanel
dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart '// extracted panel only'
expect 'recovery-panel rejects comment-only destination' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart $'// class RecoveryStatusPanel\nconst s = "class RecoveryStatusPanel {}";\nclass OtherWidget {}\n'
expect 'recovery-panel rejects decoy comment/string destination without widget' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart 'class RecoveryStatusPanelHelper {}'
expect 'recovery-panel rejects prefix-only class name in destination' 1 "$dir" recovery-panel base

# Public-type regressions (Codex 5 December second verdict findings):
dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart 'class RecoveryStatusPanel {}'
expect 'recovery-panel rejects empty plain class RecoveryStatusPanel in index' 1 "$dir" recovery-panel base
expect 'recovery-panel rejects empty plain class RecoveryStatusPanel in worktree' 1 "$dir" recovery-panel base --worktree
git_t -C "$dir" commit -qm 'empty plain class'
expect 'recovery-panel rejects empty plain class RecoveryStatusPanel in committed' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart 'typedef RecoveryStatusPanel = int;'
expect 'recovery-panel rejects scalar typedef RecoveryStatusPanel in index' 1 "$dir" recovery-panel base
expect 'recovery-panel rejects scalar typedef RecoveryStatusPanel in worktree' 1 "$dir" recovery-panel base --worktree
git_t -C "$dir" commit -qm 'scalar typedef'
expect 'recovery-panel rejects scalar typedef RecoveryStatusPanel in committed' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "import 'package:flutter/material.dart';
class RecoveryStatusPanel extends StatefulWidget {
  const RecoveryStatusPanel({super.key});
  @override
  State<RecoveryStatusPanel> createState() => _S();
}
class _S extends State<RecoveryStatusPanel> { @override Widget build(BuildContext c) => const SizedBox(); }"
expect 'recovery-panel rejects StatefulWidget missing facts and onAction' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "import 'package:flutter/material.dart';
class RecoveryStatusPanel extends StatelessWidget {
  const RecoveryStatusPanel({required this.facts, required this.onAction, super.key});
  final int facts;
  final int onAction;
  @override
  Widget build(BuildContext c) => const SizedBox();
}"
expect 'recovery-panel rejects wrong field types for facts and onAction' 1 "$dir" recovery-panel base

# Public API compatibility regressions (Codex 6 December observer verdict findings):
dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "${rp_panel/'{required this.facts,'/'{required int displayIndex, required this.facts,'}"
expect 'recovery-panel rejects extra required constructor parameter (index)' 1 "$dir" recovery-panel base
expect 'recovery-panel rejects extra required constructor parameter (worktree)' 1 "$dir" recovery-panel base --worktree
git_t -C "$dir" commit -qm 'extra required ctor arg'
expect 'recovery-panel rejects extra required constructor parameter (committed)' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "${rp_panel/'final Future<void> Function(RecoveryAction action) onAction;'/'final Future<void> Function(int action) onAction;'}"
expect 'recovery-panel rejects incompatible Function(int) callback field (index)' 1 "$dir" recovery-panel base
expect 'recovery-panel rejects incompatible Function(int) callback field (worktree)' 1 "$dir" recovery-panel base --worktree
git_t -C "$dir" commit -qm 'incompatible callback int'
expect 'recovery-panel rejects incompatible Function(int) callback field (committed)' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "${rp_panel/'{required this.facts,'/'(int displayIndex, {required this.facts,'}"
expect 'recovery-panel rejects extra positional constructor parameter' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "${rp_panel/'super.key}'/'required super.key}'}"
expect 'recovery-panel rejects required key parameter' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "${rp_panel/'Future<void> Function(RecoveryAction action)'/'void Function(RecoveryAction action)'}"
expect 'recovery-panel rejects downgraded void Function(RecoveryAction) callback return type' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "import 'package:flutter/material.dart';
import 'package:atomic_notes/recovery/recovery_diagnostics.dart';
class RecoveryStatusPanel extends StatelessWidget {
  const RecoveryStatusPanel({required RecoveryFacts facts, required Future<void> Function(RecoveryAction) onAction, super.key});
  final int onAction = 0;
  @override
  Widget build(BuildContext c) => const SizedBox();
}"
expect 'recovery-panel rejects incompatible onAction field even with typed ctor param' 1 "$dir" recovery-panel base

# Concrete class and optional public key regressions (Codex 6 December PR #213 verdict):
dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "${rp_panel/'class RecoveryStatusPanel extends'/'sealed class RecoveryStatusPanel extends'}"
expect 'recovery-panel rejects sealed RecoveryStatusPanel (index)' 1 "$dir" recovery-panel base
expect 'recovery-panel rejects sealed RecoveryStatusPanel (worktree)' 1 "$dir" recovery-panel base --worktree
git_t -C "$dir" commit -qm 'sealed panel'
expect 'recovery-panel rejects sealed RecoveryStatusPanel (committed)' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "${rp_panel/', super.key}'/'}'}"
expect 'recovery-panel rejects missing optional key parameter (index)' 1 "$dir" recovery-panel base
expect 'recovery-panel rejects missing optional key parameter (worktree)' 1 "$dir" recovery-panel base --worktree
git_t -C "$dir" commit -qm 'missing key'
expect 'recovery-panel rejects missing optional key parameter (committed)' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "${rp_panel/'class RecoveryStatusPanel extends'/'abstract class RecoveryStatusPanel extends'}"
expect 'recovery-panel rejects abstract RecoveryStatusPanel' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "${rp_panel/', super.key}'/', this.key}'}"
expect 'recovery-panel rejects broken this.key initializing formal' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "${rp_panel/'{required this.facts, required this.onAction, super.key});'/'{required this.facts, required this.onAction, Key? key}) : super(key: key);'}"
expect 'recovery-panel grants optional nullable Key? key parameter' 0 "$dir" recovery-panel base

# Real-source regression fixtures using lib/recovery/recovery_diagnostics.dart when pre-extraction:
real_diag_src="$(cd "$(dirname "$checker")/.." && pwd)/lib/recovery/recovery_diagnostics.dart"
if [[ -f $real_diag_src ]] && grep -q '^class RecoveryStatusPanel ' "$real_diag_src"; then
  real_base="$(tr -d '\r' <"$real_diag_src")"$'\n'
  real_core=$(printf '%s' "$real_base" | awk '/^\/\/\/ Shows each issue/{exit} /app_tokens\.dart|flutter\/material\.dart/{next} {print}')
  real_extracted="$(printf '%s\n' "$real_core" | awk 'BEGIN{inserted=0} !inserted && (/^abstract final class / || /^enum / || /^class / || /^\/\/\/ /){print "export \x27package:atomic_notes/recovery/recovery_status_panel.dart\x27 show RecoveryStatusPanel;"; inserted=1} {print}')"$'\n'
  real_panel="import 'dart:async';
import 'package:flutter/material.dart';
import 'package:atomic_notes/recovery/recovery_diagnostics.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';

$(printf '%s' "$real_base" | awk '/^\/\/\/ Shows each issue/{show=1} show{print}')"$'\n'

  rp_real_repo() {
    local d
    d=$(mktemp -d "$work/repo.XXXXXX")
    git_t -C "$d" init -q
    put "$d" lib/recovery/recovery_diagnostics.dart "$real_base"
    git_t -C "$d" commit -q -m base
    git_t -C "$d" tag base
    echo "$d"
  }

  dir=$(rp_real_repo)
  put "$dir" lib/recovery/recovery_diagnostics.dart "$real_extracted"
  put "$dir" lib/recovery/recovery_status_panel.dart "$real_panel"
  expect 'real-panel valid extraction passes (index)' 0 "$dir" recovery-panel base
  expect 'real-panel valid extraction passes (worktree)' 0 "$dir" recovery-panel base --worktree
  git_t -C "$dir" commit -qm 'real valid extract'
  expect 'real-panel valid extraction passes (committed)' 0 "$dir" recovery-panel base

  dir=$(rp_real_repo)
  put "$dir" lib/recovery/recovery_diagnostics.dart "$real_extracted"
  put "$dir" lib/recovery/recovery_status_panel.dart "${real_panel/'class RecoveryStatusPanel extends'/'sealed class RecoveryStatusPanel extends'}"
  expect 'real-panel rejects sealed RecoveryStatusPanel (index)' 1 "$dir" recovery-panel base
  expect 'real-panel rejects sealed RecoveryStatusPanel (worktree)' 1 "$dir" recovery-panel base --worktree
  git_t -C "$dir" commit -qm 'real sealed'
  expect 'real-panel rejects sealed RecoveryStatusPanel (committed)' 1 "$dir" recovery-panel base

  dir=$(rp_real_repo)
  put "$dir" lib/recovery/recovery_diagnostics.dart "$real_extracted"
  put "$dir" lib/recovery/recovery_status_panel.dart "${real_panel/', super.key}'/'}'}"
  expect 'real-panel rejects missing key parameter (index)' 1 "$dir" recovery-panel base
  expect 'real-panel rejects missing key parameter (worktree)' 1 "$dir" recovery-panel base --worktree
  git_t -C "$dir" commit -qm 'real missing key'
  expect 'real-panel rejects missing key parameter (committed)' 1 "$dir" recovery-panel base
fi

# 6. Staged valid move, destination subsequently removed only from working tree
dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
put "$dir" lib/recovery/recovery_status_panel.dart "$rp_panel"
rm -f "$dir/lib/recovery/recovery_status_panel.dart"
expect 'staged valid move with working-tree dest removed passes index' 0 "$dir" recovery-panel base
expect 'staged valid move with working-tree dest removed fails worktree' 1 "$dir" recovery-panel base --worktree

# 7. Wholly unstaged move to untracked destination fails --worktree; passes once destination is staged
dir=$(rp_repo)
printf '%s' "$rp_extracted" >"$dir/lib/recovery/recovery_diagnostics.dart"
mkdir -p "$dir/lib/recovery"
printf '%s' "$rp_panel" >"$dir/lib/recovery/recovery_status_panel.dart"
expect 'wholly unstaged move with untracked destination passes intact index' 0 "$dir" recovery-panel base
expect 'wholly unstaged move with untracked destination fails worktree preview' 1 "$dir" recovery-panel base --worktree
git_t -C "$dir" add -- lib/recovery/recovery_status_panel.dart
expect 'unstaged diagnostics removal with staged tracked destination passes worktree preview' 0 "$dir" recovery-panel base --worktree

# 8. Staged extraction with untracked destination fails both views; symlink entry rejected
dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
mkdir -p "$dir/lib/recovery"
printf '%s' "$rp_panel" >"$dir/lib/recovery/recovery_status_panel.dart"
expect 'untracked destination on disk fails index view' 1 "$dir" recovery-panel base
expect 'untracked destination on disk with staged extraction fails worktree view' 1 "$dir" recovery-panel base --worktree

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
symblob=$(printf 'recovery_diagnostics.dart' | git_t -C "$dir" hash-object -w --stdin)
git_t -C "$dir" update-index --add --cacheinfo "120000,$symblob,lib/recovery/recovery_status_panel.dart"
expect 'symlink index entry at destination rejected' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_base/$'import \'package:flutter/material.dart\';'/$'import \'package:flutter/material.dart\';\nexport \'package:atomic_notes/recovery/recovery_status_panel.dart\' show RecoveryStatusPanel;'}"
put "$dir" lib/recovery/recovery_status_panel.dart "$rp_panel"
expect 'recovery-panel rejects duplicate re-export when widget remains unextracted' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" test/recovery/recovery_diagnostics_test.dart '// panel state/action test'
expect 'recovery-panel grants test update when diagnostics untouched' 0 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/this.pendingWrites = 0/this.pendingWrites = 1}"
expect 'recovery-panel rejects RecoveryFacts edit' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/'vault_locked'/'tampered'}"
expect 'recovery-panel rejects RecoveryDiagnostics diagnose edit' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/"jsonEncode({'v': 1})"/"jsonEncode({'v': 2})"}"
expect 'recovery-panel rejects redactedReport edit' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/unlockVault, retrySync, none/unlockVault, retrySync, nuke, none}"
expect 'recovery-panel rejects RecoveryAction enum edit' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/$'import \'package:atomic_notes/recovery/record_integrity.dart\';\n'/}"
expect 'recovery-panel rejects dropping required base import' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/"export 'package:atomic_notes/recovery/recovery_status_panel.dart'"/$'import \'package:atomic_notes/security/vault.dart\';\nexport \'package:atomic_notes/recovery/recovery_status_panel.dart\''}"
expect 'recovery-panel rejects security import in diagnostics' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/"export 'package:atomic_notes/recovery/recovery_status_panel.dart'"/$'import \'package:atomic_notes/api/atomic_notes_api.dart\';\nexport \'package:atomic_notes/recovery/recovery_status_panel.dart\''}"
expect 'recovery-panel rejects api import in diagnostics' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/'/// Actionable recovery diagnostics'/$'const _evil = 1;\n/// Actionable recovery diagnostics'}"
expect 'recovery-panel rejects code inserted before core' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/$'\n    show RecoveryStatusPanel;'/;}"
expect 'recovery-panel rejects unfiltered export without show' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/'show RecoveryStatusPanel;'/'show RecoveryStatusPanel; // sneaky'}"
expect 'recovery-panel rejects trailing text on directive line' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted}"$'void extraTopLevel() {}\n'
expect 'recovery-panel rejects code appended after RecoveryDiagnostics' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/$'jsonEncode({\'v\': 1});\n}'/$'jsonEncode({\'v\': 1});\n} void leak() {}'}"
expect 'recovery-panel rejects member on RecoveryDiagnostics closing line' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_base/'const SizedBox()'/"const Text('edited in place')"}"
expect 'recovery-panel rejects in-place widget edit without extraction' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted}"$'final broken = \'never closed;\n'
expect 'recovery-panel fails closed on unparseable diagnostics' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "${rp_extracted/"export 'package:atomic_notes/recovery/recovery_status_panel.dart'"/$'import \'package:atomic_notes/theme/app_tokens.dart\';\nexport \'package:atomic_notes/recovery/recovery_status_panel.dart\''}"
expect 'recovery-panel rejects keeping app_tokens after extraction' 1 "$dir" recovery-panel base

dir=$(rp_repo)
stage "$dir" lib/recovery/restore_coordinator.dart
expect 'recovery-panel rejects restore_coordinator' 1 "$dir" recovery-panel base

dir=$(rp_repo)
stage "$dir" lib/database/notes_repository.dart
expect 'recovery-panel rejects storage repository' 1 "$dir" recovery-panel base

dir=$(rp_repo)
stage "$dir" lib/recovery/recovery_page.dart
expect 'recovery-panel rejects recovery_page' 1 "$dir" recovery-panel base

dir=$(rp_repo)
put "$dir" lib/recovery/recovery_diagnostics.dart "$rp_extracted"
printf '%s\n' "${rp_extracted/this.pendingWrites = 0/this.pendingWrites = 9}" >"$dir/lib/recovery/recovery_diagnostics.dart"
expect 'recovery-panel staged ok, unstaged core edit caught by --worktree' 1 "$dir" recovery-panel base --worktree

case_manifest 'recovery-panel refuses manifest' recovery-panel 2 'test/a_test.dart' lib/recovery/recovery_status_panel.dart

dir=$(region_repo)
edit_repo "$dir" 'final list = <Note>[];' 'final list = <Note>[]; // edited'
expect 'visible() body edit' 0 "$dir" state base

dir=$(region_repo)
edit_repo "$dir" '/// Live notes.' '/// Live notes, pinned first.'
expect 'visible() doc comment edit' 0 "$dir" state base

dir=$(region_repo)
edit_repo "$dir" 'int get count => 0;' 'int get count => 1;'
expect 'other repository member' 1 "$dir" state base

dir=$(region_repo)
edit_repo "$dir" '  int get pendingCount' $'  void extra() {}\n\n  int get pendingCount'
expect 'new repository method' 1 "$dir" state base

dir=$(region_repo)
edit_repo "$dir" 'visible({' 'shown({'
expect 'visible() renamed away' 1 "$dir" state base

dir=$(region_repo)
edit_repo "$dir" $'    return list;\n  }\n' $'    return list;\n  }\n  int leak = 0;\n'
expect 'line right after visible() brace' 1 "$dir" state base

dir=$(region_repo)
edit_repo "$dir" '  /// Live notes.' $'  /// Extra doc line.\n  /// Live notes.'
expect 'doc line added above visible()' 0 "$dir" state base

dir=$(region_repo)
edit_repo "$dir" $'  int get count => 0;\n' ''
expect 'line removed before visible()' 1 "$dir" state base

dir=$(region_repo)
git_t -C "$dir" rm -q lib/database/notes_repository.dart
expect 'repository deleted' 1 "$dir" state base

# ---- region lexer: comments, strings and declarations that must not move it (F01)

# region_src_repo <source>: a region fixture whose repository file is <source>.
region_src_repo() {
  local repo_src=$1
  region_repo
}
# put_repo <dir> <source>: replace the fixture repository file in the work tree.
put_repo() { put "$1" lib/database/notes_repository.dart "$2"; }

# Codex's F01 reproduction: a method immediately after visible()'s closing
# brace, so git reports it as an insertion on the old region's boundary.
outside=$'    return list;\n  }\n  void outsideReservedMethod() {}\n'
dir=$(region_repo)
edit_repo "$dir" $'    final list = <Note>[];\n' $'    final list = <Note>[];\n    /* { */\n'
expect 'F01 repro: brace in block comment, body only' 0 "$dir" state base
dir=$(region_repo)
src=${repo_src/$'    final list = <Note>[];\n'/$'    final list = <Note>[];\n    /* { */\n'}
put_repo "$dir" "${src/$'    return list;\n  }\n'/$outside}"
expect 'F01 repro: brace in block comment plus outside method' 1 "$dir" state base

dir=$(region_repo)
src=${repo_src/$'    final list = <Note>[];\n'/$'    final list = <Note>[];\n    /* outer /* inner } */ { still comment */\n'}
put_repo "$dir" "${src/$'    return list;\n  }\n'/$outside}"
expect 'nested block comment braces plus outside method' 1 "$dir" state base

dir=$(region_repo)
edit_repo "$dir" $'    final list = <Note>[];\n' $'    final list = <Note>[];\n    final s = \'\'\'\n{ {\n\'\'\';\n'
expect 'braces in a multiline string, body only' 0 "$dir" state base
dir=$(region_repo)
src=${repo_src/$'    final list = <Note>[];\n'/$'    final list = <Note>[];\n    final s = \'\'\'\n{ {\n\'\'\';\n'}
put_repo "$dir" "${src/$'    return list;\n  }\n'/$outside}"
expect 'braces in a multiline string plus outside method' 1 "$dir" state base

dir=$(region_repo)
src=${repo_src/$'    final list = <Note>[];\n'/$'    final list = <Note>[];\n    final r = r\'\{\' + r"}";\n'}
put_repo "$dir" "${src/$'    return list;\n  }\n'/$outside}"
expect 'braces in raw strings plus outside method' 1 "$dir" state base

dir=$(region_repo)
edit_repo "$dir" $'    final list = <Note>[];\n' $'    final list = <Note>[];\n    final t = \'n ${list.map((n) { return \'}\'; })} done\';\n'
expect 'interpolation with braces and quotes, body only' 0 "$dir" state base
dir=$(region_repo)
src=${repo_src/$'    final list = <Note>[];\n'/$'    final list = <Note>[];\n    final t = \'n ${list.map((n) { return \'{\'; })} done\';\n'}
put_repo "$dir" "${src/$'    return list;\n  }\n'/$outside}"
expect 'interpolation with braces plus outside method' 1 "$dir" state base

dir=$(region_repo)
edit_repo "$dir" $'    final list = <Note>[];\n' $'    final list = <Note>[];\n    /* never closed\n'
expect 'unterminated block comment fails closed' 1 "$dir" state base

dir=$(region_repo)
edit_repo "$dir" $'    final list = <Note>[];\n' $'    final list = <Note>[];\n    final u = \'never closed;\n'
expect 'unterminated string fails closed' 1 "$dir" state base

dir=$(region_repo)
edit_repo "$dir" '  int get pendingCount => 0;' $'  List<Note> visible2() => [];\n  List<Note> visible(int x) => [];\n  int get pendingCount => 0;'
expect 'second visible declaration fails closed' 1 "$dir" state base

dir=$(region_repo)
edit_repo "$dir" '  @override' $'  @visibleForTesting\n  @override'
expect 'annotation added above visible()' 0 "$dir" state base

dir=$(region_repo)
printf 'class NotesRepository {\n  List<Note> visible() {\n    return [\0];\n  }\n}\n' >"$dir/lib/database/notes_repository.dart"
git_t -C "$dir" add lib/database/notes_repository.dart
expect 'binary (NUL) content fails closed' 1 "$dir" state base

decoy_src='class NotesRepository {
  /*
  List<Note> visible() {
  */
  final label = "a visible(";
  // List<Note> visible() {

  List<Note> visible() {
    final list = <Note>[];
    return list;
  }

  int get pendingCount => 0;
}
'
dir=$(region_src_repo "$decoy_src")
put_repo "$dir" "${decoy_src/'    final list = <Note>[];'/'    final list = <Note>[]; // edited'}"
expect 'decoys in comments and strings: real body edit' 0 "$dir" state base
dir=$(region_src_repo "$decoy_src")
put_repo "$dir" "${decoy_src/'"a visible("'/'"b visible("'}"
expect 'decoys in comments and strings: decoy edit' 1 "$dir" state base

two_src='class A {
  List<Note> visible() {
    return [];
  }
}

class B {
  List<Note> visible() {
    return [];
  }
}
'
dir=$(region_src_repo "$two_src")
put_repo "$dir" "${two_src/'return [];'/'return const [];'}"
expect 'visible() in two classes fails closed' 1 "$dir" state base

# Isolates the "exactly one declaration" rule: an edit inside the second
# class's visible() would sit inside a region if either match were accepted.
two_b_src=${two_src/'class B {
  List<Note> visible() {
    return [];'/'class B {
  List<Note> visible() {
    return const <Note>[];'}
dir=$(region_src_repo "$two_b_src")
put_repo "$dir" "${two_b_src/'return const <Note>[];'/'return const <Note>[]; // b'}"
expect 'edit inside the second of two visible() fails closed' 1 "$dir" state base

# Isolates the end-of-file lexer check: the base is unparseable after the
# class, so even an in-body edit must fail closed.
broken_src="${repo_src}final tail = '''never closed;
"
dir=$(region_src_repo "$broken_src")
put_repo "$dir" "${broken_src/'final list = <Note>[];'/'final list = <Note>[]; // edited'}"
expect 'unparseable file fails closed for an in-body edit' 1 "$dir" state base

# Review R03: valid Dart can share a boundary line with visible(). Reviewer
# fixtures review-evidence/2026-11-12-packets-1-2/outside-on-*-line.dart.
r03_base='class NotesRepository {
  List<int> visible() {
    /* { */
    return [];
  }
}
'
dir=$(region_src_repo "$r03_base")
put_repo "$dir" 'class NotesRepository {
  List<int> visible() {
    /* { */
    return [];
  } void outsideReservedMethod() {}
}
'
expect 'R03: member after the closing brace on its line' 1 "$dir" state base

dir=$(region_src_repo "$r03_base")
put_repo "$dir" 'class NotesRepository {
  void outsideReservedMethod() {} List<int> visible() {
    /* { */
    return [];
  }
}
'
expect 'R03: member before the declaration on its line' 1 "$dir" state base

dir=$(region_src_repo "$r03_base")
put_repo "$dir" 'class NotesRepository {
  @override void outsideReservedMethod() {}
  List<int> visible() {
    /* { */
    return [];
  }
}
'
expect 'R03: member on an annotation line above' 1 "$dir" state base

dir=$(region_src_repo "$r03_base")
put_repo "$dir" 'class NotesRepository {
  List<int> visible() {
    /* { */
    return [];
  } // a trailing comment is fine
}
'
expect 'R03: comment after the closing brace' 0 "$dir" state base

dir=$(region_src_repo "$r03_base")
put_repo "$dir" 'class NotesRepository {
  @override
  @visibleForTesting
  List<int> visible() {
    /* { */
    return [];
  }
}
'
expect 'R03: annotation-only lines above still allowed' 0 "$dir" state base

dir=$(region_src_repo "$r03_base")
put_repo "$dir" 'class NotesRepository {
  List<int> visible() { /* { */ return []; } int leak() => 0;
}
'
expect 'R03: one-line method with a member after it' 1 "$dir" state base

# A field (no braces) before the declaration. A valid member there always
# ends in ';' or '}', so the end scan and the trailing-code rule reject it
# even without the declaration-line rule (defence in depth).
dir=$(region_src_repo "$r03_base")
put_repo "$dir" 'class NotesRepository {
  int leak = 0; List<int> visible() {
    /* { */
    return [];
  }
}
'
expect 'R03: field before the declaration on its line' 1 "$dir" state base

arrow_src='class NotesRepository {
  List<Note> visible() => _all.where((n) {
        return !n.deleted;
      }).toList();

  int get pendingCount => 0;
}
'
dir=$(region_src_repo "$arrow_src")
put_repo "$dir" "${arrow_src/'return !n.deleted;'/'return !n.deleted && n.ok;'}"
expect 'arrow body edit' 0 "$dir" state base
dir=$(region_src_repo "$arrow_src")
put_repo "$dir" "${arrow_src/'int get pendingCount => 0;'/'int get pendingCount => 1;'}"
expect 'member after an arrow body' 1 "$dir" state base

dir=$(region_repo)
printf '\n    - family: Figtree\n      fonts:\n        - asset: assets/fonts/Figtree-Regular.ttf\n' >>"$dir/pubspec.yaml"
git_t -C "$dir" add pubspec.yaml
expect 'pubspec fonts addition' 0 "$dir" foundation base

dir=$(region_repo)
sed 's/uses-material-design: true/uses-material-design: false/' "$dir/pubspec.yaml" >"$dir/p" && mv "$dir/p" "$dir/pubspec.yaml"
git_t -C "$dir" add pubspec.yaml
expect 'pubspec non-font edit' 1 "$dir" foundation base

dir=$(region_repo)
printf 'extra_key: true\n' >>"$dir/pubspec.yaml"
git_t -C "$dir" add pubspec.yaml
expect 'pubspec new top-level key' 1 "$dir" foundation base

dir=$(region_repo)
sed 's/^  flutter:$/  flutter:\n  http: any/' "$dir/pubspec.yaml" >"$dir/p" && mv "$dir/p" "$dir/pubspec.yaml"
git_t -C "$dir" add pubspec.yaml
expect 'pubspec dependency added' 1 "$dir" foundation base

# ---- base validation ---------------------------------------------------------------

dir=$(new_repo)
git_t -C "$dir" checkout -q -b side
stage "$dir" lib/ui/side.dart
git_t -C "$dir" commit -q -m side
git_t -C "$dir" tag side-tip
git_t -C "$dir" checkout -q -
stage "$dir" lib/ui/main.dart
git_t -C "$dir" commit -q -m main
expect 'non-ancestor base' 2 "$dir" component side-tip
expect 'ancestor base' 0 "$dir" component base

dir=$(new_repo)
expect 'option-like base' 2 "$dir" component "--output=$work/pwned"
if [[ -e $work/pwned ]]; then failed=$((failed + 1)); echo "FAIL: option-like base wrote a file"; else passed=$((passed + 1)); fi

dir=$(new_repo)
echo not-a-ref >"$dir/base"
expect 'ref and file share a name' 0 "$dir" component base

# ---- operational failures fail closed -----------------------------------------------

dir=$(new_repo)
stage "$dir" lib/page/home_page.dart
printf 'not an index' >"$dir/.git/index"
expect 'corrupt index (staged mode)' 2 "$dir" page base
expect 'corrupt index (worktree mode)' 2 "$dir" page base --worktree

mkdir -p "$work/plain"
expect 'not a repository' 2 "$work/plain" page base

dir=$(new_repo)
stage "$dir" lib/page/home_page.dart
mkdir -p "$work/fakebin"
printf '#!/bin/sh\nexit 3\n' >"$work/fakebin/sort"
chmod +x "$work/fakebin/sort"
got=0
(cd "$dir" && PATH="$work/fakebin:$PATH" "$checker" page base >/dev/null 2>&1) || got=$?
if [[ $got == 2 ]]; then passed=$((passed + 1)); else failed=$((failed + 1)); echo "FAIL: failing sort (expected exit 2, got $got)"; fi

dir=$(new_repo lib/page/home_page.dart)
git_t -C "$dir" checkout -q -b other
echo other >"$dir/lib/page/home_page.dart"
git_t -C "$dir" commit -qam other
git_t -C "$dir" checkout -q -
echo mine >"$dir/lib/page/home_page.dart"
git_t -C "$dir" commit -qam mine
git_t -C "$dir" merge -q other >/dev/null 2>&1 || true
expect 'unmerged index' 2 "$dir" page base

# ---- usage errors ---------------------------------------------------------------------

dir=$(new_repo)
expect 'unknown label' 2 "$dir" styling base
expect 'unknown base' 2 "$dir" page no-such-ref
expect 'bad option' 2 "$dir" page base --all
expect 'missing base' 2 "$dir" page
expect 'empty diff' 0 "$dir" foundation base
expect 'empty recovery-panel diff' 0 "$dir" recovery-panel base

# ---- the checker's own tree mode (only when run from a repository) --------------------

if mode=$(git -C "$(dirname "$checker")" ls-files -s -- check_pr_scope.sh test_check_pr_scope.sh 2>/dev/null) && [[ -n $mode ]]; then
  if grep -qv '^100755 ' <<<"$mode"; then
    failed=$((failed + 1)); echo "FAIL: tracked mode is not 100755:"; echo "$mode"
  else
    passed=$((passed + 1))
  fi
else
  echo "note: checker not tracked here; tree-mode check skipped"
fi

echo "test_check_pr_scope: $passed passed, $failed failed"
[[ $failed -eq 0 ]]

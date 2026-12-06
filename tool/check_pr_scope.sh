#!/usr/bin/env bash
# Scope gate for UI/UX redesign checkpoints.
#
# Each checkpoint carries one scope label. This script fails when the
# checkpoint would touch a path, or a region of a file, that its label does
# not allow, so a styling change cannot quietly reach sync, storage, security,
# mascot, CI-proof or platform code. The rules follow the redesign blueprint
# (Revamp-UIUX/10-Implementation-Blueprint/Functionality-Preservation.md
# section 4) and the coordinator review of 11 November 2026; keep them in step.
#
# Usage:
#   tool/check_pr_scope.sh <label> <base-ref> [--worktree] [--allow-file FILE]
#
#   label         foundation | component | state | page | legacy | rename |
#                 verify | gate | save-ack | owned-save | bin-purge |
#                 recovery-panel
#   base-ref      the last ACCEPTED checkpoint (commit or tag). It must be an
#                 ancestor of HEAD. Check it against the handoff record:
#                 ancestry alone cannot prove the right checkpoint was chosen.
#   --worktree    also check unstaged and untracked files (preview before
#                 staging). Staged content is always checked as well.
#   --allow-file  a reviewed manifest of extra exact paths for this
#                 checkpoint, one per line ('#' comments allowed). Entries
#                 must be under test/ (or tool/ux_ for verify) and contain no
#                 wildcards. A manifest never overrides the never-allowed list.
#
# Without --worktree it checks base..index: the commits since <base-ref> plus
# the staged changes. That is the net proposed tree; changes made and undone
# in intermediate commits are not visible to it, so reviewers also read the
# commit list it prints.
#
# Exit status: 0 in scope, 1 out of scope, 2 usage or operational error
# (including any Git, sort or file failure: the gate fails closed).
#
# Supported environment: Bash 4.4+ with GNU coreutils (Linux CI runners, Git
# Bash on Windows). macOS /bin/bash 3.2 and BSD sort are not supported.

set -euo pipefail

die() {
  echo "check_pr_scope: $*" >&2
  exit 2
}

usage() {
  echo "usage: tool/check_pr_scope.sh <foundation|component|state|page|legacy|rename|verify|gate|recovery-panel> <base-ref> [--worktree] [--allow-file FILE]" >&2
  exit 2
}

# ---- arguments ---------------------------------------------------------------

[[ $# -ge 2 ]] || usage
label=$1
base=$2
shift 2
worktree=false
manifest=
while [[ $# -gt 0 ]]; do
  case $1 in
    --worktree) worktree=true ;;
    --allow-file)
      [[ $# -ge 2 && -n $2 ]] || usage
      [[ -f $2 ]] || die "manifest '$2' is not a file"
      manifest="$(cd "$(dirname -- "$2")" && pwd)/$(basename -- "$2")" || die "cannot resolve manifest '$2'"
      shift
      ;;
    *) usage ;;
  esac
  shift
done
[[ $base != -* && -n $base ]] || die "base '$base' looks like an option; pass a commit or tag"

# ---- rules -------------------------------------------------------------------

# Never allowed under any label: contract changes needing their own proposal,
# or paths reserved for another owner (lib/mascot and the durability test are
# Codex's; the D3 release covers NotesRepository.visible() only).
banned=(
  'lib/api/*'
  'lib/security/*'
  'lib/mascot/*'
  'lib/authentication/auth_services/*'
  'lib/editor/rich_text_controller.dart'
  'lib/editor/editor_media.dart'
  'lib/editor/note_image_decode.dart'
  'lib/utility/app_info.dart'
  'lib/utility/splash_route_resolver.dart'
  'lib/utility/web_links.dart'
  'lib/recovery/recovery_diagnostics.dart'
  'test/sync_conflict_preservation_test.dart'
  'test/mascot/mascot_view_test.dart'
  '*cred.dart'
  'analysis_options.yaml'
  'android/*'
  'ios/*'
  'linux/*'
  'macos/*'
  'windows/*'
  'web/*'
  '.github/*'
)

# Presentation files a page or rename checkpoint may touch. Named, not
# wildcarded, where a directory also holds logic.
presentation=(
  'lib/page/*'
  'lib/editor/editor_popup.dart'
  'lib/editor/note_image_viewer.dart'
  'lib/editor/rich_selection_toolbar.dart'
  'lib/utility/component/*'
  'lib/utility/intropages/*'
  'lib/authentication/auth_pages/*'
  'lib/profile/guest_workspace_page.dart'
  'lib/recovery/recovery_page.dart'
  'lib/recovery/recovery_status_panel.dart'
  'lib/recovery/import_preview_view.dart'
  'lib/platform/browser_preview_gate.dart'
  'lib/ui/*'
  'test/ui/*'
)

declare -A region=()     # path -> rule the changed lines must stay inside
review=()                # whole-file permissions whose hunks need human review
manifest_ok=true
manifest_prefix='test/'

case $label in
  foundation)
    allowed=(
      'lib/theme/*'
      'lib/appearance/*'
      'lib/main.dart'
      'lib/utility/startup_sequence.dart'
      'lib/utility/startup_trace.dart'
      'pubspec.yaml'
      'assets/fonts/*'
      'tool/generate_atomic_icons.py'
      'test/theme/*'
      'test/appearance/*'
      'test/support/themed.dart'
      'test/startup_sequence_test.dart'
      'test/startup_trace_test.dart'
    )
    region['pubspec.yaml']='yaml-block:fonts'
    review=('lib/main.dart' 'lib/utility/startup_sequence.dart' 'lib/utility/startup_trace.dart')
    ;;
  component)
    allowed=('lib/ui/*' 'lib/main.dart' 'test/ui/*' 'test/support/themed.dart')
    review=('lib/main.dart')
    ;;
  state)
    # The approved tag-filter and sort change (D3).
    allowed=(
      'lib/database/note.dart'
      'lib/database/notes_repository.dart'
      'lib/database/notes_source.dart'
      'lib/state/notes/*'
      'test/notes_bloc_test.dart'
      'test/notes_filter_test.dart'
      'test/search_correctness_test.dart'
      'test/mixed_note_home_test.dart'
      'test/mixed_note_persistence_test.dart'
      'test/notes_repository_lifecycle_test.dart'
      'test/rich_note_persistence_test.dart'
      'test/support/fake_notes_source.dart'
    )
    region['lib/database/notes_repository.dart']='dart-method:visible'
    ;;
  page)
    allowed=("${presentation[@]}" 'lib/main.dart')
    review=('lib/main.dart')
    ;;
  save-ack)
    # S1 save acknowledgement (Codex UX review of 12 November, S1): the event
    # and bloc completion, the Home editor call site and the editor's
    # Done/save/error/navigation flow, with their named tests. Exact paths
    # only, every hunk reviewed, no manifest.
    allowed=(
      'lib/state/notes/notes_event.dart'
      'lib/state/notes/notes_bloc.dart'
      'lib/page/home_page.dart'
      'lib/page/notes_editor_page.dart'
      'test/editor_save_ack_test.dart'
      'test/notes_editor_page_test.dart'
      'test/home_editor_save_layout_test.dart'
      'test/notes_bloc_test.dart'
    )
    review=("${allowed[@]}")
    manifest_ok=false
    ;;
  owned-save)
    # S1 corrected save acknowledgement (Codex review of packet 3, bounded
    # owned-save exception): the eight save-ack paths plus the editor
    # context and local-save receipt in notes_source.dart and
    # notes_repository.dart, and two named tests. Exact paths only, every
    # hunk reviewed, no manifest. Sync, journal, encryption, formats and
    # logout in notes_repository.dart are not granted; the hunk review is
    # what holds that boundary inside the file.
    allowed=(
      'lib/state/notes/notes_event.dart'
      'lib/state/notes/notes_bloc.dart'
      'lib/page/home_page.dart'
      'lib/page/notes_editor_page.dart'
      'test/editor_save_ack_test.dart'
      'test/notes_editor_page_test.dart'
      'test/home_editor_save_layout_test.dart'
      'test/notes_bloc_test.dart'
      'lib/database/notes_source.dart'
      'lib/database/notes_repository.dart'
      'test/editor_owned_save_test.dart'
      'test/notes_repository_editor_save_test.dart'
    )
    review=("${allowed[@]}")
    manifest_ok=false
    ;;
  bin-purge)
    allowed=(
      'lib/database/notes_repository.dart'
      'lib/database/notes_source.dart'
      'lib/page/endpage/recycle_bin_page.dart'
      'test/bin_and_danger_pages_test.dart'
      'test/recycle_bin_page_redesign_test.dart'
      'test/recycle_bin_purge_consent_test.dart'
      'test/recycle_bin_purge_provenance_test.dart'
      'test/recycle_bin_removal_scope_test.dart'
      'test/recycle_bin_test.dart'
    )
    review=("${allowed[@]}")
    manifest_ok=false
    region['lib/database/notes_repository.dart']='bin-purge-members'
    ;;
  legacy)
    allowed=(
      'lib/theme/*'
      'lib/utility/component/*'
      'lib/utility/intropages/*'
      'lib/main.dart'
      'pubspec.yaml'
      'pubspec.lock'
      'assets/fonts/*'
    )
    review=('lib/main.dart' 'pubspec.yaml' 'pubspec.lock')
    ;;
  rename)
    allowed=("${presentation[@]}" 'lib/main.dart')
    review=('lib/main.dart')
    ;;
  verify)
    allowed=('docs/*')
    manifest_prefix='test/|tool/ux_'
    ;;
  gate)
    # The checker and its self-test change only in their own checkpoints,
    # each reviewed independently: a repository-local allow-list is not a
    # security boundary against its own author.
    allowed=('tool/check_pr_scope.sh' 'tool/test_check_pr_scope.sh')
    manifest_ok=false
    ;;
  recovery-panel)
    # Option B (5 December observer verdict): extracts only RecoveryStatusPanel
    # out of protected recovery_diagnostics.dart into its presentation file
    # and updates its presentation export and tests, leaving all facts,
    # diagnostic logic, redaction, actions and storage untouched.
    allowed=(
      'lib/recovery/recovery_diagnostics.dart'
      'lib/recovery/recovery_status_panel.dart'
      'test/recovery/recovery_diagnostics_test.dart'
    )
    review=("${allowed[@]}")
    manifest_ok=false
    region['lib/recovery/recovery_diagnostics.dart']='recovery-status-panel-extract'
    ;;
  *)
    echo "check_pr_scope: unknown label '$label'" >&2
    usage
    ;;
esac

matches() {
  local path=$1 pattern
  shift
  for pattern in "$@"; do
    # shellcheck disable=SC2053  # the pattern is a glob on purpose
    [[ $path == $pattern ]] && return 0
  done
  return 1
}

# ---- repository and base -----------------------------------------------------

top=$(git rev-parse --show-toplevel) || die "not inside a Git work tree"
[[ -n $top ]] || die "not inside a Git work tree"
cd "$top" || die "cannot enter $top"

base_oid=$(git rev-parse --verify --quiet --end-of-options "${base}^{commit}") ||
  die "base '$base' is not a commit"
head_oid=$(git rev-parse --verify --quiet --end-of-options 'HEAD^{commit}') ||
  die "HEAD is not a commit"
rc=0
git merge-base --is-ancestor "$base_oid" "$head_oid" || rc=$?
case $rc in
  0) ;;
  1) die "base '$base' ($base_oid) is not an ancestor of HEAD" ;;
  *) die "git merge-base failed ($rc)" ;;
esac

tmp=$(mktemp -d) || die "mktemp failed"
trap 'rm -rf -- "$tmp"' EXIT

commits=$(git log --format='  %h %s' "$base_oid..$head_oid") || die "git log failed"

# ---- manifest ----------------------------------------------------------------

extra=()
if [[ -n $manifest ]]; then
  $manifest_ok || die "label '$label' does not accept --allow-file"
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%$'\r'}
    [[ -z ${line//[[:space:]]/} || $line == \#* ]] && continue
    [[ $line != *[\*\?\[]* ]] || die "manifest entry has a wildcard: $line"
    [[ $line =~ ^($manifest_prefix) ]] || die "manifest entry outside ${manifest_prefix//|/ or }: $line"
    extra+=("$line")
  done <"$manifest" || die "cannot read manifest"
fi

# ---- enumerate changed paths (fail closed) -----------------------------------

: >"$tmp/paths" || die "cannot write temp file"
: >"$tmp/badtype" || die "cannot write temp file"

# Reads `git diff --raw -z` output: a ":oldmode newmode oldsha newsha status"
# record followed by one path (renames are split by --no-renames).
collect_raw() {
  local file=$1 meta path om nm st
  while IFS= read -r -d '' meta; do
    IFS= read -r -d '' path || die "truncated diff output"
    [[ $meta == :* ]] || die "unexpected diff record: $meta"
    read -r om nm _ _ st <<<"${meta#:}" || die "unreadable diff record: $meta"
    [[ $st != U* ]] || die "unmerged index entry: $path (finish or abort the merge first)"
    printf '%s\0' "$path" >>"$tmp/paths" || die "cannot write temp file"
    if [[ $om == 120000 || $nm == 120000 || $om == 160000 || $nm == 160000 ]]; then
      printf '%s\0' "$path" >>"$tmp/badtype" || die "cannot write temp file"
    fi
  done <"$file"
}

git diff --cached --raw -z --no-renames --no-ext-diff "$base_oid" -- >"$tmp/staged" ||
  die "git diff --cached failed (unreadable index?)"
collect_raw "$tmp/staged"

if $worktree; then
  git diff --raw -z --no-renames --no-ext-diff "$base_oid" -- >"$tmp/work" ||
    die "git diff (working tree) failed"
  collect_raw "$tmp/work"
  git ls-files --others --exclude-standard -z >"$tmp/untracked" ||
    die "git ls-files failed"
  while IFS= read -r -d '' p; do
    printf '%s\0' "$p" >>"$tmp/paths" || die "cannot write temp file"
    [[ -L $p ]] && { printf '%s\0' "$p" >>"$tmp/badtype" || die "cannot write temp file"; }
  done <"$tmp/untracked"
fi

sort -zu "$tmp/paths" >"$tmp/sorted" || die "sort failed"

declare -A bad=()
while IFS= read -r -d '' p; do bad[$p]=1; done <"$tmp/badtype"

paths=()
while IFS= read -r -d '' p; do paths+=("$p"); done <"$tmp/sorted"

# ---- region checks -----------------------------------------------------------

# Prints "start end" of the region a rule names in a file, or nothing.
# dart-method:NAME  exactly one class member declared at two-space indentation
#                   and class-body depth, with its directly preceding doc
#                   comments and annotations, through the end of its body. The
#                   file is lexed (line and nested block comments, single,
#                   double, triple-quoted and raw strings, ${} interpolation),
#                   so braces, quotes or the name inside comments and strings
#                   never move the region. Anything the lexer cannot resolve
#                   (unterminated comment or string, unbalanced braces, no or
#                   several matching declarations) yields no region, which
#                   fails the check. The member must own its boundary lines:
#                   code before the declaration or after the closing "}" or
#                   ";" on the same line, or an annotation line carrying more
#                   code, also yields no region. This is a conservative
#                   lexer, not a Dart parser: getters, generic methods and
#                   annotations spanning lines are refused, not supported.
# yaml-block:KEY    a two-space-indented YAML key and its nested lines
read -r -d '' DART_LEX_AWK <<'EOF' || true
  function isident(ch) { return ch ~ /[A-Za-z0-9_$]/ }
  # Lexes the whole file. For each line, records the brace depth at its
  # start, whether it starts in plain code, and a copy holding only plain
  # code characters (comments, strings and interpolations blanked).
  function lex(   i, j, n, line, c, nx, nx2, prev, out, state, bdepth, depth, top) {
    state = "code"; bdepth = 0; depth = 0; top = 0
    for (i = 1; i <= NR; i++) {
      line = lines[i]; n = length(line); out = ""
      if (state == "line") state = "code"                  # a line comment ends here
      if (state == "str" && !striple[top + 1]) return 0   # unterminated simple string
      startdepth[i] = depth
      startcode[i] = (state == "code" && top == 0)
      for (j = 1; j <= n; j++) {
        c = substr(line, j, 1); nx = substr(line, j + 1, 1); nx2 = substr(line, j + 2, 1)
        if (state == "block") {
          if (c == "/" && nx == "*") { bdepth++; j++; out = out "  "; continue }
          if (c == "*" && nx == "/") { bdepth--; j++; out = out "  "; if (bdepth == 0) state = "code"; continue }
          out = out " "; continue
        }
        if (state == "str") {
          q = sq[top + 1]
          if (!sraw[top + 1] && c == "\\") { j++; out = out "  "; continue }
          if (!sraw[top + 1] && c == "$" && nx == "{") {
            top++; idepth[top] = 0; state = "code"; j++; out = out "  "; continue
          }
          if (c == q) {
            if (!striple[top + 1]) { state = "code"; out = out " "; continue }
            if (nx == q && nx2 == q) { state = "code"; j += 2; out = out "   "; continue }
          }
          out = out " "; continue
        }
        # state == "code" (plain, or inside an interpolation when top > 0)
        if (c == "/" && nx == "/") { state = "line"; break }
        if (c == "/" && nx == "*") { state = "block"; bdepth = 1; j++; out = out "  "; continue }
        prev = (j > 1) ? substr(line, j - 1, 1) : ""
        raw = 0
        if (c == "r" && (nx == "\047" || nx == "\"") && !isident(prev)) { raw = 1; j++; c = nx; nx = substr(line, j + 1, 1); nx2 = substr(line, j + 2, 1) }
        if (c == "\047" || c == "\"") {
          sq[top + 1] = c; sraw[top + 1] = raw; striple[top + 1] = 0
          if (nx == c && nx2 == c) { striple[top + 1] = 1; j += 2 }
          state = "str"; out = out (raw ? "  " : " ") (striple[top + 1] ? "  " : ""); continue
        }
        if (top > 0) {
          if (c == "{") idepth[top]++
          else if (c == "}") {
            if (idepth[top] == 0) { top--; state = "str"; out = out " "; continue }
            idepth[top]--
          }
          out = out " "; continue
        }
        if (c == "{") depth++
        else if (c == "}") { depth--; if (depth < 0) return 0 }
        out = out c
      }
      code[i] = out
    }
    return (state == "code" || state == "line") && top == 0 && depth == 0
  }
EOF

region_bounds() {
  local rule=$1 file=$2
  awk -v mode="${rule%%:*}" -v name="${rule#*:}" "$DART_LEX_AWK"'
    { lines[NR] = $0 }
    END {
      s = 0; e = 0
      if (mode == "dart-method" || mode == "dart-method-optional") {
        if (!lex()) exit 3
        found = 0
        for (i = 1; i <= NR; i++)
          # Nothing on the line before the declaration may hold a brace or a
          # ";", so no other member can share its first line (review R03).
          if (startcode[i] && startdepth[i] == 1 && code[i] ~ ("^  [^ /{};][^{};]*[ ]" name "[ ]*[(]")) { s = i; found++ }
        if (found == 0 && mode == "dart-method-optional") { print "0 0"; exit }
        if (found != 1) exit 3
        # The body: a block from the first top-level "{", or an arrow body to
        # its ";", or a bodiless declaration ending at ";".
        d = startdepth[s]; p = 0; kind = ""
        for (i = s; i <= NR && !e; i++) {
          t = code[i]; n = length(t)
          for (j = 1; j <= n; j++) {
            c = substr(t, j, 1)
            if (c == "(") p++
            else if (c == ")") p--
            else if (c == "{") { if (kind == "" && p == 0 && d == startdepth[s]) kind = "block"; d++ }
            else if (c == "}") { d--; if (kind == "block" && d == startdepth[s]) { e = i; ej = j; break } }
            else if (c == "=" && substr(t, j + 1, 1) == ">" && kind == "" && p == 0 && d == startdepth[s]) { kind = "arrow"; j++ }
            else if (c == ";" && p == 0 && d == startdepth[s] && kind != "block") { e = i; ej = j; break }
          }
        }
        if (!e) exit 3
        # Nothing but comments may follow the body on its last line (R03).
        if (substr(code[e], ej + 1) ~ /[^ \t]/) exit 3
        # Doc comments, and lines holding only an annotation, belong to the
        # member; a line with an annotation and more code does not (R03).
        while (s > 1 && startcode[s - 1] &&
               (lines[s - 1] ~ /^  \/\/\// ||
                code[s - 1] ~ /^  @[A-Za-z_][A-Za-z0-9_.]*([(][^{};]*[)])?[ \t]*$/)) s--
      } else if (mode == "yaml-block") {
        for (i = 1; i <= NR; i++) if (lines[i] ~ ("^  " name ":[ \t]*$")) { s = i; break }
        if (!s) exit 3
        e = NR
        for (i = s + 1; i <= NR; i++) {
          l = lines[i]
          if (l ~ /^[ \t]*$/ || l ~ /^[ \t]*#/) continue
          match(l, /^ */); if (RLENGTH <= 2) { e = i - 1; break }
        }
      } else exit 4
      print s, e
    }' "$file"
}

# This exception covers two adjacent members. The reader may be absent from
# the base but must be unique in the candidate. Compare prefix and suffix
# separately so a valid region cannot be moved or hide another declaration.
bin_purge_bounds() {
  local file=$1 mode=$2 remove read rs re ds de gap
  remove=$(region_bounds dart-method:deleteForever "$file") || return 1
  read=$(region_bounds "$mode:binPurgeConsent" "$file") || return 1
  read -r ds de <<<"$remove"
  read -r rs re <<<"$read"
  if ((rs == 0)); then
    printf '%s %s\n' "$ds" "$de"
    return 0
  fi
  ((ds == re + 2)) || return 1
  gap=$(sed -n "$((re + 1))p" "$file") || return 1
  [[ -z $gap ]] || return 1
  printf '%s %s\n' "$rs" "$de"
}

# Option B helper: checks that candidate recovery_diagnostics.dart keeps every
# protected type, fact, message, redaction, and action byte-identical while
# changing only the top import/export prologue (presentation imports/export
# only) and optionally extracting RecoveryStatusPanel + its state out of the
# bottom of the file.
recovery_panel_scan() {
  local mode=$1 file=$2 reqfile=$3 exportfile=${4:-/dev/null}
  awk -v mode="$mode" -v reqfile="$reqfile" -v exportfile="$exportfile" "$DART_LEX_AWK"'
    function norm(s) {
      gsub(/[ \t]+/, " ", s)
      sub(/^ /, "", s)
      sub(/ $/, "", s)
      return s
    }
    function extract_export_dest(stmt,   q, rest, qt) {
      q = "\047"
      if (stmt ~ ("^export " q "package:atomic_notes/(recovery/recovery_status_panel|ui/[A-Za-z0-9_]+(/[A-Za-z0-9_]+)*)\\.dart" q " show RecoveryStatusPanel;$")) {
        qt = q
      } else if (stmt ~ "^export \"package:atomic_notes/(recovery/recovery_status_panel|ui/[A-Za-z0-9_]+(/[A-Za-z0-9_]+)*)\\.dart\" show RecoveryStatusPanel;$") {
        qt = "\""
      } else {
        return ""
      }
      rest = stmt
      sub("^export " qt "package:atomic_notes/", "", rest)
      sub(qt " show RecoveryStatusPanel;$", "", rest)
      return "lib/" rest
    }
    function is_allowed_directive(stmt,   q) {
      q = "\047"
      if (stmt == ("import " q "dart:convert" q ";") || stmt == "import \"dart:convert\";") return 1
      if (stmt ~ ("^import (" q "package:atomic_notes/(recovery/(record_integrity|recovery_status_panel|recovery_page|import_preview_view)|ui/[A-Za-z0-9_]+(/[A-Za-z0-9_]+)*|theme/(app_tokens|atomic_[a-z0-9_]+))\\.dart" q "|\"package:atomic_notes/(recovery/(record_integrity|recovery_status_panel|recovery_page|import_preview_view)|ui/[A-Za-z0-9_]+(/[A-Za-z0-9_]+)*|theme/(app_tokens|atomic_[a-z0-9_]+))\\.dart\");$")) return 1
      if (stmt ~ ("^import (" q "package:flutter/(material|widgets|foundation)\\.dart" q "|\"package:flutter/(material|widgets|foundation)\\.dart\");$")) return 1
      if (extract_export_dest(stmt) != "") return 1
      return 0
    }
    { lines[NR] = $0 }
    END {
      if (!lex()) exit 3
      i = 1
      d_count = 0
      export_count = 0
      while (i <= NR) {
        while (i <= NR && lines[i] ~ /^[ \t]*$/) i++
        if (i > NR) break
        if (!(startcode[i] && startdepth[i] == 0 && code[i] ~ /^(import|export)[ \t]/)) break
        stmt = ""
        d_end = 0
        for (k = i; k <= NR; k++) {
          stmt = (stmt == "" ? norm(lines[k]) : stmt " " norm(lines[k]))
          semi = index(code[k], ";")
          if (semi > 0) {
            if (substr(lines[k], semi + 1) ~ /[^ \t]/) exit 3
            d_end = k
            break
          }
        }
        if (!d_end) exit 3
        stmt = norm(stmt)
        if (mode == "new") {
          if (!is_allowed_directive(stmt)) exit 3
          edest = extract_export_dest(stmt)
          if (edest != "") {
            export_count++
            print edest > exportfile
          }
        }
        d_count++
        dirs[d_count] = stmt
        i = d_end + 1
      }
      while (i <= NR && lines[i] ~ /^[ \t]*$/) i++
      if (i > NR) exit 3
      core_start = i

      if (mode == "old") {
        panel_found = 0
        panel_start = 0
        for (k = core_start; k <= NR; k++) {
          if (startcode[k] && startdepth[k] == 0 && code[k] ~ /^class[ \t]+RecoveryStatusPanel([ \t{<]|$)/) {
            panel_found++
            panel_start = k
          }
        }
        if (panel_found != 1) exit 3
        while (panel_start > core_start && lines[panel_start - 1] ~ /^\/\/\//) panel_start--
        core_end = panel_start - 1
        while (core_end >= core_start && lines[core_end] ~ /^[ \t]*$/) core_end--
        if (core_end < core_start) exit 3
        # Ensure base core closes cleanly with "}" and nothing follows on that line.
        if (code[core_end] !~ /\}[ \t]*$/ || startdepth[core_end] < 0) exit 3
        for (k = 1; k <= d_count; k++) {
          if (dirs[k] !~ /app_tokens\.dart/ && dirs[k] !~ /flutter\/material\.dart/) {
            print dirs[k] > reqfile
          }
        }
        close(reqfile)
        print core_start, core_end, NR
      } else {
        close(exportfile)
        while ((getline r < reqfile) > 0) req[r] = 0
        close(reqfile)
        has_app_tokens = 0
        for (k = 1; k <= d_count; k++) {
          if (dirs[k] in req) req[dirs[k]] = 1
          if (dirs[k] ~ /app_tokens\.dart/) has_app_tokens = 1
        }
        for (r in req) if (req[r] != 1) exit 3
        print core_start, NR, has_app_tokens, export_count
      }
    }
  ' "$file"
}

check_recovery_dest() {
  local path=$1 newsrc=$2 dest_raw=$tmp/rp-dest.raw dest=$tmp/rp-dest
  local entry tracked line count=0 tab=$'\t' re
  re="^(100644|100755) [0-9a-f]+ 0${tab}(.*)$"
  [[ -n $path ]] || return 1
  if [[ $newsrc == index ]]; then
    entry=$(git ls-files -s -z -- "$path" | tr '\0' '\n') || return 1
    [[ -n $entry ]] || return 1
    while IFS= read -r line; do
      [[ -z $line ]] && continue
      count=$((count + 1))
      [[ $line =~ $re ]] || return 1
      [[ ${BASH_REMATCH[2]} == "$path" ]] || return 1
    done <<<"$entry"
    ((count == 1)) || return 1
    git show ":$path" >"$dest_raw" || return 1
  else
    [[ -f $path && ! -L $path ]] || return 1
    tracked=$(git ls-files -s -z -- "$path" | tr '\0' '\n') || return 1
    [[ -n $tracked ]] || return 1
    while IFS= read -r line; do
      [[ -z $line ]] && continue
      count=$((count + 1))
      [[ $line =~ $re ]] || return 1
      [[ ${BASH_REMATCH[2]} == "$path" ]] || return 1
    done <<<"$tracked"
    ((count == 1)) || return 1
    cat -- "$path" >"$dest_raw" || return 1
  fi
  tr -d '\r' <"$dest_raw" >"$dest" || return 1
  tr -d '\0' <"$dest" | cmp -s - "$dest" || return 1
  awk "$DART_LEX_AWK"'
    function trim(s) {
      gsub(/[ \t\n]+/, " ", s)
      sub(/^ /, "", s)
      sub(/ $/, "", s)
      return s
    }
    function is_valid_action_type(t) {
      t = trim(t)
      return (t ~ /^Future[ \t]*<[ \t]*void[ \t]*>[ \t]+Function[ \t]*\([ \t]*RecoveryAction([ \t]+[A-Za-z_][A-Za-z0-9_]*)?[ \t]*,?[ \t]*\)$/)
    }
    function extract_decl_head(s,   i, n, c, pd, ad, bd, sd) {
      n = length(s)
      pd = 0; ad = 0; bd = 0; sd = 0
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "(") pd++
        else if (c == ")" && pd > 0) pd--
        else if (c == "<") ad++
        else if (c == ">" && ad > 0) ad--
        else if (c == "[") sd++
        else if (c == "]" && sd > 0) sd--
        else if (c == "{") {
          if (pd == 0 && ad == 0 && sd == 0 && bd == 0) return trim(substr(s, 1, i - 1))
          bd++
        } else if (c == "}") {
          if (bd > 0) bd--
        } else if ((c == ";" || c == "=") && pd == 0 && ad == 0 && bd == 0 && sd == 0) {
          return trim(substr(s, 1, i - 1))
        }
      }
      return trim(s)
    }
    function check_ctor_params(params,   i, n, ch, pd, ad, bd, sd, seg, item, eq_pos, idx, nlen, pre, named_raw, post, close_brace_i, parts_n, parts, type_part) {
      n = length(params)
      pd = 0; ad = 0; bd = 0; sd = 0
      pre = ""; named_raw = ""; post = ""; close_brace_i = 0
      for (i = 1; i <= n; i++) {
        ch = substr(params, i, 1)
        if (ch == "(") pd++
        else if (ch == ")") pd--
        else if (ch == "<") ad++
        else if (ch == ">" && ad > 0) ad--
        else if (ch == "[") sd++
        else if (ch == "]") sd--
        else if (ch == "{" && pd == 0 && ad == 0 && sd == 0 && bd == 0) {
          pre = substr(params, 1, i - 1)
          bd = 1
          idx = i + 1
          for (i = idx; i <= n; i++) {
            ch = substr(params, i, 1)
            if (ch == "(") pd++
            else if (ch == ")") pd--
            else if (ch == "<") ad++
            else if (ch == ">" && ad > 0) ad--
            else if (ch == "[") sd++
            else if (ch == "]") sd--
            else if (ch == "{") bd++
            else if (ch == "}") {
              bd--
              if (bd == 0 && pd == 0 && ad == 0 && sd == 0) {
                named_raw = substr(params, idx, i - idx)
                close_brace_i = i
                break
              }
            }
          }
          break
        }
      }
      if (close_brace_i == 0) { ctor_invalid = 1; return }
      post = substr(params, close_brace_i + 1)
      if (trim(pre) != "" || trim(post) != "") { ctor_invalid = 1; return }
      if (trim(named_raw) == "") { ctor_invalid = 1; return }
      # Split top-level comma-separated parameters inside { ... }
      parts_n = 0
      seg = ""
      pd = 0; ad = 0; bd = 0; sd = 0
      nlen = length(named_raw)
      for (i = 1; i <= nlen; i++) {
        ch = substr(named_raw, i, 1)
        if (ch == "(") pd++
        else if (ch == ")") pd--
        else if (ch == "<") ad++
        else if (ch == ">" && ad > 0) ad--
        else if (ch == "{") bd++
        else if (ch == "}") bd--
        else if (ch == "[") sd++
        else if (ch == "]") sd--
        if (ch == "," && pd == 0 && ad == 0 && bd == 0 && sd == 0) {
          if (trim(seg) == "") { ctor_invalid = 1; return }
          parts_n++
          parts[parts_n] = trim(seg)
          seg = ""
        } else {
          seg = seg ch
        }
      }
      if (trim(seg) != "") {
        parts_n++
        parts[parts_n] = trim(seg)
      }
      for (i = 1; i <= parts_n; i++) {
        item = parts[i]
        # Reject any unexpected "= default_expr" at top nesting depth
        pd = 0; ad = 0; bd = 0; sd = 0
        eq_pos = 0
        for (idx = 1; idx <= length(item); idx++) {
          ch = substr(item, idx, 1)
          if (ch == "(") pd++
          else if (ch == ")") pd--
          else if (ch == "<") ad++
          else if (ch == ">" && ad > 0) ad--
          else if (ch == "{") bd++
          else if (ch == "}") bd--
          else if (ch == "[") sd++
          else if (ch == "]") sd--
          else if (ch == "=" && substr(item, idx + 1, 1) != ">" && pd == 0 && ad == 0 && bd == 0 && sd == 0) {
            eq_pos = idx
            break
          }
        }
        if (eq_pos > 0) { ctor_invalid = 1; return }
        if (item == "required this.facts") {
          has_facts++
          facts_needs_field = 1
        } else if (item ~ /^required[ \t]+RecoveryFacts[ \t]+facts$/) {
          has_facts++
          facts_typed = 1
        } else if (item == "required this.onAction") {
          has_onAction++
          action_needs_field = 1
        } else if (item ~ /^required[ \t]+.+[ \t]+onAction$/) {
          type_part = item
          sub(/^required[ \t]+/, "", type_part)
          sub(/[ \t]+onAction$/, "", type_part)
          if (is_valid_action_type(type_part)) {
            has_onAction++
            action_typed = 1
          } else {
            ctor_invalid = 1
            return
          }
        } else if (item == "super.key" || item ~ /^Key\?[ \t]+key$/) {
          has_key++
        } else {
          ctor_invalid = 1
          return
        }
      }
    }
    function check_member(m,   stripped, open_p, pd, idx, n, ch, plist, head, type_part) {
      m = trim(m)
      if (m == "") return
      stripped = m
      while (stripped ~ /^@[A-Za-z_][A-Za-z0-9_.]*([ \t]*\([^(){};]*\))?[ \t]+/) {
        sub(/^@[A-Za-z_][A-Za-z0-9_.]*([ \t]*\([^(){};]*\))?[ \t]+/, "", stripped)
      }
      if (stripped ~ /^const[ \t]+RecoveryStatusPanel[ \t]*\(/) {
        ctor_found++
        open_p = index(stripped, "(")
        n = length(stripped)
        pd = 0
        for (idx = open_p; idx <= n; idx++) {
          ch = substr(stripped, idx, 1)
          if (ch == "(") pd++
          else if (ch == ")") {
            pd--
            if (pd == 0) {
              plist = substr(stripped, open_p + 1, idx - open_p - 1)
              check_ctor_params(plist)
              break
            }
          }
        }
        return
      }
      if (stripped ~ /^RecoveryStatusPanel[ \t]*\(/) {
        ctor_found++
        ctor_invalid = 1
        return
      }
      head = extract_decl_head(stripped)
      if (head ~ /(^|[ \t])facts([ \t]*\(|$)/) {
        if (head ~ /^final[ \t]+RecoveryFacts[ \t]+facts$/) {
          field_facts_typed++
        } else if (head ~ /^(final[ \t]+)?RecoveryFacts[ \t]+get[ \t]+facts$/) {
          getter_facts_typed++
        } else {
          decl_invalid = 1
        }
      }
      if (head ~ /(^|[ \t])onAction([ \t]*\(|$)/) {
        if (head ~ /^final[ \t]+.+[ \t]+onAction$/) {
          type_part = head
          sub(/^final[ \t]+/, "", type_part)
          sub(/[ \t]+onAction$/, "", type_part)
          if (is_valid_action_type(type_part)) field_action_typed++
          else decl_invalid = 1
        } else if (head ~ /[ \t]+get[ \t]+onAction$/) {
          type_part = head
          sub(/[ \t]+get[ \t]+onAction$/, "", type_part)
          if (is_valid_action_type(type_part)) getter_action_typed++
          else decl_invalid = 1
        } else {
          decl_invalid = 1
        }
      }
    }
    { lines[NR] = $0 }
    END {
      if (!lex()) exit 3
      cls_found = 0
      cls_line = 0
      for (k = 1; k <= NR; k++) {
        if (startcode[k] && startdepth[k] == 0 &&
            code[k] ~ /^((abstract|base|final|interface|sealed)[ \t]+)*class[ \t]+RecoveryStatusPanel([ \t{<]|$)/) {
          cls_found++
          cls_line = k
        }
      }
      if (cls_found != 1) exit 3

      # Extract class header and collect class-body members via brace/paren balance
      hdr = ""
      in_cls = 0
      cdepth = 0
      pdepth = 0
      member = ""
      ctor_found = 0
      ctor_invalid = 0; decl_invalid = 0
      has_facts = 0; facts_typed = 0; facts_needs_field = 0; field_facts_typed = 0; getter_facts_typed = 0
      has_onAction = 0; action_typed = 0; action_needs_field = 0; field_action_typed = 0; getter_action_typed = 0
      has_key = 0

      for (k = cls_line; k <= NR; k++) {
        t = code[k]
        n = length(t)
        for (j = 1; j <= n; j++) {
          c = substr(t, j, 1)
          if (!in_cls) {
            if (c == "{") {
              in_cls = 1
              cdepth = 1
              hdr = trim(hdr)
            } else {
              hdr = hdr c
            }
            continue
          }
          if (c == "(") pdepth++
          else if (c == ")" && pdepth > 0) pdepth--
          if (c == "{") {
            cdepth++
            member = member c
          } else if (c == "}") {
            cdepth--
            if (cdepth == 0) {
              check_member(member)
              member = ""
              break
            }
            member = member c
            if (cdepth == 1 && pdepth == 0) {
              check_member(member)
              member = ""
            }
          } else if (c == ";" && cdepth == 1 && pdepth == 0) {
            member = member c
            check_member(member)
            member = ""
          } else {
            member = member c
          }
        }
        if (in_cls && cdepth == 0) break
        if (!in_cls) hdr = hdr " "
        else member = member " "
      }

      if (!in_cls || cdepth != 0) exit 3
      if (hdr !~ /^((base|final|interface)[ \t]+)?class[ \t]+RecoveryStatusPanel[ \t]+extends[ \t]+(StatefulWidget|StatelessWidget)([ \t]+with[ \t]+[A-Za-z0-9_, \t]+)?$/) exit 3
      if (ctor_found != 1 || ctor_invalid || decl_invalid) exit 3
      if (has_facts != 1 || has_onAction != 1 || has_key != 1) exit 3
      if (facts_needs_field && field_facts_typed != 1) exit 3
      if (!facts_needs_field && (!facts_typed || (field_facts_typed + getter_facts_typed) > 1)) exit 3
      if (action_needs_field && field_action_typed != 1) exit 3
      if (!action_needs_field && (!action_typed || (field_action_typed + getter_action_typed) > 1)) exit 3
    }
  ' "$dest"
}

check_recovery_panel_extract() {
  local old=$1 new=$2 newsrc=$3 old_info new_info
  local o_cs o_ce o_nr n_cs n_nr n_tokens n_exports core_len n_ce dest_path
  local req=$tmp/rp-req exports=$tmp/rp-exports
  tr -d '\0' <"$old" | cmp -s - "$old" || return 1
  tr -d '\0' <"$new" | cmp -s - "$new" || return 1
  : >"$req" || die "cannot write temp file"
  : >"$exports" || die "cannot write temp file"
  old_info=$(recovery_panel_scan old "$old" "$req") || return 1
  new_info=$(recovery_panel_scan new "$new" "$req" "$exports") || return 1
  read -r o_cs o_ce o_nr <<<"$old_info"
  read -r n_cs n_nr n_tokens n_exports <<<"$new_info"
  core_len=$((o_ce - o_cs + 1))
  n_ce=$((n_cs + core_len - 1))
  ((n_ce <= n_nr)) || return 1
  cmp -s <(sed -n "${o_cs},${o_ce}p" "$old") <(sed -n "${n_cs},${n_ce}p" "$new") || return 1
  if awk -v start="$((n_ce + 1))" 'NR >= start && /[^ \t]/ { exit 1 }' "$new"; then
    ((n_tokens == 0)) || return 1
    ((n_exports == 1)) || return 1
    dest_path=$(head -n 1 "$exports") || return 1
    check_recovery_dest "$dest_path" "$newsrc" || return 1
    return 0
  fi
  ((n_exports == 0)) || return 1
  cmp -s <(sed -n "$((o_ce + 1)),\$p" "$old") <(sed -n "$((n_ce + 1)),\$p" "$new")
}

# Fails (returns 1) unless every changed line between the base version and
# the given new version lies inside the rule's region in both versions.
check_region() {
  local path=$1 rule=$2 newsrc=$3 old=$tmp/region-old new=$tmp/region-new
  local ob nb os oe ns ne rc line a b c d hunks=0
  git cat-file -e "$base_oid:$path" 2>/dev/null || return 1   # new file: no region in base
  git show "$base_oid:$path" >"$old.raw" || die "git show failed for base:$path"
  if [[ $newsrc == index ]]; then
    git cat-file -e ":$path" 2>/dev/null || return 1           # deleted from the index
    git show ":$path" >"$new.raw" || die "git show failed for :$path"
  else
    [[ -f $path && ! -L $path ]] || return 1                    # deleted or symlink in worktree
    cat -- "$path" >"$new.raw" || die "cannot read $path"
  fi
  tr -d '\r' <"$old.raw" >"$old" || die "tr failed"
  tr -d '\r' <"$new.raw" >"$new" || die "tr failed"
  if [[ $rule == recovery-status-panel-extract ]]; then
    check_recovery_panel_extract "$old" "$new" "$newsrc"
    return $?
  fi
  if [[ $rule == bin-purge-members ]]; then
    ob=$(bin_purge_bounds "$old" dart-method-optional) || return 1
    nb=$(bin_purge_bounds "$new" dart-method) || return 1
    read -r os oe <<<"$ob"
    read -r ns ne <<<"$nb"
    ((os == ns)) || return 1
    cmp -s <(head -n "$((os - 1))" "$old") <(head -n "$((ns - 1))" "$new") &&
      cmp -s <(tail -n "+$((oe + 1))" "$old") <(tail -n "+$((ne + 1))" "$new")
    return $?
  fi
  ob=$(region_bounds "$rule" "$old") || return 1
  nb=$(region_bounds "$rule" "$new") || return 1
  [[ -n $ob && -n $nb ]] || return 1
  read -r os oe <<<"$ob"
  read -r ns ne <<<"$nb"
  rc=0
  git diff --no-index --no-ext-diff -U0 -- "$old" "$new" >"$tmp/region-diff" || rc=$?
  [[ $rc -le 1 ]] || die "git diff --no-index failed ($rc)"
  while IFS= read -r line; do
    [[ $line =~ ^@@\ -([0-9]+)(,([0-9]+))?\ \+([0-9]+)(,([0-9]+))?\ @@ ]] || continue
    hunks=$((hunks + 1))
    a=${BASH_REMATCH[1]}; b=${BASH_REMATCH[3]:-1}
    c=${BASH_REMATCH[4]}; d=${BASH_REMATCH[6]:-1}
    # Changed lines must lie inside the region. A pure insertion (b = 0) or
    # deletion (d = 0) only has a position "after line N" on that side; it may
    # sit on the region boundary, because the other side's lines are checked.
    if ((b > 0)); then ((a >= os && a + b - 1 <= oe)) || return 1
    else ((a >= os - 1 && a <= oe)) || return 1; fi
    if ((d > 0)); then ((c >= ns && c + d - 1 <= ne)) || return 1
    else ((c >= ns - 1 && c <= ne)) || return 1; fi
  done <"$tmp/region-diff"
  # Different files with no text hunk (binary or NUL content) cannot be
  # placed inside the region: fail closed.
  ((rc == 0 || hunks > 0)) || return 1
  return 0
}

# ---- classify ----------------------------------------------------------------

failures=0
flagged=()
for p in ${paths[@]+"${paths[@]}"}; do
  shown=$(printf '%q' "$p")
  if matches "$p" "${banned[@]}" && ! [[ $label == recovery-panel && $p == lib/recovery/recovery_diagnostics.dart ]]; then
    echo "OUT OF SCOPE (never allowed): $shown"
    failures=$((failures + 1))
    continue
  fi
  if [[ -n ${bad[$p]:-} ]]; then
    echo "OUT OF SCOPE (symlink or submodule entry): $shown"
    failures=$((failures + 1))
    continue
  fi
  if ! matches "$p" "${allowed[@]}" && ! { [[ ${#extra[@]} -gt 0 ]] && matches "$p" "${extra[@]}"; }; then
    echo "OUT OF SCOPE (not allowed for '$label'): $shown"
    failures=$((failures + 1))
    continue
  fi
  if [[ -n ${region[$p]:-} ]]; then
    ok=true
    check_region "$p" "${region[$p]}" index || ok=false
    if $ok && $worktree; then check_region "$p" "${region[$p]}" worktree || ok=false; fi
    if ! $ok; then
      echo "OUT OF SCOPE (changes outside ${region[$p]}): $shown"
      failures=$((failures + 1))
      continue
    fi
  fi
  if [[ ${#review[@]} -gt 0 ]] && matches "$p" "${review[@]}"; then flagged+=("$shown"); fi
done

echo "check_pr_scope: label '$label', base $base_oid ($base)"
if [[ -n $commits ]]; then echo "commits since base:"; echo "$commits"; fi
if [[ ${#extra[@]} -gt 0 ]]; then echo "manifest entries:"; printf '  %s\n' "${extra[@]}"; fi
if [[ ${#flagged[@]} -gt 0 ]]; then echo "hunk review required (whole-file permission):"; printf '  %s\n' "${flagged[@]}"; fi

if [[ $failures -gt 0 ]]; then
  echo "check_pr_scope: $failures of ${#paths[@]} path(s) outside '$label'" >&2
  exit 1
fi
echo "check_pr_scope: ${#paths[@]} path(s) within '$label'"

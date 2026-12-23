#!/usr/bin/env bash
# Tests for alpha-release-prune-report.sh, with a stub gh and no network.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
mkdir "$root/bin"
cat > "$root/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALLS"
[[ -z "${GH_BROKEN:-}" ]] || { echo "HTTP 502" >&2; exit 1; }
cat "$GH_LISTING"
STUB
chmod +x "$root/bin/gh"

fails=0
check() { # label, then a command that must succeed
    local label="$1"
    shift
    if "$@"; then echo "ok   $label"; else
        echo "FAIL $label"
        fails=$((fails + 1))
    fi
}

# rel <tag> <minute> [prerelease] [draft]
rel() {
    printf '{"tagName":"%s","publishedAt":"2026-01-01T%02d:%02d:00Z","isPrerelease":%s,"isDraft":%s}\n' \
        "$1" $(($2 / 60)) $(($2 % 60)) "${3:-true}" "${4:-false}"
}

# alphas <n>: n alpha releases, listed oldest first so that order alone proves nothing
alphas() {
    local i
    for ((i = 1; i <= $1; i++)); do rel "alpha-$i" "$i"; done
}

listing() { jq -s . > "$root/listing.json"; }

report() { # runs the script; sets out and rc
    : > "$root/calls"
    : > "$root/summary"
    rc=0
    out="$(PATH="$root/bin:$PATH" GH_CALLS="$root/calls" GH_LISTING="$root/listing.json" \
        GITHUB_STEP_SUMMARY="$root/summary" "$here/alpha-release-prune-report.sh" 2>&1)" || rc=$?
}

has() { grep -qxF -- "$2" <<< "$1"; }
would() { grep '^would delete alpha' <<< "$out" | awk '{print $3}' | sort | tr '\n' ' '; }

alphas 35 | listing
report
check "35 releases: the counts are reported" has "$out" "alpha releases: 35; keeping the newest 30; would delete 5"
check "35 releases: exactly the 5 oldest by publish date would be deleted" test "$(would)" = "alpha-1 alpha-2 alpha-3 alpha-4 alpha-5 "
check "the report reaches the step summary" grep -qxF "would delete alpha-1" "$root/summary"
check "gh is asked once, for the list, and for nothing else" \
    test "$(cat "$root/calls")" = "release list --limit 2000 --json tagName,isPrerelease,isDraft,publishedAt"

{
    alphas 30
    rel alpha-draft 0 true true
    rel alpha-final 0 false false
    rel v1.0.0-rc.1 0 true false
} | listing
report
check "drafts, full releases and other prereleases are not counted" \
    has "$out" "alpha releases: 30; keeping the newest 30; would delete 0"

alphas 40 | listing
ALPHA_LIST_LIMIT=40 report
check "a listing that fills the limit fails" test "$rc" -ne 0
check "a listing that fills the limit says why" grep -q "may be cut off" <<< "$out"

GH_BROKEN=1 report
check "a failed listing fails the step" test "$rc" -ne 0

ci="$here/../.github/workflows/ci.yml"
job="$(awk '/^  [a-z0-9-]+:$/ {p = ($1 == "alpha-prune-report:")} p' "$ci")"
# shellcheck disable=SC2016
check "ci.yml deletes no release" bash -c '! grep -q "gh release delete" "$1"' _ "$ci"
check "the report is its own job after release" has "$job" "    needs: [release]"
check "the job still runs when signing was skipped" \
    has "$job" "    if: \${{ !cancelled() && needs.release.result == 'success' }}"
check "the job can only read contents" test "$(grep -A2 '^    permissions:' <<< "$job")" = "    permissions:
      contents: read
    runs-on: ubuntu-latest"
# shellcheck disable=SC2016
check "the job runs the report and does not continue on error" \
    bash -c 'grep -q "run: ./scripts/alpha-release-prune-report.sh" <<< "$1" && ! grep -q continue-on-error <<< "$1"' _ "$job"

echo "failures: $fails"
[[ $fails -eq 0 ]]

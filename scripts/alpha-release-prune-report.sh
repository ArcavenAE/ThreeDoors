#!/usr/bin/env bash
# Lists the alpha releases a cleanup would delete. It deletes nothing.
set -euo pipefail

keep=30
limit="${ALPHA_LIST_LIMIT:-2000}"

listing="$(gh release list --limit "$limit" --json tagName,isPrerelease,isDraft,publishedAt)"
total="$(jq length <<< "$listing")"
if ((total >= limit)); then
    echo "release listing returned $total of a limit of $limit, so it may be cut off; raise ALPHA_LIST_LIMIT" >&2
    exit 1
fi

# Newest first by publish date; only published alpha prereleases count.
tags="$(jq -r '[.[] | select(.isPrerelease and (.isDraft | not) and (.tagName | startswith("alpha-")))]
    | sort_by(.publishedAt) | reverse | .[].tagName' <<< "$listing")"
alphas=0
[[ -z "$tags" ]] || alphas="$(wc -l <<< "$tags" | tr -d ' ')"
extra=$((alphas > keep ? alphas - keep : 0))

{
    echo "alpha releases: $alphas; keeping the newest $keep; would delete $extra"
    if ((extra)); then
        tail -n +$((keep + 1)) <<< "$tags" | sed 's/^/would delete /'
    fi
} | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"

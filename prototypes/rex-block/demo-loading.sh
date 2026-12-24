#!/bin/bash
set -euo pipefail
source_directory=$1
copy=$(mktemp -d "${TMPDIR:-/tmp}/review-loading.XXXXXX")
cp "$source_directory"/{review.json,patch.diff} "$copy"
jq --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  '.status = "pending" | .analysisStartedAt = $now | .overallSummary = "" | .groups = []' \
  "$source_directory/analysis.json" > "$copy/analysis.json"
rex block new dev.review-changes.groups "$(jq -n --arg session "$copy" '{session: $session}')"
sleep "${2:-15}"
cp "$source_directory/analysis.json" "$copy/ready.json"
mv "$copy/ready.json" "$copy/analysis.json"
sleep 2

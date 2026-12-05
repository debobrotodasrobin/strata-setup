#!/usr/bin/env bash
# Stop a Strata model service (graceful, drained).
# Usage: strata-down.sh <qwen4|farm|flash|q2>   (or 'all')
set -euo pipefail

STRATA=${STRATA:-$HOME/.local/bin/strata}

resolve_profile() {
  case "$1" in
    qwen4|q4|qwen4-35b-a3b) echo qwen4-35b-a3b ;;
    farm|agentfarm|qwen4-1m|qwen4-35b-a3b-1m) echo qwen4-35b-a3b-1m ;;
    flash|qwen38|qwen3.8|qwen38-flash-next|unsloth-ud-iq4_xs) echo qwen38-flash-next ;;
    q2|q2_0|q20|gsq|qwen3.8-flash-next-q2_0) echo qwen38-flash-next-q2_0 ;;
    all) echo "ALL" ;;
    *) echo "" ;;
  esac
}

need=${1:-all}
profile=$(resolve_profile "$need")
if [[ -z $profile ]]; then
  echo "unknown model '$need' (try: qwen4 | farm | flash | q2 | all)"; exit 2
fi

if [[ $profile == ALL ]]; then
  for p in qwen4-35b-a3b qwen4-35b-a3b-1m qwen38-flash-next qwen38-flash-next-q2_0; do
    echo "--- stopping $p"
    "$STRATA" runtime stop --profile "$p" --wait 60 2>&1 | tail -2 || true
  done
else
  echo "--- stopping $profile"
  "$STRATA" runtime stop --profile "$profile" --wait 60
fi
#!/usr/bin/env bash
# Rebuild this Strata setup on a new machine (or after a wipe).
# Run from anywhere:  ./bin/strata-setup.sh
# It creates the folder layout, installs the run configs into the registry,
# and registers the saved profiles. It does NOT download model weights.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STRATA=${STRATA:-$HOME/.local/bin/strata}

if [[ ! -x "$STRATA" ]]; then
  echo "strata CLI not found at $STRATA - install the Strata app first."; exit 1
fi

echo "== folder layout in $ROOT"
mkdir -p "$ROOT/Models" "$ROOT/packs" "$ROOT/logs" "$ROOT/bin" "$ROOT/profiles"
ln -sfn Models "$ROOT/models"          # the app writes lowercase 'models/...' paths

echo "== installing run configs into the registry"
for f in "$ROOT"/profiles/*.json; do
  [[ -e $f ]] || continue
  name=$(basename "$f")
  cp "$f" "$HOME/.local/share/strata/install/$name"
  echo "  copied $name -> ~/.local/share/strata/install/"
done

echo "== registering saved profiles"
profile_name() {
  case "$1" in
    qwen4-35b-a3b.json)           echo qwen4-35b-a3b ;;
    qwen4-35b-a3b-1m.json)        echo qwen4-35b-a3b-1m ;;
    qwen3.8-flash-next.json)      echo qwen38-flash-next ;;
    qwen3.8-flash-next-q2_0.json) echo qwen38-flash-next-q2_0 ;;
    *) echo "" ;;
  esac
}
for f in "$ROOT"/profiles/*.json; do
  [[ -e $f ]] || continue
  base=$(basename "$f"); prof=$(profile_name "$base")
  [[ -n $prof ]] || continue
  if "$STRATA" profile list 2>/dev/null | grep -q "^${prof} "; then
    echo "  profile '$prof' already exists (update: strata profile use-config $prof --from-config $f)"
  else
    "$STRATA" profile create "$prof" --from-config "$f" 2>&1 | sed 's/^/  /'
  fi
done

echo
echo "== next steps"
cat <<'EOF'
  1. Get the model weights (not in this repo):
       strata models list           # what the registry expects
       strata launch --model Q2_0   # or download into Models/<name>/ by hand
  2. Put packs/ and mtp/rt in place (the app builds packs on first install).
  3. Start a model:   ./bin/strata-up.sh q2     (or farm / qwen4 / flash)
  4. Wire a harness:  strata connect opencode --url http://127.0.0.1:<port>/v1 --model <id> --write
EOF

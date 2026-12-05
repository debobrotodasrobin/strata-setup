#!/usr/bin/env bash
# Start a Strata model as a background service (keeps running after this shell exits).
# Usage: strata-up.sh <model>
#   models: qwen4 | farm | flash | q2   (full profile names also accepted)
#   farm = qwen4-35b-a3b at 512k context with 5 batch slots (1 orchestrator + 4 workers)
set -euo pipefail

STRATA=${STRATA:-$HOME/.local/bin/strata}
ROOT=$HOME/Documents/Strata

resolve_profile() {
  case "$1" in
    qwen4|q4|qwen4-35b-a3b)            echo qwen4-35b-a3b ;;
    farm|agentfarm|qwen4-1m|qwen4-35b-a3b-1m)
                                        echo qwen4-35b-a3b-1m ;;
    flash|qwen38|qwen3.8|qwen38-flash-next|unsloth-ud-iq4_xs)
                                        echo qwen38-flash-next ;;
    q2|q2_0|q20|gsq|qwen3.8-flash-next-q2_0)
                                        echo qwen38-flash-next-q2_0 ;;
    *)                                 echo "" ;;
  esac
}

config_for() { # profile name -> config json path
  case "$1" in
    qwen4-35b-a3b)     echo "$ROOT/profiles/qwen4-35b-a3b.json" ;;
    qwen4-35b-a3b-1m)  echo "$ROOT/profiles/qwen4-35b-a3b-1m.json" ;;
    qwen38-flash-next) echo "$ROOT/profiles/qwen3.8-flash-next.json" ;;
    qwen38-flash-next-q2_0) echo "$ROOT/profiles/qwen3.8-flash-next-q2_0.json" ;;
    *)                 echo "" ;;
  esac
}

model_id_for() {
  python3 -c "import json,sys; print(json.load(open('$1'))['model_name'])" "$2"
}

port_for() {
  python3 -c "import json,sys; print(json.load(open('$1'))['port'])" "$2"
}

need=${1:-}
if [[ -z $need ]]; then
  echo "usage: $(basename "$0") <qwen4|farm|flash|q2>"; exit 2
fi
profile=$(resolve_profile "$need")
if [[ -z $profile ]]; then
  echo "unknown model '$need' (try: qwen4 | farm | flash | q2)"; exit 2
fi
config=$(config_for "$profile")
model_id=$(model_id_for "$config" "$config")
port=$(port_for "$config" "$config")

# --- conflict check: is this port already served? ---
if ss -tln 2>/dev/null | grep -q "127.0.0.1:$port "; then
  echo "port $port is already serving (profile: $profile)."
  echo "endpoint: http://127.0.0.1:$port/v1  model: $model_id"
  exit 0
fi

# --- conflict check: is the GPU already holding a model? ---
# Only one model fits in 32 GB of VRAM. strata-down.sh stops the script-managed
# profiles; the desktop app's own instance (app-1) is not one of them.
used_mib=$(rocm-smi --showmeminfo vram 2>/dev/null | awk '/Total Used Memory/{print int($NF/1048576)}')
if [[ -n ${used_mib:-} && $used_mib -gt 2048 ]]; then
  echo "GPU already holds ~${used_mib} MiB of model memory - one model at a time."
  echo "running instances:"
  for f in "$HOME/.local/state/strata/runtime/"*.ready.json; do
    [[ -e $f ]] || continue
    python3 - "$f" <<'EOF'
import json,sys
d=json.load(open(sys.argv[1]))
print(f"  {d.get('model_id','?'):<40} pid {d.get('pid')}  {d.get('api_url','')}/v1")
EOF
  done
  echo "stop them with: $(basename "$0" -up.sh)-down.sh all   and, for an app instance: strata runtime stop --profile app-1"
  echo "(or stop it in the app UI). Re-run this command after the card is free."
  exit 1
fi

echo "starting profile '$profile' (model $model_id, port $port) ..."
"$STRATA" runtime start --profile "$profile" --wait 900

# --- locate the ready file and report the endpoint ---
ready=$(ls -t "$HOME/.local/state/strata/runtime/"*.ready.json 2>/dev/null \
        | xargs -r grep -l "\"model_id\": \"$model_id\"" 2>/dev/null | head -1 || true)
if [[ -n $ready ]]; then
  url=$(python3 -c "import json; print(json.load(open('$ready'))['api_url'])")
  echo
  echo "READY:  $url/v1   model: $model_id"
  # API key (if the instance requires one): look in native-instance configs / logs
  key=$(python3 - "$model_id" <<'EOF' 2>/dev/null || true
import json,glob,sys
mid=sys.argv[1]
for f in sorted(glob.glob('/home/deba/.strata/data/native-instances/*.json'),key=lambda p:-__import__('os').path.getmtime(p)):
    try: d=json.load(open(f))
    except Exception: continue
    if d.get('model_name')==mid and d.get('api_key'): print(d['api_key']); break
EOF
)
  if [[ -n $key ]]; then
    echo "API key: $key"
    echo
    echo "connect a harness:"
    echo "  strata connect opencode --url $url/v1 --key $key --model $model_id --write"
  else
    echo "connect a harness:"
    echo "  strata connect opencode --url $url/v1 --model $model_id --write"
  fi
else
  echo "started; ready file not found yet - check: strata runtime status --profile $profile"
fi
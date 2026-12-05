#!/usr/bin/env bash
# Show what is running: script-started profiles + app-managed instances.
set -uo pipefail

STRATA=${STRATA:-$HOME/.local/bin/strata}

echo "== script-managed profiles (strata runtime) =="
for p in qwen4-35b-a3b qwen4-35b-a3b-1m qwen38-flash-next qwen38-flash-next-q2_0; do
  out=$("$STRATA" runtime status --profile "$p" --quiet 2>&1 | head -1 || true)
  printf '%-18s %s\n' "$p" "${out:-not running}"
done

echo
echo "== ready instances (~/.local/state/strata/runtime) =="
found=0
for f in "$HOME/.local/state/strata/runtime/"*.ready.json; do
  [[ -e $f ]] || continue
  found=1
  python3 - "$f" <<'EOF'
import json,sys
d=json.load(open(sys.argv[1]))
print(f"  {d.get('model_id','?'):<40} {d.get('api_state','?'):<8} {d.get('api_url','?')}/v1  (pid {d.get('pid')})")
EOF
done
[[ $found == 0 ]] && echo "  (none)"

echo
echo "== listening model-server ports =="
ss -tlnp 2>/dev/null | grep -E ':(43221|43222|43223|43224|8080|18500)\b' || echo "  (none of the known ports)"
# Strata — clean local setup

Single home for everything Strata on this machine: `~/Documents/Strata`
(also the Strata app's data dir).

```
Models/                          one subfolder per model, everything for it inside
  qwen4-35b-a3b/                 Qwen4-35B-A3B UD-IQ3_XXS (trunk40 + PLE shard + mmproj + MTP + expert-profile)
  qwen3.8-flash-next/            Qwen3.8-Flash-Next UD-IQ4_XS (3 shards) + expert-profile.bin
  qwen3.8-flash-next-q2_0/       Qwen3.8-Flash-Next GSQ-RCO Q2_0 (2 shards) + mmproj-BF16 + expert-profile.bin
packs/                           engine packs per model (tokenizer etc.)
mtp/rt                           draft-model runtime (flash-next)
profiles/                        canonical run configs (source of truth)
  qwen4-35b-a3b.json             port 43221, engine component:strata-q4-lite (everyday, 131k context)
  qwen4-35b-a3b-1m.json          port 43224, the "farm" config: 512k context, 5 batch slots, MTP drafting
  qwen3.8-flash-next.json        port 43222, engine component:strata-engine
  qwen3.8-flash-next-q2_0.json   port 43223, engine component:strata-engine (2-bit, vision on)
bin/                             lifecycle scripts
  strata-up.sh <qwen4|farm|flash|q2>  start as background service, waits for ready, prints URL+key
  strata-down.sh <qwen4|farm|flash|q2|all>
  strata-status.sh               what is running + endpoints
logs/                            server logs for script-started instances
app/                             a copy of the desktop app: Strata-0.2.28-linux-x86_64.AppImage (282 MB)
Workspace/                       (unchanged)
```

## What each model can see

| Model | Images | Vision file | State |
|---|---|---|---|
| `qwen4-35b-a3b` (UD-IQ3_XXS) | **yes** | `Models/qwen4-35b-a3b/mmproj-BF16.gguf` | wired in its config (`--vision`, `input_modalities: text, image`) |
| `qwen3.8-flash-next-q2_0` (GSQ-RCO) | **yes** | `Models/qwen3.8-flash-next-q2_0/mmproj-Qwen3.8-Flash-Next-BF16.gguf` | **tested with a real picture** — serving on :18500, correctly read a red test image |
| `qwen3.8-flash-next` (UD-IQ4_XS) | **yes** | same encoder, hard-linked into `Models/qwen3.8-flash-next/` (no duplicate bytes) | wired in the profile; not load-tested yet |

- The vision encoder is one file for the whole Qwen3.8-Flash-Next family — the
  Unsloth 4-bit build and the GSQ-RCO 2-bit build share it.
- On AMD the picture reader is `strata-vision-hip` (falls back to the CPU
  reader if the card has no room). A picture costs up to 1,024 context tokens
  (a 640x480 photo ≈ 300); the same picture resent in later turns is encoded once.
- Turn pictures off with `--vision no`, or choose the reader with
  `--vision cpu` / `--vision gpu`.

**Video: no.** Strata's encoder handles still images only — the engine docs state
"Images only when set up with them. No video." None of these models accept a
video file or a frame stream. If you need video, extract frames yourself
(e.g. `ffmpeg -i clip.mp4 -vf "fps=1" frame_%03d.jpg`) and send the frames as
images.

## Start / stop / status

```bash
~/Documents/Strata/bin/strata-up.sh qwen4     # -> http://127.0.0.1:43221/v1
~/Documents/Strata/bin/strata-up.sh farm      # -> http://127.0.0.1:43224/v1  (1 orchestrator + 4 workers)
~/Documents/Strata/bin/strata-up.sh flash     # -> http://127.0.0.1:43222/v1
~/Documents/Strata/bin/strata-up.sh q2        # -> http://127.0.0.1:43223/v1
~/Documents/Strata/bin/strata-status.sh
~/Documents/Strata/bin/strata-down.sh all
```

Only one model instance fits in the 32 GB GPU at a time — `strata-up.sh`
refuses to double-book a port; stop the other model first (`strata-down.sh`).
The desktop app can also serve instances itself (it picks its own port, e.g.
18500); those show up in `strata-status.sh` too.

## The "farm" profile (1 orchestrator + 4 workers)

`profiles/qwen4-35b-a3b-1m.json` is the multi-agent tuning of Qwen4-35B-A3B:

```
--max-context 524288  --kv int8  --kv-resident 65536
--resident-budget-gib 12  --conversation-cache-mib 4096
--batch 5  --batch-groups 1
--mtp Models/qwen4-35b-a3b/mtp-rt  --spec 3  --spec-min-p 0.5
--vram-reserve-mib 2048      env: STRATA_RAM_KEEP_GIB=30
```

Why these numbers (KV is 40 layers × 2 KV heads × 128 dim × 2 × 1 byte = **20 KB per token**):

| Pool | Where it goes | Amount |
|---|---|---|
| KV, orchestrator at 512k | mostly RAM, 1.3 GiB on-card | ~10 GiB |
| KV, 4 workers at 128k | RAM | ~10 GiB |
| Pinned experts (`--resident-budget-gib 12`) | RAM, page-locked | 12 GiB |
| PLE table streaming | RAM working set | ~8 GiB |
| Conversation cache | RAM | 4 GiB |
| Trunk weights | VRAM | 16.7 GB |
| **Peak system RAM** | | **~44–48 GiB**, leaving ~44 GiB |
| **VRAM used** | | ~26 GiB of 34.2 GiB |

Notes:
- `--batch-groups 1` keeps the batch in one window so **MTP drafting still runs**; the pipelined default drops it.
- `--max-context` is a **per-slot ceiling**, not a total: if all five slots filled 512k you would need ~50 GiB of KV. Keep worker prompts near 128k.
- `--vram-reserve-mib 2048` is enough because this profile's picture reader runs on the CPU (`"gpu": false`). Raise it to 4096 if you move vision to the GPU.
- Verify at runtime: `grep -E 'batch_slots|CPU pool|VRAM' logs/qwen4-35b-a3b-1m.log` and `curl -s http://127.0.0.1:43224/v1/status` (shows `concurrency.serving`).

### Pointing opencode at the farm

```bash
~/Documents/Strata/bin/strata-down.sh all            # stop any script-started model
strata runtime stop --profile app-1                  # stop the desktop app's instance (strata-down.sh does NOT touch it)
~/Documents/Strata/bin/strata-up.sh farm             # note the URL + model id it prints
strata connect opencode \
  --url http://127.0.0.1:43224/v1 \
  --model qwen4-35b-a3b-ud-iq3_xxs \
  --write
```

`strata-up.sh` now checks the card first: if VRAM is already holding a model it
prints the running instances and the exact stop commands, then exits instead of
failing to load. The farm profile listens on 43224, so a port conflict is never
the problem — the GPU is.

What `--write` does to `~/.config/opencode/opencode.json` (it merges, and keeps a backup):
- sets `"model": "strata/qwen4-35b-a3b-ud-iq3_xxs"`
- adds `"compaction": { "auto": true, "buffer": 13672 }` so opencode keeps each agent's history inside the window
- writes a `strata` provider with `baseURL: http://127.0.0.1:43224/v1` and `apiKey: "strata-local"` — script-started instances do not issue a real key, so any placeholder works
- declares the model's capabilities (tools: true, text in/out) and reads the context limit from the server

Check it before and after:
```bash
curl -s http://127.0.0.1:43224/v1/models | head -c 300
strata connect opencode --url http://127.0.0.1:43224/v1 --model qwen4-35b-a3b-ud-iq3_xxs --dry-run
```
Note: this **replaces** the `strata` provider entry that pointed at the app's instance on `:18500`. Run `strata-down.sh farm` and `strata-up.sh qwen4` afterwards if you want the everyday 131k endpoint back — opencode's `baseURL` will need re-writing for that.


## Under the hood

- Saved profiles (used by `strata runtime`): `qwen4-35b-a3b`, `qwen4-35b-a3b-1m`,
  `qwen38-flash-next`, `qwen38-flash-next-q2_0`
  (`strata profile list` / `strata profile validate <name>`).
- Each saved profile points at its `profiles/*.json`. The app/registry also
  reads a copy in `~/.local/share/strata/install/` — when you change a
  `profiles/` config, copy it there again and re-validate.
- `strata runtime start --profile <name>` is the daemon form (keeps serving
  after the terminal closes); `strata serve --profile <file>` is foreground.

## Where the desktop app keeps its configuration

The `.AppImage` is a self-contained binary — it stores **no** settings inside
it. Everything the app remembers lives outside it, in four places:

| Location | What it holds |
|---|---|
| `~/Documents/Strata/app/Strata-0.2.28-linux-x86_64.AppImage` | your copy of the app (282 MB, md5 `eda1ce47…`). Launch it from here if you want. |
| `~/.local/share/strata/components/.updates/app/…AppImage` | the copy the updater installs and actually runs. New releases land here, so keep your `app/` copy as a snapshot, not the live launch path. |
| `/tmp/.mount_StrataXXXX/` | the AppImage's temporary read-only mount while it runs (disappears when the app closes). Never point a config at a file inside it. |
| `~/.config/strata/settings.json` | `data_dir` → `~/Documents/Strata`, plus the list of install dirs the registry scans. |
| `~/.config/strata/profiles/*.json` | the saved runtime profiles (`app-1`, `qwen4-35b-a3b`, `qwen38-flash-next`, `qwen38-flash-next-q2_0`). |
| `~/.local/share/strata/app-settings.json` | data dir + install paths the registry scans — this is how configs in `~/.local/share/strata/install/` become visible models. |
| `~/.local/share/strata/install/` | the per-model run configs the app/registry uses (`strata-q2_0.json`, `strata-qwen4-….json`, …) plus logs and `run-*.sh` wrappers. |
| `~/.local/share/strata/components/` (6.5 GB) | the engine components (`0.1.73…/strata`, `strata-vision-hip`), the control Python, and the update feed state. |
| `~/.strata/data/` | `native-instances/*.json` (app-managed instances, **including their API keys**), `state.json` (setup progress), `native-host.json` (last model/resource profile/vision choice), chats/agent/memory/uploads. |
| `~/.local/state/strata/runtime/*.ready.json` | live instance state: pid, port, api_url — what `strata-status.sh` reads. |

Two fixes applied on 2026-12-05 so nothing depends on the ephemeral mount:
- The Q2_0 instance configs' `--expert-profile` now points at
  `Models/qwen3.8-flash-next/expert-profile.bin` (byte-identical to the file
  shipped inside the AppImage) instead of `/tmp/.mount_Strata…/control/data/…`.
- `~/.config/strata/settings.json` `installs` no longer lists the old
  `~/strata/Strata-main` checkout; it points at `~/.local/share/strata/install`.

## Connect a harness

The up-script prints the URL, model id and API key. Then:

```bash
strata connect opencode      --url http://127.0.0.1:43221/v1 --key <KEY> --model qwen4-35b-a3b-ud-iq3_xxs --write
strata connect claude-code   ...   # also: codex, cline, omp, pi, hermes, openclaw, deepseek-harness
```

`--write` keeps a backup of the harness config. For any other
OpenAI-compatible harness (e.g. agy): base URL `http://127.0.0.1:<port>/v1`,
model id as above, API key from the up-script output.

## Status of the consolidation (2026-12-05)

- All model files, packs and mtp moved here from `~/strata/Strata-data`
  (instant renames, same disk). Old dir is now 16 KB of leftovers.
- Flash-Next re-pointed from the source-checkout engine to the installed
  `strata-engine` component (0.1.73): registry shows *present, 0 issues*.
  **Verified live on 2026-12-05:** the app serves Qwen3.8-Flash-Next Q2_0 on
  the component engine (loaded, 524 288 context, generation works), so the
  engine choice is confirmed for this model family.
  The UD-IQ4_XS variant has not been load-tested yet — it needs the GPU free:
  `strata-down.sh all` (or stop the app instance), then `strata-up.sh flash`.
  If it fails, the checkout engine at `~/strata/Strata-main/engine/strata`
  still works as a fallback.
- `~/Downloads/Strata-data` (96 GB) + `~/Downloads/Strata-main` (12 GB) +
  zip deleted — stale duplicates.
- `Models/qwen4-35b-a3b/Qwen4-35B-A3B-UD-IQ3_XXS-00001-of-00002.gguf` (17.2 GB)
  deleted: it is the raw download the installer already converted into
  `trunk40-UD-IQ3_XXS.gguf`. Verified the registry and launch plan stay clean
  without it (0 issues); a future re-split re-downloads it automatically.
- `~/strata/Strata-main` (source checkout, 2.5 GB) is no longer referenced by
  anything active. Once the flash-next component-engine test passes, it can
  be deleted.
## What this repo contains (and what it deliberately does not)

Commit only the setup, never the weights. `.gitignore` excludes `Models/`,
`packs/`, `mtp/`, `app/` (the 282 MB AppImage), `logs/`, `conversation-spill/`
and `Workspace/` — together ~178 GB of downloadable content.

Tracked:
```
README.md              this document
.gitignore             keeps the weights out
profiles/*.json        the four run configs (131k, farm 512k, flash-next, q2_0)
bin/strata-up.sh       start a profile as a background service
bin/strata-down.sh     drain and stop
bin/strata-status.sh   what is running, on which port
bin/strata-setup.sh    rebuild the layout + register the profiles on a new machine
```

Restore on a fresh machine:
```bash
git clone <your-repo> ~/Documents/Strata
cd ~/Documents/Strata && ./bin/strata-setup.sh
# download the weights with the Strata app or: strata launch --model Q2_0
./bin/strata-up.sh farm
```

Two caveats:
- Profiles use **absolute paths** (`/home/deba/Documents/Strata/...`) and a pinned
  engine component (`0.1.73-linux-x86_64-hip-rx9070`). Edit them for a different
  user or machine; `strata models inspect <name>` reports what is missing.
- `--pool-workers`, `--resident-budget-gib` and `--max-context` are tuned for a
  32 GB GPU and 92 GiB RAM — scale down on smaller hardware.

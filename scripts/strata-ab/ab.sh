#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/strata-ab/ab.sh [OPTIONS] ARM...

A/B arms for one of the models of relic's strata.service. Each arm restarts the
service with a runtime drop-in (/run/systemd/system/strata.service.d, gone on
reboot) and temporary sysctls, loads the model, runs bench.py against it, and
compare.py prints the table at the end. Everything is restored on exit: no
drop-in, strata running (with no model loaded) or stopped as before, nr_hugepages
0, the original compaction_proactiveness and Strata's saved launch choices.

An arm is parts joined by '+', for example base, s1+huge+thpoff+decode or, for
Glimmer, --kv=q4_1+--prefill-chunk=512:
  base         the deployed unit as it is
  NAME=VALUE   an engine environment variable (Qwen STRATA_*, Glimmer GLIMMER_*)
  --FLAG=VALUE an engine argument, passed as `strata launch --set FLAG=VALUE`
Qwen only:
  s1           LimitMEMLOCK=infinity, MemorySwapMax=0, O_DIRECT arena load, exact
               long-prompt scorer (what den/aspects/llm/strata.nix sets)
  huge         reserve 2 MiB hugetlb pages for the expert arena (HUGE_PAGES, 24000)
  nohuge       release the pool, for comparing against a config that reserves it
  thpoff       start strata under Maya's PR_SET_THP_DISABLE wrapper
  calm         vm.compaction_proactiveness=0
  decode       STRATA_EXP_MODE=8 STRATA_HC_Q8=1 (rounding changes)
  prefill      the gfx11 matrix-core prompt set (rounding changes)
  rdna4        the bit-exact decode switches the engine sets by default on gfx12

Options:
  --model NAME       qwen (default, greedy) or glimmer (sampled as the server is
                     set to, since its engine drafts differently when greedy)
  --stop-maya        stop maya.service if it runs (starting strata stops it anyway)
  --rounds N         decode rounds per arm (2), each one answer per prompt kind:
                     code, edit (write back a file with changes) and refactor
  --tokens N         longest answer (4096); shorter ones are quicker to run but
                     time mostly the thinking of a model that thinks first
  --prefill SIZES    fresh-prompt sizes in tokens, comma list or '' (16000,64000)
  --sweep ARM        Qwen only: afterwards, run the per-request arms on ARM's
                     engine, six rounds over SWEEP_KINDS (code,refactor), so each
                     arm answers every subject once
  --tune JSON        a per-request arm for --sweep, repeatable (default: PCIe
                     share 0.55 / 0.7 / 0.85 / 1.0 and aux_cpus 1)

Results go to $OUT (default ~/.local/state/strata-ab/<time>). sudo runs only
systemctl, sysctl and file writes under /run, /proc/sys and Strata's state; set
SUDO_ASKPASS to run unattended. Compare several runs with
  scripts/strata-ab/compare.py DIR...
EOF
}

here=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-${XDG_STATE_HOME:-$HOME/.local/state}/strata-ab/$(date +%Y%m%dT%H%M%S)}
SWAP_URL=http://127.0.0.1:8081
DROPIN_DIR=/run/systemd/system/strata.service.d
DROPIN=$DROPIN_DIR/50-ab.conf
SWAP_CONFIG=/run/strata-ab.json
HUGE_PAGES=${HUGE_PAGES:-24000}
SUDO=(sudo)
[[ -n ${SUDO_ASKPASS:-} ]] && SUDO=(sudo -A)

model=qwen stop_maya=0 rounds=2 tokens=4096 prefill=16000,64000 sweep="" tunes=() arms=() bench_args=()
while (($#)); do
  case $1 in
    -h | --help) usage; exit 0 ;;
    --model) model=$2; shift ;;
    --stop-maya) stop_maya=1 ;;
    --rounds) rounds=$2; shift ;;
    --tokens) tokens=$2; shift ;;
    --prefill) prefill=$2; shift ;;
    --sweep) sweep=$2; shift ;;
    --tune) tunes+=("$2"); shift ;;
    --*=* | [!-]*) arms+=("$1") ;;
    *) echo "unknown option $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
((${#arms[@]})) || [[ -n $sweep ]] || { usage >&2; exit 2; }
# Each model has its own Strata home (den/aspects/llm/strata.nix), launch files and startup lines.
case $model in
  qwen)
    MODEL=qwen3.8-flash-next-iq3_s
    LAUNCH=/var/lib/strata/.local/state/strata/launch/iq3_s-256k
    STARTUP='expert arena|experts via|PLE|ple-io|conversation cache sized|expert cache [0-9]+ slots|VRAM free with|loaded [0-9.]+ GiB at|8-bit|matrix'
    ;;
  glimmer)
    MODEL=glimmer-ud-q4_k_xl
    LAUNCH=/var/lib/strata/glimmer/.local/state/strata/launch/ud-q4_k_xl-256k
    STARTUP='\[glimmer\] ready|device bytes|unknown argument'
    bench_args+=(--sampled)
    [[ -z $sweep ]] || { echo "--sweep: Glimmer's engine has no per-request settings" >&2; exit 2; }
    for arm in "${arms[@]}"; do
      [[ ! +$arm+ =~ \+(s1|huge|nohuge|thpoff|calm|decode|prefill|rdna4)\+ ]] ||
        { echo "$arm: ${BASH_REMATCH[1]} is for Qwen only" >&2; exit 2; }
    done
    ;;
  *) echo "unknown model $model" >&2; exit 2 ;;
esac
# llama-swap's path to one model: a request here loads it, and the rest of the path is Strata's own.
URL=$SWAP_URL/upstream/$MODEL
LOG=$LAUNCH.engine.log
CHOICES=$LAUNCH.choices.json
((${#tunes[@]})) || tunes=('{}' '{"pcie_frac": 0.7}' '{"pcie_frac": 0.85}' '{"pcie_frac": 1.0}' '{"aux_cpus": 1}')

if systemctl is-active -q maya; then
  ((stop_maya)) || { echo "maya is active; starting strata would stop it. Re-run with --stop-maya." >&2; exit 1; }
  "${SUDO[@]}" systemctl stop maya
fi

was_active=0
if systemctl is-active -q strata; then was_active=1; fi
exec_start=$(systemctl cat strata | sed -n 's/^ExecStart=//p' | tail -1)
thp_off=$(systemctl cat maya | sed -n 's/^ExecStart=\([^ ]*thp-off\) .*/\1/p' | head -1)
strata_share=$(systemctl show strata -p Environment --value | tr ' ' '\n' |
  sed -n 's|^STRATA_HIPBLASLT_TUNING=\(.*\)/tools/hip/.*|\1|p')
proactive0=$(cat /proc/sys/vm/compaction_proactiveness)
mkdir -p "$OUT"
# `strata launch --set` saves its values in the choices file and later launches keep them.
choices_bak=$OUT/.choices.json
"${SUDO[@]}" cat "$CHOICES" >"$choices_bak"

declare -A PARTS=(
  [s1]="STRATA_UNBUFFERED_LOAD=1 STRATA_SCORES_THREAD=1"
  [decode]="STRATA_EXP_MODE=8 STRATA_HC_Q8=1"
  [prefill]="STRATA_PF_FUSED=1 STRATA_HIP_WMMA=1 STRATA_GDN_CHUNKED=1 STRATA_PF_F16=1 STRATA_PA_FAST=1 STRATA_HC_UPMIX=1 STRATA_PF_GEMM=1 STRATA_PF_PAD=1"
  [rdna4]="STRATA_ATTN_LANECELL=1 STRATA_ATTN_MERGE_V2=1 STRATA_TSUM=1 STRATA_EXPDEC=1 STRATA_SMALL_UNR=3 STRATA_GR_Q32_G=2 STRATA_GR_Q8_PFS=1"
)

sysctl_w() { printf '%s\n' "$2" | "${SUDO[@]}" tee "/proc/sys/vm/$1" >/dev/null; }

restore() {
  "${SUDO[@]}" rm -f "$DROPIN" "$SWAP_CONFIG"
  "${SUDO[@]}" systemctl daemon-reload
  sysctl_w compaction_proactiveness "$proactive0"
  "${SUDO[@]}" tee "$CHOICES" <"$choices_bak" >/dev/null
}

cleanup() {
  # A second Ctrl-C must not leave the drop-in and the arm's launch choices behind.
  trap '' INT TERM HUP
  "${SUDO[@]}" systemctl stop strata || true
  restore
  sysctl_w nr_hugepages 0
  local state=stopped
  if ((was_active)); then "${SUDO[@]}" systemctl start strata && state="running, no model loaded"; fi
  echo "Restored: no drop-in, strata $state, nr_hugepages 0, compaction_proactiveness $proactive0, launch choices. Results: $OUT"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

start_arm() {
  local arm=$1 part text="" envs=() sets=() huge=0 thpoff=0 calm=0 props=0 e
  IFS=+ read -ra parts <<<"$arm"
  for part in "${parts[@]}"; do
    case $part in
      base) ;;
      s1) props=1; read -ra e <<<"${PARTS[s1]}"; envs+=("${e[@]}") ;;
      decode | prefill | rdna4) read -ra e <<<"${PARTS[$part]}"; envs+=("${e[@]}") ;;
      # The engine's RAM check does not count the hugetlb pool, so without these it reads the
      # experts from the files instead of mapping the pool.
      huge) huge=1; envs+=(STRATA_ARENA_RAM_FALLBACK=0 STRATA_ARENA_RAM_WAIT_S=0) ;;
      nohuge) huge=0 ;;
      thpoff) thpoff=1 ;;
      calm) calm=1 ;;
      --*=*) sets+=("${part#--}") ;;
      *=*) envs+=("$part") ;;
      *) echo "unknown arm part $part" >&2; exit 2 ;;
    esac
  done

  "${SUDO[@]}" systemctl stop strata || true
  restore
  sysctl_w nr_hugepages 0
  if ((calm)); then sysctl_w compaction_proactiveness 0; fi
  if ((huge)); then
    # MAP_HUGETLB is all or nothing: free and compact memory first, then check the pool.
    sync
    sysctl_w drop_caches 3
    sysctl_w compact_memory 1
    sysctl_w nr_hugepages "$HUGE_PAGES"
    echo "=== $arm: hugetlb pool $(cat /proc/sys/vm/nr_hugepages) of $HUGE_PAGES pages"
  fi

  if ((props || ${#envs[@]} || ${#sets[@]} || thpoff)); then
    local cmd=$exec_start
    if ((${#sets[@]})); then
      # A copy of the deployed llama-swap config with these added to the model's launch command.
      python3 -I -c '
import json, shlex, sys
config = json.load(open(sys.argv[1]))
for value in sys.argv[3:]:
    config["models"][sys.argv[2]]["cmd"] += " --set " + shlex.quote(value)
print(json.dumps(config))' "${exec_start##*--config=}" "$MODEL" "${sets[@]}" | "${SUDO[@]}" tee "$SWAP_CONFIG" >/dev/null
      cmd=${exec_start%--config=*}--config=$SWAP_CONFIG
    fi
    ((thpoff)) && { [[ -n $thp_off ]] || { echo "no thp-off wrapper in maya.service" >&2; exit 2; }; cmd="$thp_off $cmd"; }
    text="[Service]"$'\n'
    if ((props)); then text+="LimitMEMLOCK=infinity"$'\n'"MemorySwapMax=0"$'\n'; fi
    for e in "${envs[@]}"; do text+="Environment=$e"$'\n'; done
    if [[ $cmd != "$exec_start" ]]; then text+="ExecStart="$'\n'"ExecStart=$cmd"$'\n'; fi
    "${SUDO[@]}" mkdir -p "$DROPIN_DIR"
    printf '%s' "$text" | "${SUDO[@]}" tee "$DROPIN" >/dev/null
    "${SUDO[@]}" systemctl daemon-reload
  fi

  echo "=== $arm: starting strata"
  local t0=$SECONDS
  "${SUDO[@]}" systemctl start strata || { echo "=== $arm: INVALID, strata did not start" | tee "$OUT/$arm.invalid"; return 1; }
  # The unit starts without a model: wait for llama-swap, then ask it for the model once. That
  # request returns when the model is loaded or its start has failed.
  curl -s -o /dev/null --retry 20 --retry-delay 1 --retry-connrefused "$SWAP_URL/v1/models" || true
  if ! curl -sf -m 600 -o /dev/null "$URL/v1/models"; then
    echo "=== $arm: INVALID, the model did not load" | tee "$OUT/$arm.invalid"
    # A live stream that starts with what it has kept, so -m ends it.
    curl -s -m 2 "$SWAP_URL/logs/stream/upstream" | tail -n 15 || true
    return 1
  fi
  echo "=== $arm: serving after $((SECONDS - t0)) s"
  # This start's lines: for Qwen memory, huge pages, the PLE lock, the expert cache and the
  # switches; for Glimmer the K/V format, context, prompt chunk and VRAM it settled on.
  "${SUDO[@]}" cat "$LOG" | awk '/engine started/{buf=""} {buf=buf $0 "\n"} END{printf "%s", buf}' |
    grep -E "engine started|$STARTUP" \
      >"$OUT/$arm.startup.txt" || true
  sed 's/^/    /' "$OUT/$arm.startup.txt"
  # An arm the engine quietly ran differently measures something else: refuse it.
  local s
  for s in "${sets[@]}"; do
    if grep -qE "unknown argument.*: --${s%%=*}\$" "$OUT/$arm.startup.txt"; then
      echo "=== $arm: INVALID, the engine ignored --${s%%=*}" | tee "$OUT/$arm.invalid"
      return 1
    fi
  done
  if [[ $arm != *mmap* ]] && grep -q 'experts via mmap' "$OUT/$arm.startup.txt"; then
    echo "=== $arm: INVALID, the experts are read from the files (no RAM arena)" | tee "$OUT/$arm.invalid"
    return 1
  fi
  if ((huge)) && ! grep -q 'hugetlb 2 MB pages' "$OUT/$arm.startup.txt"; then
    echo "=== $arm: INVALID, the arena is not on the hugetlb pool" | tee "$OUT/$arm.invalid"
    return 1
  fi
}

bench() { python3 -I "$here/bench.py" --url "$URL" --out "$OUT" --max-tokens "$tokens" "${bench_args[@]}" --corpus "$strata_share/serve" --corpus "$strata_share/strata_control" "$@"; }

i=0
for arm in "${arms[@]}"; do
  i=$((i + 1))
  start_arm "$arm" || continue
  bench --label "$i-$arm" --rounds "$rounds" --prefill "$prefill" | tee "$OUT/$i-$arm.txt"
done

if [[ -n $sweep ]] && start_arm "$sweep"; then
  targs=()
  for t in "${tunes[@]}"; do targs+=(--tune "$t"); done
  # Six rounds: bench.py rotates the six subjects, so every arm reads each of them once.
  bench --label "sweep-$sweep" --rounds 6 --kinds "${SWEEP_KINDS:-code,refactor}" \
    --prefill "" "${targs[@]}" | tee "$OUT/sweep-$sweep.txt"
fi

python3 -I "$here/compare.py" "$OUT" | tee "$OUT/summary.txt"

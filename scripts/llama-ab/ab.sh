#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/llama-ab/ab.sh [OPTIONS] ARM...

A/B arms for llama-server on relic's GPU, measured like scripts/strata-ab (same
bench.py prompts, corpus and first-token logprob probes, same compare.py table), so
the numbers line up with Strata's. Each arm runs llama-server as a transient unit,
llama-ab.service, sandboxed like llama-cpp.service (DynamicUser, ProtectSystem and
the rest), with Strata's Qwen3.8-Flash-Next IQ3_S bind-mounted read-only. Starting
it stops llama-cpp, strata and maya. On exit the unit is stopped and
compaction_proactiveness is restored.

An arm is parts joined by '+', for example stock, boosts+lim+dflash:
  stock        nixpkgs' llama.cpp (relic's services.llama-cpp.package; the default)
  boosts       pkgs.local.llama-cpp-rdna-boosts
  lim          LimitMEMLOCK=infinity, MemorySwapMax=0
  thpoff       start under Maya's PR_SET_THP_DISABLE wrapper
  calm         vm.compaction_proactiveness=0
  dflash       DFlash2 drafter: -md $DRAFT, speculative type draft-dflash, 7 drafts
  ngram        speculative type ngram-mod (combines with dflash)
  NAME=VALUE   an environment variable
  --FLAG=VALUE a llama-server argument, passed as `--FLAG VALUE`; later ones win,
               so an arm can override the base flags; --FLAG alone is a switch

Base flags: -c 262144, -fa on, --parallel 1, --fit on with --fit-target 4096 (the
production margin), -b/-ub 2048, --no-ui. dflash raises the margin by
DRAFT_FIT_EXTRA_MIB (6144), since --fit cannot measure the drafter.

A watchdog SIGKILLs the server when free VRAM stays below VRAM_MIN_MIB (2048) or
MemAvailable below MEM_MIN_MIB (6144) for two seconds, and records each arm's lows
in <arm>.headroom.

Options:
  --stop-others      stop llama-cpp, strata or maya if one runs
  --rounds N         decode rounds per arm (3)
  --prefill SIZES    fresh-prompt sizes in tokens, comma list or '' (16000,64000)
  --sweep ARM        afterwards, run the per-request arms on ARM's server: six rounds
                     over SWEEP_KINDS (code,explain,json,refactor)
  --tune JSON        a per-request arm for --sweep, merged into the request body;
                     repeatable ('{}' is the default arm)
  --agent            after the bench, replay an agent session on each arm (agent.py:
                     a long opening, then short turns that each add a tool result);
                     AGENT_ARGS passes options to agent.py
  --agent-only       run only the agent session, not the bench

Environment: STOCK and BOOSTS (llama.cpp store paths), MODEL_DIR and MODEL_FILE,
DRAFT, PORT (8090). Results go to $OUT (default ~/.local/state/llama-ab/<time>).
sudo runs systemctl, systemd-run, journalctl and sysctl writes; set SUDO_ASKPASS to
run unattended. Compare several runs with
  scripts/strata-ab/compare.py DIR...
EOF
}

here=$(cd "$(dirname "$0")" && pwd)
bench_dir=$here/../strata-ab
flake=$(cd "$here/../.." && pwd)
OUT=${OUT:-${XDG_STATE_HOME:-$HOME/.local/state}/llama-ab/$(date +%Y%m%dT%H%M%S)}
PORT=${PORT:-8090}
URL=http://127.0.0.1:$PORT
UNIT=llama-ab
MODEL_DIR=${MODEL_DIR:-/var/lib/strata/Strata-data/models/IQ3_S}
MODEL_FILE=${MODEL_FILE:-Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S-00001-of-00002.gguf}
DRAFT=${DRAFT:-/var/lib/llama-ab/Qwen3.8-Flash-Next-DFlash2-Q8_0.gguf}
# --fit cannot measure the DFlash drafter's context ("fitting without it"), so a dflash
# arm widens the margin by this much. At +0 it left 0.5 GiB free, at +4096 2.9 GiB.
DRAFT_FIT_EXTRA_MIB=${DRAFT_FIT_EXTRA_MIB:-6144}
# The watchdog kills the arm below these. At about 1 GiB of free VRAM amdgpu starts
# evicting into RAM, which locked relic up under Maya.
VRAM_MIN_MIB=${VRAM_MIN_MIB:-2048}
MEM_MIN_MIB=${MEM_MIN_MIB:-6144}
SUDO=(sudo)
[[ -n ${SUDO_ASKPASS:-} ]] && SUDO=(sudo -A)

stop_others=0 rounds=3 prefill=16000,64000 sweep="" tunes=() arms=() agent=0 run_bench=1
while (($#)); do
  case $1 in
    -h | --help) usage; exit 0 ;;
    --stop-others) stop_others=1 ;;
    --rounds) rounds=$2; shift ;;
    --prefill) prefill=$2; shift ;;
    --sweep) sweep=$2; shift ;;
    --tune) tunes+=("$2"); shift ;;
    --agent) agent=1 ;;
    --agent-only) agent=1 run_bench=0 ;;
    --*=* | [!-]*) arms+=("$1") ;;
    *) echo "unknown option $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
((${#arms[@]})) || [[ -n $sweep ]] || { usage >&2; exit 2; }
((${#tunes[@]})) || tunes=('{}')

for other in llama-cpp strata maya; do
  if systemctl is-active -q "$other"; then
    ((stop_others)) || { echo "$other is active; re-run with --stop-others." >&2; exit 1; }
    "${SUDO[@]}" systemctl stop "$other"
  fi
done

build() { nix build --no-link --print-out-paths "$flake#nixosConfigurations.relic.$1"; }
STOCK=${STOCK:-$(build config.services.llama-cpp.package)}
BOOSTS=${BOOSTS:-}
thp_off=$(systemctl cat maya | sed -n 's/^ExecStart=\([^ ]*thp-off\) .*/\1/p' | head -1)
rocr=$(systemctl show llama-cpp -p Environment --value | tr ' ' '\n' | sed -n 's/^ROCR_VISIBLE_DEVICES=//p')
strata_share=$(systemctl show strata -p Environment --value | tr ' ' '\n' |
  sed -n 's|^STRATA_HIPBLASLT_TUNING=\(.*\)/tools/hip/.*|\1|p')
proactive0=$(cat /proc/sys/vm/compaction_proactiveness)
mkdir -p "$OUT"

sysctl_w() { printf '%s\n' "$2" | "${SUDO[@]}" tee "/proc/sys/vm/$1" >/dev/null; }

# The card with the most VRAM: the 7900 XTX, not the iGPU.
vram_dev=$(for d in /sys/class/drm/card*/device; do
  if [[ -r $d/mem_info_vram_total ]]; then echo "$(cat "$d/mem_info_vram_total") $d"; fi
done | sort -n | tail -1 | cut -d' ' -f2)
[[ -n $vram_dev ]] || { echo "no amdgpu VRAM counters found" >&2; exit 1; }
vram_free_mib() { echo $((($(cat "$vram_dev/mem_info_vram_total") - $(cat "$vram_dev/mem_info_vram_used")) >> 20)); }
mem_avail_mib() { awk '/^MemAvailable:/ {print int($2 / 1024)}' /proc/meminfo; }

# Runs for the whole arm. Two low samples in a row kill the server, which drops the
# bench's requests and fails the arm; the lows of the arm go to $OUT/<arm>.headroom.
guard_pid=""
guard_start() {
  local arm=$1
  (
    low=0 vmin=999999 mmin=999999
    while :; do
      v=$(vram_free_mib) m=$(mem_avail_mib)
      ((v < vmin)) && vmin=$v
      ((m < mmin)) && mmin=$m
      echo "vram_free_min_mib=$vmin mem_available_min_mib=$mmin" >"$OUT/$arm.headroom"
      if ((v < VRAM_MIN_MIB || m < MEM_MIN_MIB)); then low=$((low + 1)); else low=0; fi
      if ((low >= 2)) && systemctl is-active -q "$UNIT"; then
        "${SUDO[@]}" systemctl kill --signal=SIGKILL "$UNIT" || true
        echo "=== $arm: KILLED by the watchdog, VRAM free $v MiB, MemAvailable $m MiB" | tee "$OUT/$arm.invalid" >&2
      fi
      sleep 1
    done
  ) &
  guard_pid=$!
}
guard_stop() {
  [[ -n $guard_pid ]] && kill "$guard_pid" 2>/dev/null || true
  guard_pid=""
}

stop_unit() {
  "${SUDO[@]}" systemctl stop "$UNIT" 2>/dev/null || true
  "${SUDO[@]}" systemctl reset-failed "$UNIT" 2>/dev/null || true
}

cleanup() {
  guard_stop
  stop_unit
  sysctl_w compaction_proactiveness "$proactive0"
  echo "Restored: $UNIT stopped, compaction_proactiveness $proactive0. Results: $OUT"
}
trap cleanup EXIT

start_arm() {
  local arm=$1 part bin=$STOCK lim=0 thpoff=0 calm=0 envs=() args=() spec=() e
  IFS=+ read -ra parts <<<"$arm"
  for part in "${parts[@]}"; do
    case $part in
      stock) bin=$STOCK ;;
      boosts)
        [[ -n $BOOSTS ]] || BOOSTS=$(build pkgs.local.llama-cpp-rdna-boosts)
        bin=$BOOSTS
        # Its --fit does not move experts to the host by itself and refuses this model,
        # so place them as its guide does: every layer's experts in host RAM, and its
        # expert arena in a slab that takes the VRAM left over. The slab leaves only its
        # headroom free: 1536 MiB by default left relic 2.0 GiB, and 5632 left 3.7 GiB at
        # the low, during ~4K-token prompts.
        envs+=(GGML_CUDA_SLAB_HEADROOM_MIB=6656)
        args+=(--fit off -ngl 99 --n-cpu-moe 48)
        ;;
      lim) lim=1 ;;
      thpoff) thpoff=1 ;;
      calm) calm=1 ;;
      dflash)
        spec+=(draft-dflash)
        args+=(-md /run/llama-ab/draft.gguf --spec-draft-n-max 7 --fit-target $((4096 + DRAFT_FIT_EXTRA_MIB)))
        ;;
      ngram) spec+=(ngram-mod) ;;
      --*=*) args+=("${part%%=*}" "${part#*=}") ;;
      --*) args+=("$part") ;;
      *=*) envs+=("$part") ;;
      *) echo "unknown arm part $part" >&2; exit 2 ;;
    esac
  done
  if ((${#spec[@]})); then args+=(--spec-type "$(IFS=,; echo "${spec[*]}")"); fi

  stop_unit
  sysctl_w compaction_proactiveness "$proactive0"
  if ((calm)); then sysctl_w compaction_proactiveness 0; fi

  local props=(
    -p DynamicUser=yes -p PrivateUsers=yes -p PrivateTmp=yes -p ProtectSystem=strict -p ProtectHome=yes
    -p NoNewPrivileges=yes -p MemoryDenyWriteExecute=yes -p LockPersonality=yes -p TimeoutStopSec=15
    -p "BindReadOnlyPaths=$MODEL_DIR:/run/llama-ab/model"
    -p "Conflicts=llama-cpp.service" -p "Conflicts=strata.service" -p "Conflicts=maya.service"
    -p "Environment=ROCR_VISIBLE_DEVICES=$rocr"
  )
  [[ -e $DRAFT ]] && props+=(-p "BindReadOnlyPaths=$DRAFT:/run/llama-ab/draft.gguf")
  ((lim)) && props+=(-p LimitMEMLOCK=infinity -p MemorySwapMax=0)
  for e in "${envs[@]}"; do props+=(-p "Environment=$e"); done
  local cmd=()
  if ((thpoff)); then
    [[ -n $thp_off ]] || { echo "no thp-off wrapper in maya.service" >&2; exit 2; }
    cmd+=("$thp_off")
  fi
  cmd+=("$bin/bin/llama-server" -m "/run/llama-ab/model/$MODEL_FILE" --host 127.0.0.1 --port "$PORT"
    -c 262144 -fa on --parallel 1 --fit on --fit-target 4096 -b 2048 -ub 2048 --no-ui "${args[@]}")
  printf '%q ' "${cmd[@]}" >"$OUT/$arm.cmd"
  echo >>"$OUT/$arm.cmd"

  echo "=== $arm: starting $(basename "$bin"), VRAM free $(vram_free_mib) MiB"
  guard_start "$arm"
  local t0=$SECONDS
  "${SUDO[@]}" systemd-run --quiet --unit="$UNIT" --service-type=exec "${props[@]}" "${cmd[@]}" || {
    echo "=== $arm: INVALID, the unit did not start" | tee "$OUT/$arm.invalid"
    return 1
  }
  invocation=$(systemctl show "$UNIT" -p InvocationID --value)
  local up=0
  for _ in $(seq 600); do
    curl -sf -m 2 "$URL/health" >/dev/null && { up=1; break; }
    systemctl is-active -q "$UNIT" || break
    sleep 2
  done
  unit_log >"$OUT/$arm.startup.log"
  if ((!up)); then
    echo "=== $arm: INVALID, the server never answered" | tee "$OUT/$arm.invalid"
    tail -15 "$OUT/$arm.startup.log" | sed 's/^/    /'
    return 1
  fi
  echo "=== $arm: serving after $((SECONDS - t0)) s, VRAM free $(vram_free_mib) MiB, MemAvailable $(mem_avail_mib) MiB"
  # The placement --fit chose, buffer sizes, the expert cache and the speculative setup.
  grep -iE 'fit|offload|buffer size|n_ctx|expert|moe|mlock|lazy|draft|spec|pinned|slab|arena|host pool|warn|error' \
    "$OUT/$arm.startup.log" | grep -v 'print_info' >"$OUT/$arm.startup.txt" || true
  head -40 "$OUT/$arm.startup.txt" | sed 's/^/    /'
  # An arm the engine quietly ran differently measures something else: refuse it.
  if [[ $arm != *stream* ]] && grep -q 'STREAMING the experts' "$OUT/$arm.startup.log"; then
    echo "=== $arm: INVALID, no room for the MoE expert cache, so the experts stream from the host" |
      tee "$OUT/$arm.invalid"
    return 1
  fi
}

invocation=""
unit_log() { "${SUDO[@]}" journalctl "_SYSTEMD_INVOCATION_ID=$invocation" -o cat || true; }

bench() {
  local pid
  pid=$(systemctl show "$UNIT" -p MainPID --value)
  python3 -I "$bench_dir/bench.py" --backend llama --pid "$pid" --url "$URL" --out "$OUT" \
    --corpus "$strata_share/serve" --corpus "$strata_share/strata_control" "$@"
}

i=0
for arm in "${arms[@]}"; do
  i=$((i + 1))
  if start_arm "$arm"; then
    if ((run_bench)); then
      bench --label "$i-$arm" --rounds "$rounds" --prefill "$prefill" | tee "$OUT/$i-$arm.txt" || true
    fi
    if ((agent)); then
      # The bench's prompts are still in the prompt cache; this conversation shares no prefix with them.
      # shellcheck disable=SC2086
      python3 -I "$here/agent.py" --url "$URL" --out "$OUT" --label "$i-$arm" ${AGENT_ARGS:-} |
        tee "$OUT/$i-$arm.agent.txt" || true
    fi
  fi
  # After the stop, so the log ends with what the server prints on exit.
  stop_unit
  guard_stop
  unit_log >"$OUT/$i-$arm.log"
  echo "=== $arm: $(cat "$OUT/$arm.headroom" 2>/dev/null)"
done

if [[ -n $sweep ]]; then
  if start_arm "$sweep"; then
    targs=()
    for t in "${tunes[@]}"; do targs+=(--tune "$t"); done
    bench --label "sweep-$sweep" --rounds 6 --kinds "${SWEEP_KINDS:-code,explain,json,refactor}" \
      --prefill "" "${targs[@]}" | tee "$OUT/sweep-$sweep.txt" || true
  fi
  stop_unit
  guard_stop
  echo "=== sweep $sweep: $(cat "$OUT/$sweep.headroom" 2>/dev/null)"
fi

if ((run_bench)) || [[ -n $sweep ]]; then
  python3 -I "$bench_dir/compare.py" "$OUT" | tee "$OUT/summary.txt"
fi
if ((agent)); then
  grep -h '^AGENT ' "$OUT"/*.agent.txt 2>/dev/null | tee "$OUT/agent-summary.txt" || true
fi

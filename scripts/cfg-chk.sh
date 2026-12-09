#!/usr/bin/env bash
# Check a configuration change without building it. Run with --help.
set -euo pipefail

# EPOCHREALTIME needs bash 5.0; empty arrays under set -u need 4.4.
if ((BASH_VERSINFO[0] < 5)); then
  printf 'cfg-chk.sh: needs bash 5 or later, not %s\n' "$BASH_VERSION" >&2
  exit 2
fi

usage() {
  cat <<'EOF'
Usage: scripts/cfg-chk.sh [OPTIONS]

Check a configuration change without building anything: run nixfmt on the
changed Nix files, then evaluate every host and local package the changed
paths can affect. Run it after every Nix change.

What a changed path selects
  Changed paths are the staged, unstaged and untracked changes since HEAD,
  or since --base REF, which adds the commits after REF.
    hosts/<host>/...      that host
    hosts/m75q-*          the M75q hosts: those that import these files
    pkgs/<name>/...       every host, and the package pkgs.local.<name>
    scripts/, .agents/, top-level *.md and dotfiles, hosts/bootstrap.sh,
    hosts/old-midship/    nothing; Nix does not read them
    untracked files       nothing; Nix cannot see them until they are
                          tracked, and a warning names those it would read
    anything else         every host
  Each host is evaluated in its own nix process, down to the derivation of its
  system and of each of its containers. A failure does not stop the others.
  A host directory without a NixOS configuration fails the run.

Packages
  Each selected package is evaluated from legacyPackages in its own nix
  process, down to its derivations, since a package no host uses is checked
  nowhere else. Insecure dependencies are allowed here: the hosts that use a
  package decide that. --full evaluates every local package.

Checks that run only when their inputs change
  Colmena hive        den/colmena.nix, den/schema.nix, den/default.nix,
                      flake.nix or flake.lock: the hive's membership (every
                      host), each node's deployment settings, and that each
                      node deploys the system Den builds. Otherwise, only the
                      deployment settings of the selected hosts
  workarounds report  flake.lock or workarounds.nix: the status of each
                      workaround, from probes evaluated against the locked
                      inputs:
                        ready    the removal condition looks met; try removing it
                        manual   no probe; check the removal condition by hand
                        waiting  the removal condition is not met yet
                      Otherwise, whenever hosts are evaluated, only check that
                      the files the workarounds list exist.
  nix flake check     --full only

Options
  --base REF        compare against REF instead of HEAD
  --host NAME       evaluate NAME instead of the selected hosts; repeatable.
                    The result names the selected hosts it skips
  --full            every host, every local package and every check
  --snapshot FILE   evaluate every host (or only the --host ones) and write
                    the derivation path of each host and container to FILE as
                    JSON; for a structural change, write one before and one
                    after and compare them with diff -u. Host paths are taken
                    without system.configurationRevision, which differs
                    between any two commits
  --workarounds     only the workarounds report
  --dry-run         show what each changed path selects and which checks would
                    run, then stop; evaluates only the list of hosts
  --memory-max SIZE give each Nix process at most SIZE of memory and no swap,
                    such as 4G or 50% (of RAM); none turns the limit off.
                    The default comes from CFG_CHK_MEMORY_MAX, if set
                    and not empty
  --json            print one JSON document on stdout instead of the report
  --color WHEN      auto (default), always or never; NO_COLOR turns off auto
  -h, --help        show this help

Memory
  Each evaluation is one Nix process, and they run one at a time. A large
  host can need several GB, more than a small machine has free. With a
  limit, each process runs in its own systemd scope (systemd-run --user), and
  one that reaches the limit is stopped. Its check shows "not checked", the
  other checks carry on, and the run ends INCOMPLETE: not a pass, and not a
  failure of the configuration. A Nix process killed without a limit counts
  the same way. Each row shows the process's peak memory, a guide for the
  limit to set.

Output
  On a terminal the report has color and live progress. Piped, as agents run
  it, it is plain text: "ok", "FAIL", "warn" and "skip" mark each line, a Nix
  error is cut to its root cause, and the last block gives the result (OK,
  FAILED or INCOMPLETE) and sums up what failed, what was not checked, what
  passed and what did not run. A failed run keeps Nix's full logs and names
  their directory. With --json, the report goes to stderr if that is a
  terminal.

Exit status: 0 when every check passed (warnings do not fail a run), 1 when
one failed, 2 for a usage error or when the script cannot run, 3 when none
failed but some were not checked (INCOMPLETE), and 128 plus the signal number
when interrupted (130 for Ctrl-C). Nothing is built, staged or activated.
Nix sees only files Git tracks: run git add --intent-to-add on a new file
before Nix can import it. flake.lock must lock every input flake.nix declares;
a run never writes it.
Requires bash 5, git, nix, jq, awk and coreutils. nixfmt comes from the locked
nixpkgs, or from PATH if that cannot be built. --memory-max also needs
systemd-run (systemd 254 or later) and a systemd user session.
EOF
}

usage_error() {
  printf 'cfg-chk.sh: %s (see --help)\n' "$1" >&2
  exit 2
}

# --- Options ------------------------------------------------------------------

base_ref=HEAD full=0 snapshot="" dry_run=0 workarounds_only=0 json=0 color_when=auto
memory_max=${CFG_CHK_MEMORY_MAX:-} memory_from="CFG_CHK_MEMORY_MAX=${CFG_CHK_MEMORY_MAX:-}"
requested=()
scoping=0 # set by the options that --workarounds cannot be combined with
while (($#)); do
  case $1 in
    -h | --help)
      usage
      exit 0
      ;;
    --*=*)
      case ${1%%=*} in
        --base | --host | --snapshot | --color | --memory-max) set -- "${1%%=*}" "${1#*=}" "${@:2}" ;;
        --full | --dry-run | --workarounds | --json | --help) usage_error "${1%%=*} takes no value" ;;
        *) usage_error "unknown option: ${1%%=*}" ;;
      esac
      ;;
    --base | --host | --snapshot | --color | --memory-max)
      if (($# < 2)) || [[ -z $2 ]]; then usage_error "$1 needs a value"; fi
      case $1 in
        --base) base_ref=$2 scoping=1 ;;
        --host) requested+=("$2") scoping=1 ;;
        --snapshot) snapshot=$2 scoping=1 ;;
        --color) color_when=$2 ;;
        --memory-max) memory_max=$2 memory_from="--memory-max $2" ;;
      esac
      shift 2
      ;;
    --full)
      full=1 scoping=1
      shift
      ;;
    --dry-run)
      dry_run=1 scoping=1
      shift
      ;;
    --workarounds)
      workarounds_only=1
      shift
      ;;
    --json)
      json=1
      shift
      ;;
    -*) usage_error "unknown option: $1" ;;
    *) usage_error "unexpected argument: $1; for a base ref, use --base $1" ;;
  esac
done
case $color_when in
  auto | always | never) ;;
  *) usage_error "--color takes auto, always or never" ;;
esac
if ((workarounds_only && scoping)); then
  usage_error "--workarounds combines only with --json, --color and --memory-max"
fi
if [[ -n $snapshot ]]; then
  snapshot=$(realpath -m -- "$snapshot")
  if [[ -d $snapshot ]]; then usage_error "--snapshot: $snapshot is a directory"; fi
  snapshot_dir=$(dirname -- "$snapshot")
  if [[ ! -d $snapshot_dir || ! -w $snapshot_dir ]]; then
    usage_error "--snapshot: cannot write to $snapshot_dir"
  fi
fi
if [[ $memory_max == none ]]; then memory_max=""; fi
tools=(git nix jq awk)
if [[ -n $memory_max ]]; then tools+=(systemd-run); fi
for tool in "${tools[@]}"; do
  if ! command -v "$tool" >/dev/null; then
    printf 'cfg-chk.sh: %s is not on PATH\n' "$tool" >&2
    exit 2
  fi
done

# The memory limit: the command that puts a Nix process in its own scope, and
# the limit in KiB as the kernel applies it. A trial scope reads its own
# memory.max back, which shows that systemd accepts SIZE and that the user
# manager controls memory; without that, systemd would ignore the limit.
# systemd-run would otherwise replace each ${...} in the Nix expressions it
# passes on with an environment variable, an empty one.
cap=() memory_max_kb=0
if [[ -n $memory_max ]]; then
  cap=(systemd-run --user --scope --quiet --collect --expand-environment=no
    -p "MemoryMax=$memory_max" -p MemorySwapMax=0 --)
  trial=0
  # shellcheck disable=SC2016 # awk variables, not shell ones
  applied=$("${cap[@]}" awk -F: '
    $1 == "0" { path = $3 }
    END {
      file = "/sys/fs/cgroup" path "/memory.max"
      if ((getline value < file) > 0) print value; else exit 1
    }' /proc/self/cgroup 2>&1) || trial=$?
  if ((trial)); then
    if ((trial == 137)); then
      applied="too small: a process cannot even start within it"
    elif [[ -z $applied ]]; then
      applied="the systemd user manager does not control memory here, so it would ignore the limit"
    fi
    printf 'cfg-chk.sh: %s: %s\n' "$memory_from" "$applied" >&2
    exit 2
  fi
  case $applied in
    max) cap=() ;; # infinity: no limit
    "" | *[!0-9]*)
      printf 'cfg-chk.sh: %s: unexpected memory.max: %s\n' "$memory_from" "$applied" >&2
      exit 2
      ;;
    *) memory_max_kb=$((applied / 1024)) ;;
  esac
fi

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd -- "$repo"
repo_physical=$(pwd -P)
base_commit=$(git rev-parse --verify --quiet "${base_ref}^{commit}") ||
  usage_error "not a commit: $base_ref"
base_short=$(git rev-parse --short "$base_commit")
base_label=$base_ref
if [[ $base_ref != "$base_short" && $base_ref != "$base_commit" ]]; then
  base_label+=" ($base_short)"
fi

# --- Output -------------------------------------------------------------------

# The report goes to fd 3: stdout, or with --json stderr if that is a terminal.
if ((json)); then
  if [[ -t 2 ]]; then
    exec 3>&2
    tty=1
  else
    exec 3>/dev/null
    tty=0
  fi
else
  exec 3>&1
  if [[ -t 1 ]]; then tty=1; else tty=0; fi
fi
pretty=$tty
if [[ $color_when == always ]]; then pretty=1; fi
color=0
if [[ $color_when == always ]] ||
  { ((pretty)) && [[ $color_when == auto && -z ${NO_COLOR:-} ]]; }; then
  color=1
fi
c_reset="" c_bold="" c_dim="" c_red="" c_green="" c_yellow=""
if ((color)); then
  c_reset=$'\e[0m' c_bold=$'\e[1m' c_dim=$'\e[2m'
  c_red=$'\e[31m' c_green=$'\e[32m' c_yellow=$'\e[33m'
fi
declare -A mark
if ((pretty)); then
  mark=([ok]="${c_green}✓${c_reset}" [fail]="${c_red}✗${c_reset}" [warn]="${c_yellow}!${c_reset}"
    [skip]="${c_dim}–${c_reset}" [run]="${c_green}▸${c_reset}")
else
  mark=([ok]="ok  " [fail]="FAIL" [warn]="warn" [skip]="skip" [run]="run ")
fi
spinner=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)

say() { printf '%s\n' "$1" >&3; }

# A section heading: TITLE and an optional DETAIL.
section() {
  say ""
  if ((pretty)); then
    say "${c_bold}$1${c_reset}${2:+  ${c_dim}$2${c_reset}}"
  else
    say "== $1${2:+: $2}"
  fi
}

# One result line: STATUS (ok, fail, warn, skip or run), NAME padded to
# $width, then, each optional: a duration in milliseconds, INFO, and a peak
# memory in KiB, which shows before INFO. A peak of 0 means unknown.
width=0
row() {
  local status=$1 name=$2 ms=${3:-} info=${4:-} kb=${5:-} text
  if [[ $kb == 0 ]]; then kb=""; fi
  if ((pretty)); then text="  ${mark[$status]} "; else text="  ${mark[$status]}  "; fi
  if [[ -n $ms || -n $info || -n $kb ]]; then
    text+=$(printf '%-*s' "$width" "$name")
  else
    text+=$name
  fi
  if [[ -n $ms ]] && ((width)); then
    text+=$(printf '  %s%5s%s' "$c_dim" "$(dur "$ms")" "$c_reset")
  elif [[ -n $ms ]]; then
    text+="  ${c_dim}$(dur "$ms")${c_reset}"
  fi
  if [[ -n $kb ]] && ((width)); then
    text+=$(printf '  %speak %5s%s' "$c_dim" "$(mem "$kb")" "$c_reset")
  elif [[ -n $kb ]]; then
    text+="  ${c_dim}peak $(mem "$kb")${c_reset}"
  fi
  if [[ -n $info && $status == fail ]]; then
    text+="  $info"
  elif [[ -n $info ]]; then
    text+="  ${c_dim}${info}${c_reset}"
  fi
  say "$text"
}

# Lines under the last row, such as a Nix error.
detail() {
  local line
  for line in "$@"; do
    if ((pretty)); then
      say "    ${c_dim}│${c_reset} $line"
    else
      say "        $line"
    fi
  done
}

# Sets $width to the length of the longest argument.
fit() {
  local s
  width=0
  for s in "$@"; do
    if ((${#s} > width)); then width=${#s}; fi
  done
}

# "1 file", "2 files"; a third argument gives an irregular plural.
plural() {
  if (($1 == 1)); then
    printf '1 %s' "$2"
  else
    printf '%s %s' "$1" "${3:-${2}s}"
  fi
}

# Milliseconds since the epoch.
now_ms() {
  local us=${EPOCHREALTIME//[!0-9]/}
  printf '%s' $((us / 1000))
}
start_ms=$(now_ms)

# A duration in milliseconds: "0.4s" below ten seconds, "41s" from there on.
dur() {
  local tenths=$((($1 + 50) / 100))
  if ((tenths < 100)); then
    printf '%d.%ds' $((tenths / 10)) $((tenths % 10))
  else
    printf '%ds' $((($1 + 500) / 1000))
  fi
}

# A duration in milliseconds as JSON seconds, such as 4.213.
json_secs() { printf '%d.%03d' $(($1 / 1000)) $(($1 % 1000)); }

# An amount of memory in KiB: "850M" below 1 GiB, "1.4G" from there on.
mem() {
  local mib=$((($1 + 512) / 1024)) tenths
  if ((mib < 1024)); then
    printf '%dM' "$mib"
  else
    tenths=$((($1 * 10 + 524288) / 1048576))
    printf '%d.%dG' $((tenths / 10)) $((tenths % 10))
  fi
}

# An amount of memory in KiB as whole MiB, for JSON; null when unknown (0).
mib() { if (($1)); then printf '%d' $((($1 + 512) / 1024)); else printf null; fi; }

# "a", "a and b", "a, b and c".
join_and() {
  local out="" i
  for ((i = 1; i <= $#; i++)); do
    if ((i == 1)); then
      out=${!i}
    elif ((i == $#)); then
      out+=" and ${!i}"
    else
      out+=", ${!i}"
    fi
  done
  printf '%s' "$out"
}

to_json_array() { if (($#)); then printf '%s\n' "$@" | jq -R . | jq -sc .; else echo '[]'; fi; }

# --- Run state ----------------------------------------------------------------

scratch=$(mktemp -d "${TMPDIR:-/tmp}/cfg-chk.XXXXXX")
mkdir "$scratch/logs" "$scratch/out" "$scratch/records"
records=$scratch/records
touch "$records"/{changes,checks,items,warnings,problems}.jsonl
keep_logs=0 child="" mid_line=0
# The hosts this run evaluates, and those the changed paths select that
# --host leaves out.
eval_hosts=() hosts_skipped=()

# shellcheck disable=SC2329 # runs from the EXIT trap
cleanup() {
  if [[ -n $child ]]; then
    kill "$child" 2>/dev/null || true
    wait "$child" 2>/dev/null || true
  fi
  if ((mid_line)); then printf '\r\e[K' >&3; fi
  if ((!keep_logs)); then rm -rf -- "$scratch"; fi
}
# Exits with STATUS, 128 plus the signal number. Logs that a row has already
# named are kept.
# shellcheck disable=SC2329 # runs from the INT, TERM and HUP traps
interrupted() {
  if ((mid_line)); then
    printf '\r\e[K' >&3
    mid_line=0
  fi
  if ((keep_logs)); then
    printf 'cfg-chk.sh: interrupted; logs: %s\n' "$scratch" >&2
  else
    printf 'cfg-chk.sh: interrupted\n' >&2
  fi
  exit "$1"
}
trap cleanup EXIT
trap 'interrupted 129' HUP
trap 'interrupted 130' INT
trap 'interrupted 143' TERM

# Stops the run when it cannot go on, such as when git fails.
die() {
  if ((mid_line)); then printf '\r\e[K' >&3; fi
  printf 'cfg-chk.sh: %s\n' "$1" >&2
  exit 2
}

# Nix processes die with this script, even when it is killed (SIGKILL).
child_prefix=()
if command -v setpriv >/dev/null; then child_prefix=(setpriv --pdeathsig KILL --); fi

# --no-update-lock-file fails when flake.lock lacks an input flake.nix
# declares, where --no-write-lock-file would lock it in memory and pass.
nix_cmd=("${cap[@]}" nix)
nix_flags=(--option eval-cache false --option warn-dirty false --no-update-lock-file --show-trace)
nix_eval=("${nix_cmd[@]}" eval "${nix_flags[@]}")

# What happened to a Nix process killed with SIGKILL: with a limit, the kernel
# stopped it there; without one, the out-of-memory killer most likely did.
if ((memory_max_kb)); then
  killed_why="stopped at the $(mem "$memory_max_kb") memory limit"
  killed_hint="raise --memory-max, or check on a machine with more free memory"
else
  killed_why="killed (SIGKILL), probably out of memory"
  killed_hint="check on a machine with more free memory, or set --memory-max"
fi

# Runs the Nix command CMD... (not a shell function, so that Ctrl-C can stop
# it) with stdout to OUT and stderr to LOG. Sets $elapsed in milliseconds,
# $peak_kb to its peak memory in KiB (its VmHWM, sampled every tenth of a
# second) and $killed to 1 if it was killed (SIGKILL), which records it in
# $heaviest if it used the most memory yet. On a terminal, LABEL shows with a
# spinner, the time so far and the peak memory. A failure that printed no
# error gets one in the log, naming its exit status or signal.
elapsed=0 peak_kb=0 killed=0 heaviest_kb=0 heaviest=""
run() {
  local label=$1 out=$2 log=$3 t0=$SECONDS t0_ms i=0 status=0 key value so_far
  t0_ms=$(now_ms)
  shift 3
  peak_kb=0 killed=0
  # Without 3>&-, a Nix process would hold the report's pipe open.
  "${child_prefix[@]}" "$@" >"$out" 2>"$log" 3>&- &
  child=$!
  if ((tty)); then mid_line=1; fi
  while kill -0 "$child" 2>/dev/null; do
    while IFS=$' \t' read -r key value _; do
      if [[ $key == VmHWM: ]] && ((value > peak_kb)); then peak_kb=$value; fi
    done 2>/dev/null <"/proc/$child/status" || true
    if ((tty)); then
      so_far=""
      if ((peak_kb >= 102400)); then so_far="  $(mem "$peak_kb")"; fi
      printf '\r\e[K  %s%s%s %s %s%ds%s%s' "$c_dim" "${spinner[i % 10]}" "$c_reset" \
        "$label" "$c_dim" "$((SECONDS - t0))" "$so_far" "$c_reset" >&3
      i=$((i + 1))
    fi
    sleep 0.1
  done
  if ((tty)); then
    printf '\r\e[K' >&3
    mid_line=0
  fi
  # Without 2>/dev/null, bash reports a killed job on stderr.
  wait "$child" 2>/dev/null || status=$?
  child=""
  elapsed=$(($(now_ms) - t0_ms))
  # Below 16 MiB, the samples saw a wrapper (setpriv, systemd-run) before it
  # started Nix, not Nix itself: the peak is unknown.
  if ((peak_kb < 16384)); then peak_kb=0; fi
  if ((peak_kb > heaviest_kb)); then heaviest_kb=$peak_kb heaviest=$label; fi
  if ((status == 137)); then killed=1; fi
  if ((status)) && ! grep -q 'error:' "$log"; then
    if ((status == 137)); then
      echo "error: nix was $killed_why" >>"$log"
    elif ((status > 128)); then
      echo "error: nix was killed by signal $((status - 128))" >>"$log"
    else
      echo "error: nix exited with status $status and printed no error" >>"$log"
    fi
  fi
  return "$status"
}

# Checks that could not finish because Nix was killed: they make the run
# incomplete, but are not problems with the configuration.
unchecked=()
not_checked() { unchecked+=("$1"); }

# A JSON object from KEY=STRING and KEY:=JSON arguments, on one line.
json_object() {
  local args=() filter="" i=0 kv key
  for kv in "$@"; do
    key=${kv%%=*}
    if [[ $key == *: ]]; then
      args+=(--argjson "v$i" "${kv#*=}")
      key=${key%:}
    else
      args+=(--arg "v$i" "${kv#*=}")
    fi
    filter+="${filter:+, }\"$key\": \$v$i"
    i=$((i + 1))
  done
  jq -nc "${args[@]}" "{$filter}"
}

# Records for --json, one JSON value per line.
record_change() { # PATH CHANGE AFFECTS HOSTS_JSON
  json_object "path=$1" "change=$2" "affects=$3" "hosts:=$4" >>"$records/changes.jsonl"
}
record_check() { # NAME STATUS SUMMARY [KEY=STRING | KEY:=JSON]...
  json_object "name=$1" "status=$2" "summary=$3" "${@:4}" >>"$records/checks.jsonl"
}
record_item() { # CHECK NAME STATUS [KEY=STRING | KEY:=JSON]...
  json_object "check=$1" "name=$2" "status=$3" "${@:4}" >>"$records/items.jsonl"
}

# The closing summary: a STATUS and TEXT per line.
summary_status=() summary_text=()
summarize() {
  summary_status+=("$1")
  summary_text+=("$2")
}
problems=0
problem() {
  problems=$((problems + 1))
  summarize fail "$1"
  jq -nc --arg p "$1" '$p' >>"$records/problems.jsonl"
}

# A problem that several hosts or nodes can share is collected with
# group_add PROBLEM NAME, then reported once by flush_groups with every NAME.
declare -A group_names=()
group_keys=()
group_add() {
  if [[ -z ${group_names[$1]+set} ]]; then
    group_keys+=("$1")
    group_names[$1]=""
  fi
  group_names[$1]+="${group_names[$1]:+ }$2"
}

# Reports each collected problem: "hosts" and "packages" as "NAMES do not
# evaluate: ...", "colmena" as "Colmena hive, NAMES: ...". TOTAL is how many
# were checked, so that a problem every one of them shares reads "all TOTAL".
flush_groups() { # hosts|packages|colmena TOTAL
  local key names=() who noun
  case $1 in
    hosts) noun="selected hosts" ;;
    packages) noun="selected packages" ;;
    *) noun="nodes" ;;
  esac
  for key in "${group_keys[@]}"; do
    read -ra names <<<"${group_names[$key]}"
    if ((${#names[@]} == 2 && $2 == 2)); then
      who="both $noun"
    elif ((${#names[@]} > 2 && ${#names[@]} == $2)); then
      who="all $2 $noun"
    elif [[ $1 == packages ]]; then
      who=$(join_and "${names[@]/#/pkgs.local.}")
    else
      who=$(join_and "${names[@]}")
    fi
    if [[ $1 == colmena ]]; then
      problem "Colmena hive, $who: $key"
    elif ((${#names[@]} == 1)); then
      problem "$who does not evaluate: $key"
    else
      problem "$who do not evaluate: $key"
    fi
  done
  group_keys=()
  group_names=()
}

# The first host, package or node that failed with each root error, word for
# word, so that the others can refer to it instead of repeating it.
declare -A first_with_error=()

# Shows a failed evaluation's error under its row, or a reference to the
# first one with the same root error.
show_eval_error() { # NAME LOG
  local root
  root=$(root_error "$2")
  if [[ -n ${first_with_error[$root]:-} ]]; then
    detail "same error as ${first_with_error[$root]}" "log: $2"
    keep_logs=1
  else
    first_with_error[$root]=$1
    show_error "$2"
  fi
}

# --- Nix logs -----------------------------------------------------------------

# Shared awk functions: rel() makes paths in this repository relative to it;
# undent() drops at most N spaces of the indentation Nix puts before
# continuation lines, which is 7 in an error.
nix_text_awk='
  function rel(s,   i, r) {
    for (r = 1; r <= 2; r++)
      while ((i = index(s, root[r])) > 0)
        s = substr(s, 1, i - 1) substr(s, i + length(root[r]))
    return s
  }
  function undent(s, max,   n) {
    n = 0
    while (n < max && substr(s, 1, 1) == " ") { s = substr(s, 2); n++ }
    return s
  }
  function dedent(s) { return undent(s, 7) }
  BEGIN { root[1] = a "/"; root[2] = b "/" }
'

# The root cause of a failed Nix command: its log from the last "error:" line
# on, or its last 15 lines if it has none. Nix prints the root cause last,
# after the "… while evaluating" frames that lead to it.
root_error() {
  awk -v a="$repo" -v b="$repo_physical" "$nix_text_awk"'
    { line[NR] = $0 }
    /^ *error:/ { start = NR }
    END {
      if (!start) start = NR > 15 ? NR - 14 : 1
      last = NR
      while (last > start && line[last] ~ /^[ \t]*$/) last--
      for (i = start; i <= last; i++) print rel(dedent(line[i]))
    }' "$1"
}

# The root error in one line, at most 200 characters: its first line without
# "error:", or the line after a bare "error:", as in NixOS's "Failed
# assertions:". A line that ends in a lead-in, such as "Definition values:"
# or "Failed assertions:", gets its first item, which names where the value
# comes from; without one, a trailing lead-in is dropped.
error_line() {
  local lines=() first j=0
  mapfile -t lines < <(root_error "$1")
  first=${lines[0]:-}
  first=${first#error:}
  first=${first#"${first%%[![:space:]]*}"}
  while [[ -z $first ]] && ((j + 1 < ${#lines[@]})); do
    j=$((j + 1))
    first=${lines[j]}
  done
  if [[ $first == *: && ${lines[j + 1]:-} == "- "* ]]; then
    first+=" ${lines[j + 1]}"
  elif [[ $first == *". "*: ]]; then
    first=${first%. *}.
  fi
  first=${first:-no error message}
  if ((${#first} > 200)); then first="${first:0:199}…"; fi
  printf '%s' "$first"
}

# Shows a failed command's root error under its row, and keeps the logs.
show_error() {
  local lines=()
  mapfile -t lines < <(root_error "$1")
  if ((${#lines[@]} > 25)); then
    detail "${lines[@]:0:25}" "… $((${#lines[@]} - 25)) more lines in the log"
  else
    detail "${lines[@]}"
  fi
  detail "log: $1"
  keep_logs=1
}

# Warnings Nix prints that this flake expects: its extra outputs.
expected_warning='^warning: unknown flake output .(colmenaHive|workarounds).$'

# Records each warning in a Nix LOG with its SOURCE: "evaluation warning:",
# "trace: warning:" and "warning:" lines, with their continuations: lines that
# start with a space, which Nix indents by the width of the prefix, or with
# "•", as in the list of lock file changes.
collect_warnings() { # LOG SOURCE
  local w
  while IFS= read -r -d $'\036' w; do
    jq -nc --arg message "$w" --arg source "$2" '{$message, $source}' >>"$records/warnings.jsonl"
  done < <(awk -v a="$repo" -v b="$repo_physical" -v expected="$expected_warning" "$nix_text_awk"'
    function flush() { if (w != "" && w !~ expected) printf "%s\036", rel(w); w = "" }
    match($0, /^(evaluation warning|trace: warning|warning):( |$)/) {
      flush(); w = $0; indent = RLENGTH; next
    }
    w != "" && /^( |•)/ { w = w "\n" undent($0, indent); next }
    { flush() }
    END { flush() }' "$1")
}

# --- Changed paths ------------------------------------------------------------

# Host directories that are kept but not imported: Nix does not read them.
archived_hosts=(old-midship)

# The M75q hosts, in attribute-name order: the hosts that import the shared
# files hosts/m75q-*. A change to those files selects them, and the Colmena
# hive should tag exactly them "m75q".
mapfile -t m75q_hosts < <(
  git grep -lE 'm75q-(hardware|disko)-common\.nix' -- hosts/ |
    awk -F/ 'NF > 2 { print $2 }' | LC_ALL=C sort -u
)
colmena_inputs=(den/colmena.nix den/schema.nix den/default.nix flake.nix flake.lock)
report_inputs=(flake.lock workarounds.nix)

declare -A change=()
while IFS= read -r -d '' status && IFS= read -r -d '' path; do
  case $status in
    A) change[$path]=added ;;
    D) change[$path]=deleted ;;
    *) change[$path]=modified ;;
  esac
done < <(git diff --name-status --no-renames -z "$base_commit" --)
wait "$!" || die "git diff against $base_label failed"
while IFS= read -r -d '' path; do
  change[$path]=untracked
done < <(git ls-files --others --exclude-standard -z)
wait "$!" || die "git ls-files failed"
changed=()
if ((${#change[@]})); then
  mapfile -d '' -t changed < <(printf '%s\0' "${!change[@]}" | LC_ALL=C sort -z)
fi

# Prints those of the given paths that changed.
changed_among() {
  local path
  for path in "$@"; do
    if [[ -n ${change[$path]:-} ]]; then printf '%s\n' "$path"; fi
  done
}

is_archived() {
  local a
  for a in "${archived_hosts[@]}"; do
    if [[ $a == "$1" ]]; then return 0; fi
  done
  return 1
}

# What a changed path can affect: none, all, m75q, "host NAME" or "package
# NAME", which is every host and pkgs.local.NAME. Host directories configure
# only their own host (AGENTS.md, Conventions). Top-level dotfiles, such as
# .gitignore and .sops.yaml, configure tools, not Nix.
scope_of() {
  local rest
  case $1 in
    scripts/* | .agents/* | hosts/bootstrap.sh) echo none ;;
    hosts/m75q-*) echo m75q ;;
    hosts/*/*)
      rest=${1#hosts/}
      if is_archived "${rest%%/*}"; then echo none; else echo "host ${rest%%/*}"; fi
      ;;
    pkgs/*/*)
      rest=${1#pkgs/}
      echo "package ${rest%%/*}"
      ;;
    pkgs/*.nix)
      rest=${1#pkgs/}
      echo "package ${rest%.nix}"
      ;;
    */*) echo all ;;
    *.md | .*) echo none ;;
    *) echo all ;;
  esac
}

# scopes holds what each changed path would select; selects, what it selects
# in this run. Nix cannot see an untracked file, so it changes nothing that Nix
# evaluates until it is tracked.
scopes=() selects=()
need_hosts=0
if ((full || ${#requested[@]})) || [[ -n $snapshot ]]; then need_hosts=1; fi
for path in "${changed[@]}"; do
  scope=$(scope_of "$path")
  scopes+=("$scope")
  if [[ ${change[$path]} == untracked ]]; then scope=none; fi
  selects+=("$scope")
  if [[ $scope != none ]]; then need_hosts=1; fi
done

# --- Header -------------------------------------------------------------------

limit_note=""
if ((memory_max_kb)); then limit_note="memory limit $(mem "$memory_max_kb") per Nix process"; fi
if ((pretty)); then
  say "${c_bold}cfg-chk${c_reset}  ${c_dim}${repo} · against ${base_label}${limit_note:+ · $limit_note}${c_reset}"
else
  say "cfg-chk: ${repo} against ${base_label}${limit_note:+, $limit_note}"
fi

# --- Workarounds --------------------------------------------------------------

# Checks that every file workarounds.nix lists exists. With "report", also
# shows each entry's status, which evaluates its probe against the locked inputs.
check_workarounds() {
  local mode=$1 out=$scratch/out/workarounds.json log=$scratch/logs/workarounds.log
  local apply=() names=() name file missing=0 count status when entry
  if [[ $mode == files ]]; then
    section "Workaround files" "the files workarounds.nix lists"
    apply=(--apply 'builtins.mapAttrs (_: w: { inherit (w) files; })')
  else
    section "Workarounds" "workarounds.nix, probed against the locked inputs"
  fi
  if ! run "evaluating workarounds.nix" "$out" "$log" "${nix_eval[@]}" --json .#workarounds "${apply[@]}"; then
    collect_warnings "$log" workarounds.nix
    width=0
    if ((killed)); then
      row warn workarounds.nix "$elapsed" "not checked: $killed_why" "$peak_kb"
      not_checked workarounds.nix
      record_check workarounds incomplete "not checked: $killed_why" "seconds:=$(json_secs "$elapsed")" \
        "peak_memory_mib:=$(mib "$peak_kb")"
      return 0
    fi
    row fail workarounds.nix "$elapsed" "" "$peak_kb"
    show_error "$log"
    problem "workarounds.nix does not evaluate: $(error_line "$log")"
    record_check workarounds failed "workarounds.nix does not evaluate" \
      "seconds:=$(json_secs "$elapsed")" "peak_memory_mib:=$(mib "$peak_kb")"
    return 0
  fi
  collect_warnings "$log" workarounds.nix
  local eval_ms=$elapsed eval_kb=$peak_kb
  count=$(jq length "$out")
  mapfile -t names < <(jq -r 'keys[]' "$out")
  fit "${names[@]}"

  while IFS=$'\t' read -r name file; do
    if [[ ! -e $file ]]; then
      missing=$((missing + 1))
      row fail "$name" "" "lists a missing file: $file"
      record_item workarounds "$name" failed "missing=$file"
      problem "workaround $name lists a missing file: $file"
    fi
  done < <(jq -r 'to_entries[] | .key as $name | .value.files[] | [$name, .] | @tsv' "$out")

  if [[ $mode == files ]]; then
    if ((missing == 0)); then
      width=0
      row ok "$(plural "$count" workaround)" "$eval_ms" "every listed file exists" "$eval_kb"
      summarize ok "workaround files: every file the $(plural "$count" workaround) list exists"
      record_check workarounds ok "every listed file exists" \
        "seconds:=$(json_secs "$eval_ms")" "peak_memory_mib:=$(mib "$eval_kb")"
    else
      record_check workarounds failed "$(plural "$missing" "missing file")" \
        "seconds:=$(json_secs "$eval_ms")" "peak_memory_mib:=$(mib "$eval_kb")"
    fi
    return 0
  fi

  local ready=() n_manual=0 n_waiting=0
  while IFS=$'\t' read -r status name when; do
    case $status in
      ready)
        ready+=("$name")
        entry="${c_yellow}${c_bold}ready  ${c_reset}  $(printf '%-*s' "$width" "$name")  ${c_dim}${when}${c_reset}"
        ;;
      manual)
        n_manual=$((n_manual + 1))
        entry="manual   $(printf '%-*s' "$width" "$name")  ${c_dim}${when}${c_reset}"
        ;;
      *)
        n_waiting=$((n_waiting + 1))
        entry="${c_dim}waiting  $(printf '%-*s' "$width" "$name")  ${when}${c_reset}"
        ;;
    esac
    say "  $entry"
    record_item workarounds "$name" "$status" "removeWhen=$when"
  done < <(jq -r '
    to_entries
    | map(.status = (if .value.ready == true then "ready"
        elif .value.ready == false then "waiting" else "manual" end))
    | sort_by([{ ready: 0, manual: 1, waiting: 2 }[.status], .key])[]
    | [.status, .key, .value.removeWhen] | @tsv' "$out")

  if ((${#ready[@]})); then
    summarize warn "$(plural "${#ready[@]}" "workaround looks" "workarounds look") ready to retry: $(join_and "${ready[@]}")"
  fi
  if ((missing == 0)); then
    summarize ok "workarounds report: ${#ready[@]} ready, $n_manual manual, $n_waiting waiting"
    record_check workarounds ok "${#ready[@]} ready, $n_manual manual, $n_waiting waiting" \
      "seconds:=$(json_secs "$eval_ms")" "peak_memory_mib:=$(mib "$eval_kb")"
  else
    record_check workarounds failed "$(plural "$missing" "missing file")" \
      "seconds:=$(json_secs "$eval_ms")" "peak_memory_mib:=$(mib "$eval_kb")"
  fi
}

# --- Closing summary and JSON -------------------------------------------------

# Shows each warning Nix printed once, with every source that printed it.
show_warnings() {
  local groups=() rec sources message lines=()
  mapfile -d $'\036' -t groups < <(jq -rsj '
    group_by(.message)[]
    | "\(map(.source) | unique | join(", "))\u001f\(.[0].message)\u001e"' "$records/warnings.jsonl")
  if ((${#groups[@]})); then
    section "Warnings" "$(plural "${#groups[@]}" warning) from Nix"
    width=0
    for rec in "${groups[@]}"; do
      sources=${rec%%$'\037'*}
      message=${rec#*$'\037'}
      mapfile -t lines <<<"$message"
      row warn "${lines[0]}"
      if ((${#lines[@]} > 1)); then detail "${lines[@]:1}"; fi
      detail "from $sources"
    done
    summarize warn "$(plural "${#groups[@]}" "Nix warning"), shown above"
  fi
}

# With --json, prints the one JSON document. RESULT is ok, failed,
# incomplete or, for a dry run that could list its hosts, planned.
emit_json() { # RESULT MILLISECONDS LOGS_DIR
  if ((!json)); then return 0; fi
  local memory_max_json=null peak_json=null
  if ((memory_max_kb)); then memory_max_json=$(mib "$memory_max_kb"); fi
  if ((heaviest_kb)); then peak_json=$(mib "$heaviest_kb"); fi
  jq -n \
    --arg result "$1" --argjson dry_run "$dry_run" \
    --arg base "$base_ref" --arg base_commit "$base_commit" \
    --argjson seconds "$(json_secs "$2")" --arg logs "$3" \
    --argjson memory_max "$memory_max_json" \
    --argjson peak "$peak_json" --arg heaviest "$heaviest" \
    --argjson hosts "$(to_json_array "${eval_hosts[@]}")" \
    --argjson not_evaluated "$(to_json_array "${hosts_skipped[@]}")" \
    --argjson not_checked "$(to_json_array "${unchecked[@]}")" \
    --slurpfile changes "$records/changes.jsonl" \
    --slurpfile checks "$records/checks.jsonl" \
    --slurpfile items "$records/items.jsonl" \
    --slurpfile warnings "$records/warnings.jsonl" \
    --slurpfile problems "$records/problems.jsonl" '
    {
      ok: ($result == "ok"),
      result: $result,
      dry_run: ($dry_run == 1),
      base: $base,
      base_commit: $base_commit,
      seconds: $seconds,
      memory_max_mib: $memory_max,
      peak_memory: (if $peak == null then null else {mib: $peak, by: $heaviest} end),
      hosts: $hosts,
      hosts_not_evaluated: $not_evaluated,
      problems: $problems,
      not_checked: $not_checked,
      warnings: ($warnings | group_by(.message)
        | map({message: .[0].message, sources: (map(.source) | unique)})),
      checks: [$checks[] | .name as $n
        | . + {items: [$items[] | select(.check == $n) | del(.check)]}],
      changes: $changes,
      logs: (if $logs == "" then null else $logs end)
    }'
}

finish() {
  local status i logs_dir="" total_ms result facts=()
  total_ms=$(($(now_ms) - start_ms))
  if ((${#unchecked[@]})); then
    summarize warn "not checked, $killed_why: $(join_and "${unchecked[@]}"); $killed_hint"
  fi
  if ((${#hosts_skipped[@]})); then
    summarize skip "hosts not evaluated, outside --host, that the changes select: $(join_and "${hosts_skipped[@]}")"
  fi
  show_warnings

  # The result, then its counts, time and the Nix process that used the most
  # memory, with its peak.
  if ((problems)); then
    result=failed
    facts+=("$(plural "$problems" problem)")
  elif ((${#unchecked[@]})); then
    result=incomplete
  else
    result=ok
  fi
  if ((${#unchecked[@]})); then facts+=("${#unchecked[@]} not checked"); fi
  if ((${#hosts_skipped[@]})); then
    facts+=("$(plural "${#hosts_skipped[@]}" "selected host") not evaluated (--host)")
  fi
  facts+=("$(dur "$total_ms")")
  if ((heaviest_kb)); then facts+=("heaviest: $heaviest at $(mem "$heaviest_kb")"); fi
  local sep=", " fact text=""
  if ((pretty)); then sep=" · "; fi
  for fact in "${facts[@]}"; do text+="${text:+$sep}$fact"; done
  say ""
  if ((pretty)); then
    case $result in
      failed) say "${c_red}${c_bold}✗ Failed${c_reset}  ${c_dim}${text}${c_reset}" ;;
      incomplete) say "${c_yellow}${c_bold}! Incomplete${c_reset}  ${c_dim}${text}${c_reset}" ;;
      *) say "${c_green}${c_bold}✓ Passed${c_reset}  ${c_dim}${text}${c_reset}" ;;
    esac
  else
    case $result in
      failed) status=FAILED ;;
      incomplete) status=INCOMPLETE ;;
      *) status=OK ;;
    esac
    say "== Result: $status, $text"
  fi
  width=0
  for status in fail warn ok skip; do
    for i in "${!summary_status[@]}"; do
      if [[ ${summary_status[i]} == "$status" ]]; then row "$status" "${summary_text[i]}"; fi
    done
  done
  if ((keep_logs)); then
    logs_dir=$scratch
    say "Logs: $logs_dir"
  fi

  emit_json "$result" "$total_ms" "$logs_dir"
  case $result in
    failed) exit 1 ;;
    incomplete) exit 3 ;;
  esac
  exit 0
}

if ((workarounds_only)); then
  check_workarounds report
  finish
fi

# --- Hosts --------------------------------------------------------------------

# Lists the hosts. If the flake cannot list them, carry on with what needs no
# evaluation, such as nixfmt, which also pinpoints syntax errors.
all_hosts=() hosts_listed=0 hosts_ms=0 hosts_kb=0 hosts_killed=0
hosts_out=$scratch/out/hosts.json hosts_log=$scratch/logs/hosts.log
if ((need_hosts)); then
  if run "listing hosts" "$hosts_out" "$hosts_log" \
    "${nix_eval[@]}" --json .#nixosConfigurations --apply builtins.attrNames; then
    mapfile -t all_hosts < <(jq -r '.[]' "$hosts_out")
    if ! wait "$!"; then
      echo "error: the host list is not a JSON list of names" >>"$hosts_log"
    elif ((${#all_hosts[@]} == 0)); then
      echo "error: the flake defines no NixOS configurations" >>"$hosts_log"
    else
      hosts_listed=1
    fi
  fi
  hosts_ms=$elapsed hosts_kb=$peak_kb hosts_killed=$killed
  collect_warnings "$hosts_log" "the flake"
fi

# Whether NAME is a host; without the host list, every host directory counts.
is_host() {
  local h
  if ((!hosts_listed)); then return 0; fi
  for h in "${all_hosts[@]}"; do
    if [[ $h == "$1" ]]; then return 0; fi
  done
  return 1
}

declare -A picked=() package_seen=()
pick_all=0
labels=() packages=()
all_hosts_json=$(to_json_array "${all_hosts[@]}")
m75q_hosts_json=$(to_json_array "${m75q_hosts[@]}")
for i in "${!changed[@]}"; do
  read -r kind name <<<"${selects[i]}"
  case $kind in
    none)
      label="nothing"
      hosts_json='[]'
      ;;
    all)
      pick_all=1
      label="every host"
      hosts_json=$all_hosts_json
      ;;
    package)
      pick_all=1
      hosts_json=$all_hosts_json
      if [[ -e pkgs/$name || -e pkgs/$name.nix ]]; then
        label="every host and pkgs.local.$name"
        if [[ -z ${package_seen[$name]:-} ]]; then
          packages+=("$name")
          package_seen[$name]=1
        fi
      else
        label="every host (pkgs.local.$name is gone)"
      fi
      ;;
    m75q)
      if ((${#m75q_hosts[@]})); then
        for h in "${m75q_hosts[@]}"; do picked[$h]=1; done
        label="the M75q hosts"
        hosts_json=$m75q_hosts_json
      else
        pick_all=1
        label="every host (no host imports hosts/m75q-*)"
        hosts_json=$all_hosts_json
      fi
      ;;
    host)
      if is_host "$name"; then
        picked[$name]=1
        label=$name
        hosts_json=$(to_json_array "$name")
      else
        pick_all=1
        label="every host ($name is not a host)"
        hosts_json=$all_hosts_json
      fi
      ;;
  esac
  labels+=("$label")
  record_change "${changed[i]}" "${change[${changed[i]}]}" "$label" "$hosts_json"
done

if ((hosts_listed)); then
  for h in "${requested[@]}"; do
    is_host "$h" || usage_error "unknown host: $h (hosts: ${all_hosts[*]})"
  done
fi

eval_hosts=()
if ((${#requested[@]})); then
  declare -A seen=()
  for h in "${requested[@]}"; do
    if [[ -z ${seen[$h]:-} ]]; then
      eval_hosts+=("$h")
      seen[$h]=1
    fi
  done
  selected_by="--host"
elif ((full)); then
  eval_hosts=("${all_hosts[@]}")
  selected_by="--full"
elif [[ -n $snapshot ]]; then
  eval_hosts=("${all_hosts[@]}")
  selected_by="--snapshot"
elif ((pick_all)); then
  eval_hosts=("${all_hosts[@]}")
  selected_by="the changed paths"
else
  for h in "${all_hosts[@]}"; do
    if [[ -n ${picked[$h]:-} ]]; then eval_hosts+=("$h"); fi
  done
  selected_by="the changed paths"
fi

# With --host, the hosts the changed paths select that it leaves out.
if ((${#requested[@]})); then
  for h in "${all_hosts[@]}"; do
    if ((pick_all)) || [[ -n ${picked[$h]:-} ]]; then
      if [[ -z ${seen[$h]:-} ]]; then hosts_skipped+=("$h"); fi
    fi
  done
fi

# Host directories without a NixOS configuration: a host that drops out of
# the flake would otherwise go unnoticed.
orphan_dirs=()
if ((hosts_listed)); then
  while IFS= read -r -d '' path; do
    name=${path#hosts/}
    name=${name%/default.nix}
    if [[ $name != */* ]] && ! is_archived "$name" && ! is_host "$name"; then
      orphan_dirs+=("hosts/$name/")
    fi
  done < <(git ls-files -z -- 'hosts/*/default.nix')
  wait "$!" || die "git ls-files failed"
fi

# --- What runs ----------------------------------------------------------------

nix_files=()
for path in "${changed[@]}"; do
  if [[ $path == *.nix && -f $path ]]; then nix_files+=("$path"); fi
done

# The local packages to evaluate: those the changed paths select, or with
# --full every one.
if ((full)); then
  mapfile -t packages < <(
    git ls-files -- pkgs/ | awk -F/ '
      NF > 2 { print $2 }
      NF == 2 && /\.nix$/ { sub(/\.nix$/, "", $2); print $2 }' | LC_ALL=C sort -u
  )
  packages_why="--full"
elif ((${#packages[@]})); then
  packages_why="the changed paths"
else
  packages_why="no package under pkgs/ changed"
fi

# Untracked paths Nix would read, which it cannot see.
invisible=()
for i in "${!changed[@]}"; do
  if [[ ${change[${changed[i]}]} == untracked && ${scopes[i]} != none ]]; then
    invisible+=("${changed[i]}")
  fi
done

mapfile -t colmena_changed < <(changed_among "${colmena_inputs[@]}")
mapfile -t report_changed < <(changed_among "${report_inputs[@]}")
run_colmena=0 workarounds_mode=none
if ((full)); then
  run_colmena=1 colmena_why="--full"
elif ((${#colmena_changed[@]})); then
  run_colmena=1 colmena_why="$(join_and "${colmena_changed[@]}") changed"
else
  colmena_why="$(join_and "${colmena_inputs[@]}") are unchanged"
fi
# Without the full check, the deployment settings of the selected hosts, each
# a node: host-local changes can break them too.
settings_nodes=()
if ((!run_colmena)); then
  settings_nodes=("${eval_hosts[@]}")
fi
if ((full)); then
  workarounds_mode=report workarounds_why="--full"
elif ((${#report_changed[@]})); then
  workarounds_mode=report workarounds_why="$(join_and "${report_changed[@]}") changed"
elif ((need_hosts)); then
  workarounds_mode=files workarounds_why="listed files only"
else
  workarounds_why="no host is evaluated"
fi
if ((${#changed[@]} == 0)); then
  hosts_why="nothing changed since $base_label; use --base REF for committed changes, or --full"
else
  hosts_why="Nix reads none of the changed paths"
fi

# --- Changes ------------------------------------------------------------------

if ((${#changed[@]})); then
  section "Changes" "$(plural "${#changed[@]}" path) since $base_label"
  fit "${changed[@]}"
  shown=${#changed[@]}
  if ((!dry_run && shown > 12)); then shown=10; fi
  for ((i = 0; i < shown; i++)); do
    path=${changed[i]}
    tag=""
    case ${change[$path]} in
      deleted) tag=" (deleted)" ;;
      untracked) tag=" (untracked)" ;;
    esac
    if ((pretty)); then
      say "  $(printf '%-*s' "$width" "$path")  ${c_dim}→ ${labels[i]}${tag}${c_reset}"
    else
      say "  $(printf '%-*s' "$width" "$path")  -> ${labels[i]}${tag}"
    fi
  done
  if ((shown < ${#changed[@]})); then
    say "  … and $((${#changed[@]} - shown)) more (--dry-run lists every path)"
  fi
else
  say ""
  say "Nothing changed since $base_label."
fi

# Reports that the flake cannot list its hosts, and finishes.
hosts_unlisted() {
  section "Hosts"
  width=0
  if ((hosts_killed)); then
    row warn "the host list" "$hosts_ms" "not checked: $killed_why" "$hosts_kb"
    not_checked "the host list"
    record_check hosts incomplete "the host list was not checked: $killed_why"
    summarize skip "packages, host evaluation, the Colmena hive and workarounds: not run, since the hosts were not listed"
    finish
  fi
  row fail "the flake" "$hosts_ms" "cannot list its hosts" "$hosts_kb"
  show_error "$hosts_log"
  problem "the flake cannot list its hosts: $(error_line "$hosts_log")"
  record_check hosts failed "the flake cannot list its hosts"
  summarize skip "packages, host evaluation, the Colmena hive and workarounds: not run, since the flake cannot list its hosts"
  finish
}

# The command that makes untracked paths visible to Nix, quoted for the shell.
intent_to_add=""
if ((${#invisible[@]})); then
  printf -v intent_to_add ' %q' "${invisible[@]}"
  intent_to_add="git add --intent-to-add --$intent_to_add"
fi

# --- Dry run ------------------------------------------------------------------

if ((dry_run)); then
  if ((need_hosts && !hosts_listed)); then hosts_unlisted; fi
  section "Plan"
  width=15
  plan() { # RUN ID LABEL REASON
    if (($1)); then
      row run "$3" "" "$4"
      record_check "$2" planned "$4"
    else
      row skip "$3" "" "$4"
      record_check "$2" skipped "$4"
    fi
  }
  plan "${#nix_files[@]}" nixfmt nixfmt "$(plural "${#nix_files[@]}" "changed Nix file")"
  if ((${#packages[@]})); then
    plan 1 packages packages "$(plural "${#packages[@]}" package), selected by $packages_why: $(join_and "${packages[@]}")"
  else
    plan 0 packages packages "$packages_why"
  fi
  if ((${#eval_hosts[@]})); then
    plan 1 hosts hosts "${#eval_hosts[@]} of ${#all_hosts[@]}, selected by $selected_by: $(join_and "${eval_hosts[@]}")"
  else
    plan 0 hosts hosts "$hosts_why"
  fi
  for dir in "${orphan_dirs[@]}"; do row warn "$dir" "" "has no NixOS configuration; a run fails"; done
  if ((run_colmena)); then
    plan 1 colmena "Colmena hive" "$colmena_why"
  elif ((${#settings_nodes[@]})); then
    plan 1 colmena "Colmena hive" "deployment settings only, of $(join_and "${settings_nodes[@]}"); $colmena_why"
  else
    plan 0 colmena "Colmena hive" "$colmena_why"
  fi
  case $workarounds_mode in
    report) plan 1 workarounds workarounds "full report: $workarounds_why" ;;
    files) plan 1 workarounds workarounds "$workarounds_why" ;;
    *) plan 0 workarounds workarounds "$workarounds_why" ;;
  esac
  if ((full)); then
    plan 1 flake-check "nix flake check" "every flake output: --full"
  else
    plan 0 flake-check "nix flake check" "--full only"
  fi
  if ((${#hosts_skipped[@]})); then
    say ""
    say "Not evaluated, outside --host, though the changes select them: $(join_and "${hosts_skipped[@]}")"
  fi
  if [[ -n $snapshot ]]; then
    say ""
    say "Would write a snapshot to $snapshot."
  fi
  if ((${#invisible[@]})); then
    say ""
    say "Untracked, so Nix cannot see them yet: $intent_to_add"
  fi
  show_warnings
  emit_json planned "$(($(now_ms) - start_ms))" ""
  exit 0
fi

# --- nixfmt -------------------------------------------------------------------

# nixfmt from the locked nixpkgs, so that every machine formats alike; the one
# on PATH comes from whichever system generation is running.
nixfmt_bin="" nixfmt_from="" nixfmt_hint=""
if ((${#nix_files[@]})); then
  if nixfmt_out=$(nix build --no-link --print-out-paths --no-write-lock-file \
    --option warn-dirty false --inputs-from . nixpkgs#nixfmt 2>/dev/null); then
    nixfmt_bin=${nixfmt_out%%$'\n'*}/bin/nixfmt
    nixfmt_from="the locked nixpkgs"
    nixfmt_hint="nix run --inputs-from . nixpkgs#nixfmt --"
  fi
  if [[ ! -x $nixfmt_bin ]]; then
    nixfmt_bin=$(command -v nixfmt || true)
    nixfmt_from="PATH, since the locked one cannot be built"
    nixfmt_hint="nixfmt"
  fi
fi

if ((${#nix_files[@]})) && [[ -z $nixfmt_bin ]]; then
  section "nixfmt" "$(plural "${#nix_files[@]}" "changed Nix file")"
  width=0
  row warn "nixfmt" "" "not checked: the locked nixfmt cannot be built, and none is on PATH"
  not_checked "nixfmt"
  record_check nixfmt incomplete "not checked: no nixfmt"
elif ((${#nix_files[@]})); then
  section "nixfmt" "$(plural "${#nix_files[@]}" "changed Nix file"), with nixfmt from $nixfmt_from"
  fit "${nix_files[@]}"
  bad=0
  for file in "${nix_files[@]}"; do
    if nixfmt_out=$("$nixfmt_bin" --check "./$file" 2>&1); then
      record_item nixfmt "$file" ok
      continue
    fi
    bad=$((bad + 1))
    if [[ $nixfmt_out == *": not formatted"* ]]; then
      row fail "$file" "" "not formatted"
      record_item nixfmt "$file" failed "message=not formatted"
      printf -v quoted %q "$file"
      problem "$file is not formatted; run: $nixfmt_hint $quoted"
      continue
    fi
    # A parse error: "./FILE:LINE:COLUMN:", a code excerpt, then the message.
    mapfile -t lines <<<"$nixfmt_out"
    where=${lines[0]#./}
    where=${where%:}
    reason="parse error"
    for line in "${lines[@]:1}"; do
      if [[ -n $line && $line != [\ 0-9]* ]]; then
        reason=$line
        break
      fi
    done
    row fail "$file" "" "does not parse"
    detail "${lines[@]/#.\//}"
    record_item nixfmt "$file" failed "message=$where: $reason"
    problem "$file does not parse: $where: $reason"
  done
  good=$((${#nix_files[@]} - bad))
  if ((good && bad)); then
    width=0
    row ok "$(plural "$good" "other file" "other files") formatted"
  elif ((good)); then
    width=0
    row ok "$(plural "$good" file) formatted"
  fi
  if ((bad == 0)); then
    summarize ok "nixfmt: $(plural "${#nix_files[@]}" file) formatted"
    record_check nixfmt ok "$(plural "${#nix_files[@]}" file) formatted"
  else
    record_check nixfmt failed "$(plural "$bad" file) not formatted or not parsed"
  fi
else
  summarize skip "nixfmt: no changed Nix file"
  record_check nixfmt skipped "no changed Nix file"
fi

if ((need_hosts && !hosts_listed)); then hosts_unlisted; fi

# --- Packages -----------------------------------------------------------------

# Evaluates to a package's derivation, or for a set of packages, such as
# pkgs.local.dayz-tools, to the derivation of each, one level down. Functors
# such as override are not packages.
# shellcheck disable=SC2016 # Nix interpolation, not shell
package_expr='let
  isSet = x: builtins.isAttrs x && !(x ? __functor);
  drvs = depth: v:
    if builtins.isAttrs v && (v.type or null) == "derivation" then v.drvPath
    else if isSet v && depth < 2 then
      builtins.listToAttrs (builtins.concatMap
        (n: if isSet v.${n} then [ { name = n; value = drvs (depth + 1) v.${n}; } ] else [ ])
        (builtins.attrNames v))
    else null;
in
drvs 0'

# Evaluates each selected package in its own Nix process. Hosts check a
# package with their own nixpkgs settings, which may permit an insecure
# dependency, so this check allows them: it needs --impure to read
# NIXPKGS_ALLOW_INSECURE.
failed_packages=() killed_packages=()
if ((${#packages[@]})); then
  section "Packages" "$(plural "${#packages[@]}" package) from legacyPackages, selected by $packages_why"
  fit "${packages[@]}"
  for p in "${packages[@]}"; do
    out=$scratch/out/package-$p.json log=$scratch/logs/package-$p.log
    if run "pkgs.local.$p" "$out" "$log" env NIXPKGS_ALLOW_INSECURE=1 \
      "${nix_eval[@]}" --impure --json ".#legacyPackages.x86_64-linux.\"$p\"" --apply "$package_expr"; then
      collect_warnings "$log" "pkgs.local.$p"
      n=$(jq '[.. | strings] | length' "$out")
      info=""
      if ((n != 1)); then info=$(plural "$n" derivation); fi
      row ok "$p" "$elapsed" "$info" "$peak_kb"
      record_item packages "$p" ok "seconds:=$(json_secs "$elapsed")" "peak_memory_mib:=$(mib "$peak_kb")" \
        "drv:=$(jq -c . "$out")"
      continue
    fi
    collect_warnings "$log" "pkgs.local.$p"
    if ((killed)); then
      killed_packages+=("$p")
      not_checked "pkgs.local.$p"
      row warn "$p" "$elapsed" "not checked: $killed_why" "$peak_kb"
      record_item packages "$p" not_checked "seconds:=$(json_secs "$elapsed")" \
        "peak_memory_mib:=$(mib "$peak_kb")" "message=$killed_why"
      continue
    fi
    failed_packages+=("$p")
    row fail "$p" "$elapsed" "" "$peak_kb"
    show_eval_error "pkgs.local.$p" "$log"
    record_item packages "$p" failed "seconds:=$(json_secs "$elapsed")" "peak_memory_mib:=$(mib "$peak_kb")" \
      "error=$(root_error "$log")" "log=$log"
    group_add "$(error_line "$log")" "$p"
  done
  flush_groups packages "${#packages[@]}"
  good=$((${#packages[@]} - ${#failed_packages[@]} - ${#killed_packages[@]}))
  if ((good == ${#packages[@]})); then
    summarize ok "packages: $(plural "$good" package) evaluated, selected by $packages_why"
    record_check packages ok "$(plural "$good" package) evaluated"
  else
    if ((good)); then summarize ok "packages: $good of ${#packages[@]} evaluated"; fi
    counts=()
    if ((${#failed_packages[@]})); then counts+=("${#failed_packages[@]} failed"); fi
    if ((${#killed_packages[@]})); then counts+=("${#killed_packages[@]} not checked"); fi
    if ((${#failed_packages[@]})); then status=failed; else status=incomplete; fi
    record_check packages "$status" "$(plural "${#packages[@]}" package): $(join_and "${counts[@]}")"
  fi
else
  summarize skip "packages: $packages_why"
  record_check packages skipped "$packages_why"
fi

# --- Host evaluation ----------------------------------------------------------

declare -A den_drv=() evaluated=()
failed_hosts=() killed_hosts=()
host_expr='system: {
  host = system.config.system.build.toplevel.drvPath;
  containers = builtins.mapAttrs
    (_: container: container.config.system.build.toplevel.drvPath)
    system.config.containers;
}'
# A snapshot also records each host's system without its configuration
# revision, the commit it was built from, so that snapshots of two commits
# compare the systems rather than the commits. This evaluates each host twice.
if [[ -n $snapshot ]]; then
  host_expr='system: {
  host = system.config.system.build.toplevel.drvPath;
  snapshot = (system.extendModules {
    modules = [ ({ lib, ... }: { system.configurationRevision = lib.mkForce null; }) ];
  }).config.system.build.toplevel.drvPath;
  containers = builtins.mapAttrs
    (_: container: container.config.system.build.toplevel.drvPath)
    system.config.containers;
}'
fi

# Evaluates HOST, records its system derivation in den_drv and the outcome in
# evaluated: ok, failed or killed. With "quiet", it is the Den side of a
# Colmena comparison, which belongs to the Colmena check: it shows a row only
# for a failure, and check_node reports the rest.
eval_host() {
  local host=$1 quiet=${2:-} n label=$1
  local out=$scratch/out/host-$1.json log=$scratch/logs/host-$1.log
  if [[ -n $quiet ]]; then label="$host (Den, to compare)"; fi
  if run "$label" "$out" "$log" "${nix_eval[@]}" --json ".#nixosConfigurations.\"$host\"" --apply "$host_expr"; then
    collect_warnings "$log" "$host"
    den_drv[$host]=$(jq -r .host "$out")
    evaluated[$host]=ok
    if [[ -n $quiet ]]; then return 0; fi
    n=$(jq '.containers | length' "$out")
    if ((n)); then
      row ok "$host" "$elapsed" "$(plural "$n" container)" "$peak_kb"
    else
      row ok "$host" "$elapsed" "" "$peak_kb"
    fi
    record_item hosts "$host" ok "seconds:=$(json_secs "$elapsed")" "peak_memory_mib:=$(mib "$peak_kb")" \
      "drv=${den_drv[$host]}" "containers:=$(jq -c .containers "$out")"
    return 0
  fi
  collect_warnings "$log" "$host"
  if ((killed)); then
    evaluated[$host]=killed
    not_checked "$label"
    if [[ -n $quiet ]]; then return 1; fi
    killed_hosts+=("$host")
    row warn "$host" "$elapsed" "not checked: $killed_why" "$peak_kb"
    record_item hosts "$host" not_checked "seconds:=$(json_secs "$elapsed")" "peak_memory_mib:=$(mib "$peak_kb")" \
      "message=$killed_why"
    return 1
  fi
  evaluated[$host]=failed
  row fail "$label" "$elapsed" "" "$peak_kb"
  show_eval_error "$label" "$log"
  if [[ -n $quiet ]]; then
    group_add "Den's system does not evaluate: $(error_line "$log")" "$host"
    return 1
  fi
  failed_hosts+=("$host")
  record_item hosts "$host" failed "seconds:=$(json_secs "$elapsed")" "peak_memory_mib:=$(mib "$peak_kb")" \
    "error=$(root_error "$log")" "log=$log"
  group_add "$(error_line "$log")" "$host"
  return 1
}

if ((${#eval_hosts[@]})); then
  section "Hosts" "${#eval_hosts[@]} of ${#all_hosts[@]}, selected by $selected_by"
  fit "${eval_hosts[@]}" "${orphan_dirs[@]}"
  for dir in "${orphan_dirs[@]}"; do
    row fail "$dir" "" "has no NixOS configuration"
    problem "$dir has no NixOS configuration; import it in den/default.nix, or add it to archived_hosts in scripts/cfg-chk.sh"
  done
  for h in "${eval_hosts[@]}"; do eval_host "$h" || true; done
  flush_groups hosts "${#eval_hosts[@]}"
  good=$((${#eval_hosts[@]} - ${#failed_hosts[@]} - ${#killed_hosts[@]}))
  if ((good == ${#eval_hosts[@]})); then
    summarize ok "hosts: $(plural "$good" host) evaluated, selected by $selected_by"
  elif ((good)); then
    summarize ok "hosts: $good of ${#eval_hosts[@]} evaluated"
  fi
  host_counts=()
  if ((${#failed_hosts[@]})); then host_counts+=("${#failed_hosts[@]} failed"); fi
  if ((${#killed_hosts[@]})); then host_counts+=("${#killed_hosts[@]} not checked"); fi
  if ((${#orphan_dirs[@]})); then
    host_counts+=("$(plural "${#orphan_dirs[@]}" "directory" "directories") without a configuration")
  fi
  if ((${#failed_hosts[@]} || ${#orphan_dirs[@]})); then
    host_status=failed
  elif ((${#killed_hosts[@]})); then
    host_status=incomplete
  else
    host_status=ok
  fi
  if ((${#host_counts[@]})); then
    record_check hosts "$host_status" "$(plural "${#eval_hosts[@]}" host): $(join_and "${host_counts[@]}")" \
      "not_evaluated:=$(to_json_array "${hosts_skipped[@]}")"
  else
    record_check hosts ok "$(plural "$good" host) evaluated" "not_evaluated:=$(to_json_array "${hosts_skipped[@]}")"
  fi
else
  summarize skip "hosts: $hosts_why"
  record_check hosts skipped "$hosts_why"
fi

if [[ -n $snapshot ]]; then
  if ((${#failed_hosts[@]})); then
    problem "snapshot not written to $snapshot, since not every host evaluates"
  elif ((${#killed_hosts[@]})); then
    summarize warn "snapshot not written to $snapshot, since not every host was checked"
  elif {
    for h in "${eval_hosts[@]}"; do
      jq --arg h "$h" '{ ($h): { host: .snapshot, containers } }' "$scratch/out/host-$h.json"
    done | jq -S -s add >"$snapshot"
  } 2>"$scratch/logs/snapshot.log"; then
    summarize ok "snapshot of $(plural "${#eval_hosts[@]}" host) written to $snapshot"
  else
    problem "snapshot not written to $snapshot: $(tail -n 1 "$scratch/logs/snapshot.log")"
  fi
fi

# --- Colmena hive -------------------------------------------------------------

# Evaluates to the ways a node's deployment settings differ from what the hive
# should deploy, and with "full" also to its system derivation. Colmena reaches
# a node by its Tailscale MagicDNS name, its host name, and each node has one
# role tag; scripts/deploy.sh relies on both.
node_expr() { # full|settings m75q|other
  local drv="" m75q=false
  if [[ $1 == full ]]; then drv="drvPath = c.system.build.toplevel.drvPath;"; fi
  if [[ $2 == m75q ]]; then m75q=true; fi
  cat <<EOF
node:
let
  c = node.config;
  d = c.deployment;
  check = ok: problem: if ok then [ ] else [ problem ];
  roles = [ "workstation" "server" "m75q" ];
  tags = builtins.toJSON d.tags;
  workstation = builtins.elem "workstation" d.tags;
in
{
  $drv
  problems =
    check d.buildOnTarget "deployment.buildOnTarget is false, not true"
    ++ check (d.targetHost == c.networking.hostName) "deployment.targetHost is \${builtins.toJSON d.targetHost}, not the host's name \${builtins.toJSON c.networking.hostName}"
    ++ check (d.targetUser == "root") "deployment.targetUser is \${builtins.toJSON d.targetUser}, not \"root\""
    ++ check (builtins.length d.tags == 1 && builtins.elem (builtins.head d.tags) roles) "deployment.tags is \${tags}, not one of [\"workstation\"], [\"server\"] or [\"m75q\"]"
    ++ check (builtins.elem "m75q" d.tags == $m75q) (if $m75q then "deployment.tags is \${tags}, not [\"m75q\"], though the host imports hosts/m75q-*" else "deployment.tags is \${tags}, though the host does not import hosts/m75q-*")
    ++ check (d.allowLocalDeployment == workstation) "deployment.allowLocalDeployment is \${builtins.toJSON d.allowLocalDeployment}, though the host is \${if workstation then "" else "not "}a workstation"
    ++ check c.services.tailscale.enable "services.tailscale.enable is false";
}
EOF
}

# Whether NAME imports hosts/m75q-*.
is_m75q() {
  local m
  for m in "${m75q_hosts[@]}"; do
    if [[ $m == "$1" ]]; then return 0; fi
  done
  return 1
}

# Checks a node's deployment settings and, with "full", that it deploys the
# system Den builds for the same host; evaluates that host first if the Hosts
# check did not. Counts the nodes it passes in colmena_ok, and sets
# colmena_incomplete when a node was not checked or not compared.
check_node() { # NODE full|settings
  local node=$1 mode=$2 t0_ms ms kb issues=() drv="" den issue why role=other
  t0_ms=$(now_ms)
  if is_m75q "$node"; then role=m75q; fi
  local out=$scratch/out/node-$1.json log=$scratch/logs/node-$1.log
  if ! run "$node (Colmena)" "$out" "$log" \
    "${nix_eval[@]}" --json ".#colmenaHive.nodes.\"$node\"" --apply "$(node_expr "$mode" "$role")"; then
    collect_warnings "$log" "$node (Colmena)"
    if ((killed)); then
      row warn "$node" "$elapsed" "not checked: $killed_why" "$peak_kb"
      not_checked "$node (Colmena)"
      record_item colmena "$node" not_checked "seconds:=$(json_secs "$elapsed")" \
        "peak_memory_mib:=$(mib "$peak_kb")" "message=$killed_why"
      colmena_incomplete=1
      return 0
    fi
    row fail "$node" "$elapsed" "" "$peak_kb"
    show_eval_error "$node (Colmena)" "$log"
    record_item colmena "$node" failed "seconds:=$(json_secs "$elapsed")" "peak_memory_mib:=$(mib "$peak_kb")" \
      "error=$(root_error "$log")" "log=$log"
    group_add "does not evaluate: $(error_line "$log")" "$node"
    return 0
  fi
  collect_warnings "$log" "$node (Colmena)"
  kb=$peak_kb
  mapfile -t issues < <(jq -r '.problems[]' "$out")
  if [[ $mode == settings ]]; then
    ms=$(($(now_ms) - t0_ms))
    if ((${#issues[@]} == 0)); then
      row ok "$node" "$ms" "" "$kb"
      record_item colmena "$node" ok "seconds:=$(json_secs "$ms")" "peak_memory_mib:=$(mib "$kb")"
      colmena_ok=$((colmena_ok + 1))
    else
      row fail "$node" "$ms" "" "$kb"
      detail "${issues[@]}"
      record_item colmena "$node" failed "seconds:=$(json_secs "$ms")" "peak_memory_mib:=$(mib "$kb")" \
        "problems:=$(to_json_array "${issues[@]}")"
      for issue in "${issues[@]}"; do group_add "$issue" "$node"; done
    fi
    return 0
  fi
  drv=$(jq -r .drvPath "$out")
  if [[ -z ${evaluated[$node]:-} ]]; then
    eval_host "$node" quiet || true
    if ((peak_kb > kb)); then kb=$peak_kb; fi
  fi
  ms=$(($(now_ms) - t0_ms))
  den=${den_drv[$node]:-}
  if [[ -n $den && $drv != "$den" ]]; then
    issues+=("deploys a different system than Den builds")
  fi
  if ((${#issues[@]} == 0)) && [[ -n $den ]]; then
    row ok "$node" "$ms" "" "$kb"
    record_item colmena "$node" ok "seconds:=$(json_secs "$ms")" "peak_memory_mib:=$(mib "$kb")" "drv=$drv"
    colmena_ok=$((colmena_ok + 1))
    return 0
  fi
  if ((${#issues[@]} == 0)); then
    # Den's side failed, which is reported as a problem, or was not checked.
    if [[ ${evaluated[$node]} == killed ]]; then
      why="Den's system was $killed_why"
    else
      why="Den's system does not evaluate"
    fi
    row warn "$node" "$ms" "settings ok, not compared: $why" "$kb"
    record_item colmena "$node" not_compared "seconds:=$(json_secs "$ms")" "peak_memory_mib:=$(mib "$kb")" \
      "drv=$drv" "message=settings ok, not compared: $why"
    colmena_incomplete=1
    return 0
  fi
  row fail "$node" "$ms" "" "$kb"
  detail "${issues[@]}"
  if [[ -n $den && $drv != "$den" ]]; then
    detail "  Colmena: $drv" "  Den:     $den"
    drift_example=("$drv" "$den")
  fi
  record_item colmena "$node" failed "seconds:=$(json_secs "$ms")" "peak_memory_mib:=$(mib "$kb")" "drv=$drv" \
    ${den:+"den_drv=$den"} "problems:=$(to_json_array "${issues[@]}")"
  for issue in "${issues[@]}"; do group_add "$issue" "$node"; done
}

if ((run_colmena)); then
  section "Colmena hive" "$colmena_why"
  colmena_start=$problems colmena_ok=0 colmena_incomplete=0 nodes=()
  nodes_out=$scratch/out/nodes.json nodes_log=$scratch/logs/nodes.log
  if run "listing nodes" "$nodes_out" "$nodes_log" \
    "${nix_eval[@]}" --json .#colmenaHive.nodes --apply builtins.attrNames; then
    collect_warnings "$nodes_log" "Colmena hive"
    mapfile -t nodes < <(jq -r '.[]' "$nodes_out")
    wait "$!" || die "cannot read the Colmena node list in $nodes_out"
    fit "${nodes[@]}" "${all_hosts[@]}"
    if [[ "${nodes[*]}" != "${all_hosts[*]}" ]]; then
      row fail "membership"
      detail "nodes:    ${nodes[*]}" "expected: ${all_hosts[*]} (every host)"
      problem "the Colmena hive's nodes differ from the hosts"
    fi
    drift_example=()
    for node in "${nodes[@]}"; do check_node "$node" full; done
    flush_groups colmena "${#nodes[@]}"
    if ((${#drift_example[@]})); then
      say ""
      say "  To see how the systems differ: nix run nixpkgs#nix-diff -- ${drift_example[0]} ${drift_example[1]}"
    fi
  else
    collect_warnings "$nodes_log" "Colmena hive"
    width=0
    if ((killed)); then
      row warn "the hive" "$elapsed" "not checked: $killed_why" "$peak_kb"
      not_checked "the Colmena hive"
      colmena_incomplete=1
    else
      row fail "the hive" "$elapsed" "" "$peak_kb"
      show_error "$nodes_log"
      problem "the Colmena hive does not evaluate: $(error_line "$nodes_log")"
    fi
  fi
  if ((problems > colmena_start)); then
    record_check colmena failed "$(plural "$((problems - colmena_start))" problem)"
  elif ((colmena_incomplete && ${#nodes[@]} == 0)); then
    record_check colmena incomplete "the hive was not checked: $killed_why"
  elif ((colmena_incomplete)); then
    if ((colmena_ok)); then summarize ok "Colmena hive: $colmena_ok of ${#nodes[@]} nodes checked"; fi
    record_check colmena incomplete "$colmena_ok of ${#nodes[@]} nodes checked"
  else
    summarize ok "Colmena hive: deployment settings, and the same systems as Den"
    record_check colmena ok "deployment settings, and the same systems as Den"
  fi
elif ((${#settings_nodes[@]})); then
  section "Colmena hive" "deployment settings of the selected nodes; $colmena_why"
  colmena_start=$problems colmena_ok=0 colmena_incomplete=0
  fit "${settings_nodes[@]}"
  for node in "${settings_nodes[@]}"; do check_node "$node" settings; done
  flush_groups colmena "${#settings_nodes[@]}"
  why="systems not compared, since $colmena_why"
  if ((problems > colmena_start)); then
    record_check colmena failed "$(plural "$((problems - colmena_start))" problem)"
  elif ((colmena_incomplete)); then
    if ((colmena_ok)); then
      summarize ok "Colmena hive: deployment settings of $colmena_ok of ${#settings_nodes[@]} nodes"
    fi
    record_check colmena incomplete "deployment settings of $colmena_ok of ${#settings_nodes[@]} nodes"
  else
    summarize ok "Colmena hive: deployment settings of $(plural "$colmena_ok" node)"
    summarize skip "Colmena hive: $why"
    record_check colmena ok "deployment settings of $(plural "$colmena_ok" node); $why"
  fi
else
  summarize skip "Colmena hive: $colmena_why"
  record_check colmena skipped "$colmena_why"
fi

# --- Workarounds --------------------------------------------------------------

case $workarounds_mode in
  report | files) check_workarounds "$workarounds_mode" ;;
  *)
    summarize skip "workarounds: $workarounds_why"
    record_check workarounds skipped "$workarounds_why"
    ;;
esac
if [[ $workarounds_mode == files ]]; then
  summarize skip "workarounds report: $(join_and "${report_inputs[@]}") are unchanged; --workarounds shows it"
fi

# --- nix flake check ----------------------------------------------------------

if ((full)); then
  section "nix flake check" "every flake output, without building"
  fc_out=$scratch/out/flake-check.out fc_log=$scratch/logs/flake-check.log
  width=0
  if run "nix flake check" "$fc_out" "$fc_log" \
    "${nix_cmd[@]}" flake check --no-build "${nix_flags[@]}"; then
    collect_warnings "$fc_log" "nix flake check"
    row ok "every output evaluates" "$elapsed" "" "$peak_kb"
    summarize ok "nix flake check"
    record_check flake-check ok "every output evaluates" \
      "seconds:=$(json_secs "$elapsed")" "peak_memory_mib:=$(mib "$peak_kb")"
  elif ((killed)); then
    collect_warnings "$fc_log" "nix flake check"
    row warn "nix flake check" "$elapsed" "not checked: $killed_why" "$peak_kb"
    not_checked "nix flake check"
    record_check flake-check incomplete "not checked: $killed_why" \
      "seconds:=$(json_secs "$elapsed")" "peak_memory_mib:=$(mib "$peak_kb")"
  else
    collect_warnings "$fc_log" "nix flake check"
    row fail "nix flake check" "$elapsed" "" "$peak_kb"
    show_error "$fc_log"
    problem "nix flake check: $(error_line "$fc_log")"
    record_check flake-check failed "$(error_line "$fc_log")" \
      "seconds:=$(json_secs "$elapsed")" "peak_memory_mib:=$(mib "$peak_kb")"
  fi
else
  summarize skip "nix flake check: --full only"
  record_check flake-check skipped "--full only"
fi

if ((${#invisible[@]})); then
  summarize warn "untracked, so Nix cannot see them: $intent_to_add"
fi

finish

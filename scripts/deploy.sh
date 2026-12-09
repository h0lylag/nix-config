#!/usr/bin/env bash
# Deploys this flake to its hosts with Colmena (den/colmena.nix): other hosts
# over SSH as root, the workstation it runs on with `colmena apply-local`, and
# coagulation, the remote builder, last and only when named.
set -euo pipefail

script_name=${0##*/}
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd -- "$script_dir/.." && pwd)

# coagulation builds for the other hosts and runs the containers and Windows
# guests: deploy it only when --on selects it, and after the others, so its
# switch cannot cut off their builds.
builder=coagulation
ssh_timeout=${DEPLOY_SSH_TIMEOUT:-5}

usage() {
  cat <<EOF
Usage: $script_name [options] [GOAL] [-- COLMENA_ARGS...]
       $script_name status [--on SELECTOR]

Deploys the commit on origin/main to the selected hosts. A host that SSH
cannot reach is skipped and listed at the end.

GOAL               switch (default), boot, test, dry-activate, build or push

Options:
  --on SELECTOR    hosts, comma-separated: names, globs and @tags, as for
                   colmena --on. Tags: @workstation, @server, @m75q.
                   Default: every host except $builder
  --dirty          deploy the working tree as it is, with uncommitted changes
                   or commits that are not on origin/main
  -h, --help       show this help

Arguments after -- go to each colmena apply for remote hosts, such as
--reboot or -v; the local host's colmena apply-local does not get them.

status shows each host's configuration revision against origin/main.
Default: every host.

Settings:
  DEPLOY_SSH_TIMEOUT  seconds to wait for each host's SSH (default: $ssh_timeout)
EOF
}

die() {
  echo "$script_name: $*" >&2
  exit 1
}

warn() {
  echo "$script_name: $*" >&2
}

command=deploy goal=switch selector="" dirty=0 extra=()
if [[ ${1:-} == status ]]; then
  command=status
  shift
fi
while (($#)); do
  case $1 in
    --on)
      (($# >= 2)) || die "--on needs a selector"
      selector=$2
      shift 2
      ;;
    --on=*)
      selector=${1#--on=}
      shift
      ;;
    --dirty)
      [[ $command == deploy ]] || die "status does not accept --dirty"
      dirty=1
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    --)
      [[ $command == deploy ]] || die "status does not accept colmena arguments"
      shift
      extra=("$@")
      break
      ;;
    switch | boot | test | dry-activate | build | push)
      [[ $command == deploy ]] || die "status does not accept a goal"
      goal=$1
      shift
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
done

cd "$repo_root"
command -v colmena >/dev/null || die "colmena is required (the workstation aspect installs it)"

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

# --- Revision -----------------------------------------------------------------

# Fetches origin/main. Without --dirty, a deploy needs a clean tree at exactly
# origin/main: anything else would deploy work nobody else can see, or roll
# the hosts back to an older commit.
main=""
if git fetch --quiet origin main 2>"$scratch/fetch.err"; then
  main=$(git rev-parse origin/main)
elif [[ $command == status ]] || ((dirty)); then
  warn "cannot fetch origin main: $(tail -n 1 "$scratch/fetch.err")"
  main=$(git rev-parse --verify --quiet origin/main || :)
else
  die "cannot fetch origin main: $(tail -n 1 "$scratch/fetch.err"); pass --dirty to deploy without it"
fi

if [[ $command == deploy ]] && ((!dirty)); then
  git diff --quiet HEAD -- ||
    die "the working tree has uncommitted changes; commit and push them, or pass --dirty"
  head=$(git rev-parse HEAD)
  if [[ $head != "$main" ]]; then
    if git merge-base --is-ancestor HEAD "$main"; then
      die "HEAD is behind origin/main by $(git rev-list --count "HEAD..$main") commits; pull first, or pass --dirty"
    elif git merge-base --is-ancestor "$main" HEAD; then
      die "HEAD has $(git rev-list --count "$main..HEAD") commits that are not on origin/main; push first, or pass --dirty"
    else
      die "HEAD and origin/main have diverged; reconcile them, or pass --dirty"
    fi
  fi
fi

if [[ $command == deploy ]]; then
  mapfile -t untracked < <(git ls-files --others --exclude-standard -- '*.nix')
  if ((${#untracked[@]})); then
    warn "Nix does not see untracked files, so they are not deployed: ${untracked[*]}"
  fi
fi

# --- Nodes --------------------------------------------------------------------

node_expr='ns: builtins.mapAttrs (_: n: {
  inherit (n.config.deployment) targetHost targetUser tags allowLocalDeployment;
}) ns'
if ! nix eval --json .#colmenaHive.nodes --apply "$node_expr" >"$scratch/nodes.json" 2>"$scratch/nodes.err"; then
  cat "$scratch/nodes.err" >&2
  die "cannot read the Colmena hive's nodes"
fi

declare -A target=() tags_of=() local_ok=()
nodes=()
while IFS=$'\t' read -r name host user allow tags; do
  nodes+=("$name")
  target[$name]="$user@$host"
  tags_of[$name]=$tags
  local_ok[$name]=$allow
done < <(jq -r 'to_entries[] | [.key, .value.targetHost, .value.targetUser,
  (.value.allowLocalDeployment | tostring), (.value.tags | join(" "))] | @tsv' "$scratch/nodes.json")

# Whether NODE matches the selector: names and globs match the node's name,
# @PATTERN matches one of its tags. The unquoted patterns are globs on purpose.
# shellcheck disable=SC2053
matches() {
  local node=$1 pattern tag
  local -a patterns
  IFS=, read -ra patterns <<<"$selector"
  for pattern in "${patterns[@]}"; do
    if [[ $pattern == @* ]]; then
      for tag in ${tags_of[$node]}; do
        if [[ $tag == ${pattern#@} ]]; then return 0; fi
      done
    elif [[ $node == $pattern ]]; then
      return 0
    fi
  done
  return 1
}

selected=()
for node in "${nodes[@]}"; do
  if [[ -n $selector ]]; then
    if matches "$node"; then selected+=("$node"); fi
  elif [[ $command == status || $node != "$builder" ]]; then
    selected+=("$node")
  fi
done
((${#selected[@]})) || die "--on $selector selects no host (hosts: ${nodes[*]})"

# The host this runs on deploys itself with apply-local when the hive allows it.
self=$(</proc/sys/kernel/hostname)
is_local() {
  [[ $1 == "$self" && ${local_ok[$1]} == true ]]
}

# --- Probing ------------------------------------------------------------------

# Connects to each node in parallel as the deployment user, which checks the
# login Colmena will use, and reads the configuration revision it runs. Sets
# reachable[NODE] and running[NODE] (empty when the host has none).
declare -A reachable=() running=()
probe() {
  local node pid
  local -A pids=()
  for node in "$@"; do
    if is_local "$node"; then
      reachable[$node]=1
      running[$node]=$(nixos-version --configuration-revision 2>/dev/null || :)
      continue
    fi
    ssh -n -o BatchMode=yes -o ConnectTimeout="$ssh_timeout" -o ConnectionAttempts=1 \
      "${target[$node]}" 'nixos-version --configuration-revision 2>/dev/null || :' \
      >"$scratch/$node.out" 2>"$scratch/$node.err" &
    pids[$node]=$!
  done
  for node in "${!pids[@]}"; do
    pid=${pids[$node]}
    if wait "$pid"; then
      reachable[$node]=1
      running[$node]=$(head -n 1 "$scratch/$node.out")
    else
      reachable[$node]=0
    fi
  done
}

# Why NODE was unreachable: the last line SSH printed, without the carriage
# return SSH ends some messages with.
ssh_error() {
  tail -n 1 "$scratch/$1.err" 2>/dev/null | tr -d '\r' || :
}

# --- Status -------------------------------------------------------------------

if [[ $command == status ]]; then
  probe "${selected[@]}"
  width=4
  for node in "${selected[@]}"; do
    if ((${#node} > width)); then width=${#node}; fi
  done
  if [[ -n $main ]]; then
    printf 'origin/main is %s\n\n' "${main:0:12}"
  fi
  printf "%-${width}s  %-12s  %-12s  %s\n" HOST TAGS REVISION STATE
  for node in "${selected[@]}"; do
    rev=${running[$node]:-}
    if [[ ${reachable[$node]} != 1 ]]; then
      state="unreachable: $(ssh_error "$node")"
    elif [[ -z $rev ]]; then
      state="no revision recorded"
    elif [[ $rev == *-dirty ]]; then
      state="uncommitted changes on ${rev%-dirty}"
      rev=${rev:0:12}
    elif [[ $rev == "$main" ]]; then
      state="current"
    elif [[ -n $main ]] && git merge-base --is-ancestor "$rev" "$main" 2>/dev/null; then
      state="$(git rev-list --count "$rev..$main") commits behind"
    else
      state="not on origin/main"
    fi
    printf "%-${width}s  %-12s  %-12s  %s\n" "$node" "${tags_of[$node]}" "${rev:0:12}" "$state"
  done
  exit 0
fi

# --- Deploy -------------------------------------------------------------------

probe "${selected[@]}"
remote=() local_node="" builder_node="" skipped=()
for node in "${selected[@]}"; do
  if [[ ${reachable[$node]} != 1 ]]; then
    skipped+=("$node")
  elif is_local "$node"; then
    local_node=$node
  elif [[ $node == "$builder" ]]; then
    builder_node=$node
  else
    remote+=("$node")
  fi
done

results=()
failed=0
# Runs one colmena command and records its outcome under LABEL.
step() { # LABEL COMMAND...
  local label=$1
  shift
  printf '\n==> %s\n' "$label"
  if "$@"; then
    results+=("ok      $label")
  else
    results+=("FAILED  $label")
    failed=1
  fi
}

join() {
  local IFS=,
  echo "$*"
}

if ((${#remote[@]})); then
  step "$(join "${remote[@]}")" colmena apply "$goal" --on "$(join "${remote[@]}")" "${extra[@]}"
fi
if [[ -n $local_node ]]; then
  step "$local_node (this host)" colmena apply-local --sudo "$goal"
fi
if [[ -n $builder_node ]]; then
  step "$builder_node (the builder)" colmena apply "$goal" --on "$builder_node" "${extra[@]}"
fi

printf '\n'
if ((${#results[@]} == 0)); then
  warn "no selected host is reachable; nothing was deployed"
fi
for line in "${results[@]}"; do
  printf '%s\n' "$line"
done
for node in "${skipped[@]}"; do
  printf 'skipped %s: unreachable (%s)\n' "$node" "$(ssh_error "$node")"
done
if ((dirty)); then
  printf 'deployed the working tree with --dirty, not origin/main\n'
fi
exit "$failed"

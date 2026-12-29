TOOL_EVAL=tool-eval-bench==3.3.0
PIER=datacurve-pier==0.3.1
MINI_SWE_AGENT=3.1.0
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/llm-eval
BENCH=$STATE/shell/$TERMINAL_BENCH_REV
export PATH=$DOCKER_SHIM:$PATH

usage() {
  cat <<'HELP'
Usage: llm-eval COMMAND [OPTIONS] MODEL... [-- ARGS]

Benchmark the local models. Several models run one after another. A MODEL is written
model@engine; the engine may be left out when only one serves the model.

Commands:
  models    list the models
  tools     tool calling: tool-eval-bench, 69 scenarios and 40 hard ones
  shell     Linux and shell work: Terminal-Bench-Local Core-19, two tries per task
  code      changes to real repositories: DeepSWE's Rust and Python tasks
  results   show the scores and speeds so far
  logs [TEXT]  list the saved chats with their outcome, or only lines containing TEXT

Options:
  --effort LEVEL   reasoning effort (default: the coding agents' default)
  --quick          a short check: 15 scenarios for tools, one task for shell or code
  --lang LIST      code: comma list of rust, python, go, typescript, javascript
                   (rust,python)
  --tasks N        code: a fixed random sample of N tasks
  --run NAME       shell and code: a separate run, to repeat one with the same options

The speeds are llama-swap's, averaged over all tokens: reading counts only the part of a
prompt that was not cached, and writing is split by the length of the prompt.

ARGS go to the benchmark itself. The shell and code runs take hours to days, and
continue where they stopped when started again with the same options.

relic holds one model at a time. A run unloads the current model, and anyone who asks
for another model during the run takes the GPU away from it.
HELP
}

die() {
  echo "llm-eval: $*" >&2
  exit 1
}

field() { jq -r --arg name "$name" ".[\$name].$1 // empty" "$MODELS"; }

# Loading can outlast the benchmarks' request timeouts.
load() {
  echo "Loading $id ..." >&2
  curl --fail --silent --show-error --max-time 7200 "$url/chat/completions" \
    --json "$(jq -n --arg model "$id" \
      '{model: $model, max_tokens: 1, messages: [{role: "user", content: "Hi"}]}')" >/dev/null ||
    die "$id did not load"
}

run_tools() {
  local kwargs='{}' suite=(--hardmode)
  if [[ $effort ]]; then kwargs=$(jq -nc --arg effort "$effort" '{reasoning_effort: $effort}'); fi
  if [[ $quick ]]; then suite=(--short); fi
  cd "$STATE/tools" || return
  uvx "$TOOL_EVAL" run --base-url "${url%/v1}" --model "$id" --seed 42 --timeout 1800 \
    --backend-kwargs "$kwargs" --label "$name${effort:+ $effort}" "${suite[@]}" "${extra[@]}"
}

# The runner keeps its jobs and results in its own directory, so it needs a writable copy.
prepare_shell() {
  if [[ -d $BENCH ]]; then return; fi
  mkdir -p "$STATE/shell"
  rm -rf "$BENCH.partial"
  cp -r "$TERMINAL_BENCH" "$BENCH.partial"
  chmod -R u+w "$BENCH.partial"
  mv "$BENCH.partial" "$BENCH"
}

run_shell() {
  local tier=full args=()
  if [[ $quick ]]; then tier=smoke; fi
  if [[ $effort ]]; then args=(--reasoning-effort "$effort"); fi
  cd "$BENCH" || return
  if [[ -d jobs/$job ]]; then
    python3 terminal_bench.py resume "jobs/$job" "${extra[@]}"
    return
  fi
  python3 terminal_bench.py run --job-name "$job" --suite core19 --tier "$tier" --endpoint "$url" --model "$id" \
    --context-length "$context" --platform "${host%%.*}" --model-name "$id" \
    --engine llama-swap --backend "$([[ $host == relic.* ]] && echo rocm || echo cpu)" \
    "${args[@]}" "${extra[@]}"
}

run_code() {
  local args=() task config
  config=$(jq -nc --arg effort "$effort" --argjson context "$context" '
    {context_window: $context}
    + if $effort == "" then {} else {model_kwargs: {extra_body: {reasoning_effort: $effort}}} end')
  while read -r task; do
    args+=(--include-task-name "$(basename "${task%/task.toml}")")
  done < <(grep -lE "^language = \"(${langs//,/|})\"" "$DEEP_SWE"/tasks/*/task.toml)
  ((${#args[@]})) || die "no tasks in $langs"
  if [[ $tasks ]]; then args+=(--n-tasks "$tasks" --sample-seed 0); fi
  MODEL_PORT=${authority##*:} OPENAI_API_KEY=none OPENAI_BASE_URL=$url \
    uvx --from "$PIER" python "$PIER_LAUNCHER" run --path "$DEEP_SWE/tasks" --n-concurrent 1 \
    --jobs-dir "$STATE/code" --job-name "$job" --agent mini-swe-agent --model "openai/$id" \
    --agent-kwarg model_class=litellm --agent-kwarg "version=$MINI_SWE_AGENT" \
    --agent-kwarg "config_yaml=model: $config" "${args[@]}" "${extra[@]}"
}

# llama-swap keeps only its last 1000 requests, so this copies them out during the run.
record() {
  local since last stop='' file=$STATE/speed/$command/$job.jsonl rows
  since=$(date --iso-8601=seconds)
  trap 'stop=1' TERM
  while true; do
    last=$stop
    if rows=$(curl --fail --silent --max-time 30 --get "${url%/v1}/api/metrics/activity" \
      --data-urlencode "model=$id" --data-urlencode "start=$since" \
      --data "limit=999&sort=id&order=asc" | jq -c '.data[]?') && [[ $rows ]]; then
      echo "$rows" >>"$file"
      since=$(tail -n 1 <<<"$rows" | jq -r .timestamp)
    fi
    if [[ $last ]]; then return; fi
    if [[ ! $stop ]]; then
      sleep 30 &
      wait $! || true
    fi
  done
}

speeds() {
  local file
  printf '%-52s %8s %10s   %s\n' "" requests "read tok/s" "write tok/s, by prompt: <16K 16-64K >64K"
  for file in "$@"; do
    [[ -s $file ]] || continue
    # Polls overlap by a second. Older llama-swap versions, without draft_rounds, leave
    # the cached part out of input_tokens.
    jq -rs --arg job "$(basename "$(dirname "$file")")/$(basename "$file" .jsonl)" '
      def rate(count; speed): map(select(count > 0 and speed > 0))
        | if length == 0 then "-" else (map(count) | add) / (map(count / speed) | add) | round end;
      def write(low; high): map(select(.prompt >= low and .prompt < high))
        | rate(.output_tokens; .tokens_per_second);
      unique_by([.timestamp, .id])
      | map(.tokens | ([.cache_tokens, 0] | max) as $cached
        | if has("draft_rounds") then . + {prompt: .input_tokens, fresh: (.input_tokens - $cached)}
          else . + {prompt: (.input_tokens + $cached), fresh: .input_tokens} end)
      | [$job, length, rate(.fresh; .prompt_per_second),
         write(0; 16384), write(16384; 65536), write(65536; infinite)] | @tsv' "$file" |
      while IFS=$'\t' read -r job requests read short medium long; do
        printf '%-52s %8s %10s   %27s %6s %4s\n' "$job" "$requests" "$read" "$short" "$medium" "$long"
      done
  done
}

logs() {
  local file outcome
  while read -r file; do
    outcome=$(jq -r 'if .verifier_result.rewards.reward == 1 then "solved"
      elif .exception_info then .exception_info.exception_type else "failed" end' \
      "${file%/agent/*}/result.json" 2>/dev/null) || outcome=unfinished
    printf '%-22s %s\n' "$outcome" "$file"
  done < <(find "$STATE/shell" "$STATE/code" -path '*/agent/trajectory.json' 2>/dev/null | sort)
  [[ -d $STATE/tools/runs ]] || return 0
  find "$STATE/tools/runs" -name '*.md' -printf 'report                 %p\n' 2>/dev/null | sort
}

results() {
  local file
  echo "== tools"
  if [[ -d $STATE/tools ]]; then (cd "$STATE/tools" && uvx "$TOOL_EVAL" leaderboard); fi
  echo "== shell"
  if [[ -d $BENCH ]]; then (cd "$BENCH" && python3 terminal_bench.py jobs --all --list-only); fi
  echo "== code"
  for file in "$STATE"/code/*/; do
    [[ -d $file ]] || continue
    find "$file" -mindepth 2 -maxdepth 2 -name result.json -exec cat {} + |
      jq -rs --arg job "$(basename "$file")" '
        length as $total
        | (map(select(.verifier_result.rewards.reward == 1)) | length) as $solved
        | (map(select(.exception_info) | .exception_info.exception_type) | group_by(.)
          | map("\(length) \(.[0])") | join(", ")) as $errors
        | "\($job): \($solved) of \($total) solved" + if $errors == "" then "" else "; stopped early: \($errors)" end'
  done
  echo "== speed"
  speeds "$STATE"/speed/*/*.jsonl
}

command=${1-}
if (($#)); then shift; fi
case $command in
  -h | --help) usage; exit 0 ;;
  models)
    jq -r 'to_entries[] | [.key, .value.id, .value.effort // "-"] | @tsv' "$MODELS" |
      while IFS=$'\t' read -r name id effort; do printf '%-34s %-42s %s\n' "$name" "$id" "$effort"; done
    exit 0
    ;;
  results) results; exit 0 ;;
  logs) logs | { grep -F -- "${1-}" || true; }; exit 0 ;;
  tools | shell | code) ;;
  *) usage >&2; exit 2 ;;
esac

names=() extra=() wanted_effort='' quick='' langs=rust,python tasks='' run=''
while (($#)); do
  case $1 in
    -h | --help) usage; exit 0 ;;
    --effort) wanted_effort=${2:?--effort needs a level}; shift 2 ;;
    --quick) quick=1; shift ;;
    --lang) langs=${2:?--lang needs a list}; shift 2 ;;
    --tasks) tasks=${2:?--tasks needs a number}; shift 2 ;;
    --run) run=${2:?--run needs a name}; shift 2 ;;
    --) shift; extra=("$@"); break ;;
    -*) die "unknown option $1" ;;
    *)
      mapfile -t matches < <(jq -r --arg name "$1" \
        'keys[] | select(. == $name or startswith($name + "@"))' "$MODELS")
      case ${#matches[@]} in
        0) die "unknown model $1; see llm-eval models" ;;
        1) names+=("${matches[0]}") ;;
        *) die "$1 runs on several engines, name one: ${matches[*]}" ;;
      esac
      shift
      ;;
  esac
done
((${#names[@]})) || die "name at least one model; see llm-eval models"

case $command in
  tools) mkdir -p "$STATE/tools" ;;
  shell) prepare_shell ;;
esac
mkdir -p "$STATE/speed/$command"
if [[ $quick && $command == code ]]; then tasks=1; fi

recorder=
trap '[[ ! $recorder ]] || kill "$recorder" 2>/dev/null || true' EXIT

# A failed model does not stop the ones after it.
failed=()
for name in "${names[@]}"; do
  id=$(field id) url=$(field url) context=$(field context)
  effort=${wanted_effort:-$(field effort)}
  authority=${url#http://} authority=${authority%%/*} host=${authority%%:*}
  echo "== $command: $name${effort:+, effort $effort}" >&2
  case $command in
    tools) job=$(date +%Y%m%dT%H%M%S) ;;
    shell) job=$([[ $quick ]] && echo smoke || echo full)${run:+-$run} ;;
    code) job=${langs//,/-}${tasks:+-$tasks}${run:+-$run} ;;
  esac
  job=${name/@/-}-${effort:-default}-$job
  if ! (load); then
    failed+=("$name")
    continue
  fi
  record &
  recorder=$!
  ("run_$command") || failed+=("$name")
  kill "$recorder"
  wait "$recorder" || true
  recorder=
  speeds "$STATE/speed/$command/$job.jsonl"
done
((${#failed[@]} == 0)) || die "failed: ${failed[*]}"

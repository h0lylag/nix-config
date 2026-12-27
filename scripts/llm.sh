#!/usr/bin/env bash
# Direct chat with the tailnet models. Requires Bash, curl, jq and coreutils.
set -euo pipefail

usage() {
  cat <<'HELP'
Usage: ./scripts/llm.sh TARGET [-t EFFORT] [-p|--personality] [PROMPT ...]
Flags may appear in any order; use -- to make the rest literal prompt text.
  relic              Strata Qwen3.8    off, low, medium, xhigh
  relic-strata-glimmer Strata Glimmer 1.5, refusal-ablated, low, medium, high, xhigh
  relic-glimmer      Citri Glimmer 1.5 low, medium, high, xhigh
  relic-glimmer-abl  Citri Glimmer 1.5 refusal-ablated weights, same efforts
  relic-pyro-nemo    Pyroclast NemoChonk Nano    off, low, high, max
  relic-pyro-glimmer Pyroclast Glimmer 1.5, refusal-ablated, low, medium, high, xhigh
  relic-pyro-qwen    Pyroclast Qwen3.8 off, low, medium, xhigh
  relic-valinor      Valinor Nemotron Cascade-3  off, on
  coag|coagulation   CPU Qwen3.6       off, on
Defaults: relic and relic-pyro-qwen medium, coag/coagulation off, all others
server default.
-p|--personality sends PERSONALITY.md as a system message (off by default).
Pipe text for a one-shot request, or
start with no prompt for interactive chat. /clear resets, /quit exits.
HELP
}

target=
personality=no
thinking=
prompt=()
while (( $# )); do
  case $1 in
    -h|--help) usage; exit 0 ;;
    -p|--personality) personality=yes; shift ;;
    -t|--thinking) thinking=${2-}; shift 2 ;;
    --) shift; prompt+=("$@"); set -- ;;
    relic|relic-strata-glimmer|relic-glimmer|relic-glimmer-abl|relic-pyro-nemo|relic-pyro-glimmer|relic-pyro-qwen|\
    relic-valinor|coag|coagulation)
      if (( ${#prompt[@]} )); then prompt+=("$1"); shift
      elif [[ -z $target ]]; then target=$1; shift
      else usage >&2; exit 2; fi ;;
    -*)
      if (( ${#prompt[@]} )) || [[ $1 == -*?* ]]; then prompt+=("$@"); set --
      else prompt+=("$1"); shift; fi ;;
    *) prompt+=("$1"); shift ;;
  esac
done
case $target in
  relic) host=relic.tail97ca.ts.net:8081; model=qwen3.8-flash-next-iq3_s ;;
  relic-strata-glimmer) host=relic.tail97ca.ts.net:8081; model=glimmer-int4-abliterated-strata ;;
  relic-glimmer) host=relic.tail97ca.ts.net:8081; model=glimmer-int4-citri ;;
  relic-glimmer-abl) host=relic.tail97ca.ts.net:8081; model=glimmer-int4-abliterated-citri ;;
  relic-pyro-nemo) host=relic.tail97ca.ts.net:8081; model=nemochonk-nano-pyroclast ;;
  relic-pyro-glimmer) host=relic.tail97ca.ts.net:8081; model=glimmer-int4-abliterated-pyroclast ;;
  relic-pyro-qwen) host=relic.tail97ca.ts.net:8081; model=qwen3.8-flash-next-q4_k_xl-pyroclast ;;
  relic-valinor) host=relic.tail97ca.ts.net:8081; model=nemotron-cascade-3-iq4_nl_m-valinor ;;
  coag|coagulation) host=coagulation.tail97ca.ts.net:8090; model=qwen3.6-35b ;;
  *) usage >&2; exit 2 ;;
esac

case $target in
  relic|relic-pyro-qwen) options='{"reasoning_effort":"medium"}' ;;
  coag|coagulation) options='{"reasoning_effort":"none"}' ;;
  *) options='{}' ;;
esac
case $target:$thinking in
  :off|relic:off|relic-pyro-nemo:off|relic-pyro-qwen:off|relic-valinor:off|coag:off|coagulation:off) options='{"reasoning_effort":"none"}' ;;
  relic-valinor:on|coag:on|coagulation:on) options='{"chat_template_kwargs":{"enable_thinking":true}}' ;;
  relic-strata-glimmer:low|relic-strata-glimmer:medium|relic-strata-glimmer:high|relic-strata-glimmer:xhigh|\
  relic-glimmer:low|relic-glimmer:medium|relic-glimmer:high|relic-glimmer:xhigh|\
  relic-glimmer-abl:low|relic-glimmer-abl:medium|relic-glimmer-abl:high|relic-glimmer-abl:xhigh|\
  relic-pyro-glimmer:low|relic-pyro-glimmer:medium|relic-pyro-glimmer:high|relic-pyro-glimmer:xhigh|\
  relic-pyro-nemo:low|relic-pyro-nemo:high|relic-pyro-nemo:max|\
  relic-pyro-qwen:low|relic-pyro-qwen:medium|relic-pyro-qwen:xhigh|\
  relic:low|relic:medium|relic:xhigh)
    options=$(jq -n --arg effort "$thinking" '{reasoning_effort:$effort}') ;;
  relic:|relic-strata-glimmer:|relic-pyro-nemo:|relic-pyro-glimmer:|relic-pyro-qwen:|relic-glimmer:|relic-glimmer-abl:|relic-valinor:|coag:|coagulation:) ;;
  *) usage >&2; exit 2 ;;
esac

personality_file=/run/secrets/personality
if [[ $personality == yes && ! -r $personality_file ]]; then
  echo "Cannot read $personality_file" >&2
  exit 1
fi
base_history='[]'
if [[ $personality == yes ]]; then
  base_history=$(jq -n --arg content "$(cat "$personality_file")" '[{role:"system",content:$content}]')
fi
history=$base_history
append() {
  history=$(printf '%s' "$2" | jq -Rsc --arg role "$1" --slurpfile prev <(printf '%s' "$history") \
    '$prev[0] + [{role:$role,content:.}]')
}

stream() {
  printf '%s' "$history" |
    jq -c --arg model "$model" --argjson opts "$options" \
      '$opts + {model:$model,messages:.,stream:true}' |
    curl -fsSN --connect-timeout 8 -H 'Content-Type: application/json' \
      --data-binary @- "http://$host/v1/chat/completions" |
    jq -Rj --unbuffered '
      sub("\\r$"; "") | select(length > 0 and (startswith(":") | not)) |
      sub("^data: *"; "") | select(. != "[DONE]") | fromjson |
      if .error then error(.error.message // .error)
      else .choices[0].delta.content // empty end'
}

ask() {
  local answer
  [[ -n $1 ]] || { echo "Empty prompt" >&2; return 2; }
  append user "$1"
  if [[ $interactive == no ]]; then stream; printf "\n"; return; fi
  answer=$(stream | tee /dev/tty)
  printf '\n'
  [[ -n $answer ]] || { echo "No answer from $target" >&2; return 1; }
  append assistant "$answer"
}

interactive=no
if (( ${#prompt[@]} )); then
  ask "${prompt[*]}"
elif [[ ! -t 0 ]]; then
  ask "$(cat)"
else
  interactive=yes
  while IFS= read -er -p "$target> " line; do
    case $line in
      /quit|/exit) break ;;
      /clear) history=$base_history ;;
      '') continue ;;
      *) ask "$line" ;;
    esac
  done
fi

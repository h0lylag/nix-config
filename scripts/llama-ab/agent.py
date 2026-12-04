#!/usr/bin/env python3
"""Agent-shaped benchmark for llama-server: time per turn, not peak decode.

A coding agent's turn appends a tool result (a few hundred to a few thousand
tokens) to a long conversation and gets a short reply. This replays that shape:
a fixed opening of repository files, then TURNS turns that each add one or more
files from this repository as the user's message and ask for a reply of at most
--max-tokens. The prompt cache carries the conversation, as it does for omp.

Every arm sees the same files in the same order. Replies differ between arms
(sampling, speculative decoding), so compare the totals and the per-turn
medians, not single turns.

Writes <out>/<label>.agent.json and prints one line per turn and a summary.
"""

import argparse
import json
import pathlib
import statistics
import time
import urllib.request

REPO = pathlib.Path(__file__).resolve().parents[2]
ASK = (
    "Above is the next file from the repository. In at most three sentences, "
    "say what it configures and name one thing you would check before changing it."
)


def files():
    paths = sorted(
        p
        for p in REPO.rglob("*.nix")
        if ".git" not in p.parts and "old-midship" not in p.parts and p.stat().st_size > 600
    )
    for p in paths:
        yield p.relative_to(REPO), p.read_text(errors="replace")


def post(url, body, timeout=900):
    req = urllib.request.Request(
        url, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://127.0.0.1:8090")
    ap.add_argument("--out", required=True)
    ap.add_argument("--label", required=True)
    ap.add_argument("--opening", type=int, default=24000, help="approximate opening context in characters/3.5")
    ap.add_argument("--turns", type=int, default=16)
    ap.add_argument("--min-turn-chars", type=int, default=1200, help="smallest tool output per turn")
    ap.add_argument("--max-turn-chars", type=int, default=10000, help="cap of one turn's tool output")
    ap.add_argument("--max-tokens", type=int, default=160)
    args = ap.parse_args()

    src = files()
    opening, size = [], 0
    for rel, text in src:
        opening.append(f"### {rel}\n```nix\n{text}\n```")
        size += len(text)
        if size / 3.5 >= args.opening:
            break
    messages = [
        {"role": "system", "content": "You are a terse NixOS reviewer working through a repository."},
        {"role": "user", "content": "Repository files for context:\n\n" + "\n\n".join(opening) + "\n\nReply OK."},
    ]

    turns, pending, chunk = [], [], 0
    sampling = {"temperature": 0.7, "top_p": 0.8, "top_k": 20, "seed": 1}

    def turn(n, max_tokens):
        t0 = time.monotonic()
        j = post(
            f"{args.url}/v1/chat/completions",
            {
                "messages": messages,
                "max_tokens": max_tokens,
                "cache_prompt": True,
                "chat_template_kwargs": {"enable_thinking": False},
                **sampling,
            },
        )
        wall = time.monotonic() - t0
        t = j.get("timings", {})
        reply = j["choices"][0]["message"].get("content") or ""
        messages.append({"role": "assistant", "content": reply})
        row = {
            "turn": n,
            "wall_s": round(wall, 3),
            "prompt_new": t.get("prompt_n"),
            "prompt_cached": t.get("cache_n"),
            "prompt_ms": t.get("prompt_ms"),
            "decode_n": t.get("predicted_n"),
            "decode_ms": t.get("predicted_ms"),
            "draft_n": t.get("draft_n"),
            "draft_accepted": t.get("draft_n_accepted"),
        }
        print(
            f"{args.label} turn {n:2d}: {wall:6.2f} s  new {row['prompt_new']:>6} "
            f"(cached {row['prompt_cached']}) in {row['prompt_ms'] or 0:7.0f} ms, "
            f"reply {row['decode_n']:>4} in {row['decode_ms'] or 0:7.0f} ms",
            flush=True,
        )
        return row

    # The opening is the agent's start-up cost; it is reported but not in the turn totals.
    first = turn(0, 8)
    for rel, text in src:
        if len(turns) >= args.turns:
            break
        text = text[: args.max_turn_chars]
        pending.append(f"### {rel}\n```nix\n{text}\n```")
        chunk += len(text)
        if chunk < args.min_turn_chars:
            continue
        messages.append({"role": "user", "content": "\n\n".join(pending) + "\n\n" + ASK})
        pending, chunk = [], 0
        turns.append(turn(len(turns) + 1, args.max_tokens))

    walls = [r["wall_s"] for r in turns]
    pre = [r["prompt_ms"] / 1000 for r in turns if r["prompt_ms"] is not None]
    dec = [r["decode_ms"] / 1000 for r in turns if r["decode_ms"] is not None]
    toks = sum(r["decode_n"] or 0 for r in turns)
    summary = {
        "label": args.label,
        "opening_s": first["wall_s"],
        "opening_tokens": first["prompt_new"],
        "turns": len(turns),
        "total_s": round(sum(walls), 2),
        "median_turn_s": round(statistics.median(walls), 3),
        "prefill_s": round(sum(pre), 2),
        "decode_s": round(sum(dec), 2),
        "reply_tokens": toks,
        "decode_tok_s": round(toks / sum(dec), 1) if dec else None,
        "final_context": (turns[-1]["prompt_cached"] or 0) + (turns[-1]["prompt_new"] or 0) if turns else None,
    }
    print("AGENT", json.dumps(summary), flush=True)
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    (out / f"{args.label}.agent.json").write_text(json.dumps({"summary": summary, "opening": first, "turns": turns}, indent=1))


if __name__ == "__main__":
    main()

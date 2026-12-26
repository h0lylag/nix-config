## Local model constraints

- The LLM model servers run on `@MODEL_MACHINE@`. If you are
  working on `@MODEL_MACHINE@`, be careful: the model holds most
  of the machine's memory with swap off, and big builds, parallel
  agent sessions, or a second model can stall inference or crash
  the machine. Check free memory before any build; caps bigger
  than free memory protect nothing.
- The models serve one conversation at a time, tailnet-wide; other
  clients queue. Never fan out subagents or parallel sessions.
- Switching `@MODEL_MACHINE@`'s configuration can restart the model
  and end your turn: run the switch detached, logging to a file.

## Nix

- The NixOS system configuration lives in `/etc/nixos`. When doing work
  there, read `/etc/nixos/AGENTS.md` first and follow it.
- For any Nix or NixOS work, load the `nix` skill first and follow it. It
  covers option and package lookups, the local flake fallbacks, and the
  validate-and-report workflow; it also points to the `den` skill.

## Git

- Leave commits to the user. Never push to any remote unless the user explicitly requests it.
  Each push needs its own request: a yes to one push does not cover later ones.
- Suggest an appropriate commit message when changes are ready.
  - Use a concise Conventional Commit summary with bullets for notable changes when useful.
  - Do not include validation, test results, linting, formatting, or other verification status.
  - Do not include co-attribution.

## GitHub

- All GitHub API work goes through the `gh` CLI, never curl or an
  MCP. Filter with `--jq`; fetch file contents with
  `-H "Accept: application/vnd.github.raw+json" repos/o/r/contents/<path>?ref=<rev>`.
- Two traps: search needs `-X GET` (fields otherwise force POST),
  and `--paginate --slurp` already returns one JSON array — pipe to
  plain `jq '[.[].data...]'`, never `jq -s`.

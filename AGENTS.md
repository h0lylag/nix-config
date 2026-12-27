# Repository guidance

## Local skills

- For work involving Den (the Nix configuration framework), read
  [`.agents/skills/den/SKILL.md`](.agents/skills/den/SKILL.md). It covers Den's
  structure, aspects, entities, policies, integrations, and validation
  with primary-source references. Load its supporting references only as needed.
- Before you read any code here, read the `nix` skill (`skill://nix`) if it is installed on this
  machine. It applies to every Nix task (NixOS, Home Manager, packages, flakes, Determinate settings).

## Scope

- These instructions apply to the entire repository.
- This is a personal `x86_64-linux` NixOS flake managing the hosts described below.
- Keep changes focused and declarative. Do not activate, switch, boot, or deploy a
  configuration unless the user explicitly asks.

## Hosts

- `backwash` is a laptop workstation; `relic` is the primary desktop and gaming
  workstation; `343-guilty-spark` is a separate mini PC workstation.
- Six Lenovo M75q hosts share `den.aspects.m75q`. `den/colmena.nix` tags them `m75q`.
- `midship` is the OVH/OpenStack VPS formerly named Ascension. It is the public
  nginx/TLS edge, proxies homelab services, and runs migrated applications locally.
- `hosts/old-midship` archives the powered-off former server and is not imported.
- `turf` is a single-disk VPS targeted as the M75q Tailscale exit node.
- `coagulation` is the rackmount homelab server for ZFS storage, NixOS containers,
  a Podman runtime, and libvirt Windows guests. It is also the remote Nix builder.
- `warlock` is an Oracle Cloud free-tier VPS.
- backwash, relic, midship, turf and warlock send their builds to coagulation.

## Networking

- Every Den host and active NixOS container enables Tailscale. The Windows libvirt
  guests run Tailscale inside the guests; their guest software is outside this flake.
  Preserve private connectivity when adding or changing nodes.
- Account for tailnet connectivity when changing firewall rules, DNS, routing, service
  bind addresses, or access controls. Do not assume inter-node traffic only uses the LAN
  or public interfaces.

## Repository layout

- `flake.nix` declares inputs and exports Den's flake outputs; `flake.lock` pins
  input revisions.
- `den/default.nix` explicitly imports the framework, schema, hosts, and aspects.
  It applies the hostname battery and base aspect to every Den host through
  `den.schema.host.includes`. Each host opts into common explicitly; the six M75q
  hosts do so through their shared aspect. `den/schema.nix` enables strict mode for
  host, user, and home entities; declare custom entity options there.
- `den/schema.nix` owns the shared NixOS builder and typed host `nixpkgs` and
  `specialArgs` options. Stable nixpkgs is the default; relic selects unstable.
- `den/packages.nix` exposes the local overlay's package set independently of
  hosts as `legacyPackages.x86_64-linux`, plus the `packages.x86_64-linux.tunarr`
  convenience output.
- `den/colmena.nix` exports the Colmena hive: every Den host, tagged with one role
  (`workstation`, `server` or `m75q`) from its `roles` list, which a new host must join.
  It imports the modules Den instantiates each host from (`denModules`, kept by
  `den/schema.nix`; a host's `mainModule` lacks projected content) and reuses its
  nixpkgs metadata. Each host builds its own system (`buildOnTarget`), so build
  clients send the work to coagulation. Colmena logs in as root, whose keys in the
  base aspect are `chris@relic` and `chris@backwash`; workstations also allow
  `colmena apply-local`. The CLI lives in the workstation aspect.
- The base aspect sets `system.configurationRevision` to the flake's commit, so every
  commit changes every host's system. Workstations keep a checkout in `/etc/nixos` and
  point `nh` at it; other hosts point `nh` at `github:h0lylag/nix-config` and keep no
  checkout.
- `hosts/<name>/default.nix` is an outer Den module combining the machine
  declaration, host aspect selection, and host-local NixOS configuration.
  `hosts/coagulation/containers/den.nix` selects active containers. The six M75q
  hosts share `hosts/m75q-hardware-common.nix` and `hosts/m75q-disko-common.nix`.
- `den/aspects/` owns shared configuration bundles. System-wide aspects sit at its top
  level: base/common, containers, distributed builds, package configuration, Tailscale
  and SOPS age-key setup, whose aspect owns the upstream SOPS module import. `desktop/`
  holds the graphical session, workstation, gaming and Discord aspects; `llm/` the
  model servers; and `llm/agents/` the coding agents (omp, Kilo, OpenCode), their
  instructions and their tools.
  `den/aspects/distributed-build.nix` pairs coagulation's builder aspect with the
  client aspect. Clients log in as `nix-ssh` with their SSH host keys, so a new
  client's host public key goes in `ssh-keys.nix` and its name in that file's
  `clients`.
  `den/aspects/llm/` puts one llama-swap in front of each host's engines. The `llm`
  aspect is relic's GPU stack: `llama-swap.service` on port 8081 (`llama-swap-gpu.nix`)
  is the only model endpoint, loads one model at a time and also proxies coagulation's.
  Each engine is a plain file in `engines/`, not a module, that returns llama-swap model
  entries: `strata.nix`, `citri.nix`, `pyroclast.nix` (files in `/mnt/nvme-970/pyroclast`),
  `valinor.nix` (a llama.cpp fork serving Nemotron Cascade-3, `models/nemotron-cascade-3.nix`)
  and `llama-cpp.nix`, which serves each preset in `models/gpu/` as `<file name>-llama-cpp`.
  Never give an engine a service of its own. Strata, Citri and Pyroclast serve the same
  abliterated Muse Glimmer files (`models/glimmer-abliterated.nix`).
  `agents/agent-models.nix` lists the local models for omp, Kilo and OpenCode.
  `llm-cpu` is coagulation's CPU-only stack: llama-swap starting ik_llama.cpp's llama-server per preset
  (`models/cpu/`, files in `/var/lib/llm-models`), with Open WebUI in front.
- Each host explicitly declares `users.chris`. `users/chris/default.nix` owns the
  shared account through Den's `user` class, opts into `host-aspects` projection,
  and imports the shared Home Manager configuration. Workstation account settings
  live in `workstation.user`; coagulation's extra groups live in its host aspect's
  `user` class. Backwash, relic, and `343-guilty-spark` opt into host-managed Home
  Manager; relic selects the unstable Home Manager and nixpkgs inputs.
- Keep hardware, disk layout, networking, services, containers, and VM
  definitions under the relevant host directory. Hardware and service files,
  including individual container entry points, are plain NixOS modules.
  Each host's local NixOS module is the first inline `nixos.imports` item, before
  upstream integrations.
- `modules/` contains configurable NixOS modules with their own option namespaces.
- `pkgs/<name>/package.nix` contains custom package recipes. `overlays/local.nix`
  discovers them as `pkgs.local.<name>`; explicit entries handle exceptions.
  `overlays/default.nix` catalogs source and local overlays, plus scoped replacements
  and fixes; Den aspects select which to apply.
- Every patch is in a directory named `patches`. A patch for a recipe in `pkgs/` goes in
  `pkgs/<name>/patches/`; a patch for a package from nixpkgs or another flake goes in the
  top-level `patches/<package>/`, whichever host or aspect applies it. A patch that only
  fits software to Nix, such as for the read-only store, is permanent and gets a comment in
  its recipe; every other patch is temporary and gets an entry in `workarounds.nix`.
- `workarounds.nix` lists temporary workarounds: security pins, backports, disabled
  services, and overrides kept until upstream catches up. Each entry names its files,
  reason, and removal condition, plus a `ready` probe evaluated against the locked
  inputs where possible. It is exported as the `workarounds` flake output.
- `ssh-keys.nix` lists every public SSH key in the flake, by owner: personal,
  host and CI keys. It grants nothing itself; each consumer names the keys it
  accepts. The base aspect pins all listed host keys in `programs.ssh.knownHosts`.
  Add or rotate a key there, not at its consumer.
- `secrets/` contains SOPS-encrypted files. Recipient and creation rules live in
  `.sops.yaml`.

## Conventions

- In shared aspects, prefer `lib.mkDefault` for values that a host may reasonably override.
  Reusable modules should use typed options, `lib.mkEnableOption`, and
  `lib.mkIf cfg.enable` where appropriate.
- Add new module files to the relevant `imports` list. Shared Den aspects should
  capture flake inputs through their outer module arguments. For host-local NixOS
  modules that need inputs, declare only those arguments in the host entity's
  `specialArgs`.
- Use aspect `includes` for Den composition and `nixos.imports` for NixOS modules.
  Containers remain separate nested NixOS evaluations: container-base imports
  the packages, Tailscale, and SOPS age-key NixOS modules explicitly. The SOPS
  age-key module already imports upstream SOPS. Do not assume host aspect
  composition or host arguments automatically propagate into containers.
- Container-base resolves the Chris aspect's `user` class explicitly into a
  `users.users.chris` submodule function. Containers are not Den host/user entities;
  their service-specific account additions remain in their own NixOS modules.
  Do not import raw Den class-content wrappers into ordinary account submodules.
- Keep package sources reproducible: pin revisions and update fixed-output hashes
  together. Preserve the rationale for upstream or hardware workarounds.
- Add an entry to `workarounds.nix` in the same change as any temporary workaround,
  and delete the entry when the workaround goes. Prefer a `ready` probe that evaluates
  the locked inputs; use `null` only when evaluation cannot tell.
- Do not change `system.stateVersion` during routine upgrades. Treat generated
  `hardware-configuration.nix` and `disko.nix` files as host-specific and edit them only
  when the requested hardware or disk layout change requires it.
- Do not hand-edit encrypted secret payloads or commit plaintext credentials. Use
  `sops secrets/<file>` and update `.sops.yaml`/recipient keys when necessary.
- Change `flake.lock` only when intentionally updating flake inputs.
- Files under `hosts/<name>/` configure only that host: they define its own aspect and
  include shared ones, but never add to a shared aspect. Shared configuration belongs in
  `den/aspects/`. `scripts/cfg-chk.sh` relies on this to choose the hosts a change
  can affect.

## Tooling

- [`comma`](https://github.com/nix-community/comma) is available on hosts through
  `den/aspects/common.nix`. Use `, <command> [args...]` to run needed one-off tools from
  nixpkgs without installing them or adding them to the configuration.
- `scripts/deploy.sh [--on SELECTOR] [GOAL]` deploys with Colmena: by default every
  host but coagulation, which is deployed only when selected, and last. It deploys
  only a clean tree at `origin/main` unless given `--dirty`, skips hosts SSH cannot
  reach, and deploys the workstation it runs on with `apply-local`.
  `scripts/deploy.sh status` shows each host's revision against `origin/main`.
  Run a deploy only when asked; `status` only reads.
- `scripts/m75q.sh` handles M75q wake, discovery, deployment, and remote commands;
  `den/colmena.nix` defines the deployment hive.
- `scripts/nix-update.sh <package>[.<subpackage>] [options...]` runs `nix-update`
  on local recipes, using a package's `passthru.updateScript` when it defines one.
- `scripts/deploy-prism.sh` runs `nix flake update prism` and commits the `flake.lock` change
  locally. Run it only when asked: it makes a commit and moves one input.
- `scripts/strata-ab/ab.sh` A/B-tests relic's Strata settings through runtime drop-ins,
  for Qwen or, with `--model glimmer`, Muse Glimmer. It restarts `llama-swap.service` and
  restores the unit, sysctls and Strata's launch choices on exit; `compare.py` pairs
  answers to the same prompt.
- `scripts/llama-ab/ab.sh` runs the same benchmark against llama-server builds and flags
  on Strata's Qwen3.8-Flash-Next model, as a sandboxed transient unit
  that stops `llama-swap.service` meanwhile; its results read with the same `compare.py`.
- Keep tools required by a host or service declarative in the appropriate aspect, host,
  or package; use `comma` only for transient agent and maintenance work.

## Nix MCP

- The Nix MCP server provides current nixpkgs package and channel information, NixOS
  options, flake inputs, binary-cache/store queries, and Nix documentation. Prefer it to
  memory or general web search for these topics.
- Query the channel that matches the input being changed; this flake uses stable,
  unstable, and explicitly pinned release inputs. Use the MCP's `nix_versions` tool when
  package history or an exact nixpkgs commit matters. The local flake and module graph
  remain authoritative and must still be validated locally.

## Validation

- For Nix changes, run `scripts/cfg-chk.sh`. It runs nixfmt on the changed Nix
  files and evaluates, without building, every host, container and local package the
  changed paths can affect: a path under `hosts/<name>/` selects that host;
  `hosts/m75q-*` the hosts that import those files; `pkgs/<name>/` every host and
  `pkgs.local.<name>`; `scripts/`, `.agents/`, top-level docs and dotfiles, and
  `hosts/old-midship/` nothing; any other path every host. `--dry-run` shows that
  choice without evaluating. Changed paths are the staged, unstaged and untracked
  changes since `HEAD`; `--base REF` compares against REF instead, which adds the
  commits after it.
- Nix sees only tracked files, so an untracked file selects nothing. The run warns
  about new files Nix would read and prints the `git add --intent-to-add` command
  for them; run it, then check again.
- A host directory with a `default.nix` that `den/default.nix` does not import fails
  the run. When a host is retired but kept, as `hosts/old-midship` is, add it to
  `archived_hosts` in `scripts/cfg-chk.sh`.
- `flake.lock` must lock every input `flake.nix` declares; a run never writes the
  lock file, and an unlocked input fails it.
- The same run checks the Colmena hive (membership, deployment settings, and the same
  systems as Den) when `den/colmena.nix`, `den/schema.nix`, `den/default.nix`,
  `flake.nix` or `flake.lock` changes. Otherwise it checks only the deployment
  settings of the hosts it evaluates. It shows the workarounds report when
  `flake.lock` or `workarounds.nix` changes.
- `--host NAME` evaluates NAME instead of the selected hosts. The result counts the
  selected hosts it skipped and names them; a run limited this way has not validated
  those hosts.
- Read the result block at the end of its output: the result (`OK`, `FAILED` or
  `INCOMPLETE`), then what failed, what was not checked, what passed and what did not
  run, so claim only the checks that ran. Piped output is plain text with `ok`, `FAIL`,
  `warn` and `skip` markers, and each Nix error is cut to its root cause. A failed run
  keeps the full Nix logs in the directory it names. Warnings do not fail a run, but
  report new ones. `--json` prints the same results as one JSON document.
- Each Nix process can need several GB; rows show each one's peak memory. With
  `--memory-max SIZE`, or `CFG_CHK_MEMORY_MAX` in the environment, each process runs
  in its own systemd scope with that limit, so the machine stays responsive. A process
  that reaches the limit is stopped and its check is reported as not checked. If no check
  failed, the run ends `INCOMPLETE` with exit status 3. That is neither a pass nor a fault
  in the configuration: say what was not checked, and do not count it as validated.
- After updating flake inputs, run `scripts/cfg-chk.sh --full`: every host, every
  local package, the Colmena hive, `nix flake check` and the workarounds report. The
  report shows each workaround's status against the locked inputs; `--workarounds`
  shows only the report. Remove workarounds marked `ready` once they are confirmed
  unnecessary, or update their probes.
- For structural Den changes, write a snapshot of every host's and container's
  `system.build.toplevel.drvPath` before and after the change with
  `scripts/cfg-chk.sh --snapshot FILE` (add `--host` to limit it), then compare
  the two with `diff -u`. Snapshots leave out `system.configurationRevision`, so
  two commits compare equal when only the commit differs. Investigate ordering differences, since unchanged package
  versions do not prove identical outputs.
- Distinguish evaluation, actual builds, and user-reported runtime results.
- For changes that merit a real system build, build the affected host without activating
  it:

  ```sh
  nh os build --hostname <host> .
  ```

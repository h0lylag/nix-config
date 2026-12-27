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

- Every Den host and active NixOS container runs Tailscale; the Windows guests run it
  inside the guest, outside this flake. Preserve that connectivity when adding or
  changing nodes.
- Inter-node traffic may use the tailnet, not only the LAN or public interfaces. Account
  for it when changing firewall rules, DNS, routing, bind addresses or access controls.

## Repository layout

- `den/default.nix` explicitly imports the framework, schema, hosts and aspects, and
  applies the base aspect to every host. Hosts opt into common themselves; the M75q
  hosts get it through their shared aspect.
- `den/schema.nix` owns the NixOS builder and the typed host options `nixpkgs` and
  `specialArgs`. Entities are strict, so declare custom entity options there. Stable
  nixpkgs is the default; relic uses unstable nixpkgs and Home Manager.
- `den/colmena.nix` exports the Colmena hive. A new host must join one of its `roles`.
- `den/aspects/` holds shared configuration: system-wide aspects at the top level,
  `desktop/` for the graphical session, gaming and Discord, `llm/` for model servers and
  `llm/agents/` for coding agents.
- `den/aspects/llm/`: `llm` is relic's GPU stack and `llm-cpu` is coagulation's CPU stack.
  On relic, `llama-swap.service` (port 8081) is the only model endpoint and loads one
  model at a time. Never give an engine its own service: each file in `engines/` is a
  plain function returning llama-swap model entries, not a module. Presets are in
  `models/gpu/` and `models/cpu/`; `agents/agent-models.nix` lists the local models
  for the coding agents.
- `hosts/<name>/default.nix` is an outer Den module with the machine declaration, aspect
  selection and host-local NixOS module, which must be the first inline `nixos.imports`
  item. Other files there (hardware, disks, services, containers, VMs) are plain NixOS
  modules. `hosts/coagulation/containers/den.nix` selects active containers.
- `users/chris/default.nix` owns the shared account and Home Manager configuration.
  Each host declares `users.chris`. Workstation account settings live in
  `workstation.user`; coagulation's extra groups live in its host aspect's `user` class.
- `modules/` holds configurable NixOS modules with their own option namespaces.
- `pkgs/<name>/package.nix` recipes become `pkgs.local.<name>` through
  `overlays/local.nix`. `overlays/default.nix` catalogs the overlays; aspects choose
  which to apply.
- Patches live in `pkgs/<name>/patches/` for local recipes and in the top-level
  `patches/<package>/` for packages from nixpkgs or another flake.
- `workarounds.nix` lists every temporary workaround with its reason, removal condition
  and `ready` probe.
- `ssh-keys.nix` lists every public SSH key but grants nothing itself: add or rotate keys
  there, and name them at each consumer. A new build client needs its host key there and
  its name in `clients`.
- `secrets/` holds SOPS files; recipients and creation rules are in `.sops.yaml`.

## Conventions

- Files under `hosts/<name>/` configure only that host and never add to a shared aspect;
  `scripts/cfg-chk.sh` relies on this. Shared configuration belongs in `den/aspects/`.
- Use aspect `includes` for Den composition and `nixos.imports` for NixOS modules. Add
  new module files to the relevant `imports` list.
- Shared aspects capture flake inputs through their outer module arguments. Host-local
  modules get only the inputs they need, through the host entity's `specialArgs`.
- In shared aspects, use `lib.mkDefault` for values a host may override. Reusable modules
  use typed options, `lib.mkEnableOption` and `lib.mkIf cfg.enable`.
- Containers are separate NixOS evaluations, not Den entities: host aspects and arguments
  do not reach them. Container-base imports what they share and resolves the Chris
  aspect's `user` class into `users.users.chris`; never import raw Den class content into
  an account submodule. Service-specific account additions stay in the container's module.
- Pin package revisions and update fixed-output hashes with them. Keep the rationale for
  upstream or hardware workarounds.
- Add a `workarounds.nix` entry in the same change as any temporary workaround, and
  delete it with the workaround. Use `ready = null` only when evaluation cannot tell.
  Every patch counts as temporary unless it only fits software to Nix; those get a
  comment in the recipe instead.
- Do not change `system.stateVersion` during upgrades. Edit `hardware-configuration.nix`
  and `disko.nix` only when the requested hardware or disk change requires it.
- Never hand-edit encrypted payloads or commit plaintext credentials; use
  `sops secrets/<file>`.
- Change `flake.lock` only when intentionally updating inputs.

## Tooling

Scripts in `scripts/` document their options in `--help` or their header comment.

- `deploy.sh` deploys with Colmena, and `deploy-prism.sh` updates the `prism` input and
  commits the lock file. Run either only when asked; `deploy.sh status` only reads.
- `m75q.sh` wakes, finds, deploys to and runs commands on the M75q hosts.
- `nix-update.sh <package>` updates a local recipe.
- `strata-ab/ab.sh` and `llama-ab/ab.sh` benchmark model servers on relic. Both interrupt
  `llama-swap.service`.
- Use `, <command>` (comma) for one-off tools from nixpkgs. Tools a host or service needs
  belong in its aspect, host or package.
- Prefer the Nix MCP server to memory or web search for packages, options and version
  history, and query the channel that matches the input being changed.

## Validation

- After Nix changes, run `scripts/cfg-chk.sh`. It checks the formatting of changed
  files and evaluates, without building, every host, container and package they affect.
- Nix sees only tracked files. If the run warns about new files, run the
  `git add --intent-to-add` command it prints and check again.
- Claim only what the result block says ran. `INCOMPLETE` (exit 3) is not a pass, and
  `--host NAME` does not validate the hosts it skips. Report new warnings.
- If memory is short, limit each Nix process with `--memory-max SIZE`.
- After updating flake inputs, run it with `--full`. Remove workarounds reported `ready`
  once confirmed unnecessary, or update their probes.
- For structural Den changes, run it with `--snapshot FILE` before and after, then compare
  with `diff -u`. Investigate ordering differences too.
- To retire a host but keep its directory, add it to `archived_hosts` in
  `scripts/cfg-chk.sh`.
- When a change merits a real build, use `nh os build --hostname <host> .`, which does not
  activate it. Distinguish evaluation, builds and user-reported runtime results.

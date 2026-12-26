# NixOS Configs

This repository contains my personal collection of [NixOS](https://nixos.org/) configuration files. It is used to manage and deploy my machines.

## Deployment

[Colmena](https://colmena.cli.rs/unstable/tutorial/flakes.html) manages every host.
[`den/colmena.nix`](den/colmena.nix) gives each one a single tag: `workstation`,
`server` or `m75q`.

[`scripts/deploy.sh`](scripts/deploy.sh) deploys the commit on `origin/main`:

```sh
# Compare each host's revision with origin/main. Changes nothing.
scripts/deploy.sh status

# Deploy and activate every host except coagulation.
scripts/deploy.sh

# Build without activating.
scripts/deploy.sh --on @m75q build

# Deploy some hosts, by name, glob or tag. @server includes coagulation.
scripts/deploy.sh --on warlock,@m75q
```

It skips hosts that SSH cannot reach. `coagulation` builds for other hosts, so it is
deployed only when `--on` selects it, and always last. The workstation you run the
script on deploys itself locally. `--dirty` deploys uncommitted or unpushed work, and
`--help` lists the rest.

Each host builds its own system (`deployment.buildOnTarget = true`). `backwash`,
`relic`, `midship`, `turf` and `warlock` send their builds to `coagulation`.

Colmena connects as root to each host's Tailscale MagicDNS name. Root accepts the keys
`chris@relic` and `chris@backwash`; from another workstation, load one of them into your
SSH agent.

[`scripts/m75q.sh`](scripts/m75q.sh) also wakes, reboots and powers off the six M75q
hosts, and runs commands on them.

The workstation aspect installs the Colmena CLI. To use the pinned version directly:

```sh
nix run .#colmena -- eval -E '{ nodes, ... }: builtins.attrNames nodes'
```

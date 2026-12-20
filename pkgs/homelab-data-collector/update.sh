#!/usr/bin/env bash
# Point the package at the newest commit on main. The repository is private,
# so this reads it with git (your SSH key or `gh` login), and the package uses
# builtins.fetchGit, which needs only the rev. Run from the flake root, as
# scripts/nix-update.sh does.
set -euo pipefail

file=pkgs/homelab-data-collector/package.nix
url=https://github.com/h0lylag/homelab-data-collector.git

rev=$(git ls-remote "$url" refs/heads/main | cut -f1)
if [[ ! $rev =~ ^[0-9a-f]{40}$ ]]; then
  echo "update.sh: could not read main from $url" >&2
  exit 1
fi

old=$(sed -n 's/^ *rev = "\([0-9a-f]\{40\}\)";$/\1/p' "$file")
if [[ $rev == "$old" ]]; then
  echo "homelab-data-collector: already at $rev"
  exit 0
fi

sed -i \
  -e "s/rev = \"$old\";/rev = \"$rev\";/" \
  -e "s/version = \"0\.1\.0-unstable-[0-9-]*\";/version = \"0.1.0-unstable-$(date -u +%F)\";/" \
  "$file"
echo "homelab-data-collector: ${old:0:7} -> ${rev:0:7}"

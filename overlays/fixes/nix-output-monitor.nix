final: prev:
let
  # fix(json): handle unknown activity and result types gracefully
  # https://github.com/maralorn/nix-output-monitor/pull/321 (merged, unreleased)
  patch = final.fetchpatch {
    url = "https://github.com/maralorn/nix-output-monitor/commit/d48ff7935da72a5a5764ee8c5358d38417b0f337.patch";
    stripLen = 1;
    hash = "sha256-83jk9DwNJZFbPzG6g9G8fW165hLolA1MjyerpqN9T3s=";
  };
  alreadyPatched = builtins.any (p: p.name == patch.name) (prev.nix-output-monitor.patches or [ ]);
in
{
  # Determinate Nix 3.23+ logs activity type 10113, which nom 2.2.0 rejects
  # with a ParseNixJSONMessageError on every such line (so on every
  # `nh os switch`). nixpkgs master carries the upstream fix
  # (NixOS/nixpkgs#576147); 26.05 does not yet. Skip sets that already have it,
  # such as relic's unstable nixpkgs.
  nix-output-monitor =
    if alreadyPatched then
      prev.nix-output-monitor
    else
      prev.nix-output-monitor.override {
        extraComposeFunctions = [ (final.haskell.lib.compose.appendPatch patch) ];
      };
}

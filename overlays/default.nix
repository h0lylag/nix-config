{ inputs }:
{
  sources =
    _final: prev:
    let
      system = prev.stdenv.hostPlatform.system;
      config.allowUnfree = true;
    in
    {
      stable = import inputs.nixpkgs { inherit system config; };
      unstable = import inputs.nixpkgs-unstable { inherit system config; };
    };
  local = import ./local.nix;

  bolt-launcher = import ./fixes/bolt-launcher.nix;
  chiaki-ng = import ./fixes/chiaki-ng.nix;
  fastmcp = import ./fixes/fastmcp.nix;
  mumble = import ./fixes/mumble.nix;
}

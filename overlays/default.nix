{ inputs }:
let
  # python3Packages.dirhash (harbor's only missing runtime dep) is not in
  # nixpkgs; carry it in our own sets.
  python-dirhash = _final: prev: {
    python3Packages = prev.python3Packages.override (old: {
      overrides = prev.lib.composeExtensions (old.overrides or (_: _: { })) (
        self: super: {
          dirhash = self.callPackage ./python3-packages/dirhash/package.nix { };
        }
      );
    });
  };
in
{
  sources =
    _final: prev:
    let
      system = prev.stdenv.hostPlatform.system;
      config.allowUnfree = true;
    in
    {
      stable = import inputs.nixpkgs { inherit system config; };
      unstable = import inputs.nixpkgs-unstable {
        inherit system config;
        overlays = [ python-dirhash ];
      };
    };
  local = import ./local.nix;

  bolt-launcher = import ./fixes/bolt-launcher.nix;
  chiaki-ng = import ./fixes/chiaki-ng.nix;
  fastmcp = import ./fixes/fastmcp.nix;
  llama-cpp = import ./fixes/llama-cpp.nix;
  mumble = import ./fixes/mumble.nix;
  nix-output-monitor = import ./fixes/nix-output-monitor.nix;
  trayscale = import ./fixes/trayscale.nix;
  unsloth-desktop = import ./fixes/unsloth-desktop.nix;
}

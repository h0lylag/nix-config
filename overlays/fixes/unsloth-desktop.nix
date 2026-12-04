_final: prev:
let
  version = "0.1.927-beta";
in
{
  # nixpkgs builds the Tauri app inside a let binding, so it is reached through
  # the builders the recipe is called with rather than overrideAttrs.
  unsloth-desktop = prev.unsloth-desktop.override {
    rustPlatform = prev.rustPlatform // {
      buildRustPackage =
        f:
        prev.rustPlatform.buildRustPackage (
          finalAttrs:
          f finalAttrs
          // {
            inherit version;

            src = prev.fetchFromGitHub {
              owner = "unslothai";
              repo = "unsloth";
              tag = "v${version}";
              hash = "sha256-E1tyVu6TR+ScCpidv6zGHSNlmRtBR4BvPBzL7IqK9xE=";
            };

            cargoHash = "sha256-2J/rzAs4nC1lwvdgezqtPX3fVr6EVITyo9t2QK72hpc=";

            npmDeps = prev.fetchNpmDeps {
              name = "${finalAttrs.pname}-${version}-npm-deps";
              inherit (finalAttrs) src;
              sourceRoot = "${finalAttrs.src.name}/${finalAttrs.npmRoot}";
              hash = "sha256-ep53xS/wMCQ8lr1U58PUTdFbZVHWf/EgUk4ZtgV4OgI=";
            };
          }
        );
    };
    buildFHSEnv = args: prev.buildFHSEnv (args // { inherit version; });
  };
}

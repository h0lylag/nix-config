{ ... }:
{
  den.aspects.llm.nixos.imports = [
    ./llama-cpp.nix
    ./maya.nix
    ./open-webui.nix
    ./strata.nix
    ./websearch.nix
  ];
}

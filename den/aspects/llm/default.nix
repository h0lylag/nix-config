{ ... }:
{
  # relic's GPU stack.
  den.aspects.llm.nixos.imports = [
    ./llama-cpp-gpu.nix
    ./maya.nix
    ./open-webui.nix
    ./strata.nix
    ./websearch.nix
  ];

  # coagulation's CPU-only stack: llama-swap and Open WebUI in front of it.
  den.aspects.llm-cpu.nixos.imports = [
    ./llama-swap-cpu.nix
    ./open-webui-cpu.nix
  ];
}

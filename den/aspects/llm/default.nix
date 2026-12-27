{ ... }:
{
  # relic's GPU stack: llama-swap in front of every engine, and Open WebUI.
  den.aspects.llm.nixos.imports = [
    ./llama-swap-gpu.nix
    ./open-webui.nix
    ./websearch.nix
  ];

  # coagulation's CPU-only stack: llama-swap and Open WebUI in front of it.
  den.aspects.llm-cpu.nixos.imports = [
    ./llama-swap-cpu.nix
    ./open-webui-cpu.nix
  ];
}

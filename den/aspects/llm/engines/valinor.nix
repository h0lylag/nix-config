# Valinor's models for ../llama-swap-gpu.nix, as llama-swap model entries. Its
# Autopilot sets every flag not given here from the model, the drafter and the free
# VRAM and RAM; llama-server --valinor-auto-dry-run prints what it picks.
{
  lib,
  pkgs,
  stateDir,
  origin,
}:
let
  cascade = import ../models/nemotron-cascade-3.nix pkgs;

  models = {
    nemotron-cascade-3-iq4_nl_m-valinor = {
      inherit (cascade) model;
      model-draft = cascade.draft;
      # Explicit, because Autopilot's shrinks with the free VRAM, and the agents would
      # run past its end.
      ctx-size = 262144;
      # Always through the expert cache. When the model just fits in the free VRAM,
      # Autopilot loads all of it there instead, which ignores the reserve below and
      # left 0.4 GiB.
      cpu-moe = true;
      # Autopilot's 8192 is no faster on relic, and evicted the GPU's queues for
      # 11-18 s while loading.
      batch-size = 4096;
      ubatch-size = 4096;
      # NVIDIA's evaluation settings.
      temp = 1.0;
      top-p = 0.95;
      top-k = 0;
      min-p = 0.0;
    };
  };

  toArgs = lib.cli.toCommandLine (name: {
    option = "--${name}";
    sep = null;
    explicitBool = false;
  });
in
lib.mapAttrs (
  name: options:
  let
    args = toArgs (
      {
        alias = name;
        # By default any web page may call the server.
        cors-origins = origin;
        monitor-data-dir = "${stateDir}/valinor";
      }
      // options
    );
  in
  {
    cmd = "${lib.getExe pkgs.local.valinor} --host 127.0.0.1 --port \${PORT} ${lib.escapeShellArgs args}";
    env = [
      # MiB of VRAM kept out of the expert cache, for the desktop, which can lock up
      # when it needs more. With a 247K-token prompt this left 2.3 GiB free on relic.
      "GGML_CUDA_MOE_CACHE_RESERVE_MB=3072"
    ];
    # Answers only once the model is loaded.
    checkEndpoint = "/health";
  }
) models

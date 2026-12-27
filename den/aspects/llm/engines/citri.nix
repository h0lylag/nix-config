# Citri's models for ../llama-swap-gpu.nix, as llama-swap model entries.
{
  lib,
  pkgs,
  stateDir,
  tailnetName,
}:
let
  abliterated = import ../models/glimmer-abliterated.nix pkgs;

  citriCommonArgs = [
    "--engine"
    "MuseGlimmer15/RX7900XTX"
    # Explicit, so that a start without enough free VRAM fails. By default the
    # context shrinks to fit, and the agents would run past its end.
    "--context-size"
    "262144"
    # Conversations kept in RAM, so that returning to one does not read it all
    # again. A full one takes about 2.5 GiB; the budget, in MiB, holds 16.
    "--cache-sessions"
    "16"
    "--cache-size"
    "40960"
    # Also accept calls that stray from the template's format. By default they
    # come back as text, which ends an agent's turn.
    "--enable-tolerant-tool-calls"
  ];

  # Muse Glimmer 1.5 again, on Citri: with the same weights, prompts and sampling
  # 0.3.3 wrote 2.2 times as fast as Strata after a 53K prompt on relic and 40-60%
  # faster on short ones. The first start downloads 19 GB from Meta.
  citriId = "glimmer-int4-citri";
  citriArgs = citriCommonArgs ++ [
    "--model"
    "meta:int4"
    "--model-id"
    citriId
  ];

  # The abliterated weights. Tensors, layout and quantization match Meta's preset, so
  # Citri's kernels, VRAM and context are unchanged. With a local -m file the
  # launcher resolves no HF preset, so --draft and --mmproj must be files too.
  citriAbliteratedId = "glimmer-int4-abliterated-citri";
  citriAbliteratedArgs = citriCommonArgs ++ [
    "-m"
    abliterated.model
    "--draft"
    abliterated.draft
    "--mmproj"
    abliterated.mmproj
    "--model-id"
    citriAbliteratedId
  ];

  model = args: env: {
    cmd = "${lib.getExe pkgs.local.citri} ${lib.escapeShellArgs args} --listen 127.0.0.1:\${PORT}";
    # llama-swap passes the client's Host header on.
    env = [ "CITRI_ALLOWED_HOSTS=${tailnetName}" ] ++ env;
    checkEndpoint = "/health";
  };
in
{
  ${citriId} = model citriArgs [ "HF_HOME=${stateDir}/citri/huggingface" ];
  # No HF_HOME: the weights, drafter and projector come from the store.
  ${citriAbliteratedId} = model citriAbliteratedArgs [ ];
}

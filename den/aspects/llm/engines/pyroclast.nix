# Pyroclast's models for ../llama-swap-gpu.nix, as llama-swap model entries.
{
  lib,
  pkgs,
  tailnetName,
}:
let
  glimmer = import ../models/glimmer-abliterated.nix pkgs;

  # 170 GB, too much for the root disk. Nothing downloads these by itself:
  #   cd /mnt/nvme-970/pyroclast
  #   hf download AtomicChat/NemoChonk-Nano-95B-A7B-Uncensored-GGUF --local-dir nemochonk \
  #     --include 'NemoChonk-*-MXFP4_MOE/*.gguf' --include 'mmproj-*-BF16.gguf'
  #   hf download unsloth/NemoChonk-Nano-95B-A7B-Preview-GGUF --local-dir nemochonk \
  #     mtp-NemoChonk-Nano-95B-A7B-Preview-Q8_0.gguf
  #   hf download unsloth/Qwen3.8-Flash-Next-GGUF --local-dir flash-next --include 'UD-Q4_K_XL/*' \
  #     --include 'MTP/mtp-Qwen3.8-Flash-Next-shared-Q8_0.gguf' --include mmproj-BF16.gguf
  modelDir = "/mnt/nvme-970/pyroclast";

  # GiB of VRAM for everything else, the desktop's own share included. Automatic
  # took 5 on relic, which left 1.4 free with RAM nearly full; the
  # desktop can lock up when it then needs more.
  reserve = 6;

  models = {
    nemochonk-nano-pyroclast = {
      model = "${modelDir}/nemochonk/NemoChonk-Nano-95B-A7B-Preview-Uncensored-MXFP4_MOE";
      draft = "${modelDir}/nemochonk/mtp-NemoChonk-Nano-95B-A7B-Preview-Q8_0.gguf";
      eyes = "${modelDir}/nemochonk/mmproj-NemoChonk-Nano-95B-A7B-Preview-BF16.gguf";
      inherit reserve;
    };
    glimmer-int4-abliterated-pyroclast = {
      model = glimmer.model;
      draft = glimmer.draft;
      eyes = glimmer.mmproj;
      # 256K left under 1 GiB of VRAM free. Pyroclast shortens a context that does
      # not fit without failing, and the agents would run past its end.
      ctx = 196608;
      # GiB of RAM for other conversations, as for Citri. The weights are all in VRAM.
      park = 40;
    };
    "qwen3.8-flash-next-q4_k_xl-pyroclast" = {
      model = "${modelDir}/flash-next/UD-Q4_K_XL/Qwen3.8-Flash-Next-UD-Q4_K_XL-00001-of-00004.gguf";
      draft = "${modelDir}/flash-next/MTP/mtp-Qwen3.8-Flash-Next-shared-Q8_0.gguf";
      eyes = "${modelDir}/flash-next/mmproj-BF16.gguf";
      inherit reserve;
      # GiB of RAM. Automatic left 6 of relic's 96 available and pushed the desktop
      # into swap; this leaves 15 and writes about 5-15% slower, with more of the
      # rarest experts read from the SSD.
      ram = 64;
    };
  };
in
lib.mapAttrs (
  _: options:
  let
    args = {
      # Each model's context is also the agents' limit (agents/agent-models.nix).
      ctx = 262144;
      # llama-swap passes the client's Host header on.
      hosts = tailnetName;
    }
    // options;
  in
  {
    cmd = lib.concatStringsSep " " (
      [ "${lib.getExe pkgs.local.pyroclast} serve --port \${PORT}" ]
      ++ lib.mapAttrsToList (name: value: "--${name} ${lib.escapeShellArg value}") args
    );
    # Answers only once the model is loaded.
    checkEndpoint = "/health";
  }
) models

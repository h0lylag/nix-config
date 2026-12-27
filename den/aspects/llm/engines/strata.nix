# Strata's models for ../llama-swap-gpu.nix, as llama-swap model entries, and the
# engine settings its unit passes on.
{
  lib,
  pkgs,
  stateDir,
  tailnetName,
}:
let
  # Strata keeps launch choices in its home and reuses them on later starts, so
  # Glimmer gets its own home rather than inheriting Qwen's engine options.
  glimmerDir = "${stateDir}/glimmer";
  strata = pkgs.local.strata;
  # Qwen3.8-Flash-Next from ISTA-DASLab. IQ3_S keeps every expert and has the
  # best quality of the four sizes: about 55 GB of RAM plus VRAM once loaded,
  # and an 84 GB download on first start.
  qwenArgs = [
    "--family"
    "qwen"
    "--model"
    "iq3_s"
    # Explicit, so it overrides the folder an earlier run saved.
    "--data-dir"
    "${stateDir}/Strata-data"
    # One slot, like llama-server: each extra slot takes VRAM from the
    # expert cache.
    "--parallel"
    "1"
    "--context"
    "256k"
    # Pictures go to the CPU reader, a few seconds each; the GPU reader would
    # take about 1.4 GB of VRAM from the expert cache. Strata downloads the
    # reader's 0.9 GB mmproj beside the model.
    "--vision"
    "cpu"
    # The desktop and games share this GPU. At the default 700 MiB margin
    # amdgpu starts moving their memory into system RAM and KWin stutters.
    "--set"
    "vram-reserve-mib=4096"
    # 32K prompt chunks instead of the automatic 8K: on relic fresh prompts
    # of 14K and 54K tokens read 22% and 29% faster, short-prompt decode is
    # unchanged and the answer right after a 14K prompt is 5% slower.
    "--set"
    "prefill=auto:32768"
    # The share of VRAM-cache misses read over PCIe; the CPU pool computes the
    # rest. The gfx11 default 0.55 decoded 4% slower than 0.65 on relic.
    "--set"
    "pcie-frac=0.65"
    # Experimental Speed Projection: the shipped 480 KB control vector removes
    # the refusal direction from every hyper-connection stream after layers
    # 4-44, so the model declines far less (Strata's uncensoring). Cost is
    # 0.2-0.4% per token and a small KL shift; the engine log says
    # "control vector mode = project". Requests opt out with
    # "experimental_speed_projection": false, the web UI has a switch, and
    # off is token for token the stock model.
    "--set"
    "control-vector-scaled=${strata}/share/strata/data/experimental-speed-projection/Qwen3.8-Flash-Next-experimental-speed-projection.gguf:1.0"
    "--set"
    "control-vector-layer-range=4-44"
    "--set"
    "cvec-mode=project"
    "--set"
    "cvec-dir=per-layer"
  ];

  # Muse Glimmer 1.5 30B, on its own engine. The model is dense, so everything has
  # to fit in VRAM: 14.6 GiB of weights and 1.5 GiB for the DFlash-2 drafter, which
  # Strata turns on by itself. Flags not explained here are as for Qwen above.
  glimmerArgs = [
    "--family"
    "glimmer"
    "--data-dir"
    "${glimmerDir}/Strata-data"
    "--parallel"
    "1"
    "--context"
    "256k"
    # 1.7 GiB at 256K. Automatic picks q4_1 from 128K up; fp16 takes 3.3 GiB.
    "--kv"
    "q8_0"
    # The GPU reader would take 1.9 GiB of the VRAM the desktop needs. This
    # engine has no --vram-reserve-mib: what these settings leave is the margin.
    "--vision"
    "cpu"
    # Automatic falls back to 256 when the desktop holds more VRAM at start,
    # which reads prompts far slower.
    "--set"
    "prefill-chunk=1024"
    # Tokens drafted per step, tuned for long agent sessions. Against the default
    # 15, relic writes 18% faster after a 14K prompt and 32% faster after 53K, both
    # with GLIMMER_KV_SPLITS_T16 below; short prompts write about 11% slower.
    "--set"
    "draft-k=8"
  ];

  # The weights that Citri and Pyroclast serve too. Strata takes no single file or
  # label of its own for this family: it looks in the file's folder for the build's
  # published names, with the drafter and picture reader beside it.
  abliterated = import ../models/glimmer-abliterated.nix pkgs;
  abliteratedDir = pkgs.linkFarm "muse-glimmer-abliterated" {
    "Muse-Glimmer-1.5-30B-INT4-Q4_K.gguf" = abliterated.model;
    "dflash-Muse-Glimmer-1.5-30B-INT4-Q4_K.gguf" = abliterated.draft;
    "mmproj-Muse-Glimmer-1.5-30B-INT4.gguf" = abliterated.mmproj;
  };

  # `strata launch` starts the server in the background and returns, but
  # llama-swap manages a foreground process. This stays up as long as the server
  # answers and stops it on SIGTERM.
  runModel = pkgs.writeShellApplication {
    name = "strata-model";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      strata
    ];
    text = ''
      port=$1
      export HOME=$2 STRATA_INSTALL_DIR=$2/install
      shift 2
      mkdir -p "$HOME"
      trap 'strata launch --stop; exit 0' TERM INT
      # In the background: bash runs a trap only between foreground commands.
      strata launch "$@" --port "$port" --access local --no-api-key --yes --no-tui &
      wait $!
      # Exit status 7 is a refused connection: the server is gone. A slow answer
      # only means it is busy.
      while rc=0; curl -s -m 10 -o /dev/null "http://127.0.0.1:$port/health" || rc=$?; ((rc != 7)); do
        sleep 5 &
        wait $!
      done
      echo "the Strata server on port $port is gone" >&2
      exit 1
    '';
  };
in
{
  models =
    lib.mapAttrs
      (_: model: {
        cmd = "${lib.getExe runModel} \${PORT} ${model.home} ${lib.escapeShellArgs model.args}";
        # Answers only once the model is loaded.
        checkEndpoint = "/health";
        # The id Strata itself reports.
        useModelName = model.id;
      })
      {
        "qwen3.8-flash-next-iq3_s" = {
          id = "qwen3.8-flash-next-iq3_s";
          home = stateDir;
          args = qwenArgs;
        };
        # Meta's 4-bit quantization-aware weights in Unsloth's conversion. The first
        # start downloads 19 GB, picture reader included.
        "glimmer-ud-q4_k_xl" = {
          id = "glimmer-ud-q4_k_xl";
          home = glimmerDir;
          args = glimmerArgs ++ [
            "--model"
            "UD-Q4_K_XL"
          ];
        };
        "glimmer-int4-abliterated-strata" = {
          id = "glimmer-int4-q4_k";
          home = glimmerDir;
          args = glimmerArgs ++ [
            "--model"
            "INT4-Q4_K"
            "--model-path"
            "${abliteratedDir}"
          ];
        };
      };

  # These are Qwen's, except GLIMMER_*. No other engine reads them.
  environment = {
    # A hand-built engine has no hipBLASLt tuning table of its own. This one
    # was calibrated on a 7900 XTX for hipBLASLt 1.2.2, the version this
    # package links; it speeds up prompt processing but rounds differently
    # from plain hipBLAS.
    STRATA_HIPBLASLT_TUNING = "${strata}/share/strata/tools/hip/gfx1100-hipblaslt-100202.txt";
    # omp reaches this server by its MagicDNS name (local.omp.llmHost in
    # den/aspects/llm/agents/omp.nix); without this the DNS-rebinding Host check answers
    # that name with 403. IP-literal clients always pass, as before.
    STRATA_ALLOWED_HOSTS = tailnetName;
    # Hand a well-formed call of a tool the request did not declare back as a
    # tool call. The default returns it as text with finish_reason "stop", so
    # the client ends the turn silently and the model, which then never sees
    # a result, blames "empty" tool output. omp reaches MCP tools through
    # bash shims; Qwen3.8 sometimes writes `<function=mcp__x_y>` anyway, and
    # with this the client answers with its unknown-tool error instead.
    STRATA_UNDECLARED_TOOL_CALLS = "call";
    # Fill the 47 GiB expert arena with O_DIRECT reads; buffered reads leave
    # a second copy of the expert files in the page cache.
    STRATA_UNBUFFERED_LOAD = "1";
    # The exact long-prompt QSA scorer, opt-in on gfx1100. Upstream measured
    # prompts of 131K tokens 10-13% faster and 240K 22% on a 7900 XTX.
    STRATA_SCORES_THREAD = "1";
    # The engine turns these on by default only for gfx12 and gfx1151. They
    # change rounding, but on relic they moved first-token logprobs less
    # than two restarts of the same config, for decode +4.6% and prompts
    # +44-50% (scripts/strata-ab).
    STRATA_EXP_MODE = "8";
    STRATA_HC_Q8 = "1";
    STRATA_PF_FUSED = "1";
    STRATA_HIP_WMMA = "1";
    STRATA_GDN_CHUNKED = "1";
    STRATA_PF_F16 = "1";
    STRATA_PA_FAST = "1";
    STRATA_HC_UPMIX = "1";
    STRATA_PF_GEMM = "1";
    STRATA_PF_PAD = "1";
    # Attention splits, 32 by default. Alone, 64 wrote about 10% faster after 14K
    # and 53K prompts on relic.
    GLIMMER_KV_SPLITS_T16 = "64";
  };
}

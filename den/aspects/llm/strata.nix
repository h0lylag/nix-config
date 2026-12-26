# relic's Strata service, on port 8081. Strata serves one model per process, so
# strata.service runs llama-swap, which loads the model a request names and
# unloads the other one first. Nothing is loaded until the first request. Citri,
# a second engine for Muse Glimmer, is one of its models too: only one llama-swap
# can take turns with the GPU.
{ lib, pkgs, ... }:
let
  port = 8081;
  stateDir = "/var/lib/strata";
  # Strata keeps launch choices in its home and reuses them on later starts, so
  # Glimmer gets its own home rather than inheriting Qwen's engine options.
  glimmerDir = "${stateDir}/glimmer";
  strata = pkgs.local.strata;
  tailnetName = "relic.tail97ca.ts.net";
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

  # Muse Glimmer 1.5 30B, on its own engine. Flags not explained here are as
  # for Qwen above.
  glimmerArgs = [
    "--family"
    "glimmer"
    # Meta's 4-bit quantization-aware weights in Unsloth's conversion. The model
    # is dense, so everything has to fit in VRAM: 14.6 GiB of weights and 1.5 GiB
    # for the DFlash-2 drafter, which Strata turns on by itself. The first start
    # downloads 19 GB, picture reader included.
    "--model"
    "UD-Q4_K_XL"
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

  # The same INT4 weights with the refusal subspace projected out of them
  # (mrfakename's rank-2 abliteration, measured separately for chat and think
  # mode: 0/100 think-mode refusals, first-token KL 0.13). Tensors, layout and
  # quantization match Meta's preset, so Citri's kernels, VRAM and context are
  # unchanged; the drafter and projector are Meta's, unedited, and the repo
  # ships copies. The hashes are that repository's git-LFS OIDs, and the
  # revision is its HEAD commit, so a re-upload upstream cannot break a
  # pinned fetch. With a local -m file the launcher resolves no HF preset,
  # so --draft and --mmproj must be files too. llama-swap still loads one
  # model at a time: this entry exists to A/B against the stock one, and
  # either can answer.
  citriAbliteratedId = "glimmer-int4-abliterated-citri";
  abliteratedRepo = "https://huggingface.co/mrfakename/Muse-Glimmer-1.5-30B-abliterated-GGUF/resolve/765cb7ae2727d12af19b7b1ab97ff3bab1cf8e64";
  citriAbliteratedArgs = citriCommonArgs ++ [
    "-m"
    (pkgs.fetchurl {
      url = "${abliteratedRepo}/Muse-Glimmer-1.5-30B-abliterated-INT4-Q4_K.gguf";
      hash = "sha256-L+46NsNtY2UmJgHqeGxDPtA+Pl8qPDhY5fEnbaYdhaM=";
    })
    "--draft"
    (pkgs.fetchurl {
      url = "${abliteratedRepo}/dflash-Muse-Glimmer-1.5-30B-INT4-Q4_K.gguf";
      hash = "sha256-9gq23uEIfYMM6hYei5qgGQ/k4d2FenjKqJKqJmT0YdI=";
    })
    "--mmproj"
    (pkgs.fetchurl {
      url = "${abliteratedRepo}/mmproj-Muse-Glimmer-1.5-30B-INT4.gguf";
      hash = "sha256-e3zK8NBXMtQsbEGt0WYWCGz/30JsfFW5Rg24JCnaKCc=";
    })
    "--model-id"
    citriAbliteratedId
  ];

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

  # JSON, which is also YAML, so that scripts/strata-ab can edit a copy.
  swapConfig = (pkgs.formats.json { }).generate "strata-llama-swap.json" {
    # Loading takes about a minute, but a model's first start also downloads it.
    # A failed start ends at once instead of waiting this long.
    healthCheckTimeout = 7200;
    # An open tab of a model's web page, /upstream/<model>/, asks for these. They must
    # not load its model, or the tab evicts whichever model is in use. The first
    # pattern is llama-swap's default, which setting this replaces, plus the other
    # file types the pages use: Strata's asks for an SVG by itself.
    upstream.ignorePaths = [
      ".*\\.(js|mjs|json|css|png|gif|jpg|jpeg|ico|txt|svg|woff2|wasm|webmanifest)$"
      "^/(health|metrics|mcp|api/expert-heat|props|slots|tools)$"
    ];
    # Strata's own output in the journal too, not only llama-swap's.
    logToStdout = "both";
    # Show loading progress in chat UIs' thinking field.
    sendLoadingState = true;
    # The names are the ids Strata itself reports, so requests pass unchanged.
    models =
      lib.mapAttrs
        (_: model: {
          cmd = "${lib.getExe runModel} \${PORT} ${model.home} ${lib.escapeShellArgs model.args}";
          # Answers only once the model is loaded.
          checkEndpoint = "/health";
        })
        {
          "qwen3.8-flash-next-iq3_s" = {
            home = stateDir;
            args = qwenArgs;
          };
          "glimmer-ud-q4_k_xl" = {
            home = glimmerDir;
            args = glimmerArgs;
          };
        }
      // {
        ${citriId} = {
          cmd = "${lib.getExe pkgs.local.citri} ${lib.escapeShellArgs citriArgs} --listen 127.0.0.1:\${PORT}";
          env = [
            "HF_HOME=${stateDir}/citri/huggingface"
            # llama-swap passes the client's Host header on; see
            # STRATA_ALLOWED_HOSTS below.
            "CITRI_ALLOWED_HOSTS=${tailnetName}"
          ];
          checkEndpoint = "/health";
        };
        ${citriAbliteratedId} = {
          # No HF_HOME: the weights, drafter and projector come from the store.
          cmd = "${lib.getExe pkgs.local.citri} ${lib.escapeShellArgs citriAbliteratedArgs} --listen 127.0.0.1:\${PORT}";
          env = [ "CITRI_ALLOWED_HOSTS=${tailnetName}" ];
          checkEndpoint = "/health";
        };
      };
  };
in
{
  # A real account, not DynamicUser: Strata refuses model folders inside
  # system paths such as /var/lib unless they sit under the user's own home,
  # and a dynamic user's /var/lib/strata is a symlink into /var/lib/private.
  users = {
    users.strata = {
      isSystemUser = true;
      group = "strata";
      home = stateDir;
      extraGroups = [
        "render"
        "video"
      ];
    };
    groups.strata = { };
  };

  systemd.services.strata = {
    description = "Strata inference server";
    # Not enabled at boot: Strata and llama-server both want the whole GPU, so
    # starting either stops the other.
    conflicts = [ "llama-cpp.service" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    # The engine settings below are Qwen's, except GLIMMER_*. Neither engine reads
    # the other's.
    environment = {
      HOME = stateDir;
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
    serviceConfig = {
      Type = "exec";
      # Like llama-server, unauthenticated and reachable only over the tailnet:
      # the firewall opens tailscale0 and keeps this port closed on the LAN.
      ExecStart = "${lib.getExe pkgs.llama-swap} --listen=[::]:${toString port} --config=${swapConfig}";
      # Signal only llama-swap, which has the loaded model stopped cleanly. It
      # gives up after 35 s; systemd then kills whatever is left.
      KillMode = "mixed";
      TimeoutStopSec = 45;
      # Lets the engine lock its 26.8 GiB n-gram (PLE) table in RAM when the
      # conversation cache leaves room, so memory pressure cannot evict it.
      LimitMEMLOCK = "infinity";
      # The GPU reads the expert arena through a KFD userptr. Swapping any of
      # it out evicts the engine's GPU queues, as it did for Maya.
      MemorySwapMax = 0;

      User = "strata";
      Group = "strata";
      StateDirectory = "strata";
      StateDirectoryMode = "0700";
      NoNewPrivileges = true;
      ProtectHome = true;
      PrivateTmp = true;
    };
  };
}

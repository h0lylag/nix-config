# coagulation's model server: llama-swap on port 8090 starts a llama-server
# for whichever preset a request names and stops the previous one, so one
# model is in RAM at a time. Open WebUI and other clients see one
# OpenAI-compatible endpoint listing every preset in ./models/cpu.
#
# CPU only, on two Xeon Gold 6132 (Skylake-SP) with six DDR4-2666 channels
# per socket. The Quadro P620s are passed through to VMs.
{ lib, pkgs, ... }:
let
  # Model files live here, outside any downloader's cache. Each preset names
  # its file. To add one, download it, e.g. as root:
  #   nix shell nixpkgs#python3Packages.huggingface-hub -c \
  #     hf download <repo> <file> --local-dir /var/lib/llm-models
  modelDir = "/var/lib/llm-models";

  servers = {
    # ik_llama.cpp, from llama-bench on 2026-12-02 (t/s, prompt / generate):
    #   Qwen3.6-35B-A3B  upstream, socket 0, 14 threads      67.6 / 12.1
    #                    ik, socket 0, 14 threads           126.4 / 20.4
    #                    ik, both sockets, 28 threads       203.2 / 25.4
    #   gpt-oss-120b     upstream, socket 0, 14 threads      46.0 / 12.1
    #                    ik, socket 0, 14 threads            70.1 / 13.1
    #                    ik, both sockets, 28 threads       121.2 / 18.9
    # After an 8192-token prompt, Qwen generated 10.1 (upstream, socket 0),
    # 19.0 (ik, socket 0) and 21.8 (ik, both sockets). ik's -rtr, -muge and
    # -thp options moved results by 3-8%.
    ik = pkgs.local.ik-llama-cpp;

    # Upstream llama.cpp. nixpkgs builds without -march=native, and under
    # Nix ggml then enables no x86 extensions at all, so list Skylake-SP's.
    # GGML_AVX512 is AVX-512 F/CD/VL/DQ/BW and does not imply the AVX2 and
    # FMA paths; the CPU has no VNNI, BF16 or AMX.
    upstream = pkgs.llama-cpp.overrideAttrs (old: {
      cmakeFlags =
        old.cmakeFlags
        ++ map (flag: lib.cmakeBool flag true) [
          "GGML_SSE42"
          "GGML_AVX"
          "GGML_AVX2"
          "GGML_FMA"
          "GGML_F16C"
          "GGML_BMI2"
          "GGML_AVX512"
        ];
    });
  };
  server = lib.getExe' servers.ik "llama-server";

  presets = import ./presets.nix lib ./models/cpu;

  # Flags every model gets. Both servers take them in this form; ik's
  # parser does not accept --flag=value.
  common = {
    host = "127.0.0.1";
    port = "\${PORT}"; # a llama-swap macro
    # Both sockets' physical cores, with memory interleaved below. With 56
    # threads, hyperthreads included, ik's Qwen generated 8.5 t/s instead of
    # 25.4. Upstream is the other way round: on both sockets it generated
    # 7.3-8.0 t/s against 12.1 on one, so switching back to it means
    # 14 threads and socket 0 again.
    threads = 28;
    threads-batch = 28;
    # Prompt processing: 67.6 t/s at 2048 against 56.6 at the default 512
    # and 57.3 at 4096 on upstream; ik was also fastest at 2048.
    ubatch-size = 2048;
    # Read the weights into anonymous memory. A mmap of a file on ZFS is
    # cached twice, in the ARC and the page cache, and the page-cache copy
    # can be dropped under pressure and read back mid-generation.
    no-mmap = true;
    flash-attn = "on";
    # Chat templates from the GGUF: gpt-oss's format and tool calls need
    # them. Upstream enables this by default; ik does not.
    jinja = true;
    parallel = 1;
  };

  toArgs =
    flags:
    lib.concatLists (
      lib.mapAttrsToList (
        flag: value:
        if value == true then
          [ "--${flag}" ]
        else if value == false || value == null then
          [ ]
        else
          [
            "--${flag}"
            (toString value)
          ]
      ) flags
    );

  modelCmd =
    name: preset:
    let
      files = {
        model = "${modelDir}/${preset.model}";
      }
      // lib.optionalAttrs (preset ? mmproj) { mmproj = "${modelDir}/${preset.mmproj}"; };
      flags =
        common
        // removeAttrs preset [
          "model"
          "mmproj"
        ]
        // files
        // {
          alias = name;
        };
    in
    lib.concatMapStringsSep " " lib.escapeShellArg ([ server ] ++ toArgs flags);
in
{
  services.llama-swap = {
    enable = true;

    # Binds every interface but is reachable only over the tailnet: the
    # firewall opens only tailscale0, keeping the LAN closed. Go listens
    # dual-stack on [::].
    listenAddress = "[::]";
    port = 8090;

    settings = {
      # Reading gpt-oss's 63 GB into RAM takes minutes.
      healthCheckTimeout = 900;
      # Unload after 30 idle minutes, returning the memory to the host.
      globalTTL = 1800;
      # Show loading progress in chat UIs' thinking field.
      sendLoadingState = true;
      # Include llama-server's output, such as its per-request timings, in
      # the journal.
      logToStdout = "both";

      # No matrix: a model in no set runs alone, so a request for another
      # model stops the loaded one first.
      models = lib.mapAttrs (name: preset: { cmd = modelCmd name preset; }) presets;
    };
  };

  systemd.tmpfiles.rules = [ "d ${modelDir} 0755 root root -" ];

  # Interleave model memory across both sockets, so the 28 threads draw on
  # both sockets' memory bandwidth; ik scales across them (see above).
  # gpt-oss's 63 GB also does not fit in one socket's free memory. Matches
  # the benchmarks, which ran under numactl --interleave=all with threads
  # left to the scheduler. llama-swap's llama-server children inherit it.
  systemd.services.llama-swap.serviceConfig = {
    NUMAPolicy = "interleave";
    NUMAMask = "all";
  };
}

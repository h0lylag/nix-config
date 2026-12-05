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

  # ik_llama.cpp, the only server here. llama-bench t/s, prompt / generate,
  # Qwen3.6-35B-A3B, 28 threads, --numa distribute, ubatch 2048:
  #   2026-12-02, upstream llama.cpp, socket 0, 14 threads    67.6 /  12.1
  #   2026-12-02, ik, socket 0, 14 threads                   126.4 /  20.4
  #   2026-12-02, ik, both sockets, 28 threads               203.2 /  25.4
  # Measured 2026-12-05 with -pg 512,128 -r 2, --no-mmap:
  #   ctx 131072, plain (the old configuration)              233.5 /  17.7
  #   ctx 262144, -rtr -muge (shipped)                       206.6 /  20.0
  # ik's -rtr repacks interleaved tensors and -muge merges each expert's up
  # and gate projections at load. Both cost prompt processing, which still
  # runs 4x the 512-token default, and buy 13% on generation - the workload
  # here is generation-dominated, so they are on.
  #
  # -thp is deliberately not set. In this fork it only reaches MAP_HUGETLB
  # through llama_mmap, and llama_model_loader::init_mappings skips that when
  # use_mmap is off, so with --no-mmap below it is inert: a run with -thp
  # loaded the model with no "using THP" line in its log and AnonHugePages
  # still 0 kB. Bench gains attributed to it were host-load noise.
  server = lib.getExe' pkgs.local.ik-llama-cpp "llama-server";

  presets = import ./presets.nix lib ./models/cpu;

  # Flags every model gets. ik's argument parser does not accept --flag=value,
  # so toArgs below passes each flag and its value as separate arguments.
  common = {
    host = "127.0.0.1";
    port = "\${PORT}"; # a llama-swap macro
    # Both sockets' physical cores, with memory interleaved below. With 56
    # threads, hyperthreads included, ik's Qwen generated 8.5 t/s instead of
    # 25.4.
    threads = 28;
    threads-batch = 28;
    # Prompt processing: 67.6 t/s at 2048 against 56.6 at the default 512 and
    # 57.3 at 4096, llama-bench on 2026-12-02.
    ubatch-size = 2048;
    # ik's two CPU tensor knobs, measured on this box 2026-12-05: generation
    # 17.7 -> 20.0 t/s, prompt processing 233.5 -> 206.6. -rtr repacks
    # interleaved tensors, -muge merges each expert's up and gate projections.
    # The load log confirms both engage ("Repacked 331 tensors", "repacking
    # up/gate experts weight in layer N").
    run-time-repack = true;
    merge-up-gate-experts = true;
    # Read the weights into anonymous memory. A mmap of a file on ZFS is
    # cached twice, in the ARC and the page cache, and the page-cache copy
    # can be dropped under pressure and read back mid-generation.
    no-mmap = true;
    flash-attn = "on";
    # Chat templates from the GGUF: they carry Qwen's thinking switch and
    # tool-call format, and ik does not enable this by default.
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
      # Reading the 21 GB preset into RAM takes about 30 seconds; leave room
      # for a larger model.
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
  # both sockets' memory bandwidth; ik scales across them (see above). Matches
  # the benchmarks, which ran under numactl --interleave=all with threads left
  # to the scheduler. llama-swap's llama-server children inherit it.
  systemd.services.llama-swap.serviceConfig = {
    NUMAPolicy = "interleave";
    NUMAMask = "all";
  };
}

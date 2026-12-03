# coagulation's llama-server: CPU only, on two Xeon Gold 6132 (Skylake-SP)
# with six DDR4-2666 channels per socket. Generation speed is bound by memory
# bandwidth, so the presets in ./models/cpu are MoE models with few active
# parameters. The Quadro P620s are passed through to VMs and are too small
# to help anyway.
{ lib, pkgs, ... }:
let
  models = import ./presets.nix lib ./models/cpu;
in
{
  services.llama-cpp = {
    enable = true;

    # nixpkgs builds without -march=native, and under Nix ggml then enables
    # no x86 extensions at all. List what Skylake-SP has: GGML_AVX512 is
    # AVX-512 F/CD/VL/DQ/BW, and it does not imply the AVX2 and FMA paths.
    # There is no VNNI, BF16 or AMX.
    package = pkgs.llama-cpp.overrideAttrs (old: {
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

    # Binds every interface but is reachable only over the tailnet: the
    # firewall opens only tailscale0, keeping the LAN closed.
    host = "::";

    # Not the default 8080: coagulation's cadvisor container (currently
    # disabled in podman/default.nix) publishes 8080.
    port = 8090;

    # No model is set, so llama-server runs as a router: it starts with
    # nothing loaded and loads the preset a request names, on demand.
    modelsPreset = models // {
      "*" = {
        # One socket's physical cores; the service is pinned to node 0 below.
        threads = 14;
        threads-batch = 14;

        # Read the weights into anonymous memory. A mmap of a file on ZFS is
        # cached twice, in the ARC and the page cache, and the page-cache copy
        # can be dropped under pressure and read back mid-generation.
        no-mmap = true;
      };
    };

    # These become command-line arguments, which override the presets.
    extraFlags = [
      # RAM holds both models, but one at a time keeps the most memory for
      # the ARC, containers and VMs.
      "--models-max"
      "1"
      "--flash-attn"
      "on"
      "--parallel"
      "1"
      # Unload after 30 idle minutes, returning the memory to the host.
      "--sleep-idle-seconds"
      "1800"
    ];
  };

  # Keep the threads and their memory on socket 0, so every weight read is
  # local. Interleaving across both sockets sends half the reads over UPI
  # and rarely beats one socket's bandwidth. "preferred" spills to node 1
  # instead of failing when node 0 is full.
  systemd.services.llama-cpp.serviceConfig = {
    NUMAPolicy = "preferred";
    NUMAMask = "0";
    CPUAffinity = "numa";
  };
}

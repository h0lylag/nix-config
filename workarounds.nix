# Temporary workarounds that should go away once upstream catches up.
# scripts/cfg-chk.sh reports their status against the locked inputs, so a
# status changes after an input update: when flake.lock or this file changes,
# with --full, or alone with --workarounds.
#
# `ready` is true when the removal condition looks met, false while it is not,
# and null when only a manual check can tell. A version-change probe means the
# workaround is worth retrying, not that upstream has confirmed a fix.
{ inputs, lib, ... }:
let
  stable = inputs.nixpkgs.legacyPackages.x86_64-linux;
  unstable = inputs.nixpkgs-unstable.legacyPackages.x86_64-linux;
  # True while nanopb's generator wraps everything in its bin/, which turns
  # bin/nanopb_generator.py into a bash wrapper.
  nanopbWrapsGeneratorPy =
    pkgs:
    pkgs.lib.strings.hasInfix "wrapPythonPrograms"
      (((pkgs.nanopb.passthru or { }).generator or { }).drvAttrs or { }).installPhase or "";
in
{
  flake.workarounds = {
    radv-cp-dma-prefetch-sync = {
      files = [
        "hosts/relic/default.nix"
        "hosts/relic/patches/radv-cp-dma-prefetch-sync.patch"
      ];
      why = "Tests a fix for relic's EVE multibox GPU hangs: RADV's L2 prefetches can outlive a job, and the kernel may give its VMID to another process.";
      removeWhen = "the test ends, or Mesa waits for prefetch DMA at the end of graphics command buffers (flagged when nixpkgs-unstable moves past Mesa 26.3.1, which still returns early).";
      ready = unstable.mesa.version != "26.3.1";
    };

    mumble-speexdsp-fftw = {
      files = [
        "overlays/fixes/mumble.nix"
        "hosts/relic/default.nix"
      ];
      why = "speexdsp's FFTW_PATIENT planning runs in Mumble's PipeWire realtime callback, overruns rtkit's 200 ms limit, and gets Mumble SIGKILLed on startup.";
      removeWhen = "nixpkgs builds speexdsp without FFTW, or speexdsp stops planning with FFTW_PATIENT (flagged once speexdsp moves past 1.2.1).";
      ready =
        !(builtins.elem "--with-fft=gpl-fftw3" unstable.speexdsp.configureFlags)
        || unstable.speexdsp.version != "1.2.1";
    };

    pyfa-python-jose = {
      files = [
        "den/aspects/gaming.nix"
        "den/aspects/workstation.nix"
      ];
      why = "pyfa verifies EVE SSO tokens with python-jose 3.5.0, which nixpkgs marks insecure (CVE-2026-120459, an empty-HMAC-key bypass); pyfa checks RS256 tokens against CCP's key set.";
      removeWhen = "neither nixpkgs channel's pyfa depends on an insecure python-jose.";
      ready =
        !(lib.any (
          p: (p.pname or "") == "python-jose" && (p.meta.knownVulnerabilities or [ ]) != [ ]
        ) stable.pyfa.propagatedBuildInputs)
        && !(lib.any (
          p: (p.pname or "") == "python-jose" && (p.meta.knownVulnerabilities or [ ]) != [ ]
        ) unstable.pyfa.propagatedBuildInputs);
    };

    radicle-node-no-check = {
      files = [ "den/aspects/workstation.nix" ];
      why = "nixpkgs marks radicle-node insecure, so cache.nixos.org has no build and the workstation hosts build it from source; its test suite passes but adds about 3.5 minutes to each build.";
      removeWhen = "neither nixpkgs channel marks radicle-node insecure: Hydra then caches it, and the override would force a local build instead.";
      ready =
        (stable.radicle-node.meta.knownVulnerabilities or [ ]) == [ ]
        && (unstable.radicle-node.meta.knownVulnerabilities or [ ]) == [ ];
    };

    prism-python-jose = {
      files = [ "hosts/coagulation/containers/5teak/default.nix" ];
      why = "prism-django's django-esi depends on python-jose 3.5.0, which nixpkgs marks insecure (CVE-2026-120459); Prism's ESI client uses JWS, not the vulnerable HMAC path.";
      removeWhen = "Prism v1 is removed from 5teak, or django-esi drops python-jose.";
      ready = null;
    };

    trayscale-ipn-bus = {
      files = [
        "overlays/fixes/trayscale.nix"
        "den/aspects/tailscale.nix"
      ];
      why = "Trayscale before 0.20.0 subscribes to the IPN bus with the initial netmap bit, which tailscaled 1.104 rejects with HTTP 400, leaving the window frozen.";
      removeWhen = "both nixpkgs channels ship Trayscale 0.20.0 or later (NixOS/nixpkgs#576958).";
      ready =
        lib.versionAtLeast stable.trayscale.version "0.20.0"
        && lib.versionAtLeast unstable.trayscale.version "0.20.0";
    };

    unsloth-desktop-bump = {
      files = [
        "overlays/fixes/unsloth-desktop.nix"
        "hosts/relic/default.nix"
      ];
      why = "nixpkgs-unstable carries Unsloth Desktop 0.1.920-beta; relic runs the 0.1.927-beta release.";
      removeWhen = "nixpkgs-unstable ships Unsloth Desktop 0.1.927-beta or later.";
      ready = lib.versionAtLeast unstable.unsloth-desktop.version "0.1.927-beta";
    };

    llama-cpp-qwen4 = {
      files = [
        "overlays/fixes/llama-cpp.nix"
        "hosts/relic/default.nix"
      ];
      why = "nixpkgs-unstable's llama.cpp 1.1.0 predates Qwen4 support (ggml-org/llama.cpp#33626: chat template, tool-call parsing, tokenizer); relic builds the b12973 tag for its qwen4-35b preset.";
      removeWhen = "nixpkgs-unstable ships a llama.cpp release after 1.1.0 that includes #33626.";
      ready = lib.versionOlder "1.1.0" unstable.llama-cpp-rocm.version;
    };

    fastmcp-proxy-tests = {
      files = [
        "overlays/fixes/fastmcp.nix"
        "den/aspects/workstation.nix"
      ];
      why = "fastmcp's test suite is not sandbox-stable: 3.2.3 had cancel-scope failures in its stateful proxy client tests, and 3.4.7 times out 3-9 different tests per run in its 5.8K-test suite when the desktop is loaded. The check phase is disabled; it gates mcp-nixos.";
      removeWhen = "nixpkgs ships a fastmcp whose test suite passes reproducibly in the Nix sandbox under load; then re-enable doCheck and verify.";
      ready = null;
    };

    hexstrike-python313 = {
      files = [ "den/aspects/hexstrike.nix" ];
      why = "nixpkgs-unstable's default Python 3.14 package set was not fully cached.";
      removeWhen = "Python 3.14 packages are cached; switch the env back to python3.";
      ready = null;
    };

    prism-django-uvicorn = {
      files = [ "pkgs/prism-django/package.nix" ];
      why = "Uvicorn 0.51 adds the max-request jitter used by prism's request recycling.";
      removeWhen = "nixpkgs ships uvicorn 0.51 or later.";
      ready = lib.versionAtLeast stable.python313Packages.uvicorn.version "0.51";
    };

    prism-django-pydantic = {
      files = [ "pkgs/prism-django/package.nix" ];
      why = "django-esi 9.6 needs a newer Pydantic stack than nixpkgs provides.";
      removeWhen = "nixpkgs ships pydantic 2.14 and pydantic-core 2.47 or later.";
      ready =
        lib.versionAtLeast stable.python313Packages.pydantic.version "2.14"
        && lib.versionAtLeast stable.python313Packages.pydantic-core.version "2.47";
    };

    prism-django-tests = {
      files = [ "pkgs/prism-django/package.nix" ];
      why = "The Django, Pydantic and Uvicorn overrides rebuild Celery and its stack from source; their tests and test-only trees made each deploy slow.";
      removeWhen = "Prism v1 is removed from 5teak, or the overrides above go away.";
      ready = null;
    };

    maya-thp-disable = {
      files = [ "den/aspects/llm/maya.nix" ];
      why = "ROCm advises a discrete GPU's pinned host memory for huge pages; khugepaged's collapses invalidate it and stall Maya's GPU queues for seconds.";
      removeWhen = "ROCm or amdgpu stops evicting a process's queues when khugepaged collapses its userptr memory; check evicted_ms in /sys/class/kfd/kfd/proc/<pid> with THP left on.";
      ready = null;
    };

    amethyst-xxhash = {
      files = [ "den/aspects/gaming.nix" ];
      why = "The Amethyst Mod Manager package omits xxhash, which Wabbajack list imports need.";
      removeWhen = "The amethyst-mod-manager flake ships xxhash.";
      ready = null;
    };

    den-strict-schema = {
      files = [ "den/schema.nix" ];
      why = "Den's blanket strict module rejects valid nixos aspect content at the pinned revision.";
      removeWhen = "A newer Den accepts it (flagged once the den pin changes); apply den.lib.strict to the whole schema.";
      ready = inputs.den.rev != "d50f0fce6fc1a8ba00fd0d310746d0e8ecc2f70d";
    };

    harbor-python-dirhash = {
      files = [
        "overlays/default.nix"
        "overlays/python3-packages/dirhash/package.nix"
      ];
      why = "python3Packages.dirhash, a harbor runtime dependency, is not packaged in nixpkgs; carry it in the imported unstable set.";
      removeWhen = "nixpkgs ships python3Packages.dirhash.";
      ready = unstable.python3Packages ? dirhash;
    };

    nom-unknown-activity-type = {
      files = [
        "overlays/fixes/nix-output-monitor.nix"
        "den/aspects/packages.nix"
      ];
      why = "Determinate Nix 3.23+ logs activity type 10113, which nix-output-monitor 2.2.0 rejects, flooding `nh os switch` with ParseNixJSONMessageError lines; apply the upstream fix (maralorn/nix-output-monitor#321).";
      removeWhen = "stable nixpkgs carries the fix (NixOS/nixpkgs#576147 backported) or ships a nom release after 2.2.0.";
      ready =
        lib.any (p: lib.hasPrefix "d48ff7935da72a5a5764ee8c5358d38417b0f337" p.name) (
          stable.nix-output-monitor.patches or [ ]
        )
        || lib.versionOlder "2.2.0" stable.nix-output-monitor.version;
    };

    harbor-build-pins = {
      files = [ "pkgs/harbor/package.nix" ];
      why = "harbor pins uv_build>=0.13.5 for its build backend and certifi>=2026.10.19; both exceed the locked inputs, so relax the build-system pin and skip the wheel runtime-deps check.";
      removeWhen = "nixpkgs-unstable ships uv-build 0.13.5+ and certifi 2026.10+; then drop postPatch and dontCheckRuntimeDeps.";
      ready =
        lib.versionAtLeast unstable.python3Packages.uv-build.version "0.13.5"
        && lib.versionAtLeast unstable.python3Packages.certifi.version "2026.10";
    };

    larp-myth-display-mode = {
      files = [
        "pkgs/gta6/patches/larp-myth-display-mode.patch"
        "pkgs/gta6/package.nix"
      ];
      why = "larp-amd and larpcity start borderless from LARP_DISPLAY_MODE; mythical-larp has no such switch, so the patch posts the Alt+Enter it already handles once the window exists.";
      removeWhen = "mythical-larp reads LARP_DISPLAY_MODE itself.";
      ready = null;
    };

    vicehook-overlay-keep-target = {
      files = [
        "pkgs/gta6/patches/vicehook-overlay-keep-target.patch"
        "pkgs/gta6/build/vicehook.nix"
        "pkgs/gta6/package.nix"
        "pkgs/gta6/runtime/runner.nix"
      ];
      why = "Under Xwayland, KWin activates ViceHook's overlay when it is mapped, although the game keeps input focus. Kerosene's ViceHook 0.3.4 hides the overlay on that answer, which unmaps it and restarts the cycle, so the larp menu blinks (the no-foreground answer in the same cycle is upstream's own viewTarget since 0.3.3). Our build of the same branch keeps the covered window while the overlay itself is the foreground; the runner places it by default, GTA6_VICEHOOK_UPSTREAM=1 places Kerosene's.";
      removeWhen = "Kerosene ships a ViceHook that keeps its overlay while it, or nothing, is the active window: then place Kerosene's build and drop build/vicehook.nix, the patch and the runner's choice.";
      ready = null;
    };

    chiaki-ng-nanopb-wrapper = {
      files = [
        "overlays/fixes/chiaki-ng.nix"
        "den/aspects/gaming.nix"
      ];
      why = "nanopb's generator now wraps the scripts in its bin/, so bin/nanopb_generator.py is a bash wrapper. chiaki-ng's FindNanopb locates that file by name and hands it to the Python interpreter, which reads shell as Python and fails with a SyntaxError; the overlay runs the wrapper as the program instead.";
      removeWhen = "nixpkgs keeps nanopb's bin/nanopb_generator.py a Python script (NixOS/nixpkgs#599542). The probe only flips when the generator stops wrapping its bin scripts or nanopb moves past 0.4.9.1, so confirm by running python3 on the installed bin/nanopb_generator.py.";
      ready = !(nanopbWrapsGeneratorPy stable) && !(nanopbWrapsGeneratorPy unstable);
    };
  };
}

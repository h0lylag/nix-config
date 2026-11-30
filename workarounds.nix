# Temporary workarounds that should go away once upstream catches up.
# scripts/check-workarounds.sh (run by scripts/check-config.sh) reports their
# status against the locked inputs, so a status changes after an input update.
#
# `ready` is true when the removal condition looks met, false while it is not,
# and null when only a manual check can tell. A version-change probe means the
# workaround is worth retrying, not that upstream has confirmed a fix.
{ inputs, lib, ... }:
let
  stable = inputs.nixpkgs.legacyPackages.x86_64-linux;
  unstable = inputs.nixpkgs-unstable.legacyPackages.x86_64-linux;
in
{
  flake.workarounds = {
    nginx2root = {
      files = [ "hosts/midship/web/nginx-hardening.nix" ];
      why = "nginx2root (CVE-2026-123007, -123633 and others) is fixed in nginx 1.31.9; midship serves TLS, so HTTP/2 is off and the sctp module is blocked meanwhile.";
      removeWhen = "nixpkgs ships nginx 1.31.9 or later; then drop the http2 overrides, assertion and sctp install rule.";
      ready = lib.versionAtLeast stable.nginx.version "1.31.9";
    };

    php-security-pin = {
      files = [
        "overlays/replacements/php.nix"
        "hosts/midship/default.nix"
        "flake.nix"
      ];
      why = "PHP 8.4.27 fixes PHP2Shell (CVE-2026-109618, CVE-2026-109619) on midship.";
      removeWhen = "nixpkgs ships PHP 8.4.27 or later; also drop the nixpkgs-php input.";
      ready = lib.versionAtLeast stable.php.version "8.4.27";
    };

    radv-cp-dma-prefetch-sync = {
      files = [
        "hosts/relic/default.nix"
        "hosts/relic/patches/radv-cp-dma-prefetch-sync.patch"
      ];
      why = "Tests a fix for relic's EVE multibox GPU hangs: RADV's L2 prefetches can outlive a job, and the kernel may give its VMID to another process.";
      removeWhen = "the test ends, or Mesa waits for prefetch DMA at the end of graphics command buffers (flagged when nixpkgs-unstable moves past Mesa 26.3.1, which still returns early).";
      ready = unstable.mesa.version != "26.3.1";
    };

    v4l2loopback-depmod = {
      files = [
        "overlays/fixes/v4l2loopback.nix"
        "hosts/relic/default.nix"
      ];
      why = "Kernel 7.2's depmod index files collide with the kernel's own; backports NixOS/nixpkgs#575861.";
      removeWhen = "nixpkgs-unstable includes NixOS/nixpkgs#575861.";
      ready = builtins.elem "DEPMOD=true" (
        unstable.linuxPackages_latest.v4l2loopback.installFlags or [ ]
      );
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
      files = [ "hosts/relic/default.nix" ];
      why = "pyfa verifies EVE SSO tokens with python-jose 3.5.0, which nixpkgs marks insecure (CVE-2026-120459, an empty-HMAC-key bypass); pyfa checks RS256 tokens against CCP's key set.";
      removeWhen = "nixpkgs-unstable's pyfa no longer depends on an insecure python-jose.";
      ready =
        !lib.any (
          p: (p.pname or "") == "python-jose" && (p.meta.knownVulnerabilities or [ ]) != [ ]
        ) unstable.pyfa.propagatedBuildInputs;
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

    fastmcp-proxy-tests = {
      files = [
        "overlays/fixes/fastmcp.nix"
        "den/aspects/workstation.nix"
      ];
      why = "fastmcp 3.2.3's stateful proxy client tests fail in the sandbox with a cancel-scope RuntimeError, which blocks mcp-nixos.";
      removeWhen = "nixpkgs ships a fastmcp newer than 3.2.3 whose tests pass without the skip.";
      ready = stable.python3Packages.fastmcp.version != "3.2.3";
    };

    vscode-ripgrep-path = {
      files = [
        "overlays/fixes/vscode.nix"
        "den/aspects/workstation.nix"
      ];
      why = "VS Code 1.144 moved its bundled ripgrep to @vscode/ripgrep-universal/bin/linux-x64/rg, so nixpkgs' postPatch fails removing the old path.";
      removeWhen = "nixpkgs' vscode postPatch handles the new ripgrep path (flagged once stable moves past VS Code 1.144.0).";
      ready = stable.vscode.version != "1.144.0";
    };

    open-webui-disabled = {
      files = [ "den/aspects/llm/default.nix" ];
      why = "open-webui 0.12.3 fails to build on nixpkgs-unstable's Python 3.14.";
      removeWhen = "open-webui builds again (flagged once it moves past 0.12.3); re-enable it on relic.";
      ready = unstable.open-webui.version != "0.12.3";
    };

    hexstrike-angr = {
      files = [ "den/aspects/hexstrike.nix" ];
      why = "angr's recipe fails to build at the nixpkgs-unstable pin (missing setuptools-rust).";
      removeWhen = "angr builds again (flagged once it moves past 9.2.193); add it back to the env.";
      ready = unstable.python313Packages.angr.version != "9.2.193";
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

    uplift-qui-tests = {
      files = [ "hosts/coagulation/containers/uplift/default.nix" ];
      why = "qui's upstream tests fail, so uplift builds it locally with checks disabled.";
      removeWhen = "qui's tests pass (flagged once it moves past 1.32.0).";
      ready = unstable.qui.version != "1.32.0";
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

    harbor-build-pins = {
      files = [ "pkgs/harbor/package.nix" ];
      why = "harbor pins uv_build>=0.13.5 for its build backend and certifi>=2026.10.19; both exceed the locked inputs, so relax the build-system pin and skip the wheel runtime-deps check.";
      removeWhen = "nixpkgs-unstable ships uv-build 0.13.5+ and certifi 2026.10+; then drop postPatch and dontCheckRuntimeDeps.";
      ready =
        lib.versionAtLeast unstable.python3Packages.uv-build.version "0.13.5"
        && lib.versionAtLeast unstable.python3Packages.certifi.version "2026.10";
    };
  };
}

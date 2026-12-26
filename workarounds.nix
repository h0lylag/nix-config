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
  strataVersion = inputs.self.legacyPackages.x86_64-linux.strata.version;
  citriVersion = inputs.self.legacyPackages.x86_64-linux.citri.version;
  citriCoreVersion = inputs.self.legacyPackages.x86_64-linux.citri.core.version;
  discordPySelfVersion = inputs.self.legacyPackages.x86_64-linux.discord-relay.discordPySelf.version;
  equicordPhoenixRev = inputs.nixcord.packages.x86_64-linux.equicord-phoenix.src.rev;
  phoenixVersion = inputs.nixcord.packages.x86_64-linux.discord-phoenix.version;
in
{
  flake.workarounds = {
    radv-cp-dma-prefetch-sync = {
      files = [
        "hosts/relic/default.nix"
        "patches/mesa/radv-cp-dma-prefetch-sync.patch"
      ];
      why = "Tests a fix for relic's EVE multibox GPU hangs: RADV's L2 prefetches can outlive a job, and the kernel may give its VMID to another process.";
      removeWhen = "the test ends, or Mesa waits for prefetch DMA at the end of graphics command buffers (flagged when nixpkgs-unstable moves past Mesa 26.3.2, which still returns early).";
      ready = unstable.mesa.version != "26.3.2";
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
        "den/aspects/desktop/gaming.nix"
        "den/aspects/desktop/workstation.nix"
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
      files = [ "den/aspects/desktop/workstation.nix" ];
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

    fastmcp-proxy-tests = {
      files = [
        "overlays/fixes/fastmcp.nix"
        "den/aspects/desktop/workstation.nix"
      ];
      why = "fastmcp's test suite is not sandbox-stable: 3.2.3 had cancel-scope failures in its stateful proxy client tests, and 3.4.7 times out 3-9 different tests per run in its 5.8K-test suite when the desktop is loaded. The check phase is disabled; it gates mcp-nixos.";
      removeWhen = "nixpkgs ships a fastmcp whose test suite passes reproducibly in the Nix sandbox under load; then re-enable doCheck and verify.";
      ready = null;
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
      why = "The Django and Pydantic overrides rebuild Celery and its stack from source; their tests and test-only trees made each deploy slow.";
      removeWhen = "Prism v1 is removed from 5teak, or the overrides above go away.";
      ready = null;
    };

    maya-thp-disable = {
      files = [ "den/aspects/llm/maya.nix" ];
      why = "ROCm advises a discrete GPU's pinned host memory for huge pages; khugepaged's collapses invalidate it and stall Maya's GPU queues for seconds.";
      removeWhen = "ROCm or amdgpu stops evicting a process's queues when khugepaged collapses its userptr memory; check evicted_ms in /sys/class/kfd/kfd/proc/<pid> with THP left on.";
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

    gta6-pengvin-toolchain = {
      files = [
        "pkgs/gta6/build/kerosene.nix"
        "pkgs/gta6/build/pengvin.nix"
        "pkgs/gta6/build/rust-pengvin.nix"
      ];
      why = "The PengVIn workspace declares rust-version 1.100 and pins toolchain 1.100.1, but the locked nixpkgs-unstable carries rustc 1.99.1, so build/pengvin.nix vendors the three 1.100.1 release components from static.rust-lang.org.";
      removeWhen = "the locked nixpkgs-unstable carries rustc 1.100.1 or newer: then build with rustPlatform's own toolchain and delete build/rust-pengvin.nix.";
      ready = lib.versionAtLeast unstable.rustc.version "1.100.1";
    };

    gta6-pengvin-mesa = {
      files = [
        "pkgs/gta6/build/pengvin-mesa.nix"
        "pkgs/gta6/runtime/pengvin.nix"
      ];
      why = "PengVIn needs a patched RADV and its mesa.patch targets Mesa 26.3.1 (commit fec8830); the ACO hunks fail on the 26.3.2 that nixpkgs ships, so build/pengvin-mesa.nix overrides nixpkgs' mesa with that gitlab commit, AMD Vulkan only.";
      removeWhen = "PengVIn's mesa.patch applies to nixpkgs' own mesa (its pinned TAG in crates/pengvin-core/src/mesa.rs moves to the version nixpkgs ships): then drop the source override and keep only the patch.";
      ready = null;
    };

    chiaki-ng-nanopb-wrapper = {
      files = [
        "overlays/fixes/chiaki-ng.nix"
        "den/aspects/desktop/gaming.nix"
      ];
      why = "nanopb's generator now wraps the scripts in its bin/, so bin/nanopb_generator.py is a bash wrapper. chiaki-ng's FindNanopb locates that file by name and hands it to the Python interpreter, which reads shell as Python and fails with a SyntaxError; the overlay runs the wrapper as the program instead.";
      removeWhen = "nixpkgs keeps nanopb's bin/nanopb_generator.py a Python script (NixOS/nixpkgs#599542). The probe only flips when the generator stops wrapping its bin scripts or nanopb moves past 0.4.9.1, so confirm by running python3 on the installed bin/nanopb_generator.py.";
      ready = !(nanopbWrapsGeneratorPy stable) && !(nanopbWrapsGeneratorPy unstable);
    };

    strata-glimmer-history = {
      files = [
        "pkgs/strata/package.nix"
        "pkgs/strata/patches/glimmer-history.patch"
      ];
      why = "Strata trims the line break that ends Muse Glimmer's thinking and closes thinking that hit its limit without <|start|>assistant, so the next turn's prompt differs there and the engine reads the whole conversation again after a long answer.";
      removeWhen = "upstream has fixed it. The probe only sees that the package moved past 0.2.41, so verify the fix in the new source: server.py no longer strips the thinking it remembers for Glimmer, and muse_dialect.py's WRAP_UP has <|start|>assistant.";
      ready = strataVersion != "0.2.41";
    };

    strata-glimmer-image-reuse = {
      files = [
        "pkgs/strata/package.nix"
        "pkgs/strata/patches/glimmer-image-reuse.patch"
      ];
      why = "One picture in a Muse Glimmer conversation makes every later turn read all of it again (Niko1221/Strata#10996); the patch is upstream's draft pull request #11011, cut down to the AMD engine's files.";
      removeWhen = "upstream has fixed it. The probe only sees that the package moved past 0.2.41, so verify that the release includes #11011 or another fix for #10996, and that a chat with a picture still reuses its earlier turns.";
      ready = strataVersion != "0.2.41";
    };

    citri-allowed-hosts = {
      files = [
        "pkgs/citri/package.nix"
        "pkgs/citri/patches/allowed-hosts.patch"
        "den/aspects/llm/strata.nix"
      ];
      why = "Citri answers only requests for localhost while it listens there, and llama-swap passes on the name the client used, so every request from the tailnet would get a 400. The patch adds CITRI_ALLOWED_HOSTS.";
      removeWhen = "Citri can be told which host names to accept, or llama-swap can rewrite the Host header. The probe only sees that Citri's core moved past 0.1.5, so verify in its lib/citri/server.rb.";
      ready = citriCoreVersion != "0.1.5";
    };

    citri-unknown-tool-calls = {
      files = [
        "pkgs/citri/package.nix"
        "pkgs/citri/patches/unknown-tool-calls.patch"
      ];
      why = "Muse Glimmer sometimes calls a tool by a name it was not given, such as `glob.glob` for `glob`. Citri returns that call as text and ends the turn, so omp and OpenCode take the task as finished. The patch runs `glob.glob` as `glob` and passes any other unknown call on, so the agent answers with an error and the model can try again.";
      removeWhen = "Citri passes on calls to unknown tools; --enable-tolerant-tool-calls in 0.3.7 still returns them as text. The probe only sees that the package moved past 0.3.7, so verify in parse_call in its rx7900xtx/muse_chat.rb.";
      ready = citriVersion != "0.3.7";
    };

    citri-special-token-index = {
      files = [
        "pkgs/citri/package.nix"
        "pkgs/citri/patches/special-token-index.patch"
      ];
      why = "Citri searches the whole chat once per special token, which took 325 ms at 189K tokens on relic and 182 ms with the patch, on every turn. The patch is upstream's open pull request #9.";
      removeWhen = "a Citri release includes #9 or its own fix. The probe only sees that the package moved past 0.3.7, so verify in its rx7900xtx/chat.rb.";
      ready = citriVersion != "0.3.7";
    };

    discord-py-self-ws-message-size = {
      files = [
        "pkgs/discord-relay/package.nix"
        "pkgs/discord-relay/patches/discord-py-self-2.1.0-max-ws-message-size.patch"
      ];
      why = "curl-cffi releases after 0.14 limit WebSocket messages to 4 MB, too small for the gateway messages of accounts in many guilds. Backports discord.py-self's merged pull request #897, which raises the limit to 15 MiB.";
      removeWhen = "the package uses a discord.py-self release after 2.1.0, which includes #897. The probe reads the packaged version, so check PyPI for a new release when updating discord-relay.";
      ready = discordPySelfVersion != "2.1.0";
    };

    equicord-phoenix-settings-button = {
      files = [
        "den/aspects/desktop/nixcord.nix"
        "patches/equicord-phoenix/nixcord-settings-button.patch"
      ];
      why = "Phoenix 2.0.102219 passes five arguments to the function that builds the account panel's settings button, but Equicord's hook forwards four, so Phoenix reads a stale register and segfaults once the panel draws.";
      removeWhen = "Equicord forwards all five. The probe only sees that nixcord's Equicord-2 moved past 49b9d616, so verify settings_detour in its crates/equicord-loader/src/plugin_api/user_area.rs.";
      ready = equicordPhoenixRev != "49b9d616d3b7629313bcf70dcaa2d998e3be6c2c";
    };

    equicord-phoenix-spawn-hook = {
      files = [
        "den/aspects/desktop/nixcord.nix"
        "patches/equicord-phoenix/nixcord-spawn-hook.patch"
      ];
      why = "Equicord hooks a destructor instead of Phoenix 2.0.102219's spawn, which is called through a pointer. Its hook then bumps a reference count in freed memory, and malloc aborts at random (Equicord-2 issue 177). Backports 39d3926 from its dev branch.";
      removeWhen = "nixcord's Equicord-2 includes 39d3926 (flagged when it moves past 49b9d616; the patch stops applying once it does).";
      ready = equicordPhoenixRev != "49b9d616d3b7629313bcf70dcaa2d998e3be6c2c";
    };

    equicord-phoenix-request-guard = {
      files = [
        "den/aspects/desktop/nixcord.nix"
        "patches/equicord-phoenix/nixcord-request-guard.patch"
      ];
      why = "Equicord cannot hook API requests in Phoenix 2.0.102219, which inlines the function it looks for, so Questify's quest blocking does nothing. The patch lets plugins cancel requests from the one future every request still polls.";
      removeWhen = "Equicord hooks requests in the shipped Phoenix again: its log no longer says `send_bytes not unique`. Also flagged when Phoenix moves past 2.0.102219, because the patch writes that build's error layout; check it before keeping the patch.";
      ready =
        equicordPhoenixRev != "49b9d616d3b7629313bcf70dcaa2d998e3be6c2c" || phoenixVersion != "2.0.102219";
    };

    equicord-phoenix-role-gap = {
      files = [
        "den/aspects/desktop/nixcord.nix"
        "patches/equicord-phoenix/nixcord-role-gap.patch"
      ];
      why = "Equicord's hook on the profile's role list drops the function's float argument, the 4 px gap between roles, so the roles touch.";
      removeWhen = "nixcord's Equicord-2 moves past 49b9d616; its dev branch replaced this hook, and the patch stops applying once that lands.";
      ready = equicordPhoenixRev != "49b9d616d3b7629313bcf70dcaa2d998e3be6c2c";
    };
  };
}

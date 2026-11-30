{
  lib,
  fetchFromGitHub,
  fetchurl,
  llama-cpp,
}:
let
  # A release of stew675/llama-cpp-rdna-boosts and the upstream commit its
  # patch set is cut against (release.json's "base").
  release = "v18-919794500-r371";
  rev = "919794500475862f6768c353255469dc661cb734";
in
(llama-cpp.override {
  rocmSupport = true;
  # relic's 7900 XTX only; the default target list multiplies the build time.
  rocmGpuTargets = [ "gfx1100" ];
}).overrideAttrs
  (old: {
    pname = "llama-cpp-rdna-boosts";
    version = "1.0.0-unstable-2026-11-20-r371";

    src = fetchFromGitHub {
      owner = "ggml-org";
      repo = "llama.cpp";
      inherit rev;
      hash = "sha256-GysZtlFqFE7LgpZajvQhznuR9KEgkyEv5vgTx7pai04=";
    };

    patches = (old.patches or [ ]) ++ [
      (fetchurl {
        url = "https://raw.githubusercontent.com/stew675/llama-cpp-rdna-boosts/${release}/rdna-boosts-all.patch";
        hash = "sha256-6SDtXYAYD1Cow6KLTsgRMHHWVnqNTSsXvVCPm33x770=";
      })
    ];

    # The chat UI moved from tools/ui into an npm workspace under ui/ after
    # 1.0.0, which the upstream recipe's npm hooks do not handle. The server
    # serves the API without it.
    nativeBuildInputs = lib.filter (
      p:
      !lib.elem (lib.getName p) [
        "nodejs"
        "npm-config-hook"
      ]
    ) old.nativeBuildInputs;
    npmDeps = null;
    preConfigure = "";

    disabledTests = old.disabledTests ++ [
      # The patch set refuses differing K and V cache types (mixed K/V is its
      # optional block 0101), which these upstream tests expect to work or to
      # fail with upstream's message.
      "test-kv-cache"
      "test-fp8-kv"
      # Aborts on a CPU tensor-layout assert while building one of its tiny
      # random models; the delivery gates its architectures on the GPU instead.
      "test-llama-context"
    ];

    # The last definition wins, so these replace the 1.0.0 values reported by
    # `llama-server --version`.
    cmakeFlags = old.cmakeFlags ++ [
      (lib.cmakeFeature "LLAMA_BUILD_NUMBER" "12597")
      (lib.cmakeFeature "LLAMA_BUILD_COMMIT" (builtins.substring 0 9 rev))
      (lib.cmakeBool "LLAMA_USE_PREBUILT_UI" false)
    ];

    meta = old.meta // {
      description = "llama.cpp with the RDNA patch set from llama-cpp-rdna-boosts, built for gfx1100";
      homepage = "https://github.com/stew675/llama-cpp-rdna-boosts";
    };
  })

{
  lib,
  fetchFromGitHub,
  llama-cpp,
}:
let
  version = "1.1.10";
in
(llama-cpp.override {
  rocmSupport = true;
  # relic's 7900 XTX only; the default target list multiplies the build time.
  rocmGpuTargets = [ "gfx1100" ];
  # Valinor has its own CPU dispatcher, GGML_CPU_MULTI_VARIANT below, which
  # excludes the upstream one.
  cpuArchDynamicDispatch = false;
}).overrideAttrs
  (old: {
    pname = "valinor";
    inherit version;

    src = fetchFromGitHub {
      owner = "chaples55";
      repo = "valinor-llm";
      tag = "v${version}";
      hash = "sha256-FAhyqbLZsR2ernCfVjsBzw0AoQaIoQU1mo6lfOx73ak=";
    };

    # Its web pages are plain files that CMake embeds, so npm has nothing to build.
    nativeBuildInputs = lib.filter (
      p:
      !lib.elem (lib.getName p) [
        "nodejs"
        "npm-config-hook"
      ]
    ) old.nativeBuildInputs;
    npmDeps = null;
    preConfigure = "";

    # The desktop launcher installs ROCm and updates itself.
    postPatch = (old.postPatch or "") + ''
      substituteInPlace tools/CMakeLists.txt \
        --replace-fail "add_subdirectory(valinor-launcher)" ""
    '';

    cmakeFlags = old.cmakeFlags ++ [
      (lib.cmakeBool "GGML_CPU_MULTI_VARIANT" true)
      (lib.cmakeFeature "LLAMA_BUILD_COMMIT" "v${version}")
    ];

    # Upstream's releases are built without the test suite.
    doCheck = false;

    meta = old.meta // {
      description = "llama.cpp fork tuned for Radeon GPUs, with cached MoE experts and DFlash2 drafters on the GPU";
      homepage = "https://github.com/chaples55/valinor-llm";
      changelog = "https://github.com/chaples55/valinor-llm/blob/v${version}/docs/VALINOR-CHANGES.md";
      mainProgram = "llama-server";
      platforms = [ "x86_64-linux" ];
    };
  })

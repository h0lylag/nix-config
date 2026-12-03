{
  lib,
  stdenv,
  fetchFromGitHub,
  cmake,
  ninja,
}:
let
  rev = "4a82951e6e322c73ef0fee49d2e4e1871f7aa912";
in
stdenv.mkDerivation {
  pname = "ik-llama-cpp";
  version = "0-unstable-2026-12-03";

  src = fetchFromGitHub {
    owner = "ikawrakow";
    repo = "ik_llama.cpp";
    inherit rev;
    hash = "sha256-UC9scjAs4DmkQTJ+saXZySob5Q/HBztsmY0KzxwIBP4=";
  };

  nativeBuildInputs = [
    cmake
    ninja
  ];

  cmakeFlags = [
    # -march=native would tune for the build machine. With it off, ggml
    # enables no x86 extensions under Nix, so list them.
    (lib.cmakeBool "GGML_NATIVE" false)
    (lib.cmakeBool "GGML_AVX" true)
    (lib.cmakeBool "GGML_AVX2" true)
    (lib.cmakeBool "GGML_FMA" true)
    (lib.cmakeBool "GGML_F16C" true)
    # No AVX-512: ik's 512-bit kernels need VNNI as well (Ice Lake, Zen 4).
    # On Skylake-SP, which has AVX-512 without VNNI, some files take the
    # 512-bit path and others the 256-bit one, and the build fails.
    (lib.cmakeBool "BUILD_SHARED_LIBS" true)
    (lib.cmakeBool "LLAMA_BUILD_TESTS" false)
    # llama-bench lives under examples/.
    (lib.cmakeBool "LLAMA_BUILD_EXAMPLES" true)
    (lib.cmakeBool "LLAMA_BUILD_SERVER" true)
    (lib.cmakeBool "LLAMA_CURL" false)
    (lib.cmakeFeature "LLAMA_BUILD_COMMIT" (builtins.substring 0 9 rev))
  ];

  meta = {
    description = "llama.cpp fork with faster CPU and hybrid GPU/CPU inference";
    homepage = "https://github.com/ikawrakow/ik_llama.cpp";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "llama-server";
  };
}

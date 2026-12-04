_final: prev:
let
  build = "12973";
  commit = "59b7165";
in
{
  # nixpkgs-unstable's 1.1.0 predates Qwen4 support (ggml-org/llama.cpp#33626).
  llama-cpp-rocm = prev.llama-cpp-rocm.overrideAttrs (old: {
    version = "b${build}";

    src = prev.fetchFromGitHub {
      owner = "ggml-org";
      repo = "llama.cpp";
      tag = "b${build}";
      hash = "sha256-sgTY3x8G5wCiMdUd33k+OYpYAS4Z6Z3jnHBx0GTHZrc=";
    };

    npmDepsHash = "sha256-ogXf1Ay3TnCLbkMcXVHdZhxL3PzJdlMT+RyXpcy/Qrw=";

    # The recipe hardcodes 1.1.0's build number and commit, which
    # `llama-server --version` and /props report.
    preConfigure =
      builtins.replaceStrings [ "LLAMA_BUILD_NUMBER=12774" ] [ "LLAMA_BUILD_NUMBER=${build}" ]
        old.preConfigure;
    cmakeFlags = map (
      flag:
      if prev.lib.hasPrefix "-DLLAMA_BUILD_NUMBER" flag then
        prev.lib.cmakeFeature "LLAMA_BUILD_NUMBER" build
      else if prev.lib.hasPrefix "-DLLAMA_BUILD_COMMIT" flag then
        prev.lib.cmakeFeature "LLAMA_BUILD_COMMIT" commit
      else
        flag
    ) old.cmakeFlags;
  });
}

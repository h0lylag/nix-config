{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchurl,
  cmake,
  jq,
  makeWrapper,
  python3,
  ruby,
  shaderc,
  vulkan-headers,
  vulkan-loader,
}:
let
  # base64 left Ruby's default gems in 3.4; Citri does not declare it.
  gems = ps: [
    ps.base64
    ps.rack
    ps.rackup
    ps.webrick
  ];
  rubyEnv = ruby.withPackages gems;
  buildRuby = ruby.withPackages (
    ps:
    gems ps
    ++ [
      ps.minitest
      ps.rake
    ]
  );

  # ggml's Vulkan backend links its own Shaderc and downloads it while building.
  # These are the archives its manifest names, under
  # deps/llama.cpp/ggml/src/ggml-vulkan/cmake/shaderc/sources.json. CMake still
  # checks them against the manifest's hashes, so stale ones fail the build.
  shadercSources = lib.mapAttrs (_: fetchurl) {
    shaderc = {
      url = "https://codeload.github.com/google/shaderc/tar.gz/b64fd42c4a2a9d501c47aca5d3571f7673a5e9cc";
      sha256 = "b0f73c2f50df5f24e78fae6d04f1e95131c65ea3ea13fd8998a317a5d632a51f";
    };
    glslang = {
      url = "https://codeload.github.com/KhronosGroup/glslang/tar.gz/e1b562a8bed273a02f30b59b66a5d499793cede5";
      sha256 = "907174a24713c6202c146f164bf81783f1fbc79c8cb821a30f18f159eb980312";
    };
    spirv-tools = {
      url = "https://codeload.github.com/KhronosGroup/SPIRV-Tools/tar.gz/ef96ed763b43b59b33b31b362f09a02b729fa1c9";
      sha256 = "82c62146083fd558735a3171cf97cfc47903ca7d368482e87f94bd44883c0f00";
    };
    spirv-headers = {
      url = "https://codeload.github.com/KhronosGroup/SPIRV-Headers/tar.gz/04fd3caa1e8267e4d95c806cad901181728e1006";
      sha256 = "392f4801409aad9c4f1b77745f179952fd6264e4c8bd0fc1bc45dfa6807bf6d0";
    };
  };

  # The citri command and its server. The gem, unlike the repository, carries
  # the built chat page.
  core = stdenv.mkDerivation (finalAttrs: {
    pname = "citri-core";
    version = "0.2.1";

    src = fetchurl {
      url = "https://rubygems.org/downloads/citri-${finalAttrs.version}.gem";
      sha256 = "2fd7c6c933711bb082a73f90226eb030c0b1eaefe4f01704f6bccde20fe87a11";
    };

    unpackPhase = ''
      runHook preUnpack
      mkdir source
      tar -xOf $src data.tar.gz | tar -xz -C source
      cd source
      runHook postUnpack
    '';

    patches = [ ./patches/allowed-hosts.patch ];

    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      mkdir -p $out
      cp -r bin lib build LICENSE $out/
      runHook postInstall
    '';

    meta = {
      description = "Launcher, OpenAI-compatible server and chat page for Citri engines";
      homepage = "https://github.com/kazuho/citri";
      license = lib.licenses.mit;
    };
  });
in
stdenv.mkDerivation (finalAttrs: {
  pname = "citri";
  version = "0.4.1";

  # The Muse Glimmer 1.5 engine for the RX 7900 XTX, a Ruby extension over
  # Vulkan compute shaders. llama.cpp, a submodule, supplies the tokenizer and
  # the picture reader.
  src = fetchFromGitHub {
    owner = "kazuho";
    repo = "citri-museglimmer15-rx7900xtx";
    tag = "v${finalAttrs.version}";
    fetchSubmodules = true;
    hash = "sha256-kRwIyknfYItjFuwmzg4edGDXRXol7Q7EbR2zjP0UK40=";
  };

  patches = [
    # Muse Glimmer sometimes calls `glob.glob` for `glob`. Upstream returns a call
    # to an unknown tool as text and ends the turn, so agents stop there.
    ./patches/unknown-tool-calls.patch
    # Upstream assumes 4 KiB sparse pages; RADV's are 64 KiB, and the engine then
    # does not start. Upstream PR #19.
    ./patches/sparse-page-size.patch
  ];

  postPatch = ''
    # GGML_NATIVE would tune for the build machine; name relic's baseline.
    substituteInPlace Rakefile --replace-fail "'-DGGML_NATIVE=ON'" \
      "'-DGGML_NATIVE=OFF', '-DGGML_AVX=ON', '-DGGML_AVX2=ON', '-DGGML_FMA=ON', '-DGGML_F16C=ON'"

    manifest=deps/llama.cpp/ggml/src/ggml-vulkan/cmake/shaderc/sources.json
    jq '. as $m | $local | with_entries(.key as $k | .value = $m[$k] + {url: "file://\(.value)"})' \
      --argjson local ${
        lib.escapeShellArg (builtins.toJSON (lib.mapAttrs (_: s: "${s}") shadercSources))
      } \
      $manifest > sources.json
    mv sources.json $manifest
  '';

  strictDeps = true;

  nativeBuildInputs = [
    cmake
    jq
    makeWrapper
    buildRuby
    python3
    shaderc
  ];

  buildInputs = [
    vulkan-headers
    vulkan-loader
  ];

  # Rake drives CMake for the extension and Make for the shaders.
  dontUseCmakeConfigure = true;

  buildPhase = ''
    runHook preBuild
    export JOBS=$NIX_BUILD_CORES
    rake compile
    runHook postBuild
  '';

  # The tests need neither a GPU nor a model.
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    for t in test/*_test.rb; do
      ruby -I${core}/lib -Ilib "$t"
    done
    runHook postCheck
  '';

  # The engine finds its extension and shaders relative to its lib directory.
  installPhase = ''
    runHook preInstall
    engine=$out/share/citri/engine
    install -Dm644 -t $engine/build build/*.spv build/iq-tables.bin
    install -Dm755 -t $engine/build/citri-native build/citri-native/citri_museglimmer15_rx7900xtx.so
    cp -r lib LICENSE $engine/
    makeWrapper ${rubyEnv}/bin/ruby $out/bin/citri \
      --add-flags "-I${core}/lib -I$engine/lib ${core}/bin/citri"
    runHook postInstall
  '';

  passthru = { inherit core; };

  meta = {
    description = "Vulkan inference engine and OpenAI-compatible server for Muse Glimmer 1.5 on the RX 7900 XTX";
    homepage = "https://github.com/kazuho/citri-museglimmer15-rx7900xtx";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "citri";
  };
})

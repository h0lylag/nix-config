{
  lib,
  stdenv,
  fetchFromGitHub,
  cmake,
  ninja,
  makeWrapper,
  python3,
  rocmPackages,
  # Architectures the engine's GPU code is compiled for. Strata validates
  # gfx1100 (RX 7900 XT/XTX) and gfx1201 (RX 9070 series); other wave32
  # targets build with a warning.
  gpuTargets ? [ "gfx1100" ],
}:
let
  pythonEnv = python3.withPackages (
    ps: with ps; [
      numpy
      jinja2
      regex
      pyyaml
      tqdm
      requests
      pillow
      psutil
      zstandard
      truststore
    ]
  );
in
stdenv.mkDerivation (finalAttrs: {
  pname = "strata";
  version = "0.2.35";

  # The engine is in engine/ and the Python CLI and server in terminal/.
  # ggml is vendored in engine/third_party/strata-ggml, so the build fetches
  # nothing.
  src = fetchFromGitHub {
    owner = "Niko1221";
    repo = "Strata";
    tag = "v${finalAttrs.version}";
    hash = "sha256-bp+aKZLT3U07ir1NUPDi9M4LKriXSrNRis7QZAyBzLk=";
  };

  cmakeDir = "../engine";

  nativeBuildInputs = [
    cmake
    ninja
    makeWrapper
    rocmPackages.clr
  ];

  buildInputs = with rocmPackages; [
    clr
    hipblas
    hipblaslt
    rocblas
  ];

  cmakeBuildType = "Release";

  cmakeFlags = [
    (lib.cmakeBool "STRATA_ENABLE_HIP" true)
    (lib.cmakeBool "STRATA_ENABLE_CUDA" false)
    (lib.cmakeBool "STRATA_BUILD_TESTS" false)
    # Upstream's release builds. On Linux this only sets the AVX2 baseline of
    # ggml; the CPU expert pool picks its kernels at run time.
    (lib.cmakeBool "STRATA_PORTABLE" true)
    (lib.cmakeFeature "CMAKE_HIP_ARCHITECTURES" (lib.concatStringsSep ";" gpuTargets))
    (lib.cmakeFeature "CMAKE_HIP_COMPILER" "${rocmPackages.clr.hipClangPath}/clang++")
  ];

  # Only the GPU-facing executables are needed; the rest are tools and tests.
  # Control asks strata-device which cards the engine can use.
  ninjaFlags = [
    "strata"
    "strata-device"
  ];

  installPhase = ''
    runHook preInstall

    share=$out/share/strata
    mkdir -p $share
    cp -r ../terminal/{strata.py,setup.py,strata_cli,strata_control,serve,bin,data,tools,ref,integrations} $share/
    # Model preparation's gguf-py, frozen at the pinned llama.cpp commit,
    # which tools/_paths.py looks for beside tools/.
    mkdir -p $share/third_party
    cp -r ../engine/third_party/strata-gguf-py $share/third_party/
    chmod -R u+w $share
    rm -f $share/bin/strata.cmd $share/bin/*.ps1

    # Control's version, which a source checkout reads from the engine's
    # CMakeLists.txt; the app's version is the release tag.
    engineVersion=$(sed -n 's/^project(strata VERSION \([0-9.]*\).*/\1/p' ../engine/CMakeLists.txt)
    echo $engineVersion > $share/VERSION

    install -Dm755 strata strata-device ${finalAttrs.passthru.vision}/bin/strata-vision \
      -t $share/components/engine/$engineVersion-linux-x86_64-hip

    # strata_cli and the server are Python; the engine finds its GPU
    # libraries through its RPATH.
    mkdir -p $out/bin
    makeWrapper $share/bin/strata $out/bin/strata \
      --set STRATA_PYTHON ${pythonEnv}/bin/python3 \
      --set-default STRATA_COMPONENTS_DIR $share/components

    runHook postInstall
  '';

  # Control checks the engine as a component package whose manifest lists each
  # file's hash. Write it after fixup, which rewrites the binaries' RPATHs.
  postFixup = ''
    component=$(echo $out/share/strata/components/engine/*)
    engineVersion=$(basename $component)
    engineVersion=''${engineVersion%%-*}
    ${lib.getExe python3} - "$component" "$engineVersion" ${lib.escapeShellArg (lib.concatStringsSep "," gpuTargets)} <<'PY'
    import hashlib, json, pathlib, sys
    root, version, archs = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3].split(",")
    files = [
        {"path": f.name, "sha256": hashlib.sha256(f.read_bytes()).hexdigest(), "bytes": f.stat().st_size}
        for f in sorted(root.iterdir())
    ]
    (root / "engine-component.json").write_text(json.dumps({
        "schema_version": 2, "id": "strata-engine", "name": "strata-engine",
        "version": version, "platform": "linux-x86_64", "backend": "hip",
        "archs": archs, "min_driver": {}, "build_id": "nixpkgs",
        "entrypoint": "strata", "files": files, "signature": None,
    }, indent=1))
    PY
  '';

  passthru = {
    # The CPU picture reader, which Strata looks for beside the engine. It is
    # Strata's own reader and needs no llama.cpp. This is upstream's portable
    # AVX2 build: an AVX-512 build reads pictures more slowly.
    vision = stdenv.mkDerivation {
      pname = "strata-vision";
      inherit (finalAttrs) version src;
      # Its CMakeLists.txt also reads engine/ from the same checkout.
      sourceRoot = "${finalAttrs.src.name}/terminal/tools/vision";

      nativeBuildInputs = [
        cmake
        ninja
      ];

      cmakeFlags = [ (lib.cmakeBool "STRATA_PORTABLE" true) ];
      ninjaFlags = [ "strata-vision" ];

      installPhase = ''
        runHook preInstall
        install -Dm755 bin/strata-vision -t $out/bin
        runHook postInstall
      '';

      meta = {
        description = "Picture reader for Strata's Qwen engines";
        homepage = "https://github.com/Niko1221/Strata";
        license = lib.licenses.mit;
        platforms = [ "x86_64-linux" ];
        mainProgram = "strata-vision";
      };
    };
  };

  meta = {
    description = "Local inference engine and OpenAI/Anthropic-compatible server for Qwen3.8-Flash-Next and other MoE models";
    homepage = "https://github.com/Niko1221/Strata";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "strata";
  };
})

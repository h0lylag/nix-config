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
  version = "0.2.41";

  # The engine is in engine/ and the Python CLI and server in terminal/.
  # ggml is vendored in engine/third_party/strata-ggml, so the build fetches
  # nothing.
  src = fetchFromGitHub {
    owner = "Niko1221";
    repo = "Strata";
    tag = "v${finalAttrs.version}";
    hash = "sha256-CrFsUtgkAO+4nJaK8qmbHR/BJwGeBe1PYmaVI3nG9Dg=";
  };

  patches = [ ./patches/glimmer-history.patch ];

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
    # Models with their own engine program look for it under shapes/<shape>.
    install -Dm755 ${finalAttrs.passthru.glimmer}/bin/strata-glimmer \
      -t $share/components/shapes/glimmer/engine/$engineVersion-linux-x86_64-hip

    # strata_cli and the server are Python; the engine finds its GPU
    # libraries through its RPATH.
    mkdir -p $out/bin
    makeWrapper $share/bin/strata $out/bin/strata \
      --set STRATA_PYTHON ${pythonEnv}/bin/python3 \
      --set-default STRATA_COMPONENTS_DIR $share/components

    runHook postInstall
  '';

  # Control checks each engine as a component package whose manifest lists each
  # file's hash. Write them after fixup, which rewrites the binaries' RPATHs.
  postFixup = ''
    writeManifest() {
      local component=$(echo $1/engine/*)
      local engineVersion=$(basename $component)
      engineVersion=''${engineVersion%%-*}
      ${lib.getExe python3} $manifestWriter "$component" "$engineVersion" \
        ${lib.escapeShellArg (lib.concatStringsSep "," gpuTargets)} "$2" "$3" "$4"
    }
    manifestWriter=$(mktemp)
    cat > $manifestWriter <<'PY'
    import hashlib, json, pathlib, sys
    root, version, archs = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3].split(",")
    component, entrypoint, shape = sys.argv[4:7]
    files = [
        {"path": f.name, "sha256": hashlib.sha256(f.read_bytes()).hexdigest(), "bytes": f.stat().st_size}
        for f in sorted(root.iterdir())
    ]
    (root / "engine-component.json").write_text(json.dumps({
        "schema_version": 2, "id": component, "name": component,
        "version": version, "platform": "linux-x86_64", "backend": "hip",
        "archs": archs, "min_driver": {}, "build_id": "nixpkgs",
        "entrypoint": entrypoint, "files": files, "signature": None,
        **({"shape": shape} if shape else {}),
    }, indent=1))
    PY
    components=$out/share/strata/components
    writeManifest $components strata-engine strata ""
    writeManifest $components/shapes/glimmer strata-glimmer strata-glimmer glimmer
  '';

  passthru = {
    # Muse Glimmer 1.5's own engine, a separate CMake project in the same tree.
    glimmer = stdenv.mkDerivation {
      pname = "strata-glimmer";
      inherit (finalAttrs) version src;

      patches = [ ./patches/glimmer-image-reuse.patch ];

      cmakeDir = "../engine/src/glimmer";

      nativeBuildInputs = [
        cmake
        ninja
        rocmPackages.clr
      ];

      buildInputs = [ rocmPackages.clr ];

      cmakeBuildType = "Release";

      cmakeFlags = [
        (lib.cmakeBool "STRATA_ENABLE_HIP" true)
        (lib.cmakeBool "STRATA_ENABLE_CUDA" false)
        (lib.cmakeBool "STRATA_BUILD_TESTS" false)
        (lib.cmakeFeature "CMAKE_HIP_ARCHITECTURES" (lib.concatStringsSep ";" gpuTargets))
        (lib.cmakeFeature "CMAKE_HIP_COMPILER" "${rocmPackages.clr.hipClangPath}/clang++")
        # The host code includes HIP's bfloat16 header, which GCC cannot
        # compile: it uses Clang-only builtins.
        (lib.cmakeFeature "CMAKE_CXX_COMPILER" "${rocmPackages.clr.hipClangPath}/clang++")
      ];

      # Only hipBLAS's headers are used; the engine has its own GEMM kernels.
      # ROCm's Clang is unwrapped, so buildInputs would not reach it.
      env.HIPFLAGS = toString (
        map (p: "-isystem ${lib.getDev p}/include") [
          rocmPackages.hipblas
          rocmPackages.hipblas-common
        ]
      );

      installPhase = ''
        runHook preInstall
        install -Dm755 strata-glimmer -t $out/bin
        runHook postInstall
      '';

      meta = {
        description = "Strata's engine for Meta Muse Glimmer 1.5";
        homepage = "https://github.com/Niko1221/Strata";
        license = lib.licenses.mit;
        platforms = [ "x86_64-linux" ];
        mainProgram = "strata-glimmer";
      };
    };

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

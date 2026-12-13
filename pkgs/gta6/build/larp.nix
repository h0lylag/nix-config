{
  lib,
  stdenv,
  applyPatches,
  callPackage,
  rustPlatform,
  llvmPackages,
  directx-shader-compiler,
  pname,
  version,
  src,
  cargoHash,
  patches ? [ ],
  # Some trees (larp-amd at 4.7.3) read LARP_VERSION with env! and fail the
  # build without it; LARP_RELEASE_VERSION is their own hook for sources
  # fetched without git. Null leaves the variable unset for the others.
  larp-version ? null,
}:

let
  # The vendored crates are checked against the tree's Cargo.lock, so the
  # patched tree feeds both. --fuzz=0: a drifted hunk fails the build.
  patched =
    if patches == [ ] then
      src
    else
      applyPatches {
        inherit src patches;
        name = "${pname}-src";
        patchFlags = [
          "-p1"
          "--fuzz=0"
        ];
      };
  rust = callPackage ./rust-msvc.nix { };
  winsdk = callPackage ./winsdk.nix { };
  target = "x86_64-pc-windows-msvc";
  env-target = "x86_64_pc_windows_msvc";

  # What cargo-xwin sets for clang-cl and lld-link, pointed at the store's SDK.
  includes = lib.concatMapStringsSep " " (d: "/imsvc ${winsdk}/${d}") [
    "crt/include"
    "sdk/include/ucrt"
    "sdk/include/um"
    "sdk/include/shared"
    "sdk/include/winrt"
  ];
  libs = [
    "${winsdk}/crt/lib/x86_64"
    "${winsdk}/sdk/lib/um/x86_64"
    "${winsdk}/sdk/lib/ucrt/x86_64"
  ];
in
stdenv.mkDerivation (
  {
    inherit pname version;
    src = patched;

    cargoDeps = rustPlatform.fetchCargoVendor {
      src = patched;
      hash = cargoHash;
    };

    nativeBuildInputs = [
      rustPlatform.cargoSetupHook
      rust
      llvmPackages.clang-unwrapped
      llvmPackages.lld
      llvmPackages.llvm
      directx-shader-compiler
    ];

    DXC = lib.getExe' directx-shader-compiler "dxc";
    "CC_${env-target}" = "clang-cl";
    "CXX_${env-target}" = "clang-cl";
    "AR_${env-target}" = "llvm-lib";
    "CFLAGS_${env-target}" =
      "--target=${target} -Wno-unused-command-line-argument -fuse-ld=lld-link ${includes}";
    "CXXFLAGS_${env-target}" =
      "--target=${target} -Wno-unused-command-line-argument -fuse-ld=lld-link ${includes} /EHsc";
    "CARGO_TARGET_${lib.toUpper env-target}_LINKER" = "lld-link";
    "CARGO_TARGET_${lib.toUpper env-target}_RUSTFLAGS" = lib.concatStringsSep " " (
      [
        "-C target-cpu=x86-64-v3"
        "-C linker-flavor=lld-link"
      ]
      ++ map (d: "-Lnative=${d}") libs
    );
    LIB = lib.concatStringsSep ";" libs;
    # Host build scripts and proc macros link with the stdenv compiler.
    CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER = "cc";
    # Keep the heavy replacement shaders from stacking compiler memory.
    LARP_DXC_JOBS = "2";

    dontConfigure = true;

    buildPhase = ''
      runHook preBuild
      cargo build --release --offline -p larp --target ${target} -j "$NIX_BUILD_CORES"
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      install -Dm644 target/${target}/release/larp.exe $out/bin/larp.exe
      cp -r target/shader-replace $out/bin/shader-replace
      # A tree can ship its own vkd3d-proton pair (Wave32 cap, typed-UAV
      # coherence); without it the title's face network and lighting break.
      if [[ -f vkd3d-proton/d3d12.dll && -f vkd3d-proton/d3d12core.dll ]]; then
        mkdir -p $out/share/larp/vkd3d-proton
        cp vkd3d-proton/d3d12.dll vkd3d-proton/d3d12core.dll $out/share/larp/vkd3d-proton/
      fi
      if [[ -d data/dualsense-icons ]]; then
        mkdir -p $out/share/larp
        cp -r data/dualsense-icons $out/share/larp/
      fi
      runHook postInstall
    '';

    dontFixup = true;

    meta = {
      description = "larp, the Xbox Series title compatibility layer, built for Windows";
      homepage = "https://github.com/larpcity/larp";
      license = lib.licenses.gpl3Plus;
      platforms = [ "x86_64-linux" ];
    };
  }
  // lib.optionalAttrs (larp-version != null) {
    LARP_RELEASE_VERSION = larp-version;
  }
)

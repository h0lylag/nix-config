{
  lib,
  stdenv,
  fetchFromGitHub,
  callPackage,
  cmake,
  ninja,
  llvmPackages,
}:

let
  winsdk = callPackage ./winsdk.nix { };
  target = "x86_64-pc-windows-msvc";
  includes = lib.concatMapStringsSep " " (d: "/imsvc ${winsdk}/${d}") [
    "crt/include"
    "sdk/include/ucrt"
    "sdk/include/um"
    "sdk/include/shared"
  ];
  # Pulled in by upstream's FetchContent.
  minhook = fetchFromGitHub {
    owner = "TsudaKageyu";
    repo = "minhook";
    rev = "v1.3.3";
    hash = "sha256-EJwfy7HQ+KevsZIDqvGv0rd4GEKIyWibAKg5qBBBGAQ=";
  };
in
# ViceHook, the overlay hook Kerosene's menu runs on, from the larp-support
# branch Kerosene 0.10.2-alpha ships (kHookVersion 0x000302), built with
# clang-cl like larp so it matches upstream's MSVC build: static CRT, the same
# imports and exports.
stdenv.mkDerivation {
  pname = "vicehook";
  version = "0.3.2";

  src = fetchFromGitHub {
    owner = "ACDevkit";
    repo = "vicehook";
    rev = "a204bbbc2bf056a11dd3f5813e0d8736288297d9";
    hash = "sha256-V4fv8M6oj66P+AfJf8v8x0AldSGmVeHdc86PZvCFVuo=";
  };

  patches = [ ../patches/vicehook-overlay-keep-target.patch ];
  patchFlags = [
    "-p1"
    "--fuzz=0"
  ];

  nativeBuildInputs = [
    cmake
    ninja
    llvmPackages.clang-unwrapped
    llvmPackages.lld
    llvmPackages.llvm
  ];

  cmakeFlags = [
    "-DCMAKE_SYSTEM_NAME=Windows"
    "-DCMAKE_SYSTEM_PROCESSOR=AMD64"
    "-DCMAKE_BUILD_TYPE=Release"
    # xwin ships no debug CRT for CMake's probe to link.
    "-DCMAKE_TRY_COMPILE_CONFIGURATION=Release"
    "-DCMAKE_C_COMPILER=clang-cl"
    "-DCMAKE_CXX_COMPILER=clang-cl"
    "-DCMAKE_LINKER=lld-link"
    "-DCMAKE_AR=llvm-lib"
    "-DCMAKE_MT=llvm-mt"
    "-DCMAKE_RC_COMPILER=llvm-rc"
    "-DFETCHCONTENT_SOURCE_DIR_MINHOOK=${minhook}"
    "-DFETCHCONTENT_FULLY_DISCONNECTED=ON"
  ];
  # MSVC treats minhook's __movsb as a builtin; clang-cl needs <intrin.h>.
  CFLAGS = "--target=${target} ${includes} /FIintrin.h";
  CXXFLAGS = "--target=${target} ${includes}";
  LIB = lib.concatMapStringsSep ";" (d: "${winsdk}/${d}") [
    "crt/lib/x86_64"
    "sdk/lib/um/x86_64"
    "sdk/lib/ucrt/x86_64"
  ];
  ninjaFlags = [
    "ViceHook"
    "ViceHookLoader"
  ];

  # Kerosene's layout, so the runner places either build the same way.
  installPhase = ''
    runHook preInstall
    install -Dm644 xinput1_4.dll $out/bin/xinput1_4.dll
    install -Dm644 ViceHook.dll $out/mods/ViceHook.dll
    runHook postInstall
  '';

  dontFixup = true;

  meta = {
    description = "ViceHook overlay hook for Kerosene's menu, built for Windows";
    homepage = "https://github.com/ACDevkit/vicehook";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
  };
}

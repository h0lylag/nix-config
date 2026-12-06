{
  lib,
  victory-src,
  fetchFromGitHub,
  pkgsCross,
  glslang,
  meson,
  ninja,
  pkg-config,
  python3,
  wineWow64Packages,
}:

# vkd3d-proton at the revision the runners pin, cross-built with nixpkgs'
# MinGW stdenv (which supplies the import libraries the link step needs, e.g.
# libdxgi), with VIctory's user-memory patches applied.
let
  rev = "71cae091b06571e51446cf2a937f0b04c237c04d";
  inherit (pkgsCross.mingw-msvcrt-x86_64) stdenv windows;
in
stdenv.mkDerivation {
  pname = "vkd3d-proton-victory";
  version = "0-unstable-${lib.substring 0 7 rev}";

  src = fetchFromGitHub {
    owner = "HansKristian-Work";
    repo = "vkd3d-proton";
    inherit rev;
    fetchSubmodules = true;
    hash = "sha256-4EHYkhyZwrAJ52btQB//UtRTl5oNnnCpD+sNpAMMz44=";
  };

  # vkd3d.patch is against the superproject, vkd3d.dxil-spirv.patch against
  # the dxil-spirv submodule; both are written against the rev setup.sh names.
  patchPhase = ''
    runHook prePatch
    grep -qF -- ' ${rev})' ${victory-src}/setup.sh ||
      { echo "the runner's source no longer pins vkd3d-proton ${rev}" >&2; exit 1; }
    patch -p1 < ${victory-src}/patches/vkd3d.patch
    patch -p1 -d subprojects/dxil-spirv < ${victory-src}/patches/vkd3d.dxil-spirv.patch
    runHook postPatch
  '';

  nativeBuildInputs = [
    glslang
    meson
    ninja
    pkg-config
    python3
    # widl (MIDL compiler) for the IDL sources.
    wineWow64Packages.unstableFull
  ];

  # The link line asks for -lpthread, which MinGW ships as a separate package.
  buildInputs = [ windows.pthreads ];

  mesonBuildType = "release";
  mesonFlags = [
    (lib.mesonBool "enable_tests" false)
    (lib.mesonBool "enable_extras" false)
  ];

  meta = {
    description = "VKD3D-Proton with VIctory-xmem's user-memory patches, for the GTA VI XSX recompile";
    homepage = "https://github.com/HansKristian-Work/vkd3d-proton";
    license = lib.licenses.lgpl21Plus;
  };
}

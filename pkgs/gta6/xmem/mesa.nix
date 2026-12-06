{
  lib,
  stdenv,
  victory-src,
  fetchFromGitLab,
  bison,
  flex,
  glslang,
  libdrm,
  elfutils,
  expat,
  libx11,
  libxcb,
  libxext,
  libxfixes,
  libxrandr,
  libxxf86vm,
  libxshmfence,
  meson,
  ninja,
  pkg-config,
  python3,
  python3Packages,
  spirv-tools,
  directx-headers,
  vulkan-loader,
  wayland,
  wayland-protocols,
  wayland-scanner,
  xorgproto,
  xz,
  zlib,
  zstd,
  # Pin RADV's pipeline-cache key (the runner's setup.sh RADV_BUILD_ID); ""
  # keeps Mesa's own build id, so every rebuild invalidates warm pipelines.
  radvBuildId ? "",
}:

# VIctory-xmem runs the game on its own RADV: the Mesa release its setup.sh
# pins plus its user-memory patch, with the same flags: AMD Vulkan only, no
# OpenGL/EGL/GBM, LLVM, Rust or tools. nixpkgs' Mesa always builds LLVM, Rust
# and every driver. It lacks relic's radv-cp-dma-prefetch-sync patch.
stdenv.mkDerivation (finalAttrs: {
  pname = "mesa-radv-victory";
  version = "26.3.1-um";

  src = fetchFromGitLab {
    domain = "gitlab.freedesktop.org";
    owner = "mesa";
    repo = "mesa";
    rev = "mesa-26.3.1";
    hash = "sha256-wOftyyAhQT/gtCZrmVPnqkSPvUKJlSExTe0++5MZj44=";
  };

  patches = [ "${victory-src}/patches/mesa.patch" ];

  # The patch is written against the release setup.sh names.
  postPatch = ''
    grep -qF -- ' ${finalAttrs.src.rev})' ${victory-src}/setup.sh ||
      { echo "VIctory's setup.sh no longer pins ${finalAttrs.src.rev}" >&2; exit 1; }
    ${lib.optionalString (radvBuildId != "") ''
      grep -qF -- '${radvBuildId}' ${victory-src}/setup.sh ||
        { echo "VIctory's setup.sh no longer pins RADV build id ${radvBuildId}" >&2; exit 1; }
    ''}
  '';

  nativeBuildInputs = [
    bison
    flex
    meson
    ninja
    pkg-config
    python3
    python3Packages.mako
    python3Packages.ply
    python3Packages.pycparser
    python3Packages.pyyaml
    python3Packages.packaging
    wayland-scanner
    glslang
  ];

  buildInputs = [
    directx-headers
    elfutils
    expat
    libdrm
    libx11
    libxcb
    libxext
    libxfixes
    libxrandr
    libxxf86vm
    libxshmfence
    spirv-tools
    vulkan-loader
    wayland
    wayland-protocols
    xorgproto
    xz
    zlib
    zstd
  ];

  mesonBuildType = "release";
  mesonFlags = [
    (lib.mesonOption "auto_features" "auto")
    (lib.mesonBool "b_ndebug" true)
    (lib.mesonEnable "llvm" false)
    (lib.mesonBool "opengl" false)
    (lib.mesonEnable "egl" false)
    (lib.mesonEnable "glx" false)
    (lib.mesonEnable "gles1" false)
    (lib.mesonEnable "gles2" false)
    (lib.mesonEnable "gbm" false)
    (lib.mesonBool "build-tests" false)
    (lib.mesonEnable "valgrind" false)
    (lib.mesonOption "vulkan-drivers" "amd")
    (lib.mesonOption "gallium-drivers" "")
    (lib.mesonOption "platforms" "x11,wayland")
    (lib.mesonOption "video-codecs" "")
    (lib.mesonOption "vulkan-layers" "")
    (lib.mesonOption "tools" "")
  ]
  ++ lib.optionals (radvBuildId != "") [
    # setup.sh does the same: the id replaces this build's id in RADV's cache
    # UUID, so a Mesa rebuild keeps the runner's warm pipelines.
    (lib.mesonOption "radv-build-id" radvBuildId)
  ];

  meta = {
    description = "Mesa RADV with VIctory-xmem's user-memory patches, for the GTA VI XSX recompile";
    homepage = "https://github.com/lobomfz/VIctory-xmem";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
  };
})

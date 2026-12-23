{
  mesa,
  fetchFromGitLab,
  git,
  pengvin,
}:

# RADV with PengVIn's patch, as `pengvin setup` builds it: Mesa 26.3.1, Vulkan
# AMD only. The patch does not apply to later releases, so the source is pinned
# to the tag whatever version nixpkgs carries.
(mesa.override {
  vulkanDrivers = [ "amd" ];
  galliumDrivers = [ ];
  vulkanLayers = [ ];
  withValgrind = false;
}).overrideAttrs
  (old: rec {
    version = "26.3.1";
    src = fetchFromGitLab {
      domain = "gitlab.freedesktop.org";
      owner = "mesa";
      repo = "mesa";
      rev = "fec8830e9c94b1d67f3d8469467d5529fb2978cd";
      hash = "sha256-wOftyyAhQT/gtCZrmVPnqkSPvUKJlSExTe0++5MZj44=";
    };
    mesonFlags = (old.mesonFlags or [ ]) ++ [
      "-Dauto_features=disabled"
      "-Dzstd=enabled"
      "-Dllvm=disabled"
      "-Dgles1=disabled"
      "-Dgles2=disabled"
      "-Dopengl=false"
      "-Dgbm=disabled"
      "-Dlibgbm-external=false"
      "-Dglx=disabled"
      "-Degl=disabled"
      "-Dglvnd=disabled"
      "-Dteflon=false"
      "-Dgallium-rusticl=false"
      "-Dgallium-extra-hud=false"
      "-Dvideo-codecs="
      "-Dtools="
      "-Dinstall-mesa-clc=false"
      "-Dinstall-precomp-compiler=false"
    ];
    # Only the Vulkan driver is built; the other outputs stay empty.
    postInstall = ''
      mkdir -p $opencl $spirv2dxil $cross_tools
    '';
    postFixup = "";
    # As upstream applies it: GNU patch misplaces a hunk in radv_cmd_buffer.c.
    nativeBuildInputs = old.nativeBuildInputs ++ [ git ];
    postPatch = (old.postPatch or "") + ''
      git apply ${pengvin.src}/patches/mesa.patch
    '';
  })

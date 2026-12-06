# vkd3d-proton at the revision a runner names, cross-built with nixpkgs' MinGW
# stdenv (which supplies the import libraries the link step needs, e.g.
# libdxgi) with that runner's own patches applied, --fuzz=0: a drifted hunk in a
# third-party patch is the silent break. The DLLs land in bin/.
#
# Both GTA VI runners pin the same commit (pkgs/gta6/package.nix passes it to
# both, so there is one copy of it) but patch it differently: VIctory for
# embedded-descriptor user memory plus RADV bvh64 ray tracing, larp for the
# Wave32 cap and typed-UAV coherence. So the source and the build shape are
# shared and the pin plus the patches come in as arguments.
{
  lib,
  fetchFromGitHub,
  pkgsCross,
  glslang,
  meson,
  ninja,
  pkg-config,
  python3,
  wineWow64Packages,
  pname,
  version,
  # The pinned vkd3d-proton commit and its source hash (submodules included).
  rev,
  srcHash,
  # The runner's own tree: source of the patches and of the pin text below.
  runner-src,
  # Files and exact strings the runner uses to name this pin. A runner bump
  # that moves one fails the build instead of quietly building something else.
  pinFile,
  pinTexts,
  # [ { patch = <store path>; dir = <subdir or null>; } ] applied in order.
  patches,
}:

let
  inherit (pkgsCross.mingw-msvcrt-x86_64) stdenv windows;
in
stdenv.mkDerivation {
  inherit pname version;

  src = fetchFromGitHub {
    owner = "HansKristian-Work";
    repo = "vkd3d-proton";
    inherit rev;
    hash = srcHash;
    fetchSubmodules = true;
  };

  patchPhase = ''
    runHook prePatch
    ${lib.concatMapStringsSep "\n" (t: ''
      grep -qF -- ${lib.escapeShellArg t} ${runner-src}/${pinFile} || {
        printf "%s no longer names vkd3d-proton %s: recheck the pin\n" "${pinFile}" "${rev}" >&2
        exit 1
      }
    '') pinTexts}
    ${lib.concatMapStringsSep "\n" (
      p: "patch -p1 --fuzz=0 ${lib.optionalString (p.dir != null) "-d ${p.dir}"} < ${p.patch}"
    ) patches}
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
    description = "VKD3D-Proton with ${pname}'s patches, for the GTA VI XSX recompile";
    homepage = "https://github.com/HansKristian-Work/vkd3d-proton";
    license = lib.licenses.lgpl21Plus;
  };
}

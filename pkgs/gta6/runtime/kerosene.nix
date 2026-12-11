{
  lib,
  stdenvNoCC,
  fetchurl,
  unzip,
}:

# Kerosene's larp zip, unpacked: bin/xinput1_4.dll (the loader larp.exe picks
# up from its bin folder), mods/ (ViceHook, the menu and its data) and
# sdl3/SDL3.dll, which upstream offers to larp builds with no pad backend of
# their own. Both our trees read PlayStation pads themselves, so the runner
# recipe installs it only for GTA6_SDL3=1.
stdenvNoCC.mkDerivation rec {
  pname = "kerosene";
  version = "0.10.2-alpha";

  src = fetchurl {
    url = "https://github.com/ACDevkit/Kerosene/releases/download/v${version}/Kerosene-${version}-larp.zip";
    hash = "sha256-CfZ2yR4Gv9mlHmOFiPf0WDB825SgetwNiyzgVR0bfCs=";
  };

  nativeBuildInputs = [ unzip ];
  sourceRoot = ".";

  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r bin mods sdl3 $out/
    cp -r licenses $out/licenses
    runHook postInstall
  '';

  meta = {
    description = "Story-mode mod menu for GTA VI, built on ViceHook";
    homepage = "https://github.com/ACDevkit/Kerosene";
    # Kerosene and ViceHook are MIT; the release bundles SDL 3 under the zlib licence.
    license = [
      lib.licenses.mit
      lib.licenses.zlib
    ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
  };
}

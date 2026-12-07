{
  lib,
  stdenvNoCC,
  fetchurl,
  unzip,
}:

# Kerosene's larp zip, unpacked: bin/xinput1_4.dll (the loader larp.exe picks
# up from its bin folder) and mods/ (ViceHook, the menu and its data).
stdenvNoCC.mkDerivation rec {
  pname = "kerosene";
  version = "0.9.1-alpha";

  src = fetchurl {
    url = "https://github.com/ACDevkit/Kerosene/releases/download/v${version}/Kerosene-${version}-larp.zip";
    hash = "sha256-DvUFAvRDNRkSDFQCc7v+X6w/cixvg0FZxft/z8AQg+A=";
  };

  nativeBuildInputs = [ unzip ];
  sourceRoot = ".";

  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r bin mods $out/
    runHook postInstall
  '';

  meta = {
    description = "Story-mode mod menu for GTA VI, built on ViceHook";
    homepage = "https://github.com/ACDevkit/Kerosene";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
  };
}

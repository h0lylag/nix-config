{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  makeWrapper,
  copyDesktopItems,
  makeDesktopItem,
  python3,
  xdg-utils,
}:
let
  python = python3.withPackages (ps: [
    ps.cryptography
    ps.psutil
  ]);
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "save-garage";
  version = "1.62.0";

  src = fetchFromGitHub {
    owner = "NotHGM";
    repo = "save-garage";
    tag = "v${finalAttrs.version}";
    hash = "sha256-LHL+/JJ7NwlHqfPpo+mrxCVkgpcwSNlalslSmrzzbIU=";
  };

  nativeBuildInputs = [
    makeWrapper
    copyDesktopItems
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    share=$out/share/save-garage
    mkdir -p $share
    # The same files upstream's PyInstaller build bundles.
    cp -r engine ui vendor $share/
    cp LICENSE NOTICE CREDITS.md README.md $share/

    # Desktop mode keeps data in $XDG_DATA_HOME/SaveGarage, as upstream's Linux
    # build does, instead of data/ beside the read-only code, and stops once
    # its page has been closed for a while.
    makeWrapper ${lib.getExe python} $out/bin/save-garage \
      --add-flags "$share/engine/main.py --open" \
      --set-default SAVEGARAGE_DESKTOP 1 \
      --prefix PATH : ${lib.makeBinPath [ xdg-utils ]}

    for size in 16 32 48 64 128 256 512; do
      install -Dm644 assets/icon-$size.png \
        $out/share/icons/hicolor/''${size}x''${size}/apps/save-garage.png
    done
    install -Dm644 assets/icon.svg $out/share/icons/hicolor/scalable/apps/save-garage.svg

    runHook postInstall
  '';

  desktopItems = [
    (makeDesktopItem {
      name = "save-garage";
      desktopName = "Save Garage";
      comment = finalAttrs.meta.description;
      exec = "save-garage";
      icon = "save-garage";
      categories = [ "Game" ];
    })
  ];

  meta = {
    description = "Browser-based GTA VI story-mode save editor";
    homepage = "https://github.com/NotHGM/save-garage";
    license = lib.licenses.gpl3Only;
    mainProgram = "save-garage";
    platforms = lib.platforms.linux;
  };
})

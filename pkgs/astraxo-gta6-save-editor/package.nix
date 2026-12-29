{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  fetchurl,
  makeWrapper,
  python3,
  xdg-utils,
}:
let
  python = python3.withPackages (ps: [
    ps.certifi
    ps.cryptography
    ps.psutil
  ]);
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "astraxo-gta6-save-editor";
  version = "2.6.2";

  # SOURCE.md maps each release to the editor source it was built from.
  src = fetchFromGitHub {
    owner = "jazzbuzz";
    repo = "astraxo-gta6-save-editor";
    tag = "source-${finalAttrs.version}";
    hash = "sha256-AJ5fZQ13lml/cPl258NoMbxOSP9sPRw9Rre1trFYz9s=";
  };

  # The pictures, lists and face models are not under the GPL, so only the
  # release has them. nix-update does not refresh this hash.
  release = fetchurl {
    url = "https://github.com/jazzbuzz/astraxo-gta6-save-editor/releases/download/v${finalAttrs.version}/AstraXoGta6Editor-${finalAttrs.version}.zip";
    hash = "sha256-vDwKCPsO8F32gFH4jXoWxzga3sd1ZpydJsKruMt/TzI=";
  };

  nativeBuildInputs = [
    makeWrapper
    python
  ];

  # Run from source, the editor keeps its key, pairing and saves in data/ beside
  # the code, which is read-only in the store. Use ~/GTA6SaveEditor, where
  # upstream's own Linux build keeps them.
  postPatch = ''
    substituteInPlace engine/app.py \
      --replace-fail "Path.home() / 'GTA6SaveEditor') if FROZEN else ROOT / 'data'" \
        "Path.home() / 'GTA6SaveEditor')"
  '';

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    python3 -I tools/get_pictures.py --zip "$release" --all
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    share=$out/share/astraxo-gta6-save-editor
    mkdir -p $share
    cp -r engine ui vendor assets $share/

    # start.sh would make a venv and update the checkout with git; run the
    # engine directly and open its page in the browser, as start.sh does.
    makeWrapper ${lib.getExe python} $out/bin/astraxo-gta6-save-editor \
      --add-flags "$share/engine/main.py --open" \
      --prefix PATH : ${lib.makeBinPath [ xdg-utils ]}

    runHook postInstall
  '';

  meta = {
    description = "Browser-based GTA VI save editor for PS5";
    homepage = "https://github.com/jazzbuzz/astraxo-gta6-save-editor";
    license = lib.licenses.gpl3Only;
    mainProgram = "astraxo-gta6-save-editor";
    platforms = lib.platforms.linux;
  };
})

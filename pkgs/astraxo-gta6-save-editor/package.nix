{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  makeWrapper,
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
  pname = "astraxo-gta6-save-editor";
  version = "1.2.2";

  # SOURCE.md maps each GTA app release to the editor source it was built from;
  # source-1.2.2 is the editor inside release v1.6.88.
  src = fetchFromGitHub {
    owner = "jazzbuzz";
    repo = "astraxo-gta6-save-editor";
    tag = "source-${finalAttrs.version}";
    hash = "sha256-0TjLp9qCKjMRXpZK5Rax4TL2qCBe3KuikbY/HMbzHcA=";
  };

  nativeBuildInputs = [ makeWrapper ];

  # Run from source, the editor keeps its key, pairing and saves in data/ beside
  # the code, which is read-only in the store. Use ~/GTA6SaveEditor, where
  # upstream's own Linux build keeps them.
  postPatch = ''
    substituteInPlace engine/app.py \
      --replace-fail "Path.home() / 'GTA6SaveEditor') if FROZEN else ROOT / 'data'" \
        "Path.home() / 'GTA6SaveEditor')"
  '';

  dontConfigure = true;
  dontBuild = true;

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

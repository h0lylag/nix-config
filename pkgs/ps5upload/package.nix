{
  lib,
  stdenvNoCC,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  nix-update-script,
  stdenv,
  glib,
  gtk3,
  webkitgtk_4_1,
  libsoup_3,
  cairo,
  pango,
  atk,
  gdk-pixbuf,
  alsa-lib,
  libx11,
  libxkbcommon,
  libxi,
  nss,
  nspr,
  libdrm,
  mesa,
  fontconfig,
  freetype,
  libuuid,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "ps5upload";
  version = "14.0.12";

  src = fetchurl {
    url = "https://github.com/phantomptr/ps5upload/releases/download/v${finalAttrs.version}/PS5Upload-${finalAttrs.version}-linux-x64.deb";
    hash = "sha256-o/T/70eV/jZlLxQgDfTU0GQ9zR7LG/f6rKVNvAOdeMU=";
  };

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
  ];

  buildInputs = [
    stdenv.cc.cc.lib
    glib
    gtk3
    webkitgtk_4_1
    libsoup_3
    cairo
    pango
    atk
    gdk-pixbuf
    alsa-lib
    libx11
    libxkbcommon
    libxi
    nss
    nspr
    libdrm
    mesa
    fontconfig
    freetype
    libuuid
  ];

  dontConfigure = true;
  dontBuild = true;
  dontUnpack = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    dpkg-deb -x "$src" "$out"
    # dpkg-deb extracts to usr/; move contents to $out root
    if [ -d "$out/usr" ]; then
      cp -a "$out/usr/." "$out/"
      rm -rf "$out/usr"
    fi
    runHook postInstall
  '';

  passthru.updateScript = nix-update-script {
    extraArgs = [
      "--flake"
      "--use-github-releases"
      "--version-regex"
      "^v([0-9]+\\.[0-9]+\\.[0-9]+)$"
    ];
  };

  meta = {
    description = "Send games, apps and homebrew to a jailbroken PS5, and manage the console from computer, phone or browser";
    homepage = "https://github.com/phantomptr/ps5upload";
    changelog = "https://github.com/phantomptr/ps5upload/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.gpl3Only;
    mainProgram = "ps5upload-desktop";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
})

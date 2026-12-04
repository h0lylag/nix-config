{
  lib,
  stdenv,
  bison,
  flex,
  wine,
  victory-src,
}:

# Only wineserver, from the Wine the launcher runs (passed in as `wine`), with
# VIctory's mapped-view patch. play-wine.sh bind-mounts it over the stock
# wineserver when the version file matches `wine --version`.
stdenv.mkDerivation {
  pname = "wineserver-victory";
  inherit (wine) version src;

  patches = (wine.patches or [ ]) ++ [ "${victory-src}/patches/wine.patch" ];

  nativeBuildInputs = [
    bison
    flex
  ];

  configureFlags = [
    "--enable-win64"
    "--without-mingw"
    "--without-x"
    "--without-wayland"
    "--without-freetype"
    "--without-vulkan"
    "--disable-tests"
  ];

  buildFlags = [ "server/wineserver" ];
  enableParallelBuilding = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 server/wineserver "$out/server/wineserver"
    echo "wine-${wine.version}" > "$out/version"
    runHook postInstall
  '';

  meta = {
    description = "wineserver with VIctory-xmem's mapped-view patch";
    homepage = "https://github.com/lobomfz/VIctory-xmem";
    license = lib.licenses.lgpl21Plus;
    platforms = [ "x86_64-linux" ];
  };
}

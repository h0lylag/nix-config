{
  lib,
  stdenvNoCC,
  xwin,
  cacert,
}:

# The MSVC CRT and Windows SDK that clang-cl and lld-link need to build for
# x86_64-pc-windows-msvc, laid out by xwin as crt/ and sdk/. A fixed-output
# derivation: Microsoft's manifest is the input, so the hash moves when it does.
stdenvNoCC.mkDerivation {
  pname = "winsdk-xwin";
  version = xwin.version;

  nativeBuildInputs = [
    xwin
    cacert
  ];
  SSL_CERT_FILE = "${cacert}/etc/ssl/certs/ca-bundle.crt";
  dontUnpack = true;
  dontFixup = true;

  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR
    xwin --accept-license --cache-dir "$TMPDIR/xwin" --arch x86_64 --variant desktop \
      splat --output "$TMPDIR/splat"
    runHook postBuild
  '';
  installPhase = ''
    cp -a "$TMPDIR/splat" "$out"
  '';

  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  outputHash = "sha256-4ZY5Fxo3LG44GIVPMKyEPg1UR1QDVrZXdq+TQgOrbe0=";

  meta = {
    description = "Windows SDK and MSVC CRT headers and libraries, fetched by xwin";
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
  };
}

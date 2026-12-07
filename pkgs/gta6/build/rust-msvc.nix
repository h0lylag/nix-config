{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  gcc-unwrapped,
  zlib,
}:

# The official Rust 1.98.1 toolchain with the x86_64-pc-windows-msvc standard
# library. nixpkgs' rustc carries no MSVC std, and a std built by another
# compiler build is refused, so every component is the one release.
let
  version = "1.98.1";
  dist = "https://static.rust-lang.org/dist/2026-09-03";
  component =
    name: target: hash:
    fetchurl {
      url = "${dist}/${name}-${version}-${target}.tar.xz";
      inherit hash;
    };
  host = "x86_64-unknown-linux-gnu";
  msvc = "x86_64-pc-windows-msvc";
  parts = [
    (component "rustc" host "sha256-6XTwNrKFZfN8DzvZLd76gJvuFsBPnc8Hue2W4Fqq98Q=")
    (component "cargo" host "sha256-6h3p+eIxB9l+4rQacsVS80BkpZPaUDeJIYOHruWfO6Q=")
    (component "rust-std" host "sha256-+j/0UBcqFsAmlEAwIwxQaZR6+TxyjZF5lx1E5eDPtWE=")
    (component "rust-std" msvc "sha256-QnJ3ZKAaVNt0I+Q9sIqcgYQFZ5r2qaZ3Bo6M1Lg2EkI=")
  ];
in
stdenv.mkDerivation {
  pname = "rust-msvc";
  inherit version;

  srcs = parts;
  sourceRoot = ".";

  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [
    gcc-unwrapped.lib
    zlib
  ];

  installPhase = ''
    runHook preInstall
    patchShebangs .
    mkdir -p $out
    for d in */; do
      d=''${d%/}
      [[ -f $d/install.sh ]] || continue
      (cd $d && ./install.sh --prefix=$out --disable-ldconfig)
    done
    runHook postInstall
  '';

  meta = {
    description = "Rust ${version} with the x86_64-pc-windows-msvc target";
    license = with lib.licenses; [
      asl20
      mit
    ];
    platforms = [ "x86_64-linux" ];
  };
}

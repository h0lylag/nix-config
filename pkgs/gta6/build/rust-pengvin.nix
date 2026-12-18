{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  gcc-unwrapped,
  zlib,
}:

# The official Rust 1.100.1 toolchain for x86_64-linux. The PengVIn workspace
# declares rust-version 1.100 and pins channel 1.100.1 in its rust-toolchain,
# while the locked nixpkgs-unstable carries rustc 1.99.1, so every component is
# fetched from that release, as build/rust-msvc.nix does for the wine trees.
let
  version = "1.100.1";
  dist = "https://static.rust-lang.org/dist/2026-11-27";
  component =
    name: hash:
    fetchurl {
      url = "${dist}/${name}-${version}-x86_64-unknown-linux-gnu.tar.xz";
      inherit hash;
    };
  parts = [
    (component "rustc" "sha256-6Ojwp52iOnUmrqNPLaWeluqPUeTvXlo4MfcfQeY6SV4=")
    (component "cargo" "sha256-8KgffqLjI46F+ts7n1vAMRHtNoaXoE3TUFZ/btg21jg=")
    (component "rust-std" "sha256-J8b/jOfWqWjcmMdODCFKkqHnth18KwJxiQQLxkmkvcE=")
  ];
in
stdenv.mkDerivation {
  pname = "rust-pengvin";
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

  # buildRustPackage intersects these with meta.platforms.
  passthru = {
    targetPlatforms = [ "x86_64-linux" ];
    badTargetPlatforms = [ ];
  };

  meta = {
    description = "Rust ${version} for x86_64-linux, for the PengVIn build";
    license = with lib.licenses; [
      asl20
      mit
    ];
    platforms = [ "x86_64-linux" ];
  };
}

{
  lib,
  callPackage,
  makeRustPlatform,
  fetchFromGitea,
  fetchFromGitHub,
  patchelf,
  stdenv,
}:

let
  rust = callPackage ./rust-pengvin.nix { };
  rustPlatform = makeRustPlatform {
    rustc = rust;
    cargo = rust;
  };
  # The art the community catalog downloads into the mod's data folder, at the
  # revision its catalog.json names.
  assets = fetchFromGitHub {
    owner = "ACDevkit";
    repo = "Kerosene";
    rev = "b811081d50ae3c2062f5ef79d50c26043cdca6e1";
    hash = "sha256-oD9UjvBdrix8FVWGQTcXfCv//59wpzJmjxSGdMNRkd0=";
  };
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "pengvin-kerosene";
  version = "0.15.0-alpha-pengvin.1";

  src = fetchFromGitea {
    domain = "git.gtahub.st";
    owner = "pengvin-community";
    repo = "pengvin-community-mods";
    rev = "9138abdb4138e5117a1ebc97aa3d8c389afca93a";
    hash = "sha256-GiHf7nm/FMkEBJN5O7DaHBKYmFrB3vJ0uslu4MmRBU8=";
  };
  # The crate has its own lock file and reaches the SDK at ../sdk.
  sourceRoot = "${finalAttrs.src.name}/kerosene";
  cargoHash = "sha256-VYPs8H/d611Sh9bF+rhNmdhjAdxmeMG+bvE3+rq/40w=";

  nativeBuildInputs = [ patchelf ];

  # The tests load the title's image.
  doCheck = false;

  # Lay the result out as the package folder PengVIn loads.
  postInstall = ''
    package=$out/share/kerosene
    mkdir -p $package
    mv $out/lib/libkerosene.so $package/
    rmdir $out/lib
    cp mod.toml icon.png $package/
    cp -r data $package/data
    cp -r ${assets}/data/{banner.png,xmas} $package/data/
  '';

  postFixup = ''
    patchelf --add-rpath ${lib.makeLibraryPath [ stdenv.cc.cc.lib ]} $out/share/kerosene/libkerosene.so
  '';

  meta = {
    description = "Kerosene trainer as a PengVIn mod, from the community mods";
    homepage = "https://git.gtahub.st/pengvin-community/pengvin-community-mods";
    license = with lib.licenses; [
      gpl3Plus
      mit
    ];
    sourceProvenance = with lib.sourceTypes; [ fromSource ];
    platforms = [ "x86_64-linux" ];
  };
})

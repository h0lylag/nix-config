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
    rev = "b7c889337af42b31fd467815cd65faa8f42b17cd";
    hash = "sha256-avCao0Arhb3HeGA5QhEfo09BmDN4o+FKhzgR0I7y7IQ=";
  };
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "pengvin-kerosene";
  version = "0.14.5-alpha-pengvin.3";

  src = fetchFromGitea {
    domain = "git.gtahub.st";
    owner = "pengvin-community";
    repo = "pengvin-community-mods";
    rev = "839a5e7fec15491e06da1dc12443730a799fbd3f";
    hash = "sha256-rzNrqE6U/D0Io0beOziOXp1vdc1qcjnfmqx/mp09d9w=";
  };
  # The crate has its own lock file and reaches the SDK at ../sdk.
  sourceRoot = "${finalAttrs.src.name}/kerosene";
  cargoHash = "sha256-GVyiwEOTngL7UjXFKMk93yjaTU+xlVTsviFCsKvGBlA=";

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
    cp -r ${assets}/data/{banner.png,pricedown,xmas} $package/data/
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

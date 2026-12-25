{
  lib,
  callPackage,
  llvmPackages,
  glibc,
  linuxHeaders,
  libbpf,
  pkg-config,
  zstd,
  patchelf,
  sqlite,
  glslang,
  makeRustPlatform,
  version,
  src,
  cargoHash,
}:

let
  # The workspace needs rustc >= 1.100.1, which the locked nixpkgs-unstable
  # does not carry; the toolchain is vendored, tracked in workarounds.nix.
  rust = callPackage ./rust-pengvin.nix { };
  rustPlatform = makeRustPlatform {
    rustc = rust;
    cargo = rust;
  };
  # The workspace's packaged mods, staged like upstream's bundled builds
  # (apps/pengvin/src/mod_builds.rs).
  mods = [
    "cheat-menu"
    "villain-wear"
  ];
in
rustPlatform.buildRustPackage {
  pname = "pengvin";
  inherit
    version
    src
    cargoHash
    ;

  # As upstream's release build: without the launcher's interpreted UI.
  buildNoDefaultFeatures = true;
  buildFeatures = [ "pengvin/launcher" ];
  # relic's 7950X3D. The tree's .cargo/config.toml asks for target-cpu=native,
  # which would tune the build to whichever machine compiles it.
  env.RUSTFLAGS = "-C target-cpu=znver4";

  cargoBuildFlags = [
    "-p"
    "pengvin"
  ]
  ++ lib.concatMap (m: [
    "-p"
    m
  ]) mods;

  # Mods are cdylibs; the cargo hook puts them in lib/. Each package's extras
  # (the files upstream installs beside the library) ride along for the runner
  # to stage.
  postInstall = ''
    for m in ${lib.escapeShellArgs mods}; do
      for f in mod.toml icon.svg release-render.txt; do
        if [[ -f mods/$m/$f ]]; then install -Dm644 mods/$m/$f $out/share/pengvin/mods/$m/$f; fi
      done
    done
  '';

  # rustc links zstd and sqlite without an rpath.
  postFixup = ''
    patchelf --add-rpath ${
      lib.makeLibraryPath [
        zstd
        sqlite
      ]
    } $out/bin/pengvin
  '';

  # pengvin-kernel's build script compiles src/probes.bpf.c to a BPF object
  # with clang and the crate links libbpf; the rest of the tree needs no C at
  # build time and loads GL/Vulkan by soname at runtime.
  nativeBuildInputs = [
    llvmPackages.clang-unwrapped
    pkg-config
    glslang
    patchelf
  ];
  buildInputs = [
    libbpf
    zstd
    sqlite
  ];

  # The BPF target rejects the cc-wrapper's host flags, so the build script gets
  # the unwrapped clang and its include paths by hand.
  C_INCLUDE_PATH = lib.makeSearchPath "include" [
    libbpf
    linuxHeaders
    glibc.dev
  ];

  # The engine's tests drive a title through a real AMD GPU; the builders
  # (coagulation above all) have none.
  doCheck = false;

  passthru = { inherit mods; };

  meta = {
    description = "PengVIn, a native Linux compatibility layer for GTA VI";
    homepage = "https://radicle.xyz/#/rad:z2K8fticzSEZb5PF9YDFk2GHY3V3b";
    license = lib.licenses.gpl3Plus;
    sourceProvenance = with lib.sourceTypes; [ fromSource ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "pengvin";
  };
}

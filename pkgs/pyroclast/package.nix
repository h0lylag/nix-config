{
  lib,
  rustPlatform,
  fetchFromGitHub,
  makeWrapper,
  python3,
  rocmPackages,
  # Architectures the GPU code is compiled for. Upstream validates gfx1100
  # (RX 7900 XT/XTX); its other RDNA 2, 3 and 4 targets are experimental.
  gpuTargets ? [ "gfx1100" ],
}:
let
  # Pyroclast opens pictures with a Python child process.
  pythonEnv = python3.withPackages (ps: [ ps.pillow ]);
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "pyroclast";
  version = "0.5.12";

  src = fetchFromGitHub {
    owner = "AlienTekOrigin";
    repo = "Pyroclast";
    tag = "v${finalAttrs.version}";
    hash = "sha256-+Leejk/snmg8baqow/m0k/gfIJooNPHK3UkAynpt8Lk=";
  };

  cargoHash = "sha256-LNvfymGH9/TXqRN63xXzXhpd7uMdeD8bhLfu+lKAXlU=";

  nativeBuildInputs = [ makeWrapper ];

  env.PYROCLAST_CHIPS = lib.concatStringsSep "," gpuTargets;

  # build.rs compiles the kernels with the Clang and device bitcode of one ROCm
  # folder, which nixpkgs splits.
  preBuild = ''
    export PYROCLAST_ROCM=$NIX_BUILD_TOP/rocm
    mkdir -p $PYROCLAST_ROCM
    ln -s ${rocmPackages.clr}/llvm $PYROCLAST_ROCM/llvm
    ln -s ${rocmPackages.rocm-device-libs}/amdgcn $PYROCLAST_ROCM/amdgcn
  '';

  nativeCheckInputs = [ pythonEnv ];

  # Reads the processor's cores from /sys, which the build sandbox lacks.
  checkFlags = [ "--skip=cpu::tests::finds_the_cores" ];

  # The HIP runtime is loaded at run time.
  postInstall = ''
    install -Dm644 LICENSE -t $out/share/licenses/pyroclast
    wrapProgram $out/bin/pyroclast \
      --set-default PYROCLAST_HIP ${rocmPackages.clr}/lib/libamdhip64.so \
      --prefix PATH : ${lib.makeBinPath [ pythonEnv ]}
  '';

  meta = {
    description = "Inference engine and OpenAI-compatible server for NemoChonk Nano, Muse Glimmer, Qwen3.8-Flash-Next and other large models on one Radeon";
    homepage = "https://github.com/AlienTekOrigin/Pyroclast";
    changelog = "https://github.com/AlienTekOrigin/Pyroclast/blob/v${finalAttrs.version}/CHANGELOG.md";
    license = {
      fullName = "Pyroclast noncommercial license";
      url = "https://github.com/AlienTekOrigin/Pyroclast/blob/v${finalAttrs.version}/LICENSE";
      free = false;
      redistributable = true;
    };
    platforms = [ "x86_64-linux" ];
    mainProgram = "pyroclast";
  };
})

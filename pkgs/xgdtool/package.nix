{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchurl,
  cmake,
  ninja,
  git,
  pkg-config,
  nix-update-script,
  openssl,
  curl,
  lz4,
  zstd,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "xgdtool";
  version = "1.4.4";

  src = fetchFromGitHub {
    owner = "Ashnar2602";
    repo = "XGDTool";
    tag = "v${finalAttrs.version}";
    fetchSubmodules = true;
    hash = "sha256-Q6ymG1/8dAHyBCVds+2zm9/7OYrRQFuAzhjdTDnYrN4=";
  };

  nativeBuildInputs = [
    cmake
    ninja
    git
    pkg-config
  ];

  buildInputs = [
    openssl
    curl
    lz4
    zstd
  ];

  # The UNIX build path downloads these two single headers at configure time,
  # which the sandbox forbids; pre-seed them into external/ where CMake looks.
  jsonH = fetchurl {
    url = "https://github.com/nlohmann/json/releases/download/v3.11.2/json.hpp";
    hash = "sha256-Zl+hS4rzg3lmlJ6OsAUtWD4qwQXTQ4urqZUXhVEs+SE=";
  };
  cliH = fetchurl {
    url = "https://github.com/CLIUtils/CLI11/releases/download/v2.4.2/CLI11.hpp";
    hash = "sha256-OTUoPkydtwie0wRHbbqygFyTEcQbElpV6S2kZZ3w1mA=";
  };

  patchPhase = ''
    runHook prePatch
    mkdir -p external/nlohmann external/CLI
    cp ${finalAttrs.jsonH} external/nlohmann/json.hpp
    cp ${finalAttrs.cliH} external/CLI/CLI.hpp
    runHook postPatch
  '';

  cmakeFlags = [
    (lib.cmakeBool "ENABLE_GUI" false)
  ];

  installPhase = ''
    runHook preInstall
    install -Dm755 "$(find . -type f -name XGDTool -perm -u+x | head -1)" $out/bin/XGDTool
    runHook postInstall
  '';

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Convert Xbox and Xbox 360 disc images between ISO, XISO, GOD, CCI and other formats";
    homepage = "https://github.com/Ashnar2602/XGDTool";
    license = lib.licenses.gpl3Only;
    mainProgram = "XGDTool";
    platforms = [ "x86_64-linux" ];
  };
})

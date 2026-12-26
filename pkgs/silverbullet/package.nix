{
  lib,
  fetchFromGitHub,
  buildNpmPackage,
  rustPlatform,
  replaceVars,
  versionCheckHook,
  nix-update-script,
}:

rustPlatform.buildRustPackage (finalAttrs: {
  pname = "silverbullet";
  version = "3.0.1";

  src = fetchFromGitHub {
    owner = "silverbulletmd";
    repo = "silverbullet";
    rev = finalAttrs.version;
    hash = "sha256-G4jyojhfiojfhxUdfjIqQtO6VsBHOv+IDSfSrS57h2w=";
  };

  cargoHash = "sha256-gHQ6H0JFbryijqGSC3X0yMlSECPbbY6qQBFFpK7KXPk=";

  cargoBuildFlags = [
    "-p"
    "silverbullet"
    "-p"
    "sb"
  ];
  cargoTestFlags = finalAttrs.cargoBuildFlags;

  # Upstream's integration tests need SilverBullet Desktop and a booting server
  # (sb: desktop_folder_space_reload..., silverbullet: migration_boot), which
  # the build sandbox cannot provide. The install check below still runs.
  doCheck = false;

  frontend = buildNpmPackage {
    pname = "silverbullet-frontend";
    inherit (finalAttrs) version src;

    npmDepsHash = "sha256-i/aMciCXgSTYEzKwz4iGQ4Y0SjINFuiFvqldm19tUik=";

    # The build asks git for its version, which the source archive cannot answer.
    patches = [
      (replaceVars ./patches/override-version.patch { inherit (finalAttrs) version; })
    ];

    installPhase = ''
      runHook preInstall

      mkdir -p $out
      cp -r client_bundle version.json $out/

      runHook postInstall
    '';
  };

  preBuild = ''
    cp -r ${finalAttrs.frontend}/client_bundle .
    cp ${finalAttrs.frontend}/version.json .
  '';

  nativeInstallCheckInputs = [ versionCheckHook ];
  versionCheckProgramArg = "version";
  doInstallCheck = true;

  # nix-update also refreshes cargoHash; the frontend's npmDepsHash needs the
  # subpackage.
  passthru.updateScript = nix-update-script {
    extraArgs = [
      "--flake"
      "--subpackage"
      "frontend"
    ];
  };

  meta = {
    changelog = "https://github.com/silverbulletmd/silverbullet/blob/${finalAttrs.version}/docs/CHANGELOG.md";
    description = "Open-source, self-hosted, offline-capable Personal Knowledge Management (PKM) web application";
    homepage = "https://silverbullet.md";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [
      aorith
      CnTeng
    ];
    mainProgram = "silverbullet";
  };
})

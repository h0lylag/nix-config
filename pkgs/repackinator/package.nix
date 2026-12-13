{
  lib,
  fetchFromGitHub,
  buildDotnetModule,
  dotnetCorePackages,
}:
buildDotnetModule (finalAttrs: {
  pname = "repackinator";
  version = "2.0.5";

  src = fetchFromGitHub {
    owner = "Team-Resurgent";
    repo = "Repackinator";
    tag = "V${finalAttrs.version}";
    hash = "sha256-i7lhgMbX5Mab0os9rVlxyuydgTNJB4gbyhf0FPqprfA=";
  };

  projectFile = [
    "Repackinator/Repackinator.UI.csproj"
    "Repackinator.Shell/Repackinator.Shell.csproj"
  ];

  nugetDeps = ./deps.json;

  # Upstream keeps config.json and RepackList.json next to the executable, which
  # is read-only in the store; send writable state to the user's data directory.
  patches = [ ./patches/linux-user-data-path.patch ];

  dotnet-sdk = dotnetCorePackages.sdk_8_0;
  dotnet-runtime = dotnetCorePackages.runtime_8_0;

  executables = [
    "repackinator.ui"
    "repackinator.shell"
  ];

  postInstall = ''
    install -Dm644 Linux/share/applications/repackinator.desktop $out/share/applications/repackinator.desktop
    sed -i 's/^Exec=repackinator$/Exec=repackinator.ui/' $out/share/applications/repackinator.desktop
    install -Dm644 Linux/share/icons/hicolor/48x48/apps/repackinator.png $out/share/icons/hicolor/48x48/apps/repackinator.png
    install -Dm644 Linux/share/icons/hicolor/256x256/apps/repackinator.png $out/share/icons/hicolor/256x256/apps/repackinator.png
  '';

  meta = {
    description = "ISO manager for creating repacked, trimmed and CCI images for the original Xbox";
    homepage = "https://github.com/Team-Resurgent/Repackinator";
    license = lib.licenses.gpl3Only;
    mainProgram = "repackinator.ui";
    platforms = [ "x86_64-linux" ];
  };
})

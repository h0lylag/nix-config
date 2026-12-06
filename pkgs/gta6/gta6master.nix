# The gta6master trainer (MIT, open source): a Windows loader that injects
# gta6master.dll into the runner process that owns the game window, plus the
# Lua examples and the CLI. Every runner shares this one pin; it is ours, not
# one the runners' setup scripts list, so bumping it is one edit.
#
# The loader names its target by process image name (QueryFullProcessImageNameW
# and a Toolhelp pass): both gta6master.exe and gta6master-cli.exe look for a
# runner called victory.exe, and the CLI says "PID is not a VIctory runner"
# for anything else. A runner whose binary is named otherwise has to run under
# that name for the trainer to reach it.
{
  lib,
  stdenvNoCC,
  fetchurl,
  unzip,
  pname,
  version,
}:

let
  gta6master = fetchurl {
    url = "https://github.com/oakboat/gta6master/releases/download/2026-11-30/gta6master-2026-11-30-x64.zip";
    hash = "sha256-CQ21up5uJ+qYQj0aF2j0YLkeW7MCzVAi0sY38pldQjg=";
  };
in
# Unzipped once, at the pin. A runner copies it to its own state dir, where
# the trainer may write logs and settings.
stdenvNoCC.mkDerivation {
  pname = "${pname}-gta6master";
  inherit version;
  dontUnpack = true;
  nativeBuildInputs = [ unzip ];
  # The zip's Chinese quick-start is named in an 8-bit codepage; skip the
  # mojibake, keep the code, examples and licenses.
  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cd $out
    unzip -q ${gta6master} 'gta6master.exe' 'gta6master-cli.exe' 'gta6master.dll' 'examples/*' 'README.md' 'LICENSE*'
    test -f gta6master.exe -a -f gta6master-cli.exe -a -f gta6master.dll
    runHook postInstall
  '';
  passthru = {
    inherit gta6master;
    # The image name the loader will accept as a runner.
    runner-exe = "victory.exe";
    # The CLI resolves the game window itself: its attach PID is optional, and
    # with none it injects into the one visible runner window ("Attached to
    # PID ... Focus the game and press Insert"), so a runner's trainer command
    # needs no PID of its own. Its usage line, kept here so the runners quote
    # the same thing.
    usage = "trainer: [attach [PID] | detach PID | list | gui]";
  };
  meta.license = lib.licenses.mit;
}

{
  lib,
  fetchFromGitHub,
  callPackage,
  writeShellApplication,
  makeDesktopItem,
  symlinkJoin,
  coreutils,
  # findmnt in the mount guard.
  util-linux,
}:

let
  pname = "gta6";
  version = "0-unstable-2026-12-03";

  # Where the game, saves and per-runner state live: relic's 970 EVO data disk,
  # so the ~240 GiB install does not fill the boot drive. GTA6_DIR overrides it.
  mount-point = "/mnt/nvme-970";
  state-dir = "${mount-point}/Games/gta6";

  victory-xmem =
    name: rev: hash:
    callPackage ./victory {
      pname = name;
      inherit version;
      src = fetchFromGitHub {
        owner = "lobomfz";
        repo = "VIctory-xmem";
        inherit rev hash;
      };
    };

  # Each runner is a program taking setup|shaders|warm|play [VAR=value...],
  # with GTA6_STATE (its own folder), GTA6_GAME and GTA6_SAVES (shared by
  # all runners) set. Add one here, under the name gta6 use takes.
  runners = {
    victory-xmem =
      victory-xmem "victory-xmem" "dc9b7b57794b5fc74e18cece2430799f9e85f04c"
        "sha256-FuOopm4vgAV0YPRuQbce1jOJpNNq5MG07yj9Ehd5kAg=";
    victory-xmem-head =
      victory-xmem "victory-xmem-head" "0fd7614bf0b5507e4d0dfb98b73cf8036b3ff641"
        "sha256-jrCehWtBsjhD0uItP9E++BmXV7VZ6CGnv4KvtVWTwiU=";
  };
  default-runner = "victory-xmem";

  runner-cases = lib.concatStrings (
    lib.mapAttrsToList (name: runner: ''
      ${name}) echo ${lib.getExe runner} ;;
    '') runners
  );
  runner-list = lib.concatStrings (
    lib.mapAttrsToList (name: runner: ''
      ${name}	${runner.description}
    '') runners
  );

  launcher = writeShellApplication {
    name = pname;
    runtimeInputs = [
      coreutils
      util-linux
    ];
    text = ''
      dir="''${GTA6_DIR:-${state-dir}}"
      chosen="$dir/current-runner"

      # The default state dir is on a separate disk. Refuse to build a state
      # tree on the boot drive when that disk is not mounted. Probe the mount
      # point, not $dir: the first run creates $dir, and findmnt only resolves
      # paths that exist.
      if [[ "$dir" == "${state-dir}" && "$(findmnt -T "${mount-point}" -no TARGET)" != "${mount-point}" ]]; then
        printf '%s is not mounted: mount %s or set GTA6_DIR\n' "${mount-point}" "${mount-point}" >&2
        exit 3
      fi

      exe_of() {
        case "$1" in
          ${runner-cases}
          *) return 1 ;;
        esac
      }

      current() {
        if [[ -n "''${GTA6_RUNNER:-}" ]]; then
          echo "$GTA6_RUNNER"
        elif [[ -f "$chosen" ]]; then
          cat "$chosen"
        else
          echo ${default-runner}
        fi
      }

      show_help() {
        cat <<EOF
      Usage: gta6 <command> [VAR=value...]

        setup     Prepare the current runner (first run, and after it changes).
        shaders   Prepare the game's shaders (no window while it runs).
        warm      Prepare pipelines.
        play      Start the game.
        runners   List the runners; * marks the current one.
        use NAME  Make NAME the current runner (GTA6_RUNNER overrides it).

      State lives in $dir (GTA6_DIR overrides): the game in game/, the
      saves every runner shares in saves/, each runner's own files in
      runners/<name>/.
      EOF
      }

      case "''${1:-}" in
        setup | shaders | warm | play)
          name=$(current)
          exe=$(exe_of "$name") || { printf 'No runner %s: see gta6 runners\n' "$name" >&2; exit 2; }
          export GTA6_STATE="$dir/runners/$name" GTA6_GAME="$dir/game" GTA6_SAVES="$dir/saves"
          mkdir -p "$GTA6_STATE" "$GTA6_SAVES"
          exec "$exe" "$@"
          ;;
        runners)
          name=$(current)
          while IFS=$'\t' read -r n desc; do
            [[ -n "$n" ]] || continue
            printf '%s %-16s %s\n' "$([[ $n == "$name" ]] && echo '*' || echo ' ')" "$n" "$desc"
          done <<'EOF'
      ${runner-list}EOF
          ;;
        use)
          if [[ -z "''${2:-}" ]] || ! exe_of "$2" >/dev/null; then
            printf 'No runner %s: see gta6 runners\n' "''${2:-}" >&2
            exit 2
          fi
          mkdir -p "$dir"
          echo "$2" >"$chosen"
          printf 'gta6 now uses %s; run gta6 setup if it is new\n' "$2"
          ;;
        help | -h | --help | "")
          show_help
          ;;
        *)
          printf 'Unknown command: %s\n\n' "$1" >&2
          show_help >&2
          exit 2
          ;;
      esac
    '';
  };

  desktopItem = makeDesktopItem {
    name = pname;
    desktopName = "Grand Theft Auto VI";
    genericName = "Xbox Series recompile";
    exec = "${lib.getExe launcher} play";
    categories = [ "Game" ];
  };
in
symlinkJoin {
  inherit pname version;
  paths = [
    launcher
    desktopItem
  ];

  passthru = { inherit runners; };

  meta = {
    description = "Launcher for Xbox Series recompile runners of Grand Theft Auto VI";
    homepage = "https://github.com/lobomfz/VIctory-xmem";
    license = lib.licenses.gpl3Only;
    sourceProvenance = with lib.sourceTypes; [
      fromSource
      binaryNativeCode
    ];
    platforms = [ "x86_64-linux" ];
    mainProgram = pname;
  };
}

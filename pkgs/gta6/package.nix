{
  lib,
  fetchFromGitHub,
  fetchFromRadicle,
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
  version = "0-unstable-2026-12-05";

  # Where the game, saves and per-runner state live: relic's 970 EVO data disk,
  # so the ~240 GiB install does not fill the boot drive. GTA6_DIR overrides it.
  mount-point = "/mnt/nvme-970";
  state-dir = "${mount-point}/Games/gta6";

  # The vkd3d-proton commit both runners build, handed to each recipe: they pin
  # the same upstream commit but patch it differently (../vkd3d.nix), and each
  # guards the pin in its own prose -- larp's README-LINUX.md, VIctory's
  # setup.sh -- which is why the value lives where the call is, not inside the
  # builder. If one runner ever needs another commit, give it its own pin here;
  # do not copy these two lines into a runner.
  vkd3d-rev = "71cae091b06571e51446cf2a937f0b04c237c04d";
  # fetchSubmodules source hash, so the dxil-spirv submodule commit is pinned too.
  vkd3d-src-hash = "sha256-4EHYkhyZwrAJ52btQB//UtRTl5oNnnCpD+sNpAMMz44=";

  xmem =
    name: rev: hash:
    callPackage ./xmem {
      pname = name;
      inherit version vkd3d-rev vkd3d-src-hash;
      src = fetchFromGitHub {
        owner = "lobomfz";
        repo = "VIctory-xmem";
        inherit rev hash;
      };
    };

  larp =
    name: rev: hash:
    callPackage ./larp {
      pname = name;
      inherit version vkd3d-rev vkd3d-src-hash;
      src = fetchFromRadicle {
        seed = "iris.radicle.network";
        repo = "rad:z2tadPKSM3uTodtWFW6Fxwco7aksS";
        inherit rev hash;
      };
    };

  # Each runner is a program taking setup|shaders|warm|play [VAR=value...],
  # with GTA6_STATE (its own folder), GTA6_GAME and GTA6_SAVES (shared by
  # all runners) set. Add one here, under the name gta6 use takes.
  runners = {
    xmem =
      xmem "xmem" "8c4e6633098326b94873f86140974306824b0cce"
        "sha256-pP1l/rm+0vpmGh65SLzYxfsq0XWkuaUqgjERRSs7iBU=";
    # The rdna2-3 branch: RDNA 2/3 tuning (relic's 7900 XTX is RDNA 3), with a
    # larger Mesa winsys patch and a pinned RADV pipeline-cache key, so
    # winsys-only Mesa changes keep the runner's warm pipelines. Same DLL and
    # Mesa/vkd3d/wine pins as main, so only the rev, hash and build id differ.
    xmem-rdna = callPackage ./xmem {
      pname = "xmem-rdna";
      inherit version vkd3d-rev vkd3d-src-hash;
      radvBuildId = "94a2da49204f9423889fc7107d8d604091e2688e";
      src = fetchFromGitHub {
        owner = "lobomfz";
        repo = "VIctory-xmem";
        rev = "6a8696d3c83568418fb4e55ccf8a786b8939979f";
        hash = "sha256-5JjgAuFL9IkyrlDwrd7Qen8/X19+maez9/bujkSUVmU=";
      };
    };
    # The larp fork of VIctory, hosted on radicle: Linux/RADV/DualSense fixes
    # merged natively, and it ships its own Linux build and launch scripts,
    # so this runner only supplies what those scripts ask for. Its vkd3d-proton
    # pin is the commit its README names, patched with larp's own wave32 +
    # typed-UAV patches, and ../vkd3d.nix builds that pair instead of the DLLs
    # the tree commits; no patched Mesa. Pinned to the main branch tip.
    larp =
      larp "larp" "fba8ccc037482a27d754bd89d7a5ca3d9ff3a978"
        "sha256-k/rQDkX9yctUknORIrQ6gVO1EfIEcu8DQjT45Vytb7Q=";
  };
  default-runner = "xmem";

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
        trainer   Attach the gta6master trainer to the running game (the
                  CLI finds its window; press Insert in game for the menu).
                  Subcommands: gui (the loader window), list, attach PID,
                  detach PID.
        runners   List the runners; * marks the current one.
        use NAME  Make NAME the current runner (GTA6_RUNNER overrides it).

      State lives in $dir (GTA6_DIR overrides): the game in game/, the
      saves every runner shares in saves/, each runner's own files in
      runners/<name>/.
      EOF
      }

      case "''${1:-}" in
        setup | shaders | warm | play | trainer)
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

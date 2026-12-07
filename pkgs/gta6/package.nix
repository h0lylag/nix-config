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
  version = "0-unstable-2026-12-07";

  # relic's 970 EVO data disk, so the ~240 GiB install stays off the boot
  # drive. GTA6_DIR overrides it.
  mount-point = "/mnt/nvme-970";
  state-dir = "${mount-point}/Games/gta6";

  # Two forks of the one compatibility layer, built from source for
  # x86_64-pc-windows-msvc inside the sandbox and run under wine.
  runner =
    {
      name,
      description,
      src,
      cargoHash,
      patches ? [ ],
    }:
    callPackage ./runtime/runner.nix {
      inherit name description;
      larp = callPackage ./build/larp.nix {
        pname = name;
        inherit
          version
          src
          cargoHash
          patches
          ;
      };
    };

  runners = {
    # AMD-tuned fork. No Linux scripts of its own: it runs on the same wine
    # recipe as larp.
    larp-amd = runner {
      name = "larp-amd";
      description = "iceboerg00/larp-amd, the AMD fork";
      src = fetchFromGitHub {
        owner = "iceboerg00";
        repo = "larp-amd";
        rev = "52b27468d8b3126c0d89d449e978b2af69a61d94";
        hash = "sha256-H54eK5114QHQbi4t9Odv/NuaGzMfHN2u/E5SgDGSkTA=";
      };
      cargoHash = "sha256-LNc7nlwogqslZaxYwbTsH+fyj5cYXCL2E8plkmIh/VQ=";
    };
    # larpcity's Linux/Proton release branch (release/linux-v1.2.3).
    larp-larpcity = runner {
      name = "larp-larpcity";
      description = "larpcity/larp, the Linux release branch";
      src = fetchFromGitHub {
        owner = "larpcity";
        repo = "larp";
        rev = "2de66e0884542fd261ccc8bc72b45b8fe4588d33";
        hash = "sha256-9aLJNDJ23gk2DVWeS/xHKWSYxLZaxaHHQA998ZnJxVk=";
      };
      cargoHash = "sha256-xl6jmXz3wlUoAWMCD4N46ARImrOtrnrRDdz4No/WUgo=";
    };
    # mythical-larp, hosted on radicle: the fork the earlier recipe tracked.
    larp-myth = runner {
      name = "larp-myth";
      description = "mythical-larp, a fork of cnf's larp";
      src = fetchFromRadicle {
        seed = "iris.radicle.network";
        repo = "rad:z2tadPKSM3uTodtWFW6Fxwco7aksS";
        rev = "d32e38fc4046ddccf0fc43196f1c7f43db8517b3";
        hash = "sha256-4R5BaaZp0ahwuIO0PLtxpme9e25AtyhcyxKfgA7atgg=";
      };
      cargoHash = "sha256-n/zzUzLYkoUSv0376/mK40U5E0KUIOM6DNelvY1k+oY=";
      patches = [
        ./patches/larp-myth-display-mode.patch
        ./patches/larp-myth-bt-audio.patch
      ];
    };
  };
  default-runner = "larp-amd";

  runner-cases = lib.concatStrings (
    lib.mapAttrsToList (name: r: ''
      ${name}) echo ${lib.getExe r} ;;
    '') runners
  );
  runner-list = lib.concatStrings (
    lib.mapAttrsToList (name: r: ''
      ${name}	${r.description}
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

      # Refuse to build state on the boot drive when the data disk is absent.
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

        setup     Prepare the current runner's wine prefix (first run, after updates).
        play      Start the game. VAR=value arguments are set for the run.
        wine ...  Run wine in the current runner's prefix.
        runners   List the runners; * marks the current one.
        use NAME  Make NAME the current runner (GTA6_RUNNER overrides it).

      State lives in $dir (GTA6_DIR overrides): the game in game/, saves in
      saves/ and storage/ (shared by all runners), each runner in runners/<name>/.
      EOF
      }

      case "''${1:-}" in
        setup | play | wine)
          name=$(current)
          exe=$(exe_of "$name") || { printf 'No runner %s: see gta6 runners\n' "$name" >&2; exit 2; }
          export GTA6_STATE="$dir/runners/$name" GTA6_GAME="$dir/game" GTA6_SAVES="$dir/saves" GTA6_STORAGE="$dir/storage"
          mkdir -p "$GTA6_STATE"
          exec "$exe" "$@"
          ;;
        runners)
          name=$(current)
          while IFS=$'\t' read -r n desc; do
            [[ -n "$n" ]] || continue
            printf '%s %-10s %s\n' "$([[ $n == "$name" ]] && echo '*' || echo ' ')" "$n" "$desc"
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
    genericName = "Xbox Series compatibility layer";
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
    description = "Launcher for the larp forks that run Grand Theft Auto VI under wine";
    homepage = "https://github.com/larpcity/larp";
    license = lib.licenses.gpl3Plus;
    sourceProvenance = with lib.sourceTypes; [
      fromSource
      binaryNativeCode
    ];
    platforms = [ "x86_64-linux" ];
    mainProgram = pname;
  };
}

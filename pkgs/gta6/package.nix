{
  lib,
  callPackage,
  fetchFromRadicle,
  writeShellApplication,
  makeDesktopItem,
  symlinkJoin,
  coreutils,
  # findmnt in the mount guard.
  util-linux,
}:

let
  pname = "gta6";
  version = "0-unstable-2026-12-18";

  # relic's 970 EVO data disk, so the ~240 GiB install stays off the boot
  # drive. GTA6_DIR overrides it.
  mount-point = "/mnt/nvme-970";
  state-dir = "${mount-point}/Games/gta6";

  runners = {
    # PengVIn, the AMD-focused native Linux layer. Pinned at the main tip: its
    # own installer tracks signed stable/unstable channels through a local
    # Radicle node, which Nix cannot follow, so bumps are deliberate.
    pengvin = callPackage ./runtime/pengvin.nix {
      description = "PengVIn stable: mod loader with Kerosene, Cheat Menu, Villain Wear";
      pengvin = callPackage ./build/pengvin.nix {
        version = "0.3.0";
        src = fetchFromRadicle {
          seed = "iris.radicle.network";
          repo = "rad:z2K8fticzSEZb5PF9YDFk2GHY3V3b";
          rev = "bf8b867d61cf02a8379d2eae67941a0b53b10f5e";
          hash = "sha256-maXs5cQdZXQNJcaX6itrvJkVzh7WykXi1qflT6v/Dz8=";
        };
        cargoHash = "sha256-uubSKX+hFQ3NqdDHeUc1v9jNzfJHCbW6IFmzoUn/3Gw=";
      };
    };
    # The unstable channel, ahead of stable on engine fixes.
    pengvin-unstable = callPackage ./runtime/pengvin.nix {
      description = "PengVIn unstable: mod loader with Kerosene, Cheat Menu, Villain Wear";
      pengvin = callPackage ./build/pengvin.nix {
        version = "0.3.0-unstable-2026-12-18";
        src = fetchFromRadicle {
          seed = "iris.radicle.network";
          repo = "rad:z2K8fticzSEZb5PF9YDFk2GHY3V3b";
          rev = "0d45d77f6ebfb53b64775b1286a5e1f7c1e013d7";
          hash = "sha256-V0Xdw+qoBsgy33XMAL9HxfC47ITPjc/82aS8CZMpFhk=";
        };
        cargoHash = "sha256-NctZJ0TJx3gddtaNlcITbEmt1WpYkjpre0IugIM7GEk=";
      };
    };
  };

  default-runner = "pengvin-unstable";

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

        setup     Prepare the current runner (first run, after updates).
        play      Start the game. VAR=value arguments are set for the run.
        runners   List the runners; * marks the current one.
        use NAME  Make NAME the current runner (GTA6_RUNNER overrides it).

      State lives in $dir (GTA6_DIR overrides): the game in game/, saves in
      saves/ and storage/ (shared by all runners), each runner in runners/<name>/.
      EOF
      }

      case "''${1:-}" in
        setup | play)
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
    genericName = "Native Linux compatibility layer";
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
    description = "Launcher for PengVIn, the native Linux layer for Grand Theft Auto VI";
    homepage = "https://radicle.xyz/#/rad:z2K8fticzSEZb5PF9YDFk2GHY3V3b";
    license = lib.licenses.gpl3Plus;
    sourceProvenance = with lib.sourceTypes; [
      fromSource
      binaryNativeCode
    ];
    platforms = [ "x86_64-linux" ];
    mainProgram = pname;
  };
}

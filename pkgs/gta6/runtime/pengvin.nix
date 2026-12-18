{
  lib,
  writeShellApplication,
  coreutils,
  gnused,
  vulkan-loader,
  wayland,
  libx11,
  libxscrnsaver,
  libxcb,
  libpulseaudio,
  alsa-lib,
  dbus,
  stdenv,
  callPackage,
  # One line for `gta6 runners`.
  description ? "PengVIn, the native Linux layer",
  # The built native engine; the recipe only execs it.
  pengvin,
}:

let
  radv = callPackage ../build/pengvin-mesa.nix { inherit pengvin; };
  # Builds that carry the native mod loader ship their mods; older ones keep
  # the command-file menu behind dev.mod_menu.
  hasMods = pengvin.mods != [ ];
in

writeShellApplication {
  name = "gta6-pengvin";
  runtimeInputs = [
    coreutils
    gnused
    pengvin
  ];

  passthru = {
    inherit pengvin radv;
    inherit description;
  };

  text = ''
    # Taken from the launcher: GTA6_STATE (this runner's folder) and GTA6_GAME.
    data="$GTA6_STATE/data"
    conf="$GTA6_STATE/config"
    cache="$GTA6_STATE/cache"
    logs="$GTA6_STATE/logs"

    # PengVIn keeps its builds, settings and cache under the XDG dirs; point
    # them into this runner's folder so everything stays on the data disk.
    export XDG_DATA_HOME="$data"
    export XDG_CONFIG_HOME="$conf"

    # The engine dlopens these by soname; /run/opengl-driver/lib carries the
    # Vulkan driver's own libraries.
    export LD_LIBRARY_PATH="${
      lib.makeLibraryPath (
        [
          vulkan-loader
          wayland
          libx11
          libxscrnsaver
          libxcb
          libpulseaudio
          alsa-lib
          dbus
        ]
        ++ lib.optional hasMods stdenv.cc.cc.lib
      )
    }:/run/opengl-driver/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

    # PengVIn keeps a title's files under saves/<TitleId>/{saves,storage}; link
    # both to the folders every runner shares. A runner's own copy moves over
    # only while the shared one is empty. Empty skeleton dirs count as nothing.
    link_shared() {
      local title="$data/PengVIn/saves/7952987A" kind own shared
      mkdir -p "$title" "$GTA6_SAVES" "$GTA6_STORAGE"
      for kind in saves storage; do
        own="$title/$kind"
        if [[ $kind == saves ]]; then shared="$GTA6_SAVES"; else shared="$GTA6_STORAGE"; fi
        if [[ -d "$own" && ! -L "$own" ]]; then
          if [[ -n "$(find "$own" -type f -print -quit)" ]]; then
            if [[ -n "$(find "$shared" -type f -print -quit)" ]]; then
              printf '%s and %s both hold data: keep one\n' "$own" "$shared" >&2
              exit 1
            fi
            cp -a "$own/." "$shared/"
          fi
          rm -rf "$own"
        fi
        ln -sfn "$shared" "$own"
      done
    }

    ${lib.optionalString hasMods ''
      # The folder PengVIn loads mods from: loose Kerosene.so, packaged mods and
      # Kerosene's data under .pengvin/data. Libraries are copied, since the
      # loader rejects links out of the folder; state.toml is seeded once and
      # belongs to the Mods tab after that.
      stage_mods() {
        local mods="$data/PengVIn/mods" share=${pengvin}/share/pengvin/mods m lib
        mkdir -p "$mods/.pengvin/data/Kerosene"
        install -m644 ${pengvin}/lib/libkerosene.so "$mods/Kerosene.so"
        cp -rn "$share/Kerosene-data/." "$mods/.pengvin/data/Kerosene/"
        chmod -R u+w "$mods/.pengvin/data/Kerosene"
        for m in cheat-menu villain-wear; do
          lib="lib''${m//-/_}.so"
          mkdir -p "$mods/$m"
          install -m644 "$share/$m/mod.toml" "$mods/$m/mod.toml"
          install -m644 "${pengvin}/lib/$lib" "$mods/$m/$lib"
        done
        if [[ ! -e "$mods/.pengvin/state.toml" ]]; then
          printf '[enabled]\nKerosene = true\ncheat-menu = true\nvillain-wear = false\n' > "$mods/.pengvin/state.toml"
        fi
      }
    ''}

    setup() {
      mkdir -p "$data/PengVIn/deps" "$conf" "$cache" "$logs"
      # The patched RADV the engine expects from `pengvin setup`.
      if [[ ! -e "$data/PengVIn/deps/mesa-inst" || -L "$data/PengVIn/deps/mesa-inst" ]]; then
        ln -sfn ${radv} "$data/PengVIn/deps/mesa-inst"
      fi
      link_shared
    }

    play() {
      local game
      for game in "$GTA6_GAME" "$GTA6_GAME/game"; do
        [[ -f "$game/game_scarlett_master.exe" ]] && break
      done
      if [[ ! -f "$game/game_scarlett_master.exe" ]]; then
        printf 'No game_scarlett_master.exe in %s\n' "$GTA6_GAME" >&2
        exit 2
      fi
      setup
      export AMD_VULKAN_ICD="''${AMD_VULKAN_ICD:-RADV}"
      export MESA_SHADER_CACHE_DIR="''${MESA_SHADER_CACHE_DIR:-$cache/mesa}"
      mkdir -p "$MESA_SHADER_CACHE_DIR"
      # --game names the dump; further arguments go to pengvin run.
      local extra=()
      ${
        if hasMods then
          ''
            stage_mods
            extra=(--set "title.mods=$data/PengVIn/mods")
          ''
        else
          ''
            # F11 opens the in-game spawn and weather menu only with a mod-menu
            # folder set; PENGVIN_MOD_MENU=0 leaves it off.
            if [[ "''${PENGVIN_MOD_MENU:-1}" != 0 ]]; then
              mkdir -p "$data/mod-menu"
              extra=(--set "dev.mod_menu=$data/mod-menu")
            fi
          ''
      }
      pengvin run --game "$game" "''${extra[@]}" "$@" 2>&1 | tee "$logs/play.log"
    }

    cmd="''${1:-}"
    [[ $# -gt 0 ]] && shift
    # VAR=value arguments are environment for this run; the rest go to pengvin.
    args=()
    for a in "$@"; do
      if [[ "$a" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then declare -x "$a"; else args+=("$a"); fi
    done

    case "$cmd" in
      setup) setup ;;
      play) play "''${args[@]}" ;;
      *)
        printf 'gta6-pengvin: unknown command %s (setup, play)\n' "$cmd" >&2
        exit 2
        ;;
    esac
  '';

  meta = {
    description = "Runner recipe for the native PengVIn build";
    license = lib.licenses.gpl3Plus;
    platforms = [ "x86_64-linux" ];
  };
}

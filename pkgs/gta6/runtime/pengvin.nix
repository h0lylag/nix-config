{
  lib,
  writeShellApplication,
  coreutils,
  gnused,
  gnugrep,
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
in

writeShellApplication {
  name = "gta6-pengvin";
  runtimeInputs = [
    coreutils
    gnused
    gnugrep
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
    state="$GTA6_STATE/state"
    logs="$GTA6_STATE/logs"

    # PengVIn keeps its builds, settings, cache, run logs and playtime under the
    # XDG dirs; point them into this runner's folder so everything stays on the
    # data disk.
    export XDG_DATA_HOME="$data"
    export XDG_CONFIG_HOME="$conf"
    export XDG_CACHE_HOME="$cache"
    export XDG_STATE_HOME="$state"

    # The engine dlopens these by soname; /run/opengl-driver/lib carries the
    # Vulkan driver's own libraries.
    export LD_LIBRARY_PATH="${
      lib.makeLibraryPath [
        vulkan-loader
        wayland
        libx11
        libxscrnsaver
        libxcb
        libpulseaudio
        alsa-lib
        dbus
        stdenv.cc.cc.lib
      ]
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

    # The folder PengVIn loads mods from, laid out as upstream's bundled builds
    # do it (apps/pengvin/src/install/kerosene.rs, mod_builds.rs). Kerosene is
    # switched by its name: the build goes over Kerosene.so or
    # Kerosene.so.disabled, whichever the Mods tab left, and is on when neither
    # exists. The files Kerosene ships overwrite their old copies; those it
    # writes itself are not among them. Libraries are copied, since the loader
    # rejects links out of the folder; state.toml is seeded once and belongs to
    # the Mods tab after that.
    stage_mods() {
      local mods="$data/PengVIn/mods" share=${pengvin}/share/pengvin/mods m lib kerosene
      mkdir -p "$mods/.pengvin/data/Kerosene"
      cp -r --no-preserve=mode "$share/Kerosene-data/." "$mods/.pengvin/data/Kerosene/"
      # Older recipes reinstalled Kerosene.so beside a switched-off copy; off wins.
      if [[ -e "$mods/Kerosene.so.disabled" ]]; then
        rm -f "$mods/Kerosene.so"
        kerosene="$mods/Kerosene.so.disabled"
      else
        kerosene="$mods/Kerosene.so"
      fi
      install -m644 ${pengvin}/lib/libkerosene.so "$kerosene"
      for m in ${lib.escapeShellArgs pengvin.mods}; do
        lib="lib''${m//-/_}.so"
        mkdir -p "$mods/$m"
        install -m644 "$share/$m/"* "$mods/$m/"
        install -m644 "${pengvin}/lib/$lib" "$mods/$m/$lib"
      done
      if [[ ! -e "$mods/.pengvin/state.toml" ]]; then
        printf '[enabled]\nKerosene = true\ncheat-menu = true\nvillain-wear = false\n' > "$mods/.pengvin/state.toml"
      elif ! grep -q '^"\?Kerosene"\? *=' "$mods/.pengvin/state.toml"; then
        # The loader treats a mod with no entry as off. Add Kerosene when the file
        # has no line for it, and leave an explicit false alone.
        sed -i '/^\[enabled\]/a Kerosene = true' "$mods/.pengvin/state.toml"
      fi
    }

    setup() {
      mkdir -p "$data/PengVIn/deps" "$conf" "$cache" "$state" "$logs"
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
      stage_mods
      pengvin run --game "$game" --set "title.mods=$data/PengVIn/mods" "$@" 2>&1 | tee "$logs/play.log"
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

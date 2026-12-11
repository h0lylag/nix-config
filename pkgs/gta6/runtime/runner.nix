{
  lib,
  writeShellApplication,
  coreutils,
  diffutils,
  findutils,
  gnused,
  procps,
  wineWow64Packages,
  callPackage,
  # The built larp tree and a one-line account of it for `gta6 runners`.
  name,
  larp,
  description,
  # Our ViceHook build, placed under Kerosene's menu by default.
  vicehook,
}:

let
  wine = wineWow64Packages.unstableFull;
  dlls = callPackage ./dlls.nix { };
  kerosene = callPackage ./kerosene.nix { };
  # The TitleId in the game dump's MicrosoftGame.config; larp keeps its saves
  # and storage under it.
  title-id = "7952987A";
in
writeShellApplication {
  name = "gta6-${name}";
  runtimeInputs = [
    coreutils
    diffutils
    findutils
    gnused
    procps
    wine
  ];
  passthru = {
    inherit
      larp
      dlls
      kerosene
      vicehook
      description
      ;
  };

  text = ''
    # Taken from the launcher: GTA6_STATE (this runner's folder), GTA6_GAME,
    # GTA6_SAVES and GTA6_STORAGE (both shared between runners).
    prefix="$GTA6_STATE/prefix"
    bin="$GTA6_STATE/bin"
    data="$GTA6_STATE/data"
    cache="$GTA6_STATE/cache"
    logs="$GTA6_STATE/logs"
    sys32="$prefix/drive_c/windows/system32"

    export WINEPREFIX="$prefix"
    export WINEDEBUG="''${WINEDEBUG:-fixme-all}"
    # The trees' own launcher sets this for every run.
    export GLIBC_TUNABLES="glibc.pthread.rseq=0"
    export WINEDLLOVERRIDES="d3d12=n,b;d3d12core=n,b;dxgi=n,b;d3d11=n,b;d3d10core=n,b;d3dcompiler_47=n,b;xinput1_4=n,b;mmdevapi=b;winemenubuilder.exe=d"

    # The runner's own patched vkd3d-proton when its tree ships one, else GE's.
    vkd3d=${dlls}/vkd3d
    patched_vkd3d=false
    if [[ -d ${larp}/share/larp/vkd3d-proton ]]; then
      vkd3d=${larp}/share/larp/vkd3d-proton
      patched_vkd3d=true
    fi

    # Whether the tree carries DualSense icon art and reads LARP_DUALSENSE_ICONS
    # (mythical-larp's prompt path). A tree that redraws PlayStation prompts
    # itself (freaky-larp) has neither, so its environment stays clean.
    dualsense_icons=false
    if [[ -d ${larp}/share/larp/dualsense-icons ]]; then
      dualsense_icons=true
    fi

    winpath() { printf 'Z:%s' "''${1//\//\\}"; }

    install_dll() {
      cmp -s "$1" "$2" || install -m644 "$1" "$2"
    }

    place_dlls() {
      install_dll "$vkd3d/d3d12.dll" "$sys32/d3d12.dll"
      install_dll "$vkd3d/d3d12core.dll" "$sys32/d3d12core.dll"
      local f
      for f in dxgi d3d11 d3d10core; do
        install_dll "${dlls}/dxvk/$f.dll" "$sys32/$f.dll"
      done
      install_dll ${dlls}/d3dcompiler_47.dll "$sys32/d3dcompiler_47.dll"
      install_dll ${dlls}/fsr/amdxcffx64.dll "$sys32/amdxcffx64.dll"
    }

    # larp.exe loads xinput1_4.dll from its bin folder; the loader starts
    # ViceHook from the mods folder beside bin, and Kerosene writes its
    # settings into mods/Kerosene, so the folder is a writable copy.
    # The default ViceHook is our build (build/vicehook.nix), which keeps the
    # overlay up while Xwayland reports it, or nothing, as the active window.
    # GTA6_VICEHOOK_UPSTREAM=1 places Kerosene's own build instead. The menu
    # itself and its data always come from Kerosene's zip.
    place_kerosene() {
      if [[ "''${GTA6_KEROSENE:-1}" == 0 ]]; then
        rm -f "$bin/xinput1_4.dll"
        return
      fi
      local vh=${vicehook}
      if [[ "''${GTA6_VICEHOOK_UPSTREAM:-}" == 1 ]]; then
        vh=${kerosene}
      fi
      local mods="$GTA6_STATE/mods"
      install_dll "$vh/bin/xinput1_4.dll" "$bin/xinput1_4.dll"
      mkdir -p "$mods"
      install_dll "$vh/mods/ViceHook.dll" "$mods/ViceHook.dll"
      install_dll ${kerosene}/mods/Kerosene.asi "$mods/Kerosene.asi"
      mkdir -p "$mods/Kerosene"
      cp -rf --no-preserve=mode ${kerosene}/mods/Kerosene/. "$mods/Kerosene/"
    }

    # Kerosene's zip carries SDL 3 for larp builds with no pad backend of their
    # own: larp.exe would load SDL3.dll at run time from its own folder (or
    # LARP_SDL_PATH). Both our trees read PlayStation pads themselves, and
    # freaky is explicit that an SDL3.dll beside larp.exe replaces its own HID
    # reader, which is what feeds the adaptive triggers and the light bar. So it
    # is off unless asked for.
    place_sdl3() {
      if [[ "''${GTA6_SDL3:-0}" != 1 ]]; then
        # Take back our own copy, so an older run that installed it does not keep
        # SDL as the pad source. A layer's own SDL3.dll is never touched.
        if cmp -s ${kerosene}/sdl3/SDL3.dll "$bin/SDL3.dll" 2>/dev/null; then
          rm -f "$bin/SDL3.dll"
        fi
        return
      fi
      if [[ -f ${kerosene}/sdl3/SDL3.dll && ! -f "$bin/SDL3.dll" ]]; then
        install_dll ${kerosene}/sdl3/SDL3.dll "$bin/SDL3.dll"
      fi
    }

    place_larp() {
      mkdir -p "$bin"
      install_dll ${larp}/bin/larp.exe "$bin/larp.exe"
      ln -sfn ${larp}/bin/shader-replace "$bin/shader-replace"
      ln -sfn ${dlls}/fsr "$bin/fsr"
      # The dump carries the Visual C++ runtime; larp.exe wants it beside it.
      local d
      for d in msvcp140 msvcp140_1 msvcp140_2 vcruntime140 vcruntime140_1 concrt140; do
        [[ -f "$bin/$d.dll" || ! -f "$GTA6_GAME/$d.dll" ]] || cp -n "$GTA6_GAME/$d.dll" "$bin/"
      done
    }

    # larp keeps what the title writes under <data>/<TitleId>/{saves,storage}.
    # Both are links to the folders every runner shares. A runner's own copy
    # moves there only while the shared one is empty.
    link_shared() {
      local cfg="$GTA6_GAME/MicrosoftGame.config" id kind own shared
      if [[ -f "$cfg" ]]; then
        id=$(sed -n 's:.*<TitleId>\(.*\)</TitleId>.*:\1:p' "$cfg" | head -1 | tr -dc '[:alnum:]')
        if [[ -n "$id" && "''${id^^}" != "${title-id}" ]]; then
          printf '%s names TitleId %s, this recipe links saves for %s\n' "$cfg" "$id" "${title-id}" >&2
          exit 1
        fi
      fi
      mkdir -p "$data/${title-id}" "$GTA6_SAVES" "$GTA6_STORAGE"
      for kind in saves storage; do
        own="$data/${title-id}/$kind"
        if [[ $kind == saves ]]; then shared="$GTA6_SAVES"; else shared="$GTA6_STORAGE"; fi
        if [[ -d "$own" && ! -L "$own" ]]; then
          if [[ -n "$(ls -A "$shared")" && -n "$(ls -A "$own")" ]]; then
            printf '%s and %s both hold data: keep one\n' "$own" "$shared" >&2
            exit 1
          fi
          cp -a "$own/." "$shared/"
          rm -rf "$own"
        fi
        ln -sfn "$shared" "$own"
      done
      if $dualsense_icons; then
        mkdir -p "$data/dualsense-icons"
        cp -rn --no-preserve=mode ${larp}/share/larp/dualsense-icons/. "$data/dualsense-icons/"
      fi
    }

    setup() {
      mkdir -p "$GTA6_STATE" "$cache" "$logs" "$data"
      if [[ ! -f "$prefix/system.reg" ]]; then
        wineboot --init
        wineserver --wait
      fi
      place_dlls
      place_larp
      place_sdl3
      place_kerosene
      link_shared
    }

    play() {
      local exe
      for exe in "$GTA6_GAME/game_scarlett_master.exe" "$GTA6_GAME/game/game_scarlett_master.exe"; do
        [[ -f "$exe" ]] && break
      done
      if [[ ! -f "$exe" ]]; then
        printf 'No game_scarlett_master.exe in %s\n' "$GTA6_GAME" >&2
        exit 2
      fi
      setup

      export LARP_CACHE_DIR LARP_DATA_DIR LARP_SHADER_REPLACE LARP_FSR_PATH
      LARP_CACHE_DIR="$(winpath "$cache")"
      LARP_DATA_DIR="$(winpath "$data")"
      LARP_SHADER_REPLACE="$(winpath "$bin/shader-replace")"
      LARP_FSR_PATH="$(winpath "$bin/fsr")"

      local cpus workers
      cpus=$(nproc)
      workers=$(( cpus * 2 / 3 ))
      (( workers < 4 )) && workers=4
      (( workers > 16 )) && workers=16
      # AMD's frame generation swap chain keeps the HUD out of the interpolation.
      export LARP_FSR_FG_PROXY="''${LARP_FSR_FG_PROXY:-1}"
      export LARP_DISPLAY_MODE="''${LARP_DISPLAY_MODE:-borderless}"
      if $dualsense_icons; then
        export LARP_DUALSENSE_ICONS="''${LARP_DUALSENSE_ICONS:-auto}"
      fi
      export LARP_DSTORAGE_WORKERS="''${LARP_DSTORAGE_WORKERS:-$workers}"
      export LARP_DSTORAGE_STAGING_MB="''${LARP_DSTORAGE_STAGING_MB:-128}"
      export LARP_DSTORAGE_CACHE_GB="''${LARP_DSTORAGE_CACHE_GB:-64}"
      export LARP_AMD_GLASS_PREPASS="''${LARP_AMD_GLASS_PREPASS:-1}"
      export AMD_VULKAN_ICD="''${AMD_VULKAN_ICD:-RADV}"
      export MESA_SHADER_CACHE_DIR="''${MESA_SHADER_CACHE_DIR:-$cache/mesa}"
      export MESA_SHADER_CACHE_MAX_SIZE="''${MESA_SHADER_CACHE_MAX_SIZE:-32G}"
      # The patched pair reads VKD3D_FORCE_WAVE32; no_descriptor_heap avoids a
      # black screen in-world on vkd3d-proton 3.2 + RADV (the tree's own launcher
      # sets both).
      vkd3d_config=
      if $patched_vkd3d; then
        export VKD3D_FORCE_WAVE32="''${VKD3D_FORCE_WAVE32:-1}"
        vkd3d_config=dxr11,no_descriptor_heap
      fi
      if [[ "''${LARP_PIPELINE_BLOBS:-1}" != 0 ]]; then
        vkd3d_config="''${vkd3d_config:+$vkd3d_config,}pipeline_library_app_cache"
      fi
      [[ -z "$vkd3d_config" ]] || export VKD3D_CONFIG="''${VKD3D_CONFIG:-$vkd3d_config}"

      mkdir -p "$MESA_SHADER_CACHE_DIR"
      # The title's own -skipToIIS goes to the menu past the intro. All three
      # runners pass title arguments after "--"; GTA6_INTRO=1 plays the intro.
      local title_args=(-skipToIIS)
      if [[ "''${GTA6_INTRO:-0}" == 1 ]]; then
        title_args=()
      else
        export LARP_SKIP_INTRO=1
      fi
      wine "$(winpath "$bin/larp.exe")" run "$(winpath "$exe")" --execute "$@" -- "''${title_args[@]}" 2>&1 | tee "$logs/play.log"
    }

    cmd="''${1:-}"
    [[ $# -gt 0 ]] && shift
    # VAR=value arguments are environment for this run; the rest go to larp.
    args=()
    for a in "$@"; do
      if [[ "$a" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then declare -x "$a"; else args+=("$a"); fi
    done

    case "$cmd" in
      setup) setup ;;
      play) play "''${args[@]}" ;;
      wine) wine "''${args[@]}" ;;
      *)
        printf 'gta6-${name}: unknown command %s (setup, play, wine)\n' "$cmd" >&2
        exit 2
        ;;
    esac
  '';

  meta = {
    inherit description;
    license = lib.licenses.gpl3Plus;
    platforms = [ "x86_64-linux" ];
    mainProgram = "gta6-${name}";
  };
}

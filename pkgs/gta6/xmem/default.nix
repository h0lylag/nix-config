{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  applyPatches,
  callPackage,
  writeShellApplication,
  unzip,
  xz,
  coreutils,
  gawk,
  gnugrep,
  gnused,
  rsync,
  systemd,
  util-linux,
  procps,
  wineWow64Packages,
  xwin,
  rustup,
  llvmPackages,
  lld,
  proton-ge-bin,
  gitMinimal,
  libnotify,
  glib,
  # A VIctory tree: lobomfz/VIctory-xmem or a fork sharing its setup.sh pins.
  pname,
  version,
  src,
  # The vkd3d-proton commit this runner's setup.sh names, from the launcher
  # recipe (both runners build one commit and patch it differently).
  vkd3d-rev,
  vkd3d-src-hash,
  # The runner's setup.sh pins RADV's pipeline-cache key; "" when it does not.
  radvBuildId ? "",
}:

let
  wine = wineWow64Packages.unstableFull;
  title-id = "7952987A";

  # The copy the launcher installs: its scripts start with #!/bin/bash.
  runner-src = applyPatches {
    name = "${pname}-${version}";
    inherit src;
    postPatch = "patchShebangs .";
  };

  mesa-radv = callPackage ./mesa.nix {
    victory-src = src;
    inherit radvBuildId;
  };
  # vkd3d-proton at the pin the launcher recipe hands us (the same commit larp
  # builds, with VIctory's own patch pair instead of larp's), guarded against
  # this runner's setup.sh by ../vkd3d.nix.
  vkd3d = callPackage ../vkd3d.nix {
    pname = "vkd3d-proton-victory";
    version = "0-unstable-${lib.substring 0 7 vkd3d-rev}";
    runner-src = src;
    rev = vkd3d-rev;
    srcHash = vkd3d-src-hash;
    pinFile = "setup.sh";
    pinTexts = [ " ${vkd3d-rev})" ];
    patches = [
      {
        patch = "${src}/patches/vkd3d.patch";
        dir = null;
      }
      {
        patch = "${src}/patches/vkd3d.dxil-spirv.patch";
        dir = "subprojects/dxil-spirv";
      }
    ];
  };
  wineserver = callPackage ./wineserver.nix {
    victory-src = src;
    inherit wine;
  };

  # The prebuilt Windows DLLs setup.sh downloads, at the URLs and SHA-256s it
  # lists (checked below, so a runner bump that moves one fails the build).
  dxc = fetchurl {
    url = "https://github.com/microsoft/DirectXShaderCompiler/releases/download/v1.9.2609/dxc_2026_09_29.zip";
    sha256 = "ad31b1fc8443175d204f77a611fdb3ef2ec42759bdc2f1167368de24a4a7e7f1";
  };
  dxvk = fetchurl {
    url = "https://github.com/doitsujin/dxvk/releases/download/v3.1.1/dxvk-3.1.1.tar.gz";
    sha256 = "40565b4a724aadc4433fa4e010b4b23916d9b1f1baeee64e17186db94f54e608";
  };
  d3dcompiler = fetchurl {
    url = "https://raw.githubusercontent.com/mozilla/fxc2/9aba9b11079303d5577e0e3eb455f4d00f3b5946/dll/d3dcompiler_47.dll";
    sha256 = "4432bbd1a390874f3f0a503d45cc48d346abc3a8c0213c289f4b615bf0ee84f3";
  };
  fsr4-upscaler = fetchurl {
    url = "https://raw.githubusercontent.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/v2.4.0/Kits/FidelityFX/signedbin/amd_fidelityfx_upscaler_dx12.dll";
    sha256 = "aad4fccccb29084a655f9a4f9f613bd22c8c03fb4a0f8840148cc6543b4ccace";
  };
  fsr4-framegen = fetchurl {
    url = "https://raw.githubusercontent.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/v2.4.0/Kits/FidelityFX/signedbin/amd_fidelityfx_framegeneration_dx12.dll";
    sha256 = "e6843252f58b0341a0d80f6a20bc0d840643ee95bc48c22cac08745344577bb6";
  };
  # setup.sh pins the decompressed DLL; that sum is checked below.
  fsr4-driver = fetchurl {
    url = "https://loathingKernel.github.io/proton-upscalers/amdxcffx64_v4.1.1_398EA93C15D554EFB7ECE1F4CD057554.xz";
    hash = "sha256-Xem22fVHWg8mIuTLzojN5Gxokp2b0LvDU8cAVpl7t3E=";
  };
  # The gta6master trainer (MIT, open source): Windows loader + DLL that
  # injects into the VIctory runner by window. Named pin, shared with the
  # other runners; VIctory's own binary name is the one it looks for.
  gta6master-app = callPackage ../gta6master.nix {
    inherit pname version;
  };

  # Everything of the runner's deps/ except the Windows SDK, laid out where
  # its scripts look. The launcher links each entry into deps/.
  deps = stdenvNoCC.mkDerivation {
    pname = "${pname}-deps";
    inherit version;
    dontUnpack = true;
    nativeBuildInputs = [
      unzip
      xz
    ];
    installPhase = ''
      runHook preInstall
      pinned() {
        grep -qF -- "$(sha256sum "$1" | cut -d' ' -f1)" ${src}/setup.sh ||
          { echo "VIctory's setup.sh no longer lists $1" >&2; exit 1; }
      }
      for f in ${dxc} ${dxvk} ${d3dcompiler} ${fsr4-upscaler} ${fsr4-framegen}; do
        pinned "$f"
      done
      mkdir -p $out/dxc $out/vkd3d/build/libs/d3d12 $out/vkd3d/build/libs/d3d12core $out/fsr4/system32
      # The zip's paths use backslashes: unzip warns and exits 1.
      unzip -q -j ${dxc} 'bin?x64?dxcompiler.dll' 'bin?x64?dxil.dll' -d $out/dxc || true
      test -f $out/dxc/dxcompiler.dll -a -f $out/dxc/dxil.dll
      # DXVK's d3d11 too: code injected into the game (the trainer) reaches
      # d3d11, and wine's builtin d3d11 handshakes with wine's builtin dxgi,
      # which the native DXVK dxgi replaces. Same as Proton.
      tar -xzf ${dxvk} -C $out --strip-components 2 --wildcards '*/x64/dxgi.dll' '*/x64/d3d11.dll'
      test -f $out/dxgi.dll -a -f $out/d3d11.dll
      cp ${d3dcompiler} $out/d3dcompiler_47.dll
      cp ${fsr4-upscaler} $out/fsr4/amd_fidelityfx_upscaler_dx12.dll
      cp ${fsr4-framegen} $out/fsr4/amd_fidelityfx_framegeneration_dx12.dll
      xz -dc ${fsr4-driver} > $out/fsr4/system32/amdxcffx64.dll
      pinned $out/fsr4/system32/amdxcffx64.dll
      # The bridge to the AMD driver interface; setup.sh takes it from any
      # Proton. Copied so the closure does not keep all of Proton.
      cp ${proton-ge-bin.steamcompattool}/files/lib/wine/x86_64-windows/amdxc64.dll $out/fsr4/system32/
      ln -s ${vkd3d}/bin/d3d12.dll $out/vkd3d/build/libs/d3d12/d3d12.dll
      ln -s ${vkd3d}/bin/d3d12core.dll $out/vkd3d/build/libs/d3d12core/d3d12core.dll
      ln -s ${mesa-radv} $out/mesa-inst
      ln -s ${wineserver} $out/wineserver
      runHook postInstall
    '';
    meta.license = lib.licenses.unfreeRedistributable;
  };

  # What build.sh calls. rustup installs the toolchain rust-toolchain.toml
  # names (nixpkgs' rustc has no x86_64-pc-windows-msvc std). The unwrapped
  # clang keeps the clang-cl driver name; cc links the build scripts.
  build-inputs = [
    llvmPackages.clang-unwrapped
    stdenv.cc
    lld
    llvmPackages.llvm
    rustup
  ];
in
# The runner interface gta6 calls: <command> [VAR=value...] with GTA6_STATE
# (this runner's own folder) and GTA6_GAME set.
writeShellApplication {
  name = "gta6-${pname}";
  runtimeInputs = [
    coreutils
    gawk
    gnugrep
    gnused
    rsync
    systemd
    util-linux
    # pgrep in the trainer guard; run.sh also prints its memory warning via ps.
    procps
    wine
    xwin
    # tools/built.sh: git so source_id stays quiet on this gitless tree, and
    # notify-send/gdbus so a run.sh stop ("no game", "built from an older
    # version") reaches the desktop when the desktop item starts it.
    gitMinimal
    libnotify
    glib.bin
  ];
  text = ''
    runner="$GTA6_STATE"

    # env.sh would pick up a Steam Proton, whose loader NixOS lacks.
    export USE_SYSTEM_WINE=1

    # Copy the pinned runner in, keeping its build state, and link the
    # store-built deps where its scripts look for them.
    sync_runner() {
      mkdir -p "$runner/deps"
      rsync -a --delete --chmod=u+w,go-w \
        --exclude /deps --exclude /local --exclude /target --exclude /run.conf \
        ${runner-src}/ "$runner/"
      local e name
      for e in ${deps}/*; do
        name=''${e##*/}
        if [[ -e "$runner/deps/$name" && ! -L "$runner/deps/$name" ]]; then
          printf '%s is not a link to the store: remove it\n' "$runner/deps/$name" >&2
          exit 1
        fi
        ln -sfn "$e" "$runner/deps/$name"
      done
      # The title's saves, in the folder every runner shares; a runner's
      # own saves move there when that is still empty. A dump with a
      # different TitleId writes saves where this link never reaches, so
      # check the hardcoded title-id against the dump's own config.
      local saves="$runner/local/data/${title-id}/saves" cfg id
      cfg="$GTA6_GAME/MicrosoftGame.config"
      if [[ -f "$cfg" ]]; then
        id=$(sed -n 's:.*<TitleId>\(.*\)</TitleId>.*:\1:p' "$cfg" | head -1 | tr -dc '[:alnum:]')
        if [[ -n "$id" && "''${id,,}" != "${lib.toLower title-id}" ]]; then
          printf '%s names TitleId %s, this runner links saves for %s: update title-id\n' \
            "$cfg" "$id" "${title-id}" >&2
          exit 1
        fi
      fi
      mkdir -p "''${saves%/*}"
      if [[ -d "$saves" && ! -L "$saves" ]]; then
        if [[ -n "$(ls -A "$GTA6_SAVES")" ]]; then
          printf '%s and %s both hold saves: keep one\n' "$saves" "$GTA6_SAVES" >&2
          exit 1
        fi
        rmdir "$GTA6_SAVES"
        mv "$saves" "$GTA6_SAVES"
      fi
      ln -sfn "$GTA6_SAVES" "$saves"
      if [[ ! -f "$runner/run.conf" ]]; then
        printf 'GAME=%s\n' "$GTA6_GAME" >"$runner/run.conf"
        printf 'Wrote %s; edit GAME there if the game moves\n' "$runner/run.conf"
      fi
    }

    setup_sdk() {
      local sdk="$runner/deps/msvc"
      [[ -d "$sdk/VC" ]] && return
      echo "fetching the Windows SDK"
      xwin --accept-license --cache-dir "$runner/deps/xwin-cache" splat \
        --use-winsysroot-style --preserve-ms-arch-notation --output "$sdk"
      rm -rf "$runner/deps/xwin-cache"
    }

    # DXVK's d3d11 and the native override, for code injected into the game
    # (the trainer): wine's builtin d3d11 handshakes with wine's builtin
    # dxgi through DXGID3D10CreateDevice, which the native DXVK dxgi does
    # not export - builtin d3d11 then aborts in the game's process. Proton
    # ships DXVK's d3d11 native for the same reason. The game itself never
    # loads d3d11; the game's own session must see the override when it
    # starts, so a prefix touched while the game runs is fixed by the
    # trainer case, inside the game's session. wine reads DllOverrides only
    # from HKCU (dlls/ntdll/unix/loadorder.c), so HKCU is where it goes;
    # HKLM entries are inert leftovers from an early attempt, deleted here.
    install_d3d11_files() {
      install -m 644 "$runner/deps/d3d11.dll" \
        "$WINEPREFIX/drive_c/windows/system32/"
    }
    set_d3d11_override() {   # wine talks to the session owning the prefix
      "$WINE_BIN" reg add 'HKCU\Software\Wine\DllOverrides' \
        /v d3d11 /d native /f >/dev/null
      "$WINE_BIN" reg delete 'HKLM\Software\Wine\DllOverrides' \
        /v d3d11 /f >/dev/null 2>&1 || true
    }

    # setup.sh's prefix and fsr4 steps, with the prefix env.sh picks.
    setup_prefix() (
      set +u
      # shellcheck source=/dev/null
      source "$runner/env.sh"
      if [[ ! -f "$WINEPREFIX/system.reg" ]]; then
        echo "creating the prefix"
        WINEDLLOVERRIDES='mscoree,mshtml=d;winemenubuilder.exe=d' "$WINE_BIN" wineboot -u
        "$WINESERVER_BIN" -w
      fi
      local sys="$WINEPREFIX/drive_c/windows/system32" d="$runner/deps"
      install -m 644 "$d/vkd3d/build/libs/d3d12/d3d12.dll" \
        "$d/vkd3d/build/libs/d3d12core/d3d12core.dll" \
        "$d/dxgi.dll" "$d/d3dcompiler_47.dll" "$d"/fsr4/system32/*.dll "$sys/"
      install_d3d11_files
      # Only set the override through wine when no game session holds the
      # prefix: a wine client from this shell while the game runs would
      # start a second wineserver on it. A held prefix without the override
      # is fixed by the trainer case, inside the game's session.
      if ! grep -qF 'd3d11' "$WINEPREFIX/user.reg" 2>/dev/null &&
         ! pgrep -f "$runner/target/[^ ]*victory.exe" >/dev/null; then
        set_d3d11_override
      fi
    )

    # The CPUs sharing the largest L3, when L3 sizes differ: an X3D part's
    # V-cache CCD. Children inherit the affinity through run.sh's
    # namespace, where gamemode's D-Bus request cannot authenticate.
    vcache_cpus() {
      local f
      for f in /sys/devices/system/cpu/cpu[0-9]*/cache/index3; do
        printf '%s %s\n' "$(<"$f/size")" "$(<"$f/shared_cpu_list")"
      done | sort -u | awk '
        { s = $1 + 0; sizes[s] }
        s > max { max = s; cpus = $2 }
        END { if (length(sizes) > 1) print cpus }'
    }

    case "''${1:-}" in
      setup)
        sync_runner
        setup_sdk
        setup_prefix
        echo "building victory"
        PATH=${lib.makeBinPath build-inputs}:$PATH "$runner/build.sh"
        ;;
      shaders | warm)
        sync_runner
        exec "$runner/run.sh" "$@"
        ;;
      play)
        sync_runner
        cpus=$(vcache_cpus)
        if [[ -n "$cpus" ]]; then
          exec taskset -c "$cpus" "$runner/run.sh" "$@"
        fi
        exec "$runner/run.sh" "$@"
        ;;
      trainer)
        sync_runner
        # gta6master writes its log, settings and Lua scripts beside the DLL,
        # so it runs from a writable copy, not the store link. No --delete:
        # that would wipe those user files on every trainer run; a plain
        # overwrite only refreshes what the pin ships.
        rsync -a --chmod=u+w,go-w \
          ${gta6master-app}/ "$runner/local/gta6master/"
        # Injecting means talking to the game's wineserver: wine keys its
        # session socket on the prefix and the uid it runs as, and run.sh
        # starts the game as uid 0 in its own namespaces. Do the same, with
        # the same prefix and the same wine, or the trainer sees no windows.
        if ! pgrep -f "$runner/target/[^ ]*victory.exe" >/dev/null; then
          printf 'the game is not running: gta6 play first, then gta6 trainer\n' >&2
          exit 2
        fi
        set +u
        # shellcheck source=/dev/null
        source "$runner/env.sh"   # WINEPREFIX, WINE_BIN: the game's session
        # The prefix needs DXVK's d3d11 and its native override before the
        # game starts, or injecting crashes the game (see install_d3d11_files).
        # The fix runs in the game's session (uid 0, same prefix): as uid
        # 1000 wine would find no server and start a second one on a prefix
        # the game already holds.
        if [[ ! -f "$WINEPREFIX/drive_c/windows/system32/d3d11.dll" ]] ||
           ! grep -qF 'd3d11' "$WINEPREFIX/user.reg" 2>/dev/null; then
          # shellcheck disable=SC2016  # the $1-$3 slices belong to the inner sh
          unshare -rnm --propagation private \
            sh -c 'install -m 644 "$1/deps/d3d11.dll" "$2/drive_c/windows/system32/" &&
                   "$3" reg add "HKCU\Software\Wine\DllOverrides" /v d3d11 /d native /f >/dev/null &&
                   { "$3" reg delete "HKLM\Software\Wine\DllOverrides" /v d3d11 /f >/dev/null 2>&1 || :; }' \
            x "$runner" "$WINEPREFIX" "$WINE_BIN"
          printf 'added the d3d11 shim to the prefix: restart the game (gta6 play), then gta6 trainer\n' >&2
          exit 2
        fi
        shift
        # Nothing asked for: attach to the game's window and inject. The CLI
        # finds that window itself, so no PID or click list is needed here.
        prog=gta6master-cli.exe
        case "''${1:-attach}" in
          attach | list | detach)
            if [[ $# -eq 0 ]]; then
              set -- attach
            fi
            ;;
          gui)
            prog=gta6master.exe
            shift
            ;;
          *)
            printf '%s\n' "${gta6master-app.passthru.usage}" >&2
            exit 2
            ;;
        esac
        # the tail arg slice belongs to the inner sh, on purpose
        # shellcheck disable=SC2016
        exec unshare -rnm --propagation private \
          sh -c 'cd "$1/local/gta6master" && exec "$2" "$3" "''${@:4}"' x \
          "$runner" "$WINE_BIN" "$prog" "$@"
        ;;
      *)
        printf 'Unknown command: %s\n' "$1" >&2
        exit 2
        ;;
    esac
  '';
  passthru = {
    inherit
      src
      runner-src
      mesa-radv
      vkd3d
      wineserver
      deps
      ;
    description = "VIctory Xbox Series recompile (${src.owner or "local"}/${src.repo or pname} ${
      lib.substring 0 7 (src.rev or version)
    })";
  };
}

{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  applyPatches,
  writeShellApplication,
  coreutils,
  gawk,
  gnugrep,
  gnused,
  gnutar,
  xz,
  rsync,
  systemd,
  util-linux,
  wineWow64Packages,
  # Only its amdxc64.dll (the AMD driver bridge) is used, as a file copy,
  # like the VIctory deps do: its own wine is FHS-bound and never runs here.
  proton-ge-bin,
  xwin,
  rustup,
  llvmPackages,
  lld,
  gitMinimal,
  # A larp tree: the radicle-hosted VIctory fork (Linux/RADV/DualSense fixes
  # merged natively, Linux scripts shipped in-tree). Its setup is build.sh and
  # its run is launch-linux.sh; this recipe only supplies what they ask for.
  pname,
  version,
  src,
}:

let
  wine = wineWow64Packages.unstableFull;
  title-id = "7952987A";

  # The copy the launcher installs: its scripts start with #!/bin/bash.
  # compgen is not in nixpkgs' bash, which launch-linux.sh uses to spot
  # Steam's Fossilize variables; env+grep asks the same question.
  runner-src = applyPatches {
    name = "${pname}-${version}";
    inherit src;
    postPatch = ''
      patchShebangs .
      substituteInPlace launch-linux.sh \
        --replace-fail '|| compgen -v STEAM_FOSSILIZE_ >/dev/null; then' \
          '|| env | grep -q "^STEAM_FOSSILIZE_"; then'
    '';
  };

  # The DXC build.sh pins (its DXC_URL/DXC_SHA256 lines, guarded below). Its
  # Linux tarball holds bin/dxc and lib/libdxcompiler.so at the archive root,
  # the layout build.sh's install_archive unpacks it to.
  dxc = fetchurl {
    url = "https://github.com/microsoft/DirectXShaderCompiler/releases/download/v1.10.2611/linux_dxc_2026_11_25.x86_x64.tar.gz";
    sha256 = "71ee050836a94a9086dd8dfae37c7aa82e7bec55743f4601c3c38d6fb648f005";
  };
  # larp.exe compiles its host ray-tracing compute passes through a native
  # d3dcompiler_47.dll; Wine's builtin fails them (same title, same passes as
  # the VIctory runners), so the same fxc2 copy those runners pin.
  d3dcompiler = fetchurl {
    url = "https://raw.githubusercontent.com/mozilla/fxc2/9aba9b11079303d5577e0e3eb455f4d00f3b5946/dll/d3dcompiler_47.dll";
    sha256 = "4432bbd1a390874f3f0a503d45cc48d346abc3a8c0213c289f4b615bf0ee84f3";
  };
  # larp answers the title's FidelityFX path through
  # amd_fidelityfx_loader_dx12.dll, which it LoadLibraryExes from the folder
  # LARP_FSR_PATH names (crates/larp-gpu/src/ffx.rs). FFX SDK v2.4.0 signed
  # bins, the release the VIctory runners pin.
  fsr-loader = fetchurl {
    url = "https://raw.githubusercontent.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/v2.4.0/Kits/FidelityFX/signedbin/amd_fidelityfx_loader_dx12.dll";
    sha256 = "sha256-4hkdPAgovkXriv/U4+wDePIpOtw0W3cqcXDtzzsCHss=";
  };
  fsr-upscaler = fetchurl {
    url = "https://raw.githubusercontent.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/v2.4.0/Kits/FidelityFX/signedbin/amd_fidelityfx_upscaler_dx12.dll";
    sha256 = "aad4fccccb29084a655f9a4f9f613bd22c8c03fb4a0f8840148cc6543b4ccace";
  };
  fsr-framegen = fetchurl {
    url = "https://raw.githubusercontent.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/v2.4.0/Kits/FidelityFX/signedbin/amd_fidelityfx_framegeneration_dx12.dll";
    sha256 = "e6843252f58b0341a0d80f6a20bc0d840643ee95bc48c22cac08745344577bb6";
  };
  # The AMD driver interface behind the loader, same as the VIctory runners:
  # the decompressed driver DLL and the bridge any Proton ships.
  fsr-driver = fetchurl {
    url = "https://loathingKernel.github.io/proton-upscalers/amdxcffx64_v4.1.1_398EA93C15D554EFB7ECE1F4CD057554.xz";
    hash = "sha256-Xem22fVHWg8mIuTLzojN5Gxokp2b0LvDU8cAVpl7t3E=";
  };

  # DXVK's dxgi/d3d11: launch-linux.sh refuses to start without a DXVK
  # dxgi.dll under PROTON, and installs it into the prefix itself. Same pin
  # as the VIctory runners. d3d11 too: the launcher forces d3d11=n,b, and
  # wine's builtin d3d11 aborts when the dxgi it handshakes with is DXVK's.
  dxvk = fetchurl {
    url = "https://github.com/doitsujin/dxvk/releases/download/v3.1.1/dxvk-3.1.1.tar.gz";
    sha256 = "40565b4a724aadc4433fa4e010b4b23916d9b1f1baeee64e17186db94f54e608";
  };

  # The Proton-shaped directory launch-linux.sh wants: wine and wineserver
  # from nixpkgs (GE-Proton is an FHS build and dies at /lib/ld-linux.so.2
  # on NixOS), and DXVK's DLLs under lib/wine/dxvk/x86_64-windows where its
  # first probe looks. The tree's own patched vkd3d-proton covers d3d12.
  proton = stdenvNoCC.mkDerivation {
    pname = "${pname}-proton";
    inherit version;
    dontUnpack = true;
    nativeBuildInputs = [ gnutar ];
    installPhase = ''
      runHook preInstall
      mkdir -p $out/bin $out/lib/wine/dxvk/x86_64-windows
      ln -s ${wine}/bin/wine $out/bin/wine
      ln -s ${wine}/bin/wineserver $out/bin/wineserver
      # The launcher's WINEDLLPATH takes $PROTON_LIB/lib/wine: let wine find
      # its own builtins there, exactly as under Proton, and keep DXVK's
      # copies in the dxvk/ subtree, which is where the launcher's dxgi
      # probe looks before installing them into the prefix.
      ln -s ${wine}/lib/wine/x86_64-windows $out/lib/wine/x86_64-windows
      ln -s ${wine}/lib/wine/x86_64-unix $out/lib/wine/x86_64-unix
      tar -xzf ${dxvk} -C $out/lib/wine/dxvk/x86_64-windows \
        --strip-components 2 --wildcards '*/x64/dxgi.dll' '*/x64/d3d11.dll'
      test -f $out/lib/wine/dxvk/x86_64-windows/dxgi.dll \
        -a -f $out/lib/wine/dxvk/x86_64-windows/d3d11.dll
      printf 'gta6-larp (nixpkgs wine %s + DXVK)\n' "${wine.version}" > $out/version
      runHook postInstall
    '';
    meta.license = with lib.licenses; [ bsd3 zlib ]; # wine, dxvk
  };

  # The DXC at the pin, laid out as build.sh installs it (stamp file and all)
  # so its own fetch never runs: dxc_ready() finds a finished install.
  dxc-dir = stdenvNoCC.mkDerivation {
    pname = "${pname}-dxc";
    inherit version;
    dontUnpack = true;
    nativeBuildInputs = [ gnutar ];
    installPhase = ''
      runHook preInstall
      mkdir -p $out
      tar -xzf ${dxc} -C $out
      test -x $out/bin/dxc -a -f $out/lib/libdxcompiler.so
      printf '%s\n' "71ee050836a94a9086dd8dfae37c7aa82e7bec55743f4601c3c38d6fb648f005" > $out/.fetched-by-build.sh
      runHook postInstall
    '';
    meta.license = lib.licenses.mit;
  };

  # What launch-linux.sh calls the folder of amd_fidelityfx_loader_dx12.dll;
  # its LOAD_WITH_ALTERED_SEARCH_PATH picks the effect libraries from here.
  fsr-dir = stdenvNoCC.mkDerivation {
    pname = "${pname}-fsr";
    inherit version;
    dontUnpack = true;
    nativeBuildInputs = [ xz ];
    installPhase = ''
      runHook preInstall
      mkdir -p $out
      cp ${fsr-loader} $out/amd_fidelityfx_loader_dx12.dll
      cp ${fsr-upscaler} $out/amd_fidelityfx_upscaler_dx12.dll
      cp ${fsr-framegen} $out/amd_fidelityfx_framegeneration_dx12.dll
      xz -dc ${fsr-driver} > $out/amdxcffx64.dll
      cp ${proton-ge-bin.steamcompattool}/files/lib/wine/x86_64-windows/amdxc64.dll $out/amdxc64.dll
      runHook postInstall
    '';
    meta.license = lib.licenses.unfreeRedistributable;
  };

  # Everything of the runner's deps/ except the Windows SDK (xwin fetches
  # that at setup, as the tree's build.sh intends), laid out where its
  # scripts look. The launcher links each entry into deps/.
  deps = stdenvNoCC.mkDerivation {
    pname = "${pname}-deps";
    inherit version;
    dontUnpack = true;
    installPhase = ''
      runHook preInstall
      # Pin guards: a runner bump that moves the DXC pin or the vkd3d build
      # its in-tree DLLs came from fails the build on purpose.
      grep -qF -- '71ee050836a94a9086dd8dfae37c7aa82e7bec55743f4601c3c38d6fb648f005' ${src}/build.sh ||
        { echo "larp's build.sh no longer pins that DXC sha256" >&2; exit 1; }
      grep -qF -- 'linux_dxc_2026_11_25.x86_x64.tar.gz' ${src}/build.sh ||
        { echo "larp's build.sh no longer names that DXC asset" >&2; exit 1; }
      grep -qF -- '71cae091b065' ${src}/README-LINUX.md ||
        { echo "larp's README-LINUX.md no longer names vkd3d-proton 71cae091b065 (its shipped vkd3d-proton/ DLLs)" >&2; exit 1; }
      mkdir -p $out
      ln -s ${dxc-dir} $out/dxc
      cp ${d3dcompiler} $out/d3dcompiler_47.dll
      ln -s ${fsr-dir} $out/fsr
      runHook postInstall
    '';
    meta.license = lib.licenses.unfreeRedistributable;
  };

  # What build.sh calls (it checks cargo clang-cl lld-link llvm-lib up
  # front). rustup reads the tree's rust-toolchain.toml; nixpkgs' rustc has
  # no x86_64-pc-windows-msvc std. The unwrapped clang keeps the clang-cl
  # driver name; stdenv.cc links the build scripts.
  build-inputs = [
    llvmPackages.clang-unwrapped
    stdenv.cc
    lld
    llvmPackages.llvm
    rustup
  ];
in
# The runner interface gta6 calls: <command> [VAR=value...] with GTA6_STATE
# (this runner's own folder), GTA6_GAME and GTA6_SAVES (shared) set.
writeShellApplication {
  name = "gta6-${pname}";
  runtimeInputs = [
    coreutils
    gawk
    gnugrep
    gnused
    gnutar
    rsync
    systemd
    util-linux
    xwin
    # launch-linux.sh compares builds with git when the tree is a checkout;
    # the store tree is not, so git only needs to answer "no" quietly.
    gitMinimal
  ];
  text = ''
    runner="$GTA6_STATE"
    prefix="$runner/prefix"
    bin_dir="$runner/bin"

    # The wine larp runs under: nixpkgs wine and DXVK's dxgi, laid out as a
    # Proton directory (launch-linux.sh's bin/wine branch; GE-Proton's own
    # wine is FHS-bound and cannot run on NixOS outside Steam).
    export PROTON=${proton}

    # Copy the pinned tree in, keeping its build state and what it and the
    # launcher write into it. cache/ data/ logs/ prefix/ and bin/ are the
    # launcher's and larp's (larp's own .larp-root policy: those must not be
    # picked up by git, and rsync would delete them every sync);
    # options.ini is the user's tuning, game-dir.txt upstream's own.
    sync_runner() {
      mkdir -p "$runner/deps"
      rsync -a --delete --chmod=u+w,go-w \
        --exclude /deps --exclude /target --exclude /bin \
        --exclude /cache --exclude /data --exclude /logs --exclude /prefix \
        --exclude /options.ini --exclude /game-dir.txt \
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
      # The PS5/PS4 button prompt assets upstream ships (data/dualsense-icons
      # is the only thing under data/ it tracks): larp enables the PS5 icon
      # override when this folder exists, so the DualSense shows DualSense
      # prompts. data/ holds the saves link, so copy the icons into it
      # instead of linking the whole folder.
      mkdir -p "$runner/data"
      printf '*\n' > "$runner/data/.gitignore"
      rsync -a --chmod=u+w,go-w \
        ${runner-src}/data/dualsense-icons/ "$runner/data/dualsense-icons/"
      # bin/fsr is the folder launch-linux.sh turns into LARP_FSR_PATH, and
      # the one it installs amdxcffx64.dll from.
      mkdir -p "$bin_dir"
      ln -sfn "$runner/deps/fsr" "$bin_dir/fsr"
    }

    # larp keeps what the title saves under the data dir the launcher gives
    # it: <LARP_DATA_DIR>/<TitleId>/saves (crates/larp-hle/src/runtime.rs,
    # Title::saves). Link that to the saves every runner shares.
    link_saves() {
      local saves="$runner/data/${title-id}/saves"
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
    }

    setup_sdk() {
      local sdk="$runner/deps/msvc"
      [[ -d "$sdk/VC" ]] && return
      echo "fetching the Windows SDK"
      xwin --accept-license --cache-dir "$runner/deps/xwin-cache" splat \
        --use-winsysroot-style --preserve-ms-arch-notation --output "$sdk"
      rm -rf "$runner/deps/xwin-cache"
    }

    # The VC runtime DLLs go beside the deployed larp.exe: the title's dump
    # carries them, and launch-linux.sh warns without them. (build.sh's own
    # needs are settled by the deps/ links and the DXC/D3DCOMPILER_47 it is
    # handed, so it downloads nothing itself.)
    place_run_deps() {
      local d
      # build.sh compiles the replacement shaders into target/shader-replace
      # (its SHADER_OUT, which build.rs embeds); larp.exe looks for them
      # beside itself and stops without them.
      if [[ -d "$runner/target/shader-replace" && ! -e "$bin_dir/shader-replace" ]]; then
        ln -sfn "$runner/target/shader-replace" "$bin_dir/shader-replace"
      fi
      for d in msvcp140.dll msvcp140_1.dll msvcp140_2.dll vcruntime140.dll vcruntime140_1.dll concrt140.dll; do
        [[ -f "$bin_dir/$d" || ! -f "$GTA6_GAME/$d" ]] || cp -n "$GTA6_GAME/$d" "$bin_dir/"
      done
    }

    # larp's launcher bootstraps the prefix itself, but the FidelityFX
    # driver-bridge DLLs (the AMD interface behind the FSR loader, which
    # launch-linux.sh installs on each play) go in at setup, straight into
    # the prefix's system32: the loader needs amdxc64.dll there, and the
    # launcher only carries amdxcffx64.dll across.
    setup_prefix() {
      if [[ ! -f "$prefix/system.reg" ]]; then
        echo "creating the prefix"
        WINEPREFIX="$prefix" WINEDLLOVERRIDES='mscoree,mshtml=d;winemenubuilder.exe=d' \
          "$PROTON/bin/wine" wineboot -u
      fi
      "$PROTON/bin/wineserver" -w
      # Same as the VIctory runners: wine's builtin d3d11 handshakes with
      # wine's builtin dxgi, which the native DXVK dxgi in the prefix does
      # not export, so anything that loads d3d11 goes native through DXVK's.
      # The launcher re-installs its dxgi on every play; these are the pair.
      install -m 644 "$PROTON/lib/wine/dxvk/x86_64-windows/dxgi.dll" \
        "$PROTON/lib/wine/dxvk/x86_64-windows/d3d11.dll" \
        "$prefix/drive_c/windows/system32/"
      install -m 644 "$runner/deps/fsr/amdxcffx64.dll" "$runner/deps/fsr/amdxc64.dll" \
        "$prefix/drive_c/windows/system32/"
    }

    # The CPUs sharing the largest L3, when L3 sizes differ: an X3D part's
    # V-cache CCD, as the VIctory runners pin.
    vcache_cpus() {
      local f
      for f in /sys/devices/system/cpu/cpu[0-9]*/cache/index3; do
        printf '%s %s\n' "$(<"$f/size")" "$(<"$f/shared_cpu_list")"
      done | sort -u | awk '
        { s = $1 + 0; sizes[s] }
        s > max { max = s; cpus = $2 }
        END { if (length(sizes) > 1) print cpus }'
    }

    # Wine paths are what larp and the prefix see: the Z: form, as in
    # launch-linux.sh (win_path).
    win_path() { printf 'Z:%s' "''${1//\//\\}"; }

    cmd="$1"
    shift
    # VAR=value pairs go to the environment: launch-linux.sh reads its
    # switches (VKD3D_FORCE_WAVE32, SPEAKER, DUALSENSE_RUMBLE, ...) from
    # there, and exports what larp.exe needs.
    while [[ "''${1:-}" == *=* ]]; do
      export "''${1?}"
      shift
    done

    case "$cmd" in
      setup)
        sync_runner
        setup_sdk
        setup_prefix
        link_saves
        echo "building larp (thin-LTO release: minutes, not hours)"
        # The build's memory cap, as the darner runner's: the release
        # profile links one huge unit and can eat the machine, and the
        # model server holds most of this one.
        ram=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
        cd "$runner"
        systemd-run --user --scope --collect -q \
          -p "MemoryHigh=$((ram * 2 / 5))M" \
          -p "MemoryMax=$((ram * 9 / 20))M" \
          -p MemorySwapMax=4G -- \
          nice -n 12 env \
            DXC="$runner/deps/dxc/bin/dxc" \
            D3DCOMPILER_47="$runner/deps/d3dcompiler_47.dll" \
            PATH="${lib.makeBinPath build-inputs}:$PATH" \
            "$runner/build.sh" --deploy "$bin_dir"
        place_run_deps
        ;;
      shaders)
        # larp's offline batch: every shader in the dump through the
        # translator (apps/larp translate), the VIctory shaders step's
        # equivalent. It writes only into the cache, no window.
        sync_runner
        export WINEPREFIX="$prefix"
        LARP_GAME_DIR="$(win_path "$GTA6_GAME")"
        LARP_CACHE_DIR="$(win_path "$runner/cache")"
        LARP_DATA_DIR="$(win_path "$runner/data")"
        export LARP_GAME_DIR LARP_CACHE_DIR LARP_DATA_DIR
        exec "$PROTON/bin/wine" "$bin_dir/larp.exe" translate "$LARP_GAME_DIR" "$@"
        ;;
      warm)
        # larp has no warm pass of its own: pipeline blobs land in
        # cache/*/pipelines during play, and early pipelines are already
        # shipped in the tree. Nothing to prebuild; keep the step a no-op
        # so the launcher's sequence still runs.
        echo "larp builds its pipelines while playing; nothing to warm"
        ;;
      play)
        sync_runner
        place_run_deps
        link_saves
        # launch-linux.sh owns the prefix, the vkd3d-proton and DXVK DLLs,
        # the native d3dcompiler_47 install, the DualSense direct-HID stack,
        # the netns isolation and the log. Inside its unshare -rn (-r: root
        # in the namespace) the runner reaches /dev/hidrawN for the
        # DualSense regardless of host udev ACLs.
        cpus=$(vcache_cpus)
        export GAME_DIR="$GTA6_GAME"
        if [[ -n "$cpus" ]]; then
          exec taskset -c "$cpus" "$runner/launch-linux.sh" "$@"
        fi
        exec "$runner/launch-linux.sh" "$@"
        ;;
      trainer)
        printf 'the larp runner has no trainer wiring: gta6 use victory-xmem for gta6master\n' >&2
        exit 2
        ;;
      *)
        printf 'Unknown command: %s\n' "$cmd" >&2
        exit 2
        ;;
    esac
  '';
  passthru = {
    inherit
      src
      runner-src
      deps
      ;
    description = "larp Xbox Series recompile (VIctory fork, rad ${
      lib.substring 0 7 (src.rev or version)
    }; Linux/RADV/DualSense fixes native, HDR unused here)";
  };
}

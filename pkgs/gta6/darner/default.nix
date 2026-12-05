{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  callPackage,
  writeShellApplication,
  coreutils,
  rsync,
  systemd,
  util-linux,
  wineWow64Packages,
  xwin,
  rustup,
  llvmPackages,
  lld,
  # A Darner tree: tyr0nsur/Darner or a fork keeping docs/linux-proton.md.
  pname,
  version,
  src,
}:

# Darner (VIctory through foxhound, then the NVIDIA-tuned fork): a recompile
# layer for Xbox Series titles. NVIDIA-tuned; on AMD Radeon it runs with the
# relay at stage 0, no frame generation, and its AMD device-loss guards.
# Unlike the VIctory runners there is no setup.sh/build.sh to mirror: the tree
# builds with plain cargo for the MSVC target, so the setup.sh pin guards do
# not apply here. No patched wineserver either: Darner ships no wine patch.
let
  wine = wineWow64Packages.unstableFull;
  title-id = "7952987A";

  # The same vkd3d-proton revision the VIctory runners build, unpatched: what
  # Darner's docs/linux-proton.md names (its CI build; the patches are VIctory
  # user-memory work Darner does not use). The shared recipe's guard greps
  # this tree's docs for the revision.
  vkd3d = callPackage ../victory/vkd3d.nix {
    victory-src = src;
    patches = false;
  };

  # vkd3d-proton leaves swapchains to DXVK's dxgi.dll. d3dcompiler_47 comes
  # from fxc2: Wine's builtin refuses the title's helper shaders, and
  # winetricks' copy is too old for them.
  dxvk = fetchurl {
    url = "https://github.com/doitsujin/dxvk/releases/download/v3.1.1/dxvk-3.1.1.tar.gz";
    sha256 = "40565b4a724aadc4433fa4e010b4b23916d9b1f1baeee64e17186db94f54e608";
  };
  d3dcompiler = fetchurl {
    url = "https://raw.githubusercontent.com/mozilla/fxc2/9aba9b11079303d5577e0e3eb455f4d00f3b5946/dll/d3dcompiler_47.dll";
    sha256 = "4432bbd1a390874f3f0a503d45cc48d346abc3a8c0213c289f4b615bf0ee84f3";
  };

  deps = stdenvNoCC.mkDerivation {
    pname = "${pname}-deps";
    inherit version;
    dontUnpack = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out
      tar -xzf ${dxvk} -C $out --strip-components 2 --wildcards '*/x64/dxgi.dll'
      cp ${d3dcompiler} $out/d3dcompiler_47.dll
      ln -s ${vkd3d}/bin/d3d12.dll $out/d3d12.dll
      ln -s ${vkd3d}/bin/d3d12core.dll $out/d3d12core.dll
      runHook postInstall
    '';
    # vkd3d-proton (LGPL-2.1+) and DXVK (Zlib) plus Microsoft's
    # d3dcompiler_47.dll, as the VIctory deps derivation does.
    meta.license = lib.licenses.unfreeRedistributable;
  };

  # What the runner's `setup` build calls. rustup reads the tree's
  # rust-toolchain.toml (1.98.1 with the x86_64-pc-windows-msvc std); the
  # Windows SDK comes from xwin at setup, not at Nix build time, exactly as
  # the VIctory runners do it. The unwrapped clang keeps the clang-cl driver
  # name; stdenv.cc links the host-side build scripts.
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
    rsync
    systemd
    util-linux
    wine
    xwin
  ];
  text = ''
    runner="$GTA6_STATE"
    prefix="$runner/local/prefix"
    exe_dir="$runner/target/x86_64-pc-windows-msvc/release"

    # Copy the pinned tree in, keeping its build state (target/), the prefix
    # and the SDK (local/, deps/); cargo writes into the tree, so it is a
    # copy, not the store.
    sync_runner() {
      mkdir -p "$runner/deps"
      rsync -a --delete --chmod=u+w,go-w \
        --exclude /deps --exclude /local --exclude /target \
        ${src}/ "$runner/"
      local e name
      for e in ${deps}/*; do
        name=''${e##*/}
        if [[ -e "$runner/deps/$name" && ! -L "$runner/deps/$name" ]]; then
          printf '%s is not a link to the store: remove it\n' "$runner/deps/$name" >&2
          exit 1
        fi
        ln -sfn "$e" "$runner/deps/$name"
      done
    }

    # Darner keeps what titles save under the prefix's app-data folder,
    # data/<TitleId>/saves; link that to the saves every runner shares.
    link_saves() {
      local user saves
      user=$(id -un)
      saves="$prefix/drive_c/users/$user/AppData/Local/darner/data/${title-id}/saves"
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

    setup_prefix() {
      if [[ ! -f "$prefix/system.reg" ]]; then
        echo "creating the prefix"
        WINEPREFIX="$prefix" WINEDLLOVERRIDES='mscoree,mshtml=d;winemenubuilder.exe=d' \
          wine wineboot -u
        WINEPREFIX="$prefix" wineserver -w
      fi
      link_saves
    }

    setup_sdk() {
      local sdk="$runner/deps/msvc"
      [[ -d "$sdk/VC" ]] && return
      echo "fetching the Windows SDK"
      xwin --accept-license --cache-dir "$runner/deps/xwin-cache" splat \
        --use-winsysroot-style --preserve-ms-arch-notation --output "$sdk"
      rm -rf "$runner/deps/xwin-cache"
    }

    # d3d12/d3d12core/dxgi=n makes Wine take them from the program's own
    # folder first: the Windows DLLs sit beside darner.exe.
    place_dlls() {
      if [[ ! -f "$exe_dir/darner.exe" ]]; then
        printf 'no darner.exe at %s: run gta6 setup first\n' "$exe_dir" >&2
        exit 2
      fi
      cp -f ${deps}/d3d12.dll ${deps}/d3d12core.dll \
        ${deps}/dxgi.dll ${deps}/d3dcompiler_47.dll "$exe_dir/"
    }

    # The CPUs sharing the largest L3, when L3 sizes differ: an X3D part's
    # V-cache CCD, as the VIctory runner pins.
    vcache_cpus() {
      local f
      for f in /sys/devices/system/cpu/cpu[0-9]*/cache/index3; do
        printf '%s %s\n' "$(<"$f/size")" "$(<"$f/shared_cpu_list")"
      done | sort -u | awk '
        { s = $1 + 0; sizes[s] }
        s > max { max = s; cpus = $2 }
        END { if (length(sizes) > 1) print cpus }'
    }

    cmd="$1"
    shift
    # VAR=value pairs are for the environment: Darner reads its switches
    # from there (README: they "work only as a variable present when
    # darner.exe starts").
    while [[ "''${1:-}" == *=* ]]; do
      export "''${1?}"
      shift
    done

    case "$cmd" in
      setup)
        sync_runner
        setup_prefix
        setup_sdk
        echo "building darner (fat-LTO release: ten minutes or so)"
        # cargo and cc split RUSTFLAGS/CFLAGS on whitespace: a space in the
        # state path breaks /winsysroot, same alias trick as VIctory's build.sh.
        sdk="$runner/deps/msvc"
        if [[ "$sdk" == *[[:space:]]* ]]; then
          link="''${XDG_CACHE_HOME:-$HOME/.cache}/darner-msvc-$(printf %s "$sdk" | sha1sum | cut -c1-8)"
          [[ "$link" == *[[:space:]]* ]] && {
            echo "path to sdk contains spaces and no space-free alias is possible: $sdk"; exit 1; }
          mkdir -p "$(dirname "$link")"
          ln -sfn "$sdk" "$link"
          sdk=$link
        fi
        # Cap the build's memory like VIctory's build.sh: the release profile
        # links one huge unit and can eat the machine.
        ram=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
        cd "$runner"
        CARGO_BUILD_TARGET=x86_64-pc-windows-msvc \
          CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_LINKER=lld-link \
          CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_RUSTFLAGS="-C target-cpu=x86-64-v3 -Clink-arg=/winsysroot:$sdk" \
          CC_x86_64_pc_windows_msvc=clang-cl \
          CXX_x86_64_pc_windows_msvc=clang-cl \
          AR_x86_64_pc_windows_msvc=llvm-lib \
          CFLAGS_x86_64_pc_windows_msvc="--target=x86_64-pc-windows-msvc -Wno-unused-command-line-argument -fuse-ld=lld-link -winsysroot $sdk" \
          CXXFLAGS_x86_64_pc_windows_msvc="--target=x86_64-pc-windows-msvc -Wno-unused-command-line-argument -fuse-ld=lld-link -winsysroot $sdk" \
          PATH=${lib.makeBinPath build-inputs}:$PATH \
          systemd-run --user --scope --collect -q \
            -p "MemoryHigh=$((ram * 2 / 5))M" \
            -p "MemoryMax=$((ram * 9 / 20))M" \
            -p MemorySwapMax=4G -- \
            nice -n 12 cargo build --release --locked -p darner
        ;;
      shaders | warm | play)
        sync_runner
        place_dlls
        # Idempotent: creates the prefix only when missing, and relinks the
        # shared saves every run (a runner's own saves that appeared without
        # the link are an error, not a silent merge).
        setup_prefix
        export WINEPREFIX="$prefix"
        export WINEDLLOVERRIDES='mmdevapi=b;d3d12,d3d12core,dxgi=n;d3dcompiler_47=n,b;winemenubuilder.exe=d'
        export DARNER_GAME_DIR="$GTA6_GAME"
        exe="$exe_dir/darner.exe"
        case "$cmd" in
          # The launcher's two prep steps map to Darner's own: shaders
          # translates every shader in the dump (paths default to
          # DARNER_GAME_DIR), warm builds the pipelines of what it knows.
          # `preload` is both in one go, which upstream recommends; the first
          # start of a new build also preloads unless told not to.
          shaders) exec wine "$exe" shaders "$@" ;;
          warm) exec wine "$exe" warm "$@" ;;
          play)
            # NVIDIA's DLSS is not shipped here and frame generation needs it,
            # so --dlss off; the game's own upscaler does the picture.
            cpus=$(vcache_cpus)
            if [[ -n "$cpus" ]]; then
              exec taskset -c "$cpus" wine "$exe" play \
                "$GTA6_GAME/game_scarlett_master.exe" --dlss off "$@"
            fi
            exec wine "$exe" play \
              "$GTA6_GAME/game_scarlett_master.exe" --dlss off "$@"
            ;;
        esac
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
      vkd3d
      deps
      ;
    description = "Darner Xbox Series recompile (${src.owner or "local"}/${src.repo or pname} ${
      lib.substring 0 7 (src.rev or version)
    }; NVIDIA-tuned, AMD runs guarded)";
  };
}

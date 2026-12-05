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
  wineWow64Packages,
  xwin,
  rustup,
  llvmPackages,
  lld,
  proton-ge-bin,
  # A VIctory tree: lobomfz/VIctory-xmem or a fork sharing its setup.sh pins.
  pname,
  version,
  src,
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
  vkd3d = callPackage ./vkd3d.nix { victory-src = src; };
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
      tar -xzf ${dxvk} -C $out --strip-components 2 --wildcards '*/x64/dxgi.dll'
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
    wine
    xwin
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
      # own saves move there when that is still empty.
      local saves="$runner/local/data/${title-id}/saves"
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

    case "$1" in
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

{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  fetchpatch,
  applyPatches,
  callPackage,
  linkFarm,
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
  # pgrep in the trainer guard.
  procps,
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
  # The vkd3d-proton commit this runner's README-LINUX.md names, from the
  # launcher recipe (both runners build one commit and patch it differently).
  vkd3d-rev,
  vkd3d-src-hash,
}:

let
  wine = wineWow64Packages.unstableFull;
  # The TitleId in the game dump's MicrosoftGame.config: larp reads
  # Game/TitleId and keeps saves under it (crates/larp-hle/src/runtime.rs,
  # Title::saves). Hardcoded, because nothing here can discover it before the
  # game is installed; link_saves fails if the installed dump names another.
  title-id = "7952987A";

  # Villain-GH/victory-mods, commit a2b16b0: that repo's three larp patches,
  # applied in upstream's order. 0001 (heap) is on by itself; 0002 first person
  # and 0003 speedometer are switch-gated in the patches, but the play case turns
  # them on by default (see the GTA6_FP / GTA6_SPEEDO handoff there).

  # AMD view heap: larp's replacement shaders (target/shader-replace, which this
  # runner links next to larp.exe) have the portable 1,000,000-view heap's slots
  # built in, but upstream picks the larger uncapped heap when the card fits it.
  # On RDNA3 those fixed slots then hold other views, so lighting and the
  # ray-traced shadows read garbage and the world comes out black -- relic's
  # exact card. The patch forces the portable heap; LARP_VIEW_HEAP=uncapped opts
  # back out. Remove when upstream larp couples the replacement shaders to the
  # heap it actually allocates.
  view-heap-amd = fetchpatch {
    url = "https://github.com/Villain-GH/victory-mods/raw/a2b16b0c02ae83bead57c4a6d3b180eac19e84e2/larp/0001-AMD-always-create-the-portable-1-000-000-view-heap-L.patch";
    hash = "sha256-eipyu15igSkAYEcnBz92KmlFchYjDtLxkUUIfYSQN5g=";
  };

  # First person (View's fourth step, hooked through the title's own toggle,
  # like the VIctory first-person patch). A runtime patch, off unless
  # LARP_FIRST_PERSON=1 reaches larp.exe -- see the GTA6_FP handoff on runner-src
  # and the play case. A larp bump that moves apps/larp/src/run.rs or
  # crates/larp-loader/src/lib.rs fails applyPatches on purpose.
  first-person-mod = fetchpatch {
    url = "https://github.com/Villain-GH/victory-mods/raw/a2b16b0c02ae83bead57c4a6d3b180eac19e84e2/larp/0002-First-person-as-View-s-fourth-step-LARP_FIRST_PERSON.patch";
    hash = "sha256-gzMlfD195Vlo56brrn3nv894mBTcMIQ67l/oKU3gAPU=";
  };

  # Speedometer: a transparent round dial (needle, speed, fuel/battery, NOS)
  # drawn over the game. Off unless LARP_SPEEDOMETER=1|mph|kmh reaches larp.exe
  # -- see the GTA6_SPEEDO handoff below and the play case. All in larp-gpu: a
  # larp bump that moves crates/larp-gpu/src/{overlay,planes,lib}.rs fails
  # applyPatches on purpose.
  speedometer-mod = fetchpatch {
    url = "https://github.com/Villain-GH/victory-mods/raw/a2b16b0c02ae83bead57c4a6d3b180eac19e84e2/larp/0003-Speedometer-transparent-round-dial-with-RPM-NOS-and-.patch";
    hash = "sha256-TsxXppRF76C7FgePbDXf85Wz5A03K2homwhMIOn4h2k=";
  };

  # The mod switch table, and both halves of their handoff: what the play case
  # parks and what the launcher copy re-arms. Add a switch there, not here.
  launch-env = import ./launch-env.nix { inherit lib; };

  # The copy the launcher installs. launch-linux.sh scrubs every inherited
  # LARP_* var and re-exports only its allowlist, which knows none of the mod
  # switches, so the switches set by
  # `gta6 play LARP_FIRST_PERSON=1 LARP_SPEEDOMETER=mph` would never reach
  # larp.exe. The play case parks them in bare GTA6_* names the scrub leaves
  # alone, and launch-env.reExport re-arms them in the launcher copy.
  # Anchored on the LARP_FRAME_RATE re-export: a bump that rewords that line
  # fails here, by design. (It is not the last re-export -- the allowlist
  # keeps going with LARP_OWNED_DURABLES, LARP_SHADER_OPT and friends; the
  # anchor only has to stay one-of-a-kind.)
  # The DualSense's own speaker and actuator coils over Bluetooth, in larp's
  # Rust: a `0x36` report container (Opus for the speaker, a 64-sample waveform
  # for the coils) written to the pad's hidraw node, since a Bluetooth pad
  # exposes no audio endpoint for the USB path to play on. Ours, not upstream's,
  # so it lives in patches/ rather than coming from fetchpatch. It reads the
  # SUBWOOFER switches below and needs no new build input: larp already depends
  # on the pure-Rust `opus-pure` for xapu.dll's Opus streams. A larp bump that
  # moves crates/larp-loader/src/{sony_pad,haptics,pad_audio,lib}.rs or the
  # larp-loader manifest fails applyPatches on purpose; rebase the patch then.
  # `git -C <larp> diff` of Boss's tree at the pin is the starting point.
  # --fuzz=0: GNU patch otherwise tolerates context drift, and a drifted
  # third-party hunk is exactly the silent break.
  runner-src = applyPatches {
    name = "${pname}-${version}";
    inherit src;
    patches = [
      view-heap-amd
      first-person-mod
      speedometer-mod
      ../patches/larp-bt-audio.patch
    ];
    patchFlags = [
      "-p1"
      "--fuzz=0"
    ];
    postPatch = ''
      # The tree commits prebuilt vkd3d-proton DLLs; ../vkd3d.nix builds that
      # pair at the pin, so the copy the runner syncs stays source-only.
      rm -rf vkd3d-proton
      patchShebangs .
      substituteInPlace launch-linux.sh \
        --replace-fail \
          ${lib.escapeShellArg launch-env.anchor} \
          ${lib.escapeShellArg launch-env.reExport}
      ${launch-env.check}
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

  # vkd3d-proton at the commit README-LINUX.md names (guarded in the build),
  # with that README's two patches applied, instead of the prebuilt pair the
  # tree commits. larp is a VIctory fork and pins the same commit; the patch
  # pair is larp's own (Wave32 cap, typed-UAV coherence), so this build is not
  # the bytes upstream ships -- nixpkgs' MinGW toolchain and its own flags.
  # They land in bin/, and the two DLLs go to the runner root as vkd3d-proton/
  # because that is the one place launch-linux.sh looks for a patched build.
  vkd3d = callPackage ../vkd3d.nix {
    pname = "${pname}-vkd3d";
    inherit version;
    runner-src = src;
    rev = vkd3d-rev;
    srcHash = vkd3d-src-hash;
    pinFile = "README-LINUX.md";
    pinTexts = [
      "commit `${lib.substring 0 12 vkd3d-rev}`"
      "`subprojects/dxil-spirv` at `b540c8a2484e`"
    ];
    patches = [
      {
        patch = "${src}/patches/vkd3d-proton-wave32.patch";
        dir = null;
      }
      {
        patch = "${src}/patches/dxil-spirv-typed-uav-coherence.patch";
        dir = "subprojects/dxil-spirv";
      }
    ];
  };
  vkd3d-dlls = linkFarm "${pname}-vkd3d-dlls" [
    {
      name = "d3d12.dll";
      path = "${vkd3d}/bin/d3d12.dll";
    }
    {
      name = "d3d12core.dll";
      path = "${vkd3d}/bin/d3d12core.dll";
    }
  ];

  # The prebuilt pairs pinned trees themselves carried, which this recipe used
  # to ship, for as long as a runner state dir can still hold one: sync_runner
  # replaces exactly these bytes with the link to the store build. Add the pair
  # a larp bump leaves behind here, so a state dir that never ran the store build
  # still migrates; any other bytes are the user's and are left alone.
  shipped-vkd3d-pairs = [
    [
      "492481148cbd85f5c52d5e3e8e67b185752774954d5453f84de59130eb2c8578"
      "7f991a6ace02baf6c7cdef621d6567564daca54eec8f9c713cfe1bd771014b8c"
    ]
  ];

  # The gta6master trainer (MIT): a loader that injects gta6master.dll into the
  # runner process owning the game window. larp is a VIctory fork and runs the
  # same title dump this trainer was checked against, so the injected native
  # runtime has the same image to hook. What differs is the runner's own file
  # name: the loader only accepts a process image called victory.exe, which is
  # the name play gives this build (trainer_exe, and runner-exe below).
  gta6master-app = callPackage ../gta6master.nix {
    inherit pname version;
  };
  runner-exe = gta6master-app.passthru.runner-exe;

  # DXVK's Windows DLLs, from the release archive rather than nixpkgs' dxvk:
  # this package is evaluated in several package sets, and the top-level dxvk
  # there is not one shape (relic's host set carries a dxvk with no MinGW DLL
  # passthru at all), while the x64/dxgi.dll + x64/d3d11.dll pair below is what
  # the sibling ../xmem runner's own setup.sh downloads. Same pin, and larp's
  # tree names no DXVK of its own: it takes whatever $PROTON ships.
  dxvk-version = "3.1.1";
  dxvk = fetchurl {
    url = "https://github.com/doitsujin/dxvk/releases/download/v${dxvk-version}/dxvk-${dxvk-version}.tar.gz";
    sha256 = "40565b4a724aadc4433fa4e010b4b23916d9b1f1baeee64e17186db94f54e608";
  };

  # The Proton-shaped directory launch-linux.sh wants: wine and wineserver
  # from nixpkgs (GE-Proton is an FHS build and dies at /lib/ld-linux.so.2
  # on NixOS), and DXVK's DLLs under lib/wine/dxvk/x86_64-windows where its
  # first probe looks. d3d12 is the patched vkd3d-proton pair linked into the
  # runner root, which the launcher installs into the prefix from there.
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
      printf 'gta6-larp (nixpkgs wine %s + DXVK %s)\n' \
        "${wine.version}" "${dxvk-version}" > $out/version
      runHook postInstall
    '';
    meta.license = with lib.licenses; [
      lgpl21Plus
      zlib
    ]; # wine, dxvk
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
      # Pin guard: a runner bump that moves the DXC pin fails the build on
      # purpose. The vkd3d-proton pin is guarded in ../vkd3d.nix, where that
      # runner's own patches are applied to the commit its README names.
      grep -qF -- '71ee050836a94a9086dd8dfae37c7aa82e7bec55743f4601c3c38d6fb648f005' ${src}/build.sh ||
        { echo "larp's build.sh no longer pins that DXC sha256" >&2; exit 1; }
      grep -qF -- 'linux_dxc_2026_11_25.x86_x64.tar.gz' ${src}/build.sh ||
        { echo "larp's build.sh no longer names that DXC asset" >&2; exit 1; }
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
    # launcher write into it. The launcher's .larp-root policy self-ignores
    # cache/, data/, logs/ and prefix/ (launch-linux.sh:527); bin/ (the
    # --deploy dir), local/ (the trainer, see its case) and vkd3d-proton/ (the
    # store-built DLL pair, a link) are ours, added for the same reason: rsync
    # --delete would wipe them every sync. options.ini is the user's tuning,
    # game-dir.txt upstream's own.
    sync_runner() {
      mkdir -p "$runner/deps"
      rsync -a --delete --chmod=u+w,go-w \
        --exclude /deps --exclude /target --exclude /bin --exclude /local \
        --exclude /cache --exclude /data --exclude /logs --exclude /prefix \
        --exclude /options.ini --exclude /game-dir.txt \
        --exclude /vkd3d-proton \
        --exclude /.gta6-build-tree \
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
      # The patched vkd3d-proton pair, built from the pin, where launch-linux.sh
      # looks for it. A real directory here is the prebuilt copy a pinned tree
      # carried, which this recipe used to ship: one of the pairs this file names
      # is replaced with the link, and anything else is left alone with its
      # hashes printed, so removing it is a decision the user can actually make.
      vdir="$runner/vkd3d-proton"
      if [[ -e "$vdir" && ! -L "$vdir" ]]; then
        for f in d3d12.dll d3d12core.dll; do
          if [[ ! -f "$vdir/$f" ]]; then
            printf '%s holds no %s: rm -rf "%s" to use the store-built vkd3d-proton\n' \
              "$vdir" "$f" "$vdir" >&2
            exit 1
          fi
        done
        found="$(sha256sum "$vdir/d3d12.dll" | cut -d' ' -f1) $(sha256sum "$vdir/d3d12core.dll" | cut -d' ' -f1)"
        pairs=(${
          lib.concatMapStringsSep " " (p: "\"${lib.elemAt p 0} ${lib.elemAt p 1}\"") shipped-vkd3d-pairs
        })
        for pair in "''${pairs[@]}"; do
          if [[ "$pair" == "$found" ]]; then
            rm -rf "$vdir"
            break
          fi
        done
        if [[ -e "$vdir" ]]; then
          printf '%s holds d3d12.dll %s and d3d12core.dll %s, which this recipe does not recognize: rm -rf "%s" to use the store-built vkd3d-proton\n' \
            "$vdir" "''${found% *}" "''${found#* }" "$vdir" >&2
          exit 1
        fi
      fi
      ln -sfn ${vkd3d-dlls} "$vdir"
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
    # Title::saves). Link that to the saves every runner shares. A dump with
    # a different TitleId writes saves under a dir this link never reaches,
    # so check the hardcoded title-id against the dump's own config.
    link_saves() {
      local saves="$runner/data/${title-id}/saves" cfg id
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

    # gta6master finds its target by process image name (it calls
    # QueryFullProcessImageNameW and a Toolhelp pass): it injects only into a
    # runner called victory.exe, so this runner's play always goes through that
    # name. A hard link, not a copy: nothing can drift out of date, and the
    # link is redone when build.sh --deploy replaces larp.exe with a new inode.
    # Nothing in larp reads its own file name (current_exe() is only ever used
    # for the folder it sits in), and launch-linux.sh treats larp.exe as the
    # default EXE_PATH, which LARP_EXE replaces.
    trainer_exe() {
      local me="$bin_dir/larp.exe" alt="$bin_dir/${runner-exe}"
      # Nothing to alias before the first build: launch-linux.sh has its own
      # "larp.exe not found, run ./build.sh" for that.
      [[ -f "$me" ]] || return
      if [[ -e "$alt" && "$(stat -c %i "$alt")" == "$(stat -c %i "$me")" ]]; then
        return
      fi
      ln -f "$me" "$alt" 2>/dev/null || cp -f "$me" "$alt"
      printf 'linked %s to larp.exe: gta6master only injects into that name\n' "$alt"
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

    cmd="''${1:-}"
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
        # rsync copies the store tree with its epoch (1969) mtimes, and target/
        # survives every sync (--exclude /target), so a re-synced source always
        # looks older than the last build and cargo no-ops: gta6 setup "finishes
        # in 0.16s" and build.sh just redeploys the stale larp.exe. Drop target/
        # when the pinned tree's store path changed (rev or mod bump) so build.sh
        # recompiles against it; a same-tree setup stays incremental.
        if [[ "$(cat "$runner/.gta6-build-tree" 2>/dev/null)" != "${runner-src}" ]]; then
          echo "source tree changed: clearing target/ for a clean build"
          rm -rf "$runner/target"
          printf '%s\n' "${runner-src}" > "$runner/.gta6-build-tree"
        fi
        setup_sdk
        setup_prefix
        link_saves
        echo "building larp (thin-LTO release: minutes, not hours)"
        # The build's memory cap: the release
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
        # cache/*/pipelines during play (larp-hle/modules/d3d12x.rs,
        # pipeline::use_pipeline_cache). Nothing to prebuild; keep the step
        # a no-op so the launcher's sequence still runs.
        echo "larp builds its pipelines while playing; nothing to warm"
        ;;
      play)
        sync_runner
        place_run_deps
        link_saves
        # Always the trainer's name, so gta6 trainer works on any play. Before
        # the first build there is no binary to alias, and launch-linux.sh's
        # own default (and its "run ./build.sh" error) stands.
        trainer_exe
        if [[ -f "$bin_dir/${runner-exe}" ]]; then
          export LARP_EXE="$bin_dir/${runner-exe}"
        fi
        # launch-linux.sh owns the prefix, the vkd3d-proton and DXVK DLLs,
        # the native d3dcompiler_47 install, the DualSense direct-HID stack,
        # the netns isolation and the log. Inside its unshare -rn (-r: root
        # in the namespace) the runner reaches /dev/hidrawN for the
        # DualSense regardless of host udev ACLs.
        cpus=$(vcache_cpus)
        export GAME_DIR="$GTA6_GAME"
        # Park the mod switches (their table is launch-env.nix) in the bare
        # GTA6_* names launch-linux.sh does not scrub; its copy re-arms them.
        # First person (1) and the mph dial are ON by default; the dial's
        # DEMO/LAYOUT/SCALE are opt-in: LARP_SPEEDOMETER_DEMO=1,
        # LARP_SPEEDOMETER_LAYOUT=dial|man6, LARP_SPEEDOMETER_SCALE=1.25.
        # Metric dial with `LARP_SPEEDOMETER=kmh`. Caveat: this dump binds the
        # title's first-person toggle to no input, so the View cycle walks you
        # into first person but nothing walks you back out -- the exit is
        # `gta6 play LARP_FIRST_PERSON=0`.
        ${lib.replaceStrings [ "\n" ] [ "\n    " ] launch-env.park}
        if [[ -n "$cpus" ]]; then
          exec taskset -c "$cpus" "$runner/launch-linux.sh" "$@"
        fi
        exec "$runner/launch-linux.sh" "$@"
        ;;
      trainer)
        sync_runner
        # Injecting means talking to the game's wineserver: wine keys its
        # session socket on the prefix and the uid it runs as, and
        # launch-linux.sh starts the game as uid 0 in its own netns. Ask the
        # same question of the process table, the same way the VIctory runners
        # do, but under bin/ (where build.sh --deploy puts the binary).
        if ! pgrep -f "$bin_dir/[^ ]*\\.exe" >/dev/null; then
          printf 'the game is not running: gta6 play first, then gta6 trainer\n' >&2
          exit 2
        fi
        if ! pgrep -f "$bin_dir/${runner-exe}" >/dev/null; then
          # A hand-run launch-linux.sh, which picks bin/larp.exe by default.
          printf 'the game runs as larp.exe: gta6 play runs it as %s, the name gta6master injects into\n' "${runner-exe}" >&2
          exit 2
        fi
        # gta6master writes its log, settings and Lua scripts beside the DLL,
        # so it runs from a writable copy, not the store link. local/ is this
        # launcher's (rsync keeps it, like bin/), so it starts out missing.
        # No --delete: --delete would wipe those user files on every run;
        # a plain overwrite only refreshes what the pin ships.
        mkdir -p "$runner/local"
        rsync -a --chmod=u+w,go-w \
          ${gta6master-app}/ "$runner/local/gta6master/"
        # The trainer's menu is a Win32/D3D11 window drawn inside the game
        # process, so that process needs a d3d11 that handshakes with the DXVK
        # dxgi already loaded there: wine's builtin d3d11 aborts otherwise.
        # launch-linux.sh owns the override for the game's session (its own
        # d3d11=n,b), so unlike the VIctory runners nothing has to be written
        # into the registry here; setup installs DXVK's d3d11.dll, and a
        # prefix that missed it gets it now, for the next play.
        if [[ ! -f "$prefix/system.reg" ]]; then
          printf 'no larp prefix at %s: gta6 setup first\n' "$prefix" >&2
          exit 2
        fi
        if [[ ! -f "$prefix/drive_c/windows/system32/d3d11.dll" ]]; then
          install -m 644 "$PROTON/lib/wine/dxvk/x86_64-windows/d3d11.dll" \
            "$prefix/drive_c/windows/system32/"
          printf 'added DXVK d3d11.dll to the prefix: restart the game (gta6 play), then gta6 trainer\n' >&2
          exit 2
        fi
        # The same wine and the same prefix the game's session uses.
        export WINEPREFIX="$prefix" WINESERVER="$PROTON/bin/wineserver"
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
        # uid 0 and a private netns, as launch-linux.sh gives the game, so
        # wine joins that session instead of starting a second wineserver on a
        # prefix the game holds. No mount namespace: the game has none either,
        # and the display sockets and the prefix path stay exactly as they are.
        # Assumes the game really runs that way: launch-linux.sh only wraps it
        # in unshare -rn when unshare works, and LARP_NO_NETNS=1 skips the
        # netns. Either way that session is keyed by a different uid/namespace,
        # this one will not join it, and the CLI reports no game window.
        # the tail arg slice belongs to the inner sh, on purpose
        # shellcheck disable=SC2016
        exec unshare -rn \
          sh -c 'cd "$1/local/gta6master" && exec "$2" "$3" "''${@:4}"' x \
          "$runner" "$PROTON/bin/wine" "$prog" "$@"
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
      vkd3d
      vkd3d-dlls
      deps
      ;
    description = "larp Xbox Series recompile (VIctory fork, rad ${
      lib.substring 0 7 (src.rev or version)
    }; Linux/RADV/DualSense fixes native, HDR unused here)";
  };
}

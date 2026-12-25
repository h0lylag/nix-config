{
  lib,
  stdenv,
  fetchurl,
  cmake,
  ninja,
  glslang,
  vulkan-headers,
  vulkan-loader,
  pengvin,
}:

# AMD Ray Regeneration as `pengvin setup ray-regeneration` builds it
# (apps/pengvin/src/setup/rr.rs): AMD's denoiser DLL and the bridge that runs it
# on Vulkan. The digests are upstream's own, since they go into the stamp that
# PengVIn compares to decide whether to rebuild.
let
  dll = "amd_fidelityfx_denoiser_dx12.dll";
  dllSha256 = "4ca5182d5c8a855441e0c82673716e4776f9afcfadfdb4225d2fc6113b0f853c";
  licenseSha256 = "32357259b965d6a8001e9e508ba60eda6034027c5923a7d226ffbaff813c2bfb";

  fidelityfx =
    path: sha256:
    fetchurl {
      url = "https://raw.githubusercontent.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/7539ae8b6568ad29ed78a753404351daf3b5cca7/Kits/FidelityFX/${path}";
      inherit sha256;
    };

  # Both lists keep the order of rr.rs, which the stamp depends on.
  archives = [
    {
      repo = "HansKristian-Work/dxil-spirv";
      rev = "53aac41815f8203dff4e081969438ed5063dbff3";
      sha256 = "c44afc2acdefcfa9cef106eb93bdecc62c768f86467d132d57ff3066d0d5494e";
      target = "dxil-spirv";
    }
    {
      repo = "KhronosGroup/SPIRV-Headers";
      rev = "c63848ecf2200425511319fd8bf2c17b751e501e";
      sha256 = "e62af3ae847d3dd4b4cf87ee70a3180bd527594c9f18c20f7434224a2ab20139";
      target = "dxil-spirv/third_party/spirv-headers";
    }
    {
      repo = "doitsujin/dxbc-spirv";
      rev = "d82d9eaa6cab5c7277a6839f328e1b4d2f146894";
      sha256 = "3ff8a9c75845a9b9f3dd0f4fdb82fdbe9d8ee24a31cc6f13473ee62945966022";
      target = "dxil-spirv/subprojects/dxbc-spirv";
    }
  ];
  headers = [
    {
      path = "api/include/ffx_api.h";
      sha256 = "4d9dcf243ef5efbf03340a02f16b51a22053243a22e8a9a0b3ce91c26982b4bf";
    }
    {
      path = "api/include/ffx_api_types.h";
      sha256 = "53f07c113a9ba493f297656e4481b6539aed0afc9f3cc8da682aa477d270c46c";
    }
    {
      path = "denoisers/include/ffx_denoiser.h";
      sha256 = "64deddd5482a302903b06d1a319b83e66d1792f493447204a2356de2d48f3ca5";
    }
  ];

  fetchArchive =
    a:
    fetchurl {
      name = "${baseNameOf a.target}.tar.gz";
      url = "https://codeload.github.com/${a.repo}/tar.gz/${a.rev}";
      inherit (a) sha256;
    };

  digests = map (p: p.sha256) (archives ++ headers);
in
stdenv.mkDerivation {
  pname = "pengvin-ray-regeneration";
  inherit (pengvin) version src;

  unpackPhase = ''
    runHook preUnpack
    cp -r --no-preserve=mode $src/apps/pengvin/src/setup/rr work
    cd work
    ${lib.concatMapStrings (a: ''
      mkdir -p ${a.target}
      tar xzf ${fetchArchive a} --strip-components=1 -C ${a.target}
    '') archives}
    ${lib.concatMapStrings (h: ''
      install -Dm644 ${fidelityfx h.path h.sha256} ${h.path}
    '') headers}
    runHook postUnpack
  '';

  # A source bump that moves upstream's pins must move the ones above. PengVIn
  # itself cannot judge the result here: it is built for znver4, which the
  # builder may not run. COMPILER is upstream's fallback for a glslang without
  # FP8 matrices, which nixpkgs' has.
  postPatch = ''
    upstream=$(sed '/^const COMPILER/,/^);/d' $src/apps/pengvin/src/setup/rr.rs | grep -oE '\b[0-9a-f]{64}\b')
    if [[ "$upstream" != "${lib.concatStringsSep "\n" digests}" ]] \
      || ! grep -q ${dllSha256} $src/crates/pengvin-gpu/src/external/rr.rs \
      || ! grep -q ${licenseSha256} $src/apps/pengvin/src/setup/sdk.rs; then
      echo "PengVIn's Ray Regeneration pins changed: update pengvin-rr.nix" >&2
      exit 1
    fi
    patch --batch --fuzz=0 -p1 -d dxil-spirv -i ../rdna4.patch
  '';

  nativeBuildInputs = [
    cmake
    ninja
    glslang
  ];
  buildInputs = [
    vulkan-headers
    vulkan-loader
  ];

  cmakeFlags = [ (lib.cmakeBool "DXIL_SPIRV_CLI" false) ];
  ninjaFlags = [ "pengvin_rr" ];

  installPhase = ''
    runHook preInstall
    install -Dm755 libpengvin_rr.so -t $out
    install -m644 ${fidelityfx "signedbin/${dll}" dllSha256} $out/${dll}
    install -m644 ${fidelityfx "docs/license.md" licenseSha256} $out/license.md

    # SHA-1 over the embedded sources in rr.rs's order, then the digests.
    setup=$src/apps/pengvin/src/setup
    {
      sed -nE 's/.*include_str!\("([^"]+)"\).*/\1/p' $setup/rr.rs | while read -r file; do
        cat "$setup/$file"
      done
      printf %s ${toString digests}
    } | sha1sum | cut -d' ' -f1 | tr -d '\n' > $out/ray-regeneration.source
    runHook postInstall
  '';

  meta = {
    description = "AMD Ray Regeneration denoiser and PengVIn's Vulkan bridge for it";
    homepage = "https://radicle.xyz/#/rad:z2K8fticzSEZb5PF9YDFk2GHY3V3b";
    # The bridge, the shader translators it links, and AMD's DLL.
    license = with lib.licenses; [
      gpl3Plus
      mit
      unfreeRedistributable
    ];
    sourceProvenance = with lib.sourceTypes; [
      fromSource
      binaryNativeCode
    ];
    platforms = [ "x86_64-linux" ];
  };
}

{
  lib,
  stdenvNoCC,
  fetchurl,
  gnutar,
  xz,
}:

# The Windows DLLs both runners put in the wine prefix: Direct3D from
# GE-Proton, a native shader compiler, and AMD's FidelityFX set. wine itself
# is nixpkgs'; GE-Proton's own is built for FHS distributions.
let
  ge = "GE-Proton11-17";
  proton = fetchurl {
    url = "https://github.com/GloriousEggroll/proton-ge-custom/releases/download/${ge}/${ge}-x86_64.tar.gz";
    hash = "sha256-LqhWt4WF2iaFgJUAHC9B2q5LQYwCTSaqdS57Jg/pTHg=";
  };
  ffx =
    name: hash:
    fetchurl {
      url = "https://raw.githubusercontent.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/v2.4.0/Kits/FidelityFX/signedbin/${name}";
      inherit hash;
    };
in
stdenvNoCC.mkDerivation {
  pname = "gta6-dlls";
  version = ge;

  dontUnpack = true;
  nativeBuildInputs = [
    gnutar
    xz
  ];

  d3dcompiler = fetchurl {
    url = "https://raw.githubusercontent.com/mozilla/fxc2/9aba9b11079303d5577e0e3eb455f4d00f3b5946/dll/d3dcompiler_47.dll";
    sha256 = "4432bbd1a390874f3f0a503d45cc48d346abc3a8c0213c289f4b615bf0ee84f3";
  };
  # The driver DLL behind amdxc64's FSR 4 path (Proton's upscaler manifest
  # lists it as fsr_40_drv).
  amdxcffx = fetchurl {
    url = "https://loathingKernel.github.io/proton-upscalers/amdxcffx64_v4.1.1_398EA93C15D554EFB7ECE1F4CD057554.xz";
    hash = "sha256-Xem22fVHWg8mIuTLzojN5Gxokp2b0LvDU8cAVpl7t3E=";
  };
  ffxLoader = ffx "amd_fidelityfx_loader_dx12.dll" "sha256-4hkdPAgovkXriv/U4+wDePIpOtw0W3cqcXDtzzsCHss=";
  ffxUpscaler = ffx "amd_fidelityfx_upscaler_dx12.dll" "sha256-qtT8zMspCEplX5pPn2E70iyMA/tKD4hAFIzGVDtMys4=";
  ffxFramegen = ffx "amd_fidelityfx_framegeneration_dx12.dll" "sha256-5oQyUvWLA0Gg2A9qILwNhAZD7pW8SMIsrAh0U0RXe7Y=";

  installPhase = ''
    runHook preInstall
    mkdir -p $out/vkd3d $out/dxvk $out/fsr
    tar -xzf ${proton} --strip-components=6 -C $out/vkd3d \
      ${ge}-x86_64/files/lib/wine/vkd3d-proton/x86_64-windows/d3d12.dll \
      ${ge}-x86_64/files/lib/wine/vkd3d-proton/x86_64-windows/d3d12core.dll
    tar -xzf ${proton} --strip-components=6 -C $out/dxvk \
      ${ge}-x86_64/files/lib/wine/dxvk/x86_64-windows/dxgi.dll \
      ${ge}-x86_64/files/lib/wine/dxvk/x86_64-windows/d3d11.dll \
      ${ge}-x86_64/files/lib/wine/dxvk/x86_64-windows/d3d10core.dll
    tar -xzf ${proton} --strip-components=5 -C $out/fsr \
      ${ge}-x86_64/files/lib/wine/x86_64-windows/amdxc64.dll
    cp $d3dcompiler $out/d3dcompiler_47.dll
    cp $ffxLoader $out/fsr/amd_fidelityfx_loader_dx12.dll
    cp $ffxUpscaler $out/fsr/amd_fidelityfx_upscaler_dx12.dll
    cp $ffxFramegen $out/fsr/amd_fidelityfx_framegeneration_dx12.dll
    xz -dc $amdxcffx > $out/fsr/amdxcffx64.dll
    runHook postInstall
  '';

  meta = {
    description = "Direct3D, shader compiler and FidelityFX DLLs for the larp wine prefix";
    license = with lib.licenses; [
      lgpl21Plus
      zlib
      unfreeRedistributable
    ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}

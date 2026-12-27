# Nemotron-Labs-Cascade-3 30B-A3B: Xylolabs' IQ4_NL_M weights, and leventct's DFlash2
# drafter, which is published only as safetensors, converted to GGUF. The converter
# takes the drafter's tokenizer from the original model.
pkgs:
let
  hf =
    repo: rev: file: hash:
    pkgs.fetchurl {
      url = "https://huggingface.co/${repo}/resolve/${rev}/${file}";
      inherit hash;
    };
  target = hf "nvidia/Nemotron-Labs-Cascade-3-30B-A3B" "382ac0c782af4bf77e1648df08cbfd219b99dcf1";
  drafter = hf "leventct/Nemotron-Labs-Cascade-3-30B-A3B-DFlash2" "1f5c1ff56801b2048ac8dbaecb8d7981dc857400";

  targetDir = pkgs.linkFarm "nemotron-cascade-3-tokenizer" {
    "config.json" = target "config.json" "sha256-EMPhBb49Ehl4s7K1c9ksgczC9KBIajVEGOOunL3pTTE=";
    "tokenizer.json" = target "tokenizer.json" "sha256-zdUzTJWg4WBFnD4r3U7IUgC6VnUZBlEPSvz0cT5StfQ=";
    "tokenizer_config.json" =
      target "tokenizer_config.json" "sha256-u22hy4wY893tSV0OtipfL1x3PeKmtmDh9Mmn0/W5WGQ=";
    "special_tokens_map.json" =
      target "special_tokens_map.json" "sha256-jzQge9wRJO/N54PEdfFIje3go+Lew68UqdkGW14GhFM=";
  };
  drafterDir = pkgs.linkFarm "nemotron-cascade-3-dflash2" {
    "config.json" = drafter "config.json" "sha256-G0hArvhktjuoSPHFy73kT1s6EgctHoGy0kt7kU7Ruv0=";
    "model.safetensors" =
      drafter "model.safetensors" "sha256-eb7m+3xhtwyp4O1WfFH/IXMlwp3zag9egAYvl/bHdZA=";
  };

  python = pkgs.python3.withPackages (ps: [
    ps.torch
    ps.transformers
    ps.sentencepiece
    ps.safetensors
    ps.pyyaml
  ]);
in
{
  model =
    hf "Xylolabs/Nemotron-Labs-Cascade-3-30B-A3B-GGUF" "f4c9601bb9bde22c2ed48896b0e57c0cd1782a29"
      "Nemotron-Labs-Cascade-3-30B-A3B-IQ4_NL_M.gguf"
      "sha256-lhM7ZqVlMo6ivVCQjd0TZ40v3fwDG7IIlwMUqITLmCY=";
  draft =
    pkgs.runCommandLocal "Nemotron-Labs-Cascade-3-30B-A3B-DFlash2-BF16.gguf"
      { nativeBuildInputs = [ python ]; }
      ''
        HF_HUB_OFFLINE=1 python ${pkgs.local.valinor.src}/convert_hf_to_gguf.py ${drafterDir} \
          --target-model-dir ${targetDir} --outtype bf16 --outfile $out
      '';
}

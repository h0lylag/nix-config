{
  hf-repo = "unsloth/Qwen4-35B-A3B-GGUF:UD-IQ4_XS";

  no-mmproj-offload = true;

  ctx-size = 262144;
  cache-type-k = "q8_0";
  cache-type-v = "q8_0";
  ubatch-size = 1024;

  fit = "off";
  n-gpu-layers = 99;
  cpu-moe = true;
  moe-cache-mib = 10200;

  spec-type = "draft-mtp";
  spec-draft-n-max = 2;

  temp = 1.0;
  top-p = 0.95;
  top-k = 20;
  min-p = 0.0;
}

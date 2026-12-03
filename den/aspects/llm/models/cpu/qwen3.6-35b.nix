# About 3B active parameters, so the faster of the CPU presets. File names
# are relative to /var/lib/llm-models; see llama-swap-cpu.nix.
{
  model = "Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf";
  # Vision: lets it read pictures.
  mmproj = "Qwen3.6-35B-A3B-mmproj-BF16.gguf";

  ctx-size = 131072;

  temp = 0.6;
  top-p = 0.95;
  top-k = 20;
  min-p = 0.0;
}

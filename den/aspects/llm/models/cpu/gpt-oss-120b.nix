# 117B parameters with 5.1B active, in its native MXFP4 (about 63 GB).
# Slower than the Qwen preset, but the stronger model.
{
  # Name the file: the repo also holds EAGLE3 draft models, and without it
  # llama.cpp picked eagle3-gpt-oss-120b-Q8_0.gguf, which it cannot load as
  # a main model ("unknown model architecture: 'eagle3'").
  hf-repo = "ggml-org/gpt-oss-120b-GGUF";
  hf-file = "gpt-oss-120b-MXFP4.gguf";

  # The model's full context. Most of its layers use a 128-token sliding
  # window, so the KV cache stays small.
  ctx-size = 131072;

  # OpenAI's recommended sampling for gpt-oss.
  temp = 1.0;
  top-p = 1.0;
  top-k = 0;
  min-p = 0.0;
}

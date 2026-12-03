# 117B parameters with 5.1B active, in its native MXFP4 (63 GB). Slower
# than the Qwen preset, but the stronger model. The file is
# gpt-oss-120b-MXFP4.gguf from ggml-org/gpt-oss-120b-GGUF; that repo also
# holds EAGLE3 draft models, which are not main models.
{
  model = "gpt-oss-120b-MXFP4.gguf";

  # The model's full context. Most of its layers use a 128-token sliding
  # window, so the KV cache stays small.
  ctx-size = 131072;

  # OpenAI's recommended sampling for gpt-oss.
  temp = 1.0;
  top-p = 1.0;
  top-k = 0;
  min-p = 0.0;
}

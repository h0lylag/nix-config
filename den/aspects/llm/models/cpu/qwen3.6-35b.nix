# About 3B active parameters, so the faster of the CPU presets. File names
# are relative to /var/lib/llm-models; see llama-swap-cpu.nix.
#
# Sampling is Qwen's recommended thinking-mode set for general tasks:
# temp 1.0, top-p 0.95, top-k 20, min-p 0.0, presence-penalty 1.5. For
# precise coding work the model's guide wants temp 0.6 and no presence
# penalty instead.
{
  model = "Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf";
  # Vision: lets it read pictures.
  mmproj = "Qwen3.6-35B-A3B-mmproj-BF16.gguf";

  # The model's full trained context. It is a hybrid - 30 recurrent layers
  # and full attention only every 4th - so 256k costs about 5 GiB of f16 KV
  # cache, against 2.5 GiB at 128k.
  ctx-size = 262144;

  # Qwen's vision encoder is inaccurate below 1024 image tokens; llama-server
  # warns about it at load.
  image-min-tokens = 1024;

  # Generation limit for requests that send no max_tokens. Qwen's guide
  # suggests 32768 output tokens, and a thinking model needs the room: with a
  # small budget it spends it all on reasoning and returns empty content.
  # This also bounds a runaway request well short of the context.
  predict = 32768;

  temp = 1.0;
  top-p = 0.95;
  top-k = 20;
  min-p = 0.0;
  presence-penalty = 1.5;
  # repeat-penalty stays at its default 1.0, which disables it.
}

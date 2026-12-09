# OMP (can1357/oh-my-pi): custom model providers. Its system prompt append and
# persona come from den/aspects/agent-instructions.nix, which this aspect
# includes; each omp host sets local.agents.machineNotes there. Hosts that never
# run omp (the M75q cluster, 343-guilty-spark) omit this aspect.
{ den, ... }:
{
  den.aspects.omp.includes = [ den.aspects.agent-instructions ];

  den.aspects.omp.homeManager =
    {
      config,
      lib,
      ...
    }:
    {
      # MagicDNS name of the host running the local model servers. One name
      # works from every tailnet machine and survives IP reassignment; the
      # servers' ports are the den/aspects/llm/ ones (strata 8081, maya 8099,
      # llama-cpp 8080).
      # relic's strata also answers to this name (STRATA_ALLOWED_HOSTS there),
      # because its DNS-rebinding Host check rejects names it does not know.
      options.local.omp.llmHost = lib.mkOption {
        type = lib.types.str;
        default = "relic.tail97ca.ts.net";
        description = "Host name omp's local LLM providers are reached under.";
      };

      # MagicDNS name of the host running the CPU llama-server router; its
      # presets are the den/aspects/llm/models/cpu ones (port 8090).
      options.local.omp.llmCpuHost = lib.mkOption {
        type = lib.types.str;
        default = "coagulation.tail97ca.ts.net";
        description = "Host name omp's CPU llama-server provider is reached under.";
      };

      # omp's custom-endpoint registry (docs: "Add the endpoint to
      # ~/.omp/agent/models.yml"). Managed here so every omp host gets the same
      # providers; omp's own /model additions would replace the symlink.
      config.home.file.".omp/agent/models.yml" = {
        # The file exists hand-written on backwash and relic, so take it over.
        force = true;
        text = ''
          # Managed by this flake (den/aspects/omp.nix); a home-manager switch
          # replaces local edits. Model metadata: strata /v1/status, Maya's
          # config, and scripts/strata-ab for the context/effort numbers.
          providers:
            strata:
              baseUrl: http://${config.local.omp.llmHost}:8081/v1
              auth: none
              api: openai-completions
              models:
                - id: qwen3.8-flash-next-iq3_s
                  name: Qwen3.8 Flash Next IQ3_S (Strata)
                  reasoning: true
                  input: [text, image]
                  contextWindow: 262144
                  maxTokens: 32768
            maya:
              baseUrl: http://${config.local.omp.llmHost}:8099/v1
              auth: none
              api: openai-completions
              models:
                - id: glm-5.3-flash
                  name: GLM-5.3-Flash Maya-S24 (Maya)
                  reasoning: true
                  thinking:
                    minLevel: low
                    maxLevel: xhigh
                    mode: effort
                  input: [text, image]
                  contextWindow: 262144
                  maxTokens: 65536
                  compat:
                    thinkingFormat: qwen-chat-template
                    qwenTemplateReasoningEffort: true
                    supportsReasoningEffort: true
                    maxTokensField: max_tokens
                    reasoningEffortMap:
                      medium: high
                      xhigh: max
            llama-cpp:
              baseUrl: http://${config.local.omp.llmHost}:8080/v1
              auth: none
              api: openai-completions
              models:
                - id: qwen4-35b
                  name: Qwen4-35B A3B UD-IQ4_XS (relic llama.cpp)
                  reasoning: true
                  thinking:
                    efforts: [low, high, xhigh]
                    mode: effort
                  input: [text, image]
                  contextWindow: 262144
                  maxTokens: 32768
                  compat:
                    thinkingFormat: qwen-chat-template
                    qwenTemplateReasoningEffort: true
                    supportsReasoningEffort: true
                    maxTokensField: max_tokens
                    extraBody:
                      temperature: 0.7
                      top_p: 0.8
                      presence_penalty: 1.5
                    whenThinking:
                      extraBody:
                        temperature: 1.0
                        top_p: 0.95
                        presence_penalty: 0.0
            coagulation:
              baseUrl: http://${config.local.omp.llmCpuHost}:8090/v1
              auth: none
              api: openai-completions
              models:
                - id: qwen3.6-35b
                  name: Qwen3.6-35B A3B Q4_K_XL (coagulation CPU)
                  reasoning: true
                  input: [text, image]
                  contextWindow: 262144
                  maxTokens: 32768
        '';
      };
    };
}

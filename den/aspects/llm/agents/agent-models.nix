# Curated coding models. relic's llama-swap loads whichever of its models a
# request names, one at a time. It also proxies coagulation's, but the agents
# reach those directly, so that they still work while relic is down.
{ llmHost, llmCpuHost }:
let
  relic = "http://${llmHost}:8081/v1";
  # Muse Glimmer always thinks; it has no off level.
  glimmerDefaultEffort = "high";
  glimmerEffort = {
    efforts = {
      low = "low";
      medium = "medium";
      high = "high";
      xhigh = "xhigh";
    };
    defaultEffort = glimmerDefaultEffort;
    kilo.options.reasoningEffort = glimmerDefaultEffort;
    omp = {
      thinking = {
        minLevel = "low";
        maxLevel = "xhigh";
        defaultLevel = glimmerDefaultEffort;
        mode = "effort";
      };
      compat = {
        thinkingFormat = "qwen-chat-template";
        qwenTemplateReasoningEffort = true;
        supportsReasoningEffort = true;
        maxTokensField = "max_tokens";
      };
    };
  };
  qwenEffort = {
    defaultEffort = "medium";
    # Without requiresEffort = false OMP clamps off to the lowest effort.
    omp = {
      thinking = {
        mode = "effort";
        efforts = [
          "low"
          "medium"
          "xhigh"
        ];
        requiresEffort = false;
      };
      compat = {
        thinkingFormat = "qwen-chat-template";
        qwenTemplateReasoningEffort = true;
        supportsReasoningEffort = true;
        maxTokensField = "max_tokens";
      };
    };
    efforts = {
      low = "low";
      medium = "medium";
      xhigh = "xhigh";
      off = "none";
    };
  };
  # Qwen3.6 only supports turning thinking off, not graded effort.
  thinkingSwitch = {
    efforts.off = "none";
    omp.compat = {
      thinkingFormat = "qwen-chat-template";
      qwenTemplateReasoningEffort = false;
      supportsReasoningEffort = false;
      maxTokensField = "max_tokens";
    };
  };
  models = {
    strata = {
      url = relic;
      provider = "Strata";
      id = "qwen3.8-flash-next-iq3_s";
      name = "Qwen3.8 Flash Next IQ3_S (Strata)";
      output = 49152;
    }
    // qwenEffort;
    glimmer = {
      url = relic;
      provider = "Strata Glimmer";
      id = "glimmer-ud-q4_k_xl";
      name = "Muse Glimmer 1.5 30B Q4_K_XL (Strata)";
      output = 65536;
    }
    // glimmerEffort;
    glimmer_abliterated = {
      url = relic;
      provider = "Strata Glimmer Abliterated";
      id = "glimmer-int4-abliterated-strata";
      name = "Muse Glimmer 1.5 30B INT4 Abliterated (Strata)";
      output = 65536;
    }
    // glimmerEffort;
    citri = {
      url = relic;
      provider = "Citri";
      id = "glimmer-int4-citri";
      name = "Muse Glimmer 1.5 30B INT4 (Citri)";
      output = 65536;
    }
    // glimmerEffort;
    citri_abliterated = {
      url = relic;
      provider = "Citri Abliterated";
      id = "glimmer-int4-abliterated-citri";
      name = "Muse Glimmer 1.5 30B INT4 Abliterated (Citri)";
      output = 65536;
    }
    // glimmerEffort;
    coagulation = {
      url = "http://${llmCpuHost}:8090/v1";
      provider = "Coagulation CPU";
      id = "qwen3.6-35b";
      name = "Qwen3.6-35B A3B Q4_K_XL (coagulation CPU)";
      output = 32768;
    }
    // thinkingSwitch;
  };
  input = [
    "text"
    "image"
  ];
  context = 262144;
  limit = m: {
    inherit context;
    inherit (m) output;
  };
in
{
  omp = builtins.mapAttrs (_: m: {
    baseUrl = m.url;
    auth = "none";
    api = "openai-completions";
    models = [
      (
        {
          inherit (m) name id;
          inherit input;
          reasoning = true;
          contextWindow = context;
          maxTokens = m.output;
        }
        // (m.omp or { })
      )
    ];
  }) models;

  # The agents' default pick, as OpenCode's `model` string.
  default = "strata/${models.strata.id}";

  opencode = builtins.mapAttrs (key: m: {
    name = m.provider;
    package = "aisdk:@ai-sdk/openai-compatible";
    settings = {
      baseURL = m.url;
      apiKey = "none";
    }
    // (if key == "coagulation" then { timeout = false; } else { });
    models.${m.id} = {
      inherit (m) name;
      limit = limit m;
      compatibility.reasoningField = "reasoning_content";
      capabilities = {
        inherit input;
        output = [ "text" ];
        tools = true;
        reasoning.supported = true;
      };
      # The AI SDK sends variant bodies to the wire unchanged.
      variants = builtins.map (effort: {
        id = effort;
        body.reasoning_effort = m.efforts.${effort};
      }) (builtins.attrNames m.efforts);
    }
    // (if m ? defaultEffort then { body.reasoning_effort = m.defaultEffort; } else { });
  }) models;

  kilo = builtins.mapAttrs (key: m: {
    name = m.provider;
    npm = "@ai-sdk/openai-compatible";
    options = {
      baseURL = m.url;
    }
    // (if key == "coagulation" then { timeout = false; } else { });
    models.${m.id} = {
      inherit (m) name;
      reasoning = true;
      tool_call = true;
      modalities = {
        inherit input;
        output = [ "text" ];
      };
      limit = limit m;
      # The AI SDK converts reasoningEffort to the wire key reasoning_effort.
      variants = builtins.mapAttrs (_: effort: { reasoningEffort = effort; }) m.efforts;
    }
    // (m.kilo or { });
  }) models;
}

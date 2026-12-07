# OMP (can1357/oh-my-pi) system prompt append. omp reads
# ~/.omp/agent/APPEND_SYSTEM.md as plain text and renders it after its built-in
# instructions (discovered config; --append-system-prompt overrides it). The
# rules here are shared by every machine that runs omp; each such host includes
# this aspect and sets local.omp.machineNotes with its own hardware facts.
# Hosts that never run omp (the M75q cluster, 343-guilty-spark) omit it.
{
  den.aspects.omp.homeManager =
    { config, lib, ... }:
    {
      # No default: an omp host that forgets its hardware facts would silently
      # get a machine-agnostic prompt.
      options.local.omp.machineNotes = lib.mkOption {
        type = lib.types.str;
        description = "Per-machine header prepended to omp's APPEND_SYSTEM.md.";
      };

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

      config.home.file.".omp/agent/APPEND_SYSTEM.md" = {
        # The path exists hand-written on relic, so take it over.
        force = true;
        text =
          let
            # The machine the LLM servers live on, as a bare name matching the
            # backticks in each host's machineNotes.
            modelMachine = lib.head (lib.splitString "." config.local.omp.llmHost);
          in
          lib.concatStringsSep "\n" (
            lib.filter (s: s != "") [
              config.local.omp.machineNotes
              ''
                ## Local model constraints

                - The LLM model servers run on `${modelMachine}`. If you are
                  working on `${modelMachine}`, be careful: the model holds most
                  of the machine's memory with swap off, and big builds, parallel
                  agent sessions, or a second model can stall inference or crash
                  the machine. Check free memory before any build; caps bigger
                  than free memory protect nothing.
                - The models serve one conversation at a time, tailnet-wide; other
                  clients queue. Never fan out subagents or parallel sessions.
                - Switching `${modelMachine}`'s configuration can restart the model
                  and end your turn: run the switch detached, logging to a file.

                ## Nix

                - The NixOS system configuration lives in `/etc/nixos`. When doing work
                  there, read `/etc/nixos/AGENTS.md` first and follow it.
                - For any Nix or NixOS work, load the `nix` skill first and follow it. It
                  covers option and package lookups, the local flake fallbacks, and the
                  validate-and-report workflow; it also points to the `den` skill.

                ## Git

                - Leave commits to the user. Never push to any remote unless the user explicitly requests it.
                  Each push needs its own request: a yes to one push does not cover later ones.
                - Suggest an appropriate commit message when changes are ready.
                  - Use a concise Conventional Commit summary with bullets for notable changes when useful.
                  - Do not include validation, test results, linting, formatting, or other verification status.
                  - Do not include co-attribution.

                ## GitHub

                - All GitHub API work goes through the `gh` CLI, never curl or an
                  MCP. Filter with `--jq`; fetch file contents with
                  `-H "Accept: application/vnd.github.raw+json" repos/o/r/contents/<path>?ref=<rev>`.
                - Two traps: search needs `-X GET` (fields otherwise force POST),
                  and `--paginate --slurp` already returns one JSON array — pipe to
                  plain `jq '[.[].data...]'`, never `jq -s`.
              ''
            ]
          )
          + "\n";
      };
    };
}

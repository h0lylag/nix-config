# Kilo Code (the VS Code extension's `kilo` CLI, an OpenCode fork). Kilo merges
# every file in ~/.config/kilo, and kilo.jsonc beats kilo.json. This aspect owns
# kilo.json, a read-only store symlink holding the shared providers, MCP
# servers and compaction settings, so every host that includes it stays in
# step. kilo.jsonc stays an ordinary writable file for what Kilo saves itself
# at runtime, such as the selected model, and overrides this file key by key.
# Keep stale copies of the managed settings out of kilo.jsonc, or they win.
#
# Kilo's AGENTS.md and PERSONALITY.md come from den/aspects/agent-instructions.nix;
# `instructions` below lists the persona, since Kilo loads only one global
# AGENTS.md.
{ den, ... }:
{
  den.aspects.kilo.includes = [ den.aspects.agent-instructions ];

  den.aspects.kilo.homeManager =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.local.kilo;
      jsonFormat = pkgs.formats.json { };
    in
    {
      options.local.kilo = {
        # One MagicDNS name works from every tailnet machine, relic included.
        # relic's strata answers to it (STRATA_ALLOWED_HOSTS there). The ports
        # are the den/aspects/llm/ ones.
        llmHost = lib.mkOption {
          type = lib.types.str;
          default = "relic.tail97ca.ts.net";
          description = "Host name Kilo's strata provider is reached under.";
        };

        llmCpuHost = lib.mkOption {
          type = lib.types.str;
          default = "coagulation.tail97ca.ts.net";
          description = "Host name Kilo's CPU llama-server provider is reached under.";
        };
      };

      config.xdg.configFile."kilo/kilo.json".source = jsonFormat.generate "kilo.json" {
        "$schema" = "https://app.kilo.ai/config.json";
        reasoning_display = "preview";
        terminal_command_display = "collapsed";
        code_edit_display = "collapsed";
        mcp_tool_display = "collapsed";
        disabled_providers = [ ];
        web_search = true;
        instructions = [ "${config.xdg.configHome}/kilo/PERSONALITY.md" ];

        provider = {
          strata = {
            name = "Strata";
            npm = "@ai-sdk/openai-compatible";
            options.baseURL = "http://${cfg.llmHost}:8081/v1";
            models."qwen3.8-flash-next-iq3_s" = {
              name = "qwen3.8-flash-next-iq3_s";
              reasoning = true;
              # Strata serves a CPU vision reader (--vision cpu); without this
              # kilo treats the model as text-only and never sends images.
              modalities = {
                input = [
                  "text"
                  "image"
                ];
                output = [ "text" ];
              };
              limit = {
                context = 262144;
                output = 49152;
              };
              variants = {
                low.reasoning_effort = "low";
                medium.reasoning_effort = "medium";
                xhigh.reasoning_effort = "xhigh";
                off.reasoning_effort = "none";
              };
            };
          };

          # coagulation's llama-swap CPU router, port 8090; presets are served
          # under their file name (den/aspects/llm/models/cpu). A model loads
          # on demand, so the first request after idle is slow, hence
          # timeout = false. Qwen3.6 has no reasoning effort levels: thinking
          # is a binary switch. The server honours reasoning_effort "none" (or
          # chat_template_kwargs enable_thinking false) per request, so only
          # "off" is a real variant; low/medium/xhigh would be ignored.
          coagulation = {
            name = "Coagulation CPU";
            npm = "@ai-sdk/openai-compatible";
            options = {
              baseURL = "http://${cfg.llmCpuHost}:8090/v1";
              timeout = false;
            };
            models."qwen3.6-35b" = {
              name = "Qwen3.6-35B A3B Q4_K_XL (coagulation CPU)";
              reasoning = true;
              tool_call = true;
              modalities = {
                input = [
                  "text"
                  "image"
                ];
                output = [ "text" ];
              };
              limit = {
                context = 262144;
                output = 32768;
              };
              variants.off.reasoning_effort = "none";
            };
          };
        };

        # The model server has one slot, so parallel subagents just queue.
        permission = {
          task = "deny";
          agent_manager = "deny";
          agent_manager_models = "deny";
        };

        mcp = {
          nixos = {
            type = "local";
            command = [ "mcp-nixos" ];
            enabled = true;
          };
          searxng = {
            type = "remote";
            url = "http://100.121.88.122:20830/mcp";
            enabled = false;
          };
          silverbullet = {
            type = "remote";
            url = "https://sb.gravemind.sh/.mcp";
            enabled = true;
          };
        };

        compaction = {
          auto = true;
          threshold_percent = 85;
          prune = true;
          tail_turns = 2;
          preserve_recent_tokens = 8000;
        };
      };
    };
}

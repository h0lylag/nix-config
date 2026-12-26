# Kilo Code (the VS Code extension's `kilo` CLI, an OpenCode fork). Kilo merges
# every file in ~/.config/kilo, and kilo.jsonc beats kilo.json. This aspect owns
# kilo.json, a read-only store symlink holding the shared providers, MCP
# servers and compaction settings, so every host that includes it stays in
# step. kilo.jsonc stays an ordinary writable file for what Kilo saves itself
# at runtime, such as the selected model, and overrides this file key by key.
# Keep stale copies of the managed settings out of kilo.jsonc, or they win.
#
# Kilo's AGENTS.md and PERSONALITY.md come from den/aspects/llm/agents/agent-instructions.nix;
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

        provider = (import ./agent-models.nix cfg).kilo;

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

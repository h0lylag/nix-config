# OpenCode's user configuration. Its AGENTS.md and PERSONALITY.md come from
# den/aspects/agent-instructions.nix, which this aspect includes; `instructions`
# below lists the persona, since OpenCode loads extra instruction files only
# through configuration.
#
# This aspect owns ~/.config/opencode/opencode.json, a read-only store symlink
# holding the shared model, providers, MCP servers and compaction settings, so
# every host that includes it stays in step. OpenCode also merges a writable
# opencode.jsonc from the same directory, and which of the two wins a key is
# unspecified, so the managed key set must stay disjoint from any hand-written
# one. Keep the whole managed shape here.
{ den, ... }:
{
  den.aspects.opencode.includes = [ den.aspects.agent-instructions ];

  den.aspects.opencode.homeManager =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      models = import ./llm/agent-models.nix config.local.opencode;
    in
    {
      options.local.opencode = {
        # One MagicDNS name works from every tailnet machine, relic included.
        # relic's strata also answers to it (STRATA_ALLOWED_HOSTS there). The
        # ports are the den/aspects/llm/ ones.
        llmHost = lib.mkOption {
          type = lib.types.str;
          default = "relic.tail97ca.ts.net";
          description = "Host name OpenCode's strata and maya providers are reached under.";
        };

        llmCpuHost = lib.mkOption {
          type = lib.types.str;
          default = "coagulation.tail97ca.ts.net";
          description = "Host name OpenCode's CPU llama-server provider is reached under.";
        };
      };

      config.xdg.configFile."opencode/opencode.json" = {
        # The file exists hand-written on relic and backwash, so take it over.
        force = true;
        source = (pkgs.formats.json { }).generate "opencode.json" {
          "$schema" = "https://opencode.ai/config.json";
          model = models.default;
          instructions = [ "${config.xdg.configHome}/opencode/PERSONALITY.md" ];

          providers = models.opencode;

          mcp = {
            mcp-nixos = {
              type = "local";
              command = [ "mcp-nixos" ];
              enabled = true;
            };
          };
        };
      };
    };
}

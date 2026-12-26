# Everything the coding agents (Kilo, OpenCode, omp) are told, in one place.
#
# - agent-instructions/rules.md: the shared rules, with @MODEL_MACHINE@ standing
#   for the host the local model servers run on.
# - agent-instructions/opencode.md: rules about OpenCode's own tools, added after
#   the shared ones for OpenCode only.
# - local.agents.machineNotes: per-host facts, set in each host's aspect.
# - secrets/personality.md and personality2.md: the private personas. Muse Glimmer
#   gets the second, every other model the first; agent-instructions/persona.ts
#   picks one by model ID. The repo is public, so it holds only SOPS ciphertext,
#   which sops-nix decrypts at activation. Adding a host that includes this
#   aspect means adding its age key to both files' rules in .sops.yaml, then
#   `sops updatekeys` on them.
#
# None of the tools can choose an instruction file by model, so each loads a
# small plugin that does. OpenCode's adds the persona to the system prompt. Kilo
# and omp read a PERSONALITY.md that holds only a placeholder, which theirs
# fill in, so the persona stays where each tool puts that file.
#
# OpenCode reads ~/.config/opencode/AGENTS.md instead of falling back to Claude.
# Kilo lists PERSONALITY.md under `instructions`. omp renders
# ~/.omp/agent/APPEND_SYSTEM.md after its built-in prompt. All three get the same
# machine notes and rules. The tools' providers and models stay in their own
# aspects, which include this one.
{
  den.aspects.agent-instructions = {
    nixos.sops.secrets = {
      personality = {
        sopsFile = ../../../../secrets/personality.md;
        format = "binary";
        owner = "chris";
      };
      personality2 = {
        sopsFile = ../../../../secrets/personality2.md;
        format = "binary";
        owner = "chris";
      };
    };

    homeManager =
      {
        config,
        lib,
        osConfig,
        pkgs,
        ...
      }:
      let
        cfg = config.local.agents;
        inherit (osConfig.sops) secrets;
        persona = pkgs.replaceVars ./agent-instructions/persona.ts {
          default = secrets.personality.path;
          glimmer = secrets.personality2.path;
        };
        personaPlugin = file: pkgs.replaceVars file { inherit persona; };
        placeholder = "%PERSONA%\n";
        instructions =
          lib.concatStringsSep "\n" (
            lib.filter (s: s != "") [
              cfg.machineNotes
              (lib.replaceStrings [ "@MODEL_MACHINE@" ] [ cfg.modelMachine ] (
                lib.fileContents ./agent-instructions/rules.md
              ))
            ]
          )
          + "\n";
      in
      {
        options.local.agents = {
          # No default: a host that forgets its hardware facts would silently
          # get a machine-agnostic prompt.
          machineNotes = lib.mkOption {
            type = lib.types.str;
            description = "Per-machine facts placed ahead of the shared rules.";
          };

          # Bare host name, matching the backticks in each host's machineNotes.
          # Only relic runs the GPU models that starve the machine of memory.
          modelMachine = lib.mkOption {
            type = lib.types.str;
            default = "relic";
            description = "Host the local LLM model servers run on, named in the rules.";
          };
        };

        config = {
          xdg.configFile."opencode/AGENTS.md".text =
            instructions + "\n" + lib.fileContents ./agent-instructions/opencode.md + "\n";
          xdg.configFile."opencode/plugins/persona.ts".source =
            personaPlugin ./agent-instructions/persona-opencode.ts;

          xdg.configFile."kilo/AGENTS.md".text = instructions;
          xdg.configFile."kilo/PERSONALITY.md".text = placeholder;
          xdg.configFile."kilo/plugins/persona.ts".source =
            personaPlugin ./agent-instructions/persona-kilo.ts;

          home.file.".omp/agent/APPEND_SYSTEM.md" = {
            # The path exists hand-written on relic, so take it over.
            force = true;
            text = instructions;
          };
          home.file.".omp/agent/PERSONALITY.md" = {
            # The file exists hand-written on backwash, so take it over.
            force = true;
            text = placeholder;
          };
          home.file.".omp/agent/extensions/persona.ts".source =
            personaPlugin ./agent-instructions/persona-omp.ts;
        };
      };
  };
}

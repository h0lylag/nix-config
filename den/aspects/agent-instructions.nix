# Everything the coding agents (Kilo, OpenCode, omp) are told, in one place.
#
# - agent-instructions/rules.md: the shared rules, with @MODEL_MACHINE@ standing
#   for the host the local model servers run on.
# - local.agents.machineNotes: per-host facts, set in each host's aspect.
# - secrets/personality.md: the private persona. The repo is public, so it holds
#   only SOPS ciphertext; sops-nix decrypts it at activation and all three tools link
#   the decrypted file as PERSONALITY.md. Adding a host that includes this
#   aspect means adding its age key to the secrets/personality.md rule in
#   .sops.yaml, then `sops updatekeys` on it.
#
# OpenCode reads ~/.config/opencode/AGENTS.md instead of falling back to Claude.
# OpenCode and Kilo list PERSONALITY.md under `instructions`. omp renders
# ~/.omp/agent/APPEND_SYSTEM.md after its built-in prompt. All three get the same
# machine notes and rules. The tools' providers and models stay in their own
# aspects, which include this one.
{
  den.aspects.agent-instructions = {
    nixos.sops.secrets.personality = {
      sopsFile = ../../secrets/personality.md;
      format = "binary";
      owner = "chris";
    };

    homeManager =
      {
        config,
        lib,
        osConfig,
        ...
      }:
      let
        cfg = config.local.agents;
        personality = config.lib.file.mkOutOfStoreSymlink osConfig.sops.secrets.personality.path;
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
          xdg.configFile."opencode/AGENTS.md".text = instructions;
          xdg.configFile."opencode/PERSONALITY.md".source = personality;

          xdg.configFile."kilo/AGENTS.md".text = instructions;
          xdg.configFile."kilo/PERSONALITY.md".source = personality;

          home.file.".omp/agent/APPEND_SYSTEM.md" = {
            # The path exists hand-written on relic, so take it over.
            force = true;
            text = instructions;
          };
          home.file.".omp/agent/PERSONALITY.md" = {
            # The file exists hand-written on backwash, so take it over.
            force = true;
            source = personality;
          };
        };
      };
  };
}

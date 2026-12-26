# OMP (can1357/oh-my-pi): custom model providers. Its system prompt append and
# persona come from den/aspects/llm/agents/agent-instructions.nix, which this aspect
# includes; each omp host sets local.agents.machineNotes there. Hosts that never
# run omp (the M75q cluster, 343-guilty-spark) omit this aspect.
{ den, ... }:
{
  den.aspects.omp.includes = [ den.aspects.agent-instructions ];

  den.aspects.omp.homeManager =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      # MagicDNS name of the host running the local model servers. One name
      # works from every tailnet machine and survives IP reassignment; the
      # servers' ports are the den/aspects/llm/ ones (strata 8081, maya 8099).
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
        source = (pkgs.formats.yaml { }).generate "models.yml" {
          providers = (import ./agent-models.nix config.local.omp).omp;
        };
      };
    };
}

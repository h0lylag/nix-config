# llm-eval: tool-calling, shell and coding benchmarks for the local models. Each
# benchmark is pinned, so that scores stay comparable over time.
{ ... }:
{
  den.aspects.llm-evals.homeManager =
    { lib, pkgs, ... }:
    let
      llmHost = "relic.tail97ca.ts.net";
      agentModels = import ../agents/agent-models.nix {
        inherit llmHost;
        llmCpuHost = "coagulation.tail97ca.ts.net";
      };

      # The agents' provider keys as model@engine. A key missing here keeps its own name.
      names = {
        strata = "qwen3.8-flash@strata";
        glimmer_abliterated = "glimmer@strata";
        citri_abliterated = "glimmer@citri";
        pyroclast_glimmer = "glimmer@pyroclast";
        pyroclast_nemochonk = "nemochonk@pyroclast";
        valinor = "nemotron@valinor";
        coagulation = "qwen3.6-35b@coagulation";
      };

      # The coding agents' models with the agents' default effort, so that a score
      # reflects how the model is used.
      fromAgents = lib.mapAttrs' (
        key: provider:
        let
          id = lib.head (lib.attrNames provider.models);
          model = provider.models.${id};
        in
        lib.nameValuePair (names.${key} or key) {
          inherit id;
          url = provider.settings.baseURL;
          context = model.limit.context;
          effort = model.body.reasoning_effort or null;
        }
      ) agentModels.opencode;

      # llama.cpp's presets, which the agents do not list.
      fromLlamaCpp = lib.mapAttrs' (
        preset: flags:
        lib.nameValuePair "${preset}@llama-cpp" {
          id = "${preset}-llama-cpp";
          url = "http://${llmHost}:8081/v1";
          context = flags.ctx-size;
          effort = null;
        }
      ) (import ../presets.nix lib ../models/gpu);

      models = (pkgs.formats.json { }).generate "llm-eval-models.json" (fromAgents // fromLlamaCpp);

      deepSwe = pkgs.fetchFromGitHub {
        owner = "datacurve-ai";
        repo = "deep-swe";
        rev = "0b9fabbb63b9104d678fe965e1632f2dd9eaa2ea";
        hash = "sha256-xJ8BZvpJUolJoJJWdDFdcA7/QIl9Dgf/uVbJbycDruA=";
      };

      terminalBench = pkgs.fetchFromGitHub {
        owner = "kyuz0";
        repo = "terminal-bench-mini";
        rev = "b029979daf30bbcbd292b69ff4e00a04ae6ce7be";
        hash = "sha256-bF6dcQG4VyJgTXzAi/ST22RuySOpqT46KaOk7w0IRi8=";
      };

      # Both container benchmarks copy files with `docker compose cp`, which keeps the
      # numeric owner. Rootless Podman cannot map that owner into the next container,
      # so the copy fails; `podman cp` gives the files to the container's user.
      dockerShim = pkgs.writeShellApplication {
        name = "docker";
        text = builtins.readFile ./docker-shim.sh;
      };

      llm-eval = pkgs.writeShellApplication {
        name = "llm-eval";
        runtimeInputs = [
          pkgs.curl
          pkgs.jq
          pkgs.python3
          pkgs.uv
        ];
        runtimeEnv = {
          MODELS = models;
          DEEP_SWE = deepSwe;
          TERMINAL_BENCH = terminalBench;
          TERMINAL_BENCH_REV = terminalBench.rev;
          PIER_LAUNCHER = ./pier.py;
          DOCKER_SHIM = "${dockerShim}/bin";
          # podman-compose lacks the --project-directory option that both benchmarks pass.
          PODMAN_COMPOSE_PROVIDER = lib.getExe pkgs.docker-compose;
          PODMAN_COMPOSE_WARNING_LOGS = "false";
          # uv resolves the benchmarks' dependencies as of this day.
          UV_EXCLUDE_NEWER = "2026-12-26T00:00:00Z";
        };
        text = builtins.readFile ./llm-eval.sh;
      };
    in
    {
      home.packages = [ llm-eval ];
    };
}

# relic's model server: llama-swap on port 8081 is the one endpoint for every
# engine. It starts the model a request names and stops the loaded one first, as
# only one fits the GPU. Nothing is loaded until the first request. An engine that
# listens on its own port would compete for the GPU, so add it to ./engines as a
# file that returns llama-swap model entries.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  port = 8081;
  tailnetName = "relic.tail97ca.ts.net";
  origin = "http://${tailnetName}:${toString port}";
  # Strata's and Citri's downloads. The account and its home keep Strata's name.
  stateDir = "/var/lib/strata";

  strata = import ./engines/strata.nix {
    inherit
      lib
      pkgs
      stateDir
      tailnetName
      ;
  };

  # JSON, which is also YAML, so that scripts/strata-ab can edit a copy.
  settings = (pkgs.formats.json { }).generate "llama-swap.json" {
    # Loading takes about a minute, but a model's first start also downloads it.
    # A failed start ends at once instead of waiting this long.
    healthCheckTimeout = 7200;
    # Unload after 30 idle minutes, returning the VRAM and RAM to the desktop and
    # games. The conversations an engine keeps in RAM go with it.
    globalTTL = 1800;
    # An open tab of a model's web page, /upstream/<model>/, asks for these. They must
    # not load its model, or the tab evicts whichever model is in use. The first
    # pattern is llama-swap's default, which setting this replaces, plus the other
    # file types the pages use: Strata's asks for an SVG by itself.
    upstream.ignorePaths = [
      ".*\\.(js|mjs|json|css|png|gif|jpg|jpeg|ico|txt|svg|woff2|wasm|webmanifest)$"
      "^/(health|metrics|mcp|api/expert-heat|props|slots|tools)$"
    ];
    # The engines' own output in the journal too, not only llama-swap's.
    logToStdout = "both";
    # Show loading progress in chat UIs' thinking field.
    sendLoadingState = true;
    models = lib.mergeAttrsList [
      strata.models
      (import ./engines/citri.nix {
        inherit
          lib
          pkgs
          stateDir
          tailnetName
          ;
      })
      (import ./engines/pyroclast.nix { inherit lib pkgs tailnetName; })
      (import ./engines/llama-cpp.nix {
        inherit lib pkgs origin;
        cacheDir = "/var/cache/llama-cpp";
        mcpSearxngPort = config.systemd.services.mcp-searxng.environment.MCP_HTTP_PORT;
      })
      (import ./engines/valinor.nix {
        inherit
          lib
          pkgs
          stateDir
          origin
          ;
      })
    ];
    # coagulation's CPU models, listed as coagulation/<preset>. They run there, so
    # asking for one leaves relic's GPU model loaded.
    peers.coagulation = {
      proxy = "http://coagulation.tail97ca.ts.net:8090";
      models = lib.attrNames (import ./presets.nix lib ./models/cpu);
      # No limit: a CPU can read a long prompt for minutes, past the default 60 s.
      timeouts.responseHeader = 0;
    };
  };

  validated = pkgs.runCommandLocal "llama-swap.json" { } ''
    ${lib.getExe pkgs.llama-swap} -validate -config ${settings}
    cp ${settings} $out
  '';
in
{
  # A real account, not DynamicUser: Strata refuses model folders inside
  # system paths such as /var/lib unless they sit under the user's own home,
  # and a dynamic user's /var/lib/strata is a symlink into /var/lib/private.
  users = {
    users.strata = {
      isSystemUser = true;
      group = "strata";
      home = stateDir;
      extraGroups = [
        "render"
        "video"
      ];
    };
    groups.strata = { };
  };

  systemd.services.llama-swap = {
    description = "llama-swap, the endpoint for every local model";
    wantedBy = [ "multi-user.target" ];
    # llama-server lists its MCP tools only when it starts.
    after = [
      "network-online.target"
      "mcp-searxng.service"
    ];
    wants = [
      "network-online.target"
      "mcp-searxng.service"
    ];
    environment = {
      HOME = stateDir;
    }
    // strata.environment;
    serviceConfig = {
      Type = "exec";
      # Unauthenticated and reachable only over the tailnet: the firewall opens
      # tailscale0 and keeps this port closed on the LAN.
      ExecStart = "${lib.getExe pkgs.llama-swap} --listen=[::]:${toString port} --config=${validated}";
      # An engine killed for lack of memory takes the whole unit down with it.
      Restart = "on-failure";
      RestartSec = 5;
      # Signal only llama-swap, which has the loaded model stopped cleanly. It
      # gives up after 35 s; systemd then kills whatever is left.
      KillMode = "mixed";
      TimeoutStopSec = 45;
      # Lets Strata's engine lock its 26.8 GiB n-gram (PLE) table in RAM when the
      # conversation cache leaves room, so memory pressure cannot evict it.
      LimitMEMLOCK = "infinity";
      # The GPU reads Strata's expert arena through a KFD userptr. Swapping any of
      # it out evicts the engine's GPU queues, which stalls it for seconds.
      MemorySwapMax = 0;

      User = "strata";
      Group = "strata";
      StateDirectory = "strata";
      StateDirectoryMode = "0700";
      CacheDirectory = "llama-cpp";
      NoNewPrivileges = true;
      ProtectHome = true;
      PrivateTmp = true;
    };
  };
}

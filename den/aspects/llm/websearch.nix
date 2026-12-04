{ lib, pkgs, ... }:
let
  searxPort = 25264;
  mcpSearxngPort = 20830;
  searxSecretFile = "/var/lib/searx-secret/env";

  # Search is an allowlist. SearXNG's other default engines keyword-match any
  # query: for "Colmena NixOS deploy multiple hosts" chefkoch served German
  # recipes, genius served lyric artists, 500px and shopify stock served stock
  # photos, and sepiasearch served a My Little Pony episode. They also backfill
  # results whenever bing, brave, duckduckgo or google cse are rate-limited on
  # this IP, which is constant under agent use. Empty results are better than
  # that, so everything else is disabled by name.
  vettedEngines = [
    "arch linux wiki"
    "arxiv"
    "askubuntu"
    "bing"
    "brave"
    "brave.news"
    "docker hub"
    "duckduckgo"
    "github"
    "gentoo"
    "google cse"
    "hoogle"
    "mdn"
    "pypi"
    "semantic scholar"
    "stackoverflow"
    "superuser"
    "wikipedia"
  ];

  # Every remaining engine that ships enabled in the locked SearXNG release.
  # wikidata ships enabled but timed out on every measured query, so it is
  # listed here rather than kept in the allowlist.
  disabledEngines = [
    "1x"
    "500px"
    "bandcamp"
    "bing images"
    "bing news"
    "bing videos"
    "brave.images"
    "brave.videos"
    "bt4g"
    "chefkoch"
    "currency"
    "dailymotion"
    "dictzone"
    "duckduckgo images"
    "duckduckgo news"
    "duckduckgo videos"
    "etymonline"
    "europepmc"
    "genius"
    "google cse images"
    "google news"
    "google scholar"
    "google videos"
    "kickass"
    "lemmy comments"
    "lemmy communities"
    "lemmy posts"
    "lemmy users"
    "lingva"
    "mankier"
    "mastodon hashtags"
    "mastodon users"
    "mixcloud"
    "mymemory translated"
    "openairedatasets"
    "openairepublications"
    "openstreetmap"
    "pdbe"
    "pexels"
    "photon"
    "picjumbo"
    "pinterest"
    "piratebay"
    "pubmed"
    "radio browser"
    "reuters"
    "sepiasearch"
    "shopify stock"
    "solidtorrents"
    "soundcloud"
    "stocksnap"
    "tootfinder"
    "unsplash"
    "vimeo"
    "wikicommons.audio"
    "wikicommons.files"
    "wikicommons.images"
    "wikicommons.videos"
    "wikidata"
    "wikinews"
    "wiktionary"
    "wordnik"
    "wttr.in"
    "youtube"
  ];
in
{
  services = {
    # llama-server only spawns stdio MCP servers, and its unit's
    # MemoryDenyWriteExecute breaks Node, so mcp-searxng runs as its own
    # service behind mcp-proxy.
    # llama-server refuses MCP on a non-loopback host without an API key;
    # it is reachable only over the tailnet.
    llama-cpp.settings.allow-unauthenticated-tools = true;
    llama-cpp.settings.mcp-servers-config = (pkgs.formats.json { }).generate "llama-cpp-mcp.json" {
      mcpServers.searxng = {
        command = lib.getExe pkgs.mcp-proxy;
        args = [
          "--log-level"
          "WARNING"
          "--transport"
          "streamablehttp"
          "http://127.0.0.1:${toString mcpSearxngPort}/mcp"
        ];
      };
    };

    searx = {
      enable = true;
      environmentFile = searxSecretFile;
      settings = {
        server = {
          bind_address = "127.0.0.1";
          port = searxPort;
          secret_key = "$SEARX_SECRET_KEY";
          limiter = false;
          public_instance = false;
          image_proxy = false;
        };
        search = {
          formats = [
            "html"
            "json"
          ];
          # Keeps a caller that asks for "all" categories from reaching the
          # image, video and social engines; those names are disabled anyway.
          categories = [
            "general"
            "it"
          ];
        };
        # The vetted engines answer in under a second from this IP, so a short
        # cap turns a hung upstream into a reported failure instead of a slow
        # request.
        outgoing.max_request_timeout = 3.0;
        # Bing ships disabled; the other engines here are enabled upstream and
        # are stated explicitly so an upstream default change cannot reopen the
        # allowlist.
        engines =
          (map (name: {
            inherit name;
            disabled = false;
          }) vettedEngines)
          ++ (map (name: {
            inherit name;
            disabled = true;
          }) disabledEngines);
      };
    };
  };

  systemd.services = {
    # MCP tools are only listed at startup.
    llama-cpp = {
      wants = [ "mcp-searxng.service" ];
      after = [ "mcp-searxng.service" ];
    };

    # The key only signs limiter and image proxy tokens, both disabled, so it
    # does not need to be a managed secret.
    searx-secret = {
      description = "Generate the SearXNG secret key";
      requiredBy = [ "searx-init.service" ];
      before = [ "searx-init.service" ];
      unitConfig.ConditionPathExists = "!${searxSecretFile}";
      serviceConfig = {
        Type = "oneshot";
        StateDirectory = "searx-secret";
        StateDirectoryMode = "0700";
        UMask = "0077";
      };
      script = ''
        echo "SEARX_SECRET_KEY=$(${lib.getExe pkgs.openssl} rand -hex 32)" > ${searxSecretFile}
      '';
    };

    mcp-searxng = {
      description = "SearXNG MCP server";
      wantedBy = [ "multi-user.target" ];
      wants = [ "searx.service" ];
      after = [ "searx.service" ];
      environment = {
        SEARXNG_URL = "http://127.0.0.1:${toString searxPort}";
        # Reachable only over the tailnet, like llama-server: the firewall
        # trusts tailscale0 and keeps the LAN closed. web_url_read still
        # refuses private URLs, so this does not expose relic's loopback.
        MCP_HTTP_HOST = "::";
        MCP_HTTP_PORT = toString mcpSearxngPort;
        # Page reads paginate; small chunks keep prompt processing quick.
        URL_READ_MAX_CHARS = "20000";
      };
      serviceConfig = {
        ExecStart = lib.getExe pkgs.mcp-searxng;
        # Only report started once the endpoint answers.
        ExecStartPost = "${lib.getExe pkgs.curl} -sf -o /dev/null --retry 30 --retry-connrefused --retry-delay 1 http://127.0.0.1:${toString mcpSearxngPort}/health";
        Restart = "on-failure";

        DynamicUser = true;
        CapabilityBoundingSet = [ "" ];
        LockPersonality = true;
        # MemoryDenyWriteExecute is left off because V8's JIT needs it off.
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        PrivateUsers = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectProc = "invisible";
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
        ];
      };
    };
  };
}

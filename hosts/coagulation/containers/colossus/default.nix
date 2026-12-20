# Colossus - AI container. Runs a ZeroClaw agent ("assistant") on Discord that uses
# coagulation's CPU model (llama-swap on :8090, reachable over Tailscale only).
#
# ZeroClaw comes from nixpkgs-unstable. nixpkgs has no ZeroClaw NixOS module, so
# the service below is written here: it renders config.toml from `settings`,
# fills secrets in from the sops env file at start, and runs `zeroclaw daemon`.
{ ... }:

{
  containers.colossus = {
    autoStart = true;
    enableTun = true;
    privateNetwork = true;
    # No host storage is bind-mounted; keep container UIDs/GIDs private too.
    privateUsers = "pick";
    hostBridge = "br0";

    config =
      {
        config,
        pkgs,
        lib,
        ...
      }:
      let
        zeroclaw = pkgs.unstable.zeroclaw;
        stateDir = "/var/lib/zeroclaw";
        tools = [
          "web_fetch"
          "file_read"
          "memory_recall"
          "memory_store"
        ];

        # Rendered into the Nix store with literal $VAR placeholders; the unit
        # substitutes them from the sops env file into a 0600 copy at start.
        settings = {
          schema_version = 3;

          # Every tool schema is prefilled on every request, which is slow on
          # a CPU model: offer only what the agent needs. No shell.
          tools.optional = tools;

          providers.models.llamacpp.coag = {
            uri = "http://coagulation.tail97ca.ts.net:8090/v1";
            model = "qwen3.6-35b";
            timeout_secs = 1800;
            api_key = "none";
            chat_template_kwargs.enable_thinking = false;
          };

          risk_profiles.chat = {
            level = "full";
            allowed_tools = tools;
            workspace_only = true;
          };

          agents.assistant = {
            model_provider = "llamacpp.coag";
            risk_profile = "chat";
            channels = [ "discord.assistant" ];
            # The reply-intent classifier is a second model call per message;
            # on the CPU model it only times out after 5 s.
            precheck.enabled = false;
          };

          channels.discord.assistant = {
            enabled = true;
            mention_only = false;
            bot_token = "$DISCORD_BOT_TOKEN";
          };

          # Only the owner may talk to the agent. The ID lives in the secret so
          # it stays out of this public repository.
          peer_groups.owner = {
            channel = "discord.assistant";
            agents = [ "assistant" ];
            external_peers = [ "$DISCORD_OWNER_ID" ];
          };
        };
        configFile = (pkgs.formats.toml { }).generate "zeroclaw-config.toml" settings;
      in
      {
        networking.interfaces.eth0.useDHCP = false;
        networking.interfaces.eth0.ipv4.addresses = [
          {
            address = "10.1.1.19";
            prefixLength = 24;
          }
        ];

        environment.systemPackages = [ zeroclaw ];

        users.users.zeroclaw = {
          isSystemUser = true;
          group = "zeroclaw";
          home = stateDir;
        };
        users.groups.zeroclaw = { };

        # DISCORD_BOT_TOKEN and DISCORD_OWNER_ID.
        sops.secrets.colossus-env = {
          sopsFile = ../../../../secrets/colossus.env;
          format = "dotenv";
          owner = "zeroclaw";
          mode = "0400";
        };

        # The shared private persona, used as the agent's SOUL.md.
        sops.secrets.personality = {
          sopsFile = ../../../../secrets/personality.md;
          format = "binary";
          owner = "zeroclaw";
          mode = "0400";
        };

        systemd.tmpfiles.rules = [ "d ${stateDir} 0750 zeroclaw zeroclaw -" ];

        systemd.services.zeroclaw = {
          description = "ZeroClaw agent runtime";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [
            "network-online.target"
            "tailscaled.service"
          ];
          # Stay inactive rather than failing until sops has the secret.
          unitConfig.ConditionPathExists = config.sops.secrets.colossus-env.path;

          environment = {
            ZEROCLAW_CONFIG_DIR = stateDir;
            ZEROCLAW_WORKSPACE = "${stateDir}/workspace";
          };
          path = [
            pkgs.envsubst
            pkgs.coreutils
          ];
          preStart = ''
            umask 077
            envsubst '$DISCORD_BOT_TOKEN $DISCORD_OWNER_ID' < ${configFile} > ${stateDir}/config.toml.tmp
            mv -f ${stateDir}/config.toml.tmp ${stateDir}/config.toml
            install -D -m 0400 ${config.sops.secrets.personality.path} \
              ${stateDir}/agents/assistant/workspace/SOUL.md
          '';

          serviceConfig = {
            User = "zeroclaw";
            Group = "zeroclaw";
            EnvironmentFile = config.sops.secrets.colossus-env.path;
            ExecStart = "${zeroclaw}/bin/zeroclaw daemon";
            WorkingDirectory = stateDir;
            Restart = "on-failure";
            RestartSec = "5s";

            NoNewPrivileges = true;
            PrivateTmp = true;
            PrivateDevices = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            ReadWritePaths = [ stateDir ];
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectKernelLogs = true;
            ProtectControlGroups = true;
            ProtectClock = true;
            ProtectHostname = true;
            RestrictSUIDSGID = true;
            RestrictRealtime = true;
            RestrictNamespaces = true;
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
              "AF_UNIX"
            ];
            LockPersonality = true;
            SystemCallArchitectures = "native";
            CapabilityBoundingSet = [ "" ];
            UMask = "0077";
          };
        };
      };
  };
}

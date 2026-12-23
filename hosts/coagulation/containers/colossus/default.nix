# Colossus - AI container. Runs a ZeroClaw agent ("assistant") on Discord that uses
# OmniRoute's Free-tokens combo when configured, otherwise local llama-swap,
# and the twice-daily homelab briefing.
#
# ZeroClaw comes from nixpkgs-unstable. nixpkgs has no ZeroClaw NixOS module, so
# the service below is written here: it renders config.toml from `settings`,
# fills secrets in from the sops env file at start, and runs `zeroclaw daemon`.
#
# Briefing: hldc-brief (user hldc) collects homelab state over SSH and writes
# the brief; hldc-post (user zeroclaw) sends it with `zeroclaw channel send`.
# The users are split so the agent cannot read hldc's SSH key or iDRAC login,
# and hldc cannot read the bot token. ZeroClaw's own cron is not used: it kills
# shell jobs after 120 s, and a cold model load plus collection can take longer.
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
        # nixpkgs builds ZeroClaw without the external tools, which include
        # web_search_tool. Adding the feature means a source build instead
        # of the binary cache.
        zeroclaw = pkgs.unstable.zeroclaw.overrideAttrs (old: {
          cargoBuildFlags = old.cargoBuildFlags ++ [
            "--features"
            "zeroclaw/tools-external"
          ];
        });
        hldc = pkgs.local.homelab-data-collector;
        stateDir = "/var/lib/zeroclaw";
        hldcDir = "/var/lib/hldc";
        brief = "${hldcDir}/brief.md";
        tools = [
          "web_fetch"
          # DuckDuckGo by default: no API key.
          "web_search_tool"
          # wttr.in: no API key.
          "weather"
          "http_request"
          "calculator"
          "file_read"
          "memory_recall"
          "memory_store"
          "memory_forget"
          # Reminders: jobs the agent schedules for itself.
          "cron_add"
          "cron_list"
          "cron_remove"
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

          # Private addresses are refused by default; allow tailnet names only,
          # not LAN IPs.
          http_request.allowed_private_hosts = [ "tail97ca.ts.net" ];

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
        # Free-tokens can send the agent's context to cloud providers. Keep
        # the direct CPU configuration until an inference key is provisioned.
        omniConfigFile = (pkgs.formats.toml { }).generate "zeroclaw-omniroute.toml" (
          settings
          // {
            providers.models.custom.omniroute = {
              uri = "http://coagulation.tail97ca.ts.net:20128/v1";
              model = "Free-tokens";
              api_key = "$OMNIROUTE_API_KEY";
              wire_api = "chat_completions";
              native_tools = true;
              timeout_secs = 1800;
            };
            agents.assistant = settings.agents.assistant // {
              model_provider = "custom.omniroute";
            };
          }
        );

        hardening = {
          NoNewPrivileges = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectSystem = "strict";
          ProtectHome = true;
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
        };
      in
      {
        networking.interfaces.eth0.useDHCP = false;
        networking.interfaces.eth0.ipv4.addresses = [
          {
            address = "10.1.1.19";
            prefixLength = 24;
          }
        ];

        environment.systemPackages = [
          zeroclaw
          hldc
        ];

        users.users.zeroclaw = {
          isSystemUser = true;
          group = "zeroclaw";
          # Reads the finished brief.
          extraGroups = [ "hldc" ];
          home = stateDir;
        };
        users.groups.zeroclaw = { };

        # chris reads the agent's sessions and runtime trace for debugging,
        # without sudo. config.toml (with the bot token) stays 0600.
        users.users.chris.extraGroups = [ "zeroclaw" ];

        users.users.hldc = {
          isSystemUser = true;
          group = "hldc";
          home = hldcDir;
        };
        users.groups.hldc = { };

        # DISCORD_BOT_TOKEN, DISCORD_OWNER_ID, BRIEF_CHANNEL_ID and optional OMNIROUTE_API_KEY.
        sops.secrets.colossus-env = {
          sopsFile = ../../../../secrets/colossus.env;
          restartUnits = [ "zeroclaw.service" ];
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

        # IDRAC_HOST, IDRAC_USER and IDRAC_PASS; optionally GITHUB_TOKEN.
        sops.secrets.hldc-env = {
          sopsFile = ../../../../secrets/hldc.env;
          format = "dotenv";
          owner = "hldc";
          mode = "0400";
        };

        # Private half of sshKeys.users."hldc@colossus": logs in as chris on
        # coagulation and its containers to read service and SMART state.
        sops.secrets.hldc-ssh-key = {
          sopsFile = ../../../../secrets/hldc-ssh-key;
          format = "binary";
          owner = "hldc";
          mode = "0400";
        };

        systemd.tmpfiles.rules = [
          "d ${stateDir} 0750 zeroclaw zeroclaw -"
          "d ${hldcDir} 0750 hldc hldc -"
        ];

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
            template=${configFile}
            if [ -n "''${OMNIROUTE_API_KEY:-}" ]; then
              template=${omniConfigFile}
            fi
            envsubst '$DISCORD_BOT_TOKEN $DISCORD_OWNER_ID $OMNIROUTE_API_KEY' < "$template" > ${stateDir}/config.toml.tmp
            mv -f ${stateDir}/config.toml.tmp ${stateDir}/config.toml
            # Undo permissions from older starts. ZeroClaw rejects a shared lifecycle lock.
            data=${stateDir}/data
            for file in "$data/.lifecycle/config-lifecycle.lock" "$data/gateway-admin.token"; do
              if [ -f "$file" ]; then chmod 0600 "$file"; fi
            done
            # Share only diagnostic data with chris, never the entire data tree.
            for path in "$data/sessions" "$data/memory" "$data/state/runtime-trace.jsonl"; do
              if [ -e "$path" ]; then chmod -R g+rX "$path"; fi
            done
            install -D -m 0400 ${config.sops.secrets.personality.path} \
              ${stateDir}/agents/assistant/workspace/SOUL.md
          '';

          serviceConfig = hardening // {
            User = "zeroclaw";
            Group = "zeroclaw";
            EnvironmentFile = config.sops.secrets.colossus-env.path;
            ExecStart = "${zeroclaw}/bin/zeroclaw daemon";
            WorkingDirectory = stateDir;
            Restart = "on-failure";
            RestartSec = "5s";
            ReadWritePaths = [ stateDir ];
            # New files group-readable; config.toml is written under umask 077.
            UMask = "0027";
          };
        };

        # Collect, then write the brief. A failed run leaves no brief behind,
        # so hldc-post reports the failure instead of resending an old one.
        systemd.services.hldc-brief = {
          description = "Collect homelab state and write the briefing";
          wants = [ "network-online.target" ];
          after = [
            "network-online.target"
            "tailscaled.service"
          ];
          unitConfig.ConditionPathExists = config.sops.secrets.hldc-env.path;
          environment.HLDC_STATE_DB = "${hldcDir}/state.sqlite3";
          path = [
            hldc
            pkgs.openssh
            pkgs.coreutils
          ];
          preStart = ''
            rm -f ${brief}
            install -d -m 0700 ${hldcDir}/.ssh
            install -m 0600 ${config.sops.secrets.hldc-ssh-key.path} ${hldcDir}/.ssh/id_ed25519
          '';
          script = ''
            hldc collect > /dev/null
            hldc brief > ${brief}.tmp
            mv -f ${brief}.tmp ${brief}
          '';
          serviceConfig = hardening // {
            Type = "oneshot";
            User = "hldc";
            Group = "hldc";
            EnvironmentFile = config.sops.secrets.hldc-env.path;
            WorkingDirectory = hldcDir;
            ReadWritePaths = [ hldcDir ];
            # Group-readable, so zeroclaw can read the brief.
            UMask = "0027";
            TimeoutStartSec = "15min";
          };
        };

        systemd.services.hldc-post = {
          description = "Send the homelab briefing to Discord";
          wants = [ "hldc-brief.service" ];
          after = [
            "hldc-brief.service"
            "zeroclaw.service"
          ];
          unitConfig.ConditionPathExists = config.sops.secrets.colossus-env.path;
          environment.ZEROCLAW_CONFIG_DIR = stateDir;
          path = [
            zeroclaw
            pkgs.coreutils
            pkgs.findutils
          ];
          script = ''
            # Only a brief from this run counts.
            if [ -n "$(find ${brief} -mmin -60 2>/dev/null)" ]; then
              message=$(cat ${brief})
            else
              message="⚠️ The briefing failed. In colossus: journalctl -u hldc-brief"
            fi
            zeroclaw channel send "$message" \
              --channel-id discord.assistant --recipient "$BRIEF_CHANNEL_ID"
          '';
          serviceConfig = hardening // {
            Type = "oneshot";
            User = "zeroclaw";
            Group = "zeroclaw";
            EnvironmentFile = config.sops.secrets.colossus-env.path;
            WorkingDirectory = stateDir;
            ReadWritePaths = [ stateDir ];
            UMask = "0077";
          };
        };

        systemd.timers.hldc-post = {
          wantedBy = [ "timers.target" ];
          timerConfig.OnCalendar = [
            "*-*-* 07:00:00 America/Los_Angeles"
            "*-*-* 18:00:00 America/Los_Angeles"
          ];
        };
      };
  };
}

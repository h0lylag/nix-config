# SilverBullet 3 - markdown knowledge base served from coagulation.
#
# Midship terminates TLS for sb.gravemind.sh and proxies here over the tailnet.
# SilverBullet needs HTTPS in the browser, so the LAN gets no direct HTTP port.
#
# 3.0 keeps accounts in users.json and spaces in spaces.json under the data
# folder, and no longer reads SB_USER. The first start provisions the admin
# account and one space ("notes") from the sops secret; afterwards accounts and
# spaces are managed in the dashboard, and changing the secret does nothing.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  port = 29493;
  # A fresh folder: the 2.x space in /var/lib/silverbullet is left untouched.
  dataDir = "/var/lib/silverbullet-3";
  cfg = config.services.silverbullet;
in
{
  sops.secrets.silverbullet-env = {
    sopsFile = ../../../secrets/silverbullet.env;
    format = "dotenv";
  };

  services.silverbullet = {
    enable = true;
    package = pkgs.local.silverbullet;
    # The module takes one address. Listen on all of them; tailscale0 is
    # trusted and nothing else is opened.
    listenAddress = "0.0.0.0";
    listenPort = port;
    spaceDir = dataDir;
    envFile = config.sops.secrets.silverbullet-env.path;
  };

  # Agents seed wiki attachments without sudo: chris may write the space
  # folder, and folders created inside it inherit that. A+ appends POSIX ACLs
  # recursively, so the existing subfolders are covered. Files still land owned
  # by whoever copied them; SilverBullet only needs to read them.
  systemd.tmpfiles.rules = [
    "A+ ${dataDir}/notes - - - - u:chris:rwx,d:u:chris:rwx"
  ];

  # The runtime API behind the MCP's `lua` and `screenshot` drives a headless
  # Chrome; git backs the spaces' managed revisions.
  systemd.services.silverbullet = {
    path = [ pkgs.git ];
    environment = {
      SB_CHROME_PATH = lib.getExe pkgs.chromium;
      # The service user has no home, and Chromium's crash reporter aborts at
      # startup without a writable one ("chrome_crashpad_handler: --database
      # is required"). Chromium puts its config and cache under it.
      HOME = dataDir;
    };
  };

  # Runs once, as the service user, with the sops env file loaded.
  systemd.services.silverbullet.serviceConfig.ExecStartPre = lib.getExe (
    pkgs.writeShellApplication {
      name = "silverbullet-setup";
      text = ''
        if [ ! -e ${dataDir}/users.json ]; then
          ${lib.getExe cfg.package} setup ${dataDir} \
            --admin "$SB_ADMIN" --space notes --space-folder ${dataDir}/notes
        fi
      '';
    }
  );
}

# SilverBullet - markdown knowledge base served from coagulation.
#
# Midship terminates TLS for sb.gravemind.sh and proxies here over the tailnet.
# SilverBullet needs HTTPS in the browser, so the LAN gets no direct HTTP port.
{ config, ... }:

let
  port = 29493;
in
{
  sops.secrets.silverbullet-env = {
    sopsFile = ../../../secrets/silverbullet.env;
    format = "dotenv";
  };

  services.silverbullet = {
    enable = true;
    # The module takes one address. Listen on all of them; tailscale0 is
    # trusted and nothing else is opened.
    listenAddress = "0.0.0.0";
    listenPort = port;
    spaceDir = "/var/lib/silverbullet";
    envFile = config.sops.secrets.silverbullet-env.path;
  };

  # Server-side shell commands from the web UI are not needed.
  systemd.services.silverbullet.environment.SB_SHELL_BACKEND = "off";
}

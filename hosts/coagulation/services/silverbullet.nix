# SilverBullet - markdown knowledge base served from coagulation.
{ config, ... }:

let
  port = 29493;
in
{
  sops.secrets.silverbullet-env = {
    sopsFile = ../../../secrets/silverbullet.env;
    format = "dotenv";
    # Read by systemd as root before the service drops privileges.
  };

  services.silverbullet = {
    enable = true;
    # The module takes one address. Listen on all of them and let the firewall
    # decide: tailscale0 is trusted, and br0 is opened below for the LAN.
    listenAddress = "0.0.0.0";
    listenPort = port;
    spaceDir = "/var/lib/silverbullet";
    envFile = config.sops.secrets.silverbullet-env.path;
  };

  networking.firewall.interfaces.br0.allowedTCPPorts = [ port ];
}

{ pkgs, lib, ... }:
let
  clockScreens = pkgs.writeShellApplication {
    name = "clock-screens";
    runtimeInputs = with pkgs; [
      python3
      resvg
      imagemagick
    ];
    text = "exec python3 ${./clock_screens.py}";
  };
in
{
  systemd.services.clock-screens = {
    description = "Draw the chosen screen and send it to the clock";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    environment = {
      CLOCK_URL = "http://10.1.1.21";
      FONT_FILE = "${pkgs.inter}/share/fonts/truetype/Inter.ttc";
      STATE_DIR = "/var/lib/clock-screens";
    };
    serviceConfig = {
      ExecStart = lib.getExe clockScreens;
      DynamicUser = true;
      StateDirectory = "clock-screens";
      Restart = "on-failure";
      RestartSec = "30s";
      MemoryMax = "512M";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
    };
  };
}

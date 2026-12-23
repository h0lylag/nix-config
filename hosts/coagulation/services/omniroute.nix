{ pkgs, ... }:

let
  envFile = "/var/lib/omniroute-secrets/secrets.env";
in
{
  services.omniroute = {
    enable = true;
    environmentFiles = [ envFile ];
    settings = {
      # The firewall trusts tailscale0 and loopback. Keep port 20128 closed elsewhere.
      OMNIROUTE_SERVER_HOST = "0.0.0.0";
      HOSTNAME = "0.0.0.0";
      HOST = "0.0.0.0";
      API_HOST = "127.0.0.1";
      REQUIRE_API_KEY = "true";
    };
  };

  systemd.services.omniroute = {
    requires = [ "omniroute-secrets.service" ];
    after = [ "omniroute-secrets.service" ];
  };

  # Keep the keys outside the app's writable state. Back up both directories together.
  systemd.services.omniroute-secrets = {
    description = "Initialize OmniRoute credentials";
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "omniroute-secrets";
      StateDirectoryMode = "0700";
    };
    script = ''
      if [ ! -e ${envFile} ]; then
        umask 077
        tmp=$(mktemp ${envFile}.XXXXXX)
        trap 'rm -f "$tmp"' EXIT
        for key in JWT_SECRET API_KEY_SECRET STORAGE_ENCRYPTION_KEY INITIAL_PASSWORD; do
          value=$(${pkgs.openssl}/bin/openssl rand -hex 32)
          printf '%s=%s\n' "$key" "$value" >> "$tmp"
        done
        mv "$tmp" ${envFile}
      fi
    '';
  };
}

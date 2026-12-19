{
  den.aspects.podman.nixos =
    { pkgs, ... }:

    {
      virtualisation = {
        containers.enable = true;

        podman = {
          enable = true;
          dockerCompat = true; # Create `docker` alias for compatibility

          # DNS for container name resolution
          defaultNetwork.settings.dns_enabled = true;

          autoPrune = {
            enable = true;
            dates = "weekly";
          };
        };
      };

      virtualisation.containers.registries.settings.unqualified-search-registries = [ "docker.io" ];

      environment.systemPackages = [ pkgs.podman-compose ];
    };
}

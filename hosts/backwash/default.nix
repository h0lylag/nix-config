# backwash - HP ZBook Firefly 14 G11 A
{ den, ... }:
{
  den.hosts.x86_64-linux.backwash.users.chris.classes = [ "homeManager" ];

  den.aspects.backwash = {
    includes = [
      den.aspects.common
      den.aspects.desktop
      den.aspects.distributed-build-client
      den.aspects.rea
      den.aspects.omp
      den.aspects.kilo
      den.aspects.opencode
    ];

    homeManager.local.agents.machineNotes = ''
      This machine is `backwash`
      - Role: Laptop
      - CPU: AMD Ryzen 5 PRO 8640HS
      - GPU: AMD Radeon 760M (iGPU), no discrete GPU
      - RAM: 16GB
      - Config: `/etc/nixos/hosts/backwash/`

      ## Sudo
      - sudo can authenticate with fingerprint reader, it only works in a
        pty-backed shell. Run `sudo -v` first in a pty and present a finger 
        when prompted; that caches the credential for the following commands.
    '';

    nixos.imports = [
      (
        { lib, pkgs, ... }:

        {
          imports = [
            ./hardware-configuration.nix
          ];

          boot.loader.systemd-boot.enable = true;
          boot.loader.efi.canTouchEfiVariables = true;
          boot.kernelPackages = pkgs.linuxPackages_latest;

          swapDevices = [
            {
              device = "/var/lib/swapfile";
              size = 16 * 1024;
            }
          ];

          zramSwap = {
            enable = true;
            algorithm = "zstd";
            memoryPercent = 50;
            priority = 100;
          };

          boot.kernel.sysctl = {
            "vm.swappiness" = 100;
            "vm.page-cluster" = 0;
          };

          # Reserve 2 of the 12 threads and ~4 GiB of the 14 GiB RAM for the
          # desktop while Nix builds run locally; heavy builds mostly go to
          # coagulation through distributed-builds anyway. The quota also
          # covers the parallel make/ninja threads a single job spawns.
          nix.settings.max-jobs = 10;
          systemd.services.nix-daemon.serviceConfig = {
            CPUQuota = "1000%";
            MemoryHigh = "10G";
          };

          systemd.oomd.enable = true;

          hardware.bluetooth.enable = true;

          services.fprintd.enable = true;

          environment.systemPackages = with pkgs; [
            rustdesk-flutter
            # Always build xemu from unstable nixpkgs, regardless of the host's channel.
            unstable.xemu
          ];

          system.stateVersion = "26.05";
        }
      )
    ];
  };
}

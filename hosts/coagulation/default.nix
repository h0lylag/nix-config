# coagulation - physical master home server
{ inputs, den, ... }:
{
  den.hosts.x86_64-linux.coagulation.users.chris = { };

  den.hosts.x86_64-linux.coagulation.specialArgs = {
    inherit (inputs)
      NixVirt
      nix-minecraft
      prism
      ;
  };

  den.aspects.coagulation = {
    user.extraGroups = [
      "media"
      "libvirtd"
    ];

    includes = [
      den.aspects.common
      den.aspects.coagulation-containers
      den.aspects.distributed-build-server
      den.aspects.llm-cpu
    ];
    nixos.imports = [
      (
        {
          pkgs,
          lib,
          config,
          ...
        }:

        {
          imports = [
            ./disko.nix
            ./hardware-configuration.nix
            ./podman/default.nix
            ./libvirt/default.nix
            ../../modules/mail2discord.nix
            ./services/omniroute.nix
            ./services/samba.nix
            ./services/silverbullet.nix
            ./services/smartmon-helper.nix
          ];

          boot = {
            kernelParams = [
              # attempt to set compatibility for my ancient KVM
              "vga=791"

              # enable iommu for virtualization
              "intel_iommu=on"
              "iommu=pt"

              # isolate nvidia P620 GPUs (Video + Audio)
              "vfio-pci.ids=10de:1cb6,10de:0fb9"
            ];

            supportedFilesystems = [ "zfs" ];

            # Force VFIO modules to load at the very beginning of the boot process
            initrd = {
              kernelModules = [
                "nvme"
                "vfio_pci"
                "vfio"
                "vfio_iommu_type1"
              ];
            };

            # blacklist all host nvidia drivers
            blacklistedKernelModules = [
              "nvidia"
              "nouveau"
              "nvidia_drm"
              "nvidia_modeset"
            ];

            # enable zfs pools
            zfs = {
              forceImportRoot = false;
              extraPools = [
                "nvme-pool"
                "hdd-pool"
              ];
            };

            # enable systemd-boot loader
            loader = {
              systemd-boot = {
                enable = true;
                extraInstallCommands = ''
                  echo "[mirror-esp] Syncing /boot → /boot1 ..."
                  ${pkgs.rsync}/bin/rsync -a --delete /boot/ /boot1/
                '';
              };
              efi = {
                canTouchEfiVariables = true;
                efiSysMountPoint = "/boot";
              };
            };
          };

          # enable networking
          networking = {
            hostId = "6cfe8ce5"; # For the zfs pool
            useNetworkd = true;
            useDHCP = false;

            bridges.br0.interfaces = [ "eno1" ];

            interfaces = {
              eno1.useDHCP = false;
              br0 = {
                useDHCP = false;
                ipv4.addresses = [
                  {
                    address = "10.1.1.5";
                    prefixLength = 24;
                  }
                ];
              };
            };

            defaultGateway = {
              address = "10.1.1.1";
              interface = "br0";
            };

            nameservers = [
              "10.1.1.8"
              "1.1.1.1"
              "8.8.8.8"
            ];

            firewall = {
              enable = true;
              allowedTCPPorts = [ 22 ];
              allowedTCPPortRanges = [
                {
                  from = 5900;
                  to = 5910;
                }
              ];
              allowedUDPPorts = [ ];
            };
          };

          fileSystems."/mnt/hdd-pool/main" = {
            device = "hdd-pool/main";
            fsType = "zfs";
            neededForBoot = false;
          };

          fileSystems."/mnt/hdd-pool/imgcat" = {
            device = "hdd-pool/imgcat";
            fsType = "zfs";
            neededForBoot = false;
          };

          services = {
            # ZFS scrub every month on the first at 3am
            zfs.autoScrub = {
              enable = true;
              interval = "*-*-01 03:00:00";
            };

            fstrim.enable = true;
            openssh.enable = true;
          };

          users.groups.media.gid = 1300;

          # The briefing collector in colossus reads host service and SMART
          # state as chris (see hosts/coagulation/containers/colossus).
          users.users.chris.openssh.authorizedKeys.keys = [
            (import ../../ssh-keys.nix).ci."hldc@colossus"
          ];

          systemd.tmpfiles.rules = [
            "z /mnt/hdd-pool/main        2775  chris          media     -  -"
            "z /mnt/nvme-pool/scratch    2775  chris          media     -  -"
            "d /mnt/hdd-pool/imgcat      0750  5001           5001      -"
          ];

          services.smartd = {
            enable = true;
            autodetect = true;
            # Short tests daily at 2am, long tests on the 15th of every month at 2am
            defaults.autodetected = "-a -o on -s (S/../.././02|L/../15/./02)";
            notifications = {
              mail.enable = true;
              mail.mailer = "${config.services.mail2discord.package}/bin/mail2discord";
              test = true;
            };
          };

          services.mail2discord = {
            enable = true;
            sopsFile = ../../secrets/mail2discord.yaml;
          };

          # Lets wheel users drive builds here, e.g. `nixos-rebuild --build-host`.
          # Build clients use nix-ssh from the distributed-build-server aspect.
          nix.settings.trusted-users = [
            "root"
            "@wheel"
          ];

          nix.settings.max-jobs = "auto";
          nix.settings.cores = 0;

          system.stateVersion = "25.11";
        }
      )
      inputs.disko.nixosModules.disko
      inputs.NixVirt.nixosModules.default
    ];
  };
}

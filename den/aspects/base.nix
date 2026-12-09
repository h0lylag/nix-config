{ inputs, den, ... }:
let
  sshKeys = import ../../ssh-keys.nix;
in
{
  den.aspects.base.includes = [
    den.aspects.packages
    den.aspects.tailscale
    den.aspects.sops-age-key
  ];
  den.aspects.base.nixos =
    # Base aspect - Survival essentials for all systems
    # Minimum required to reach, identify, and manage a host
    {
      config,
      lib,
      pkgs,
      ...
    }:

    {
      nix.settings.experimental-features = lib.mkDefault [
        "nix-command"
        "flakes"
      ];

      # Timezone and locale
      time.timeZone = lib.mkDefault "America/Los_Angeles";
      i18n.defaultLocale = lib.mkDefault "en_US.UTF-8";
      services.timesyncd.enable = lib.mkDefault true;

      # SSH defaults - turn it on or off in aspects/hosts
      services.openssh.settings.PermitRootLogin = lib.mkDefault "prohibit-password";
      services.openssh.settings.PasswordAuthentication = lib.mkDefault true;
      services.openssh.settings.KbdInteractiveAuthentication = lib.mkDefault false;
      services.openssh.enable = lib.mkDefault true;

      # Security
      services.fail2ban.enable = lib.mkDefault true;
      services.fail2ban.ignoreIP = lib.mkDefault [
        "10.1.1.0/24"
        "100.0.0.0/8"
      ];
      security.sudo.extraConfig = ''
        Defaults timestamp_timeout=120
      '';

      # Firewall defaults
      networking.firewall.enable = lib.mkDefault true;
      networking.firewall.allowedTCPPorts = [ 22 ];
      networking.firewall.allowedUDPPorts = lib.mkDefault [ ];

      nixpkgs.config.allowUnfree = true;

      # Shell configuration
      environment.interactiveShellInit = ''
        fastfetch
      '';

      environment.shellAliases = {
        gpf = ''
          echo "POTENTIAL DATA LOSS"
          echo "THIS WILL PULL AND OVERWRITE EVERYTHING LOCAL FROM GIT"
          read -rp " Continue? [y/N] " yn
          if [[ $yn =~ ^[Yy] ]]; then
            git fetch --all
            git reset --hard @{u}
            git clean -fd
            echo "git-pull-force complete."
          else
            echo "Aborted; no changes made."
          fi
        '';
      };

      # Root access remains host-level; Chris is declared as a Den user entity.
      # Colmena deploys as root from relic and backwash.
      users.users.root.openssh.authorizedKeys.keys = [
        sshKeys.users."chris@relic"
        sshKeys.users."chris@backwash"
      ];

      # The commit this system was built from, for `nixos-version
      # --configuration-revision` and `scripts/deploy.sh status`.
      system.configurationRevision = lib.mkDefault (inputs.self.rev or inputs.self.dirtyRev or null);

      # Pin every known host key, so SSH between hosts never asks to trust one.
      programs.ssh.knownHosts = lib.mapAttrs (name: publicKey: {
        hostNames = [
          name
          "${name}.tail97ca.ts.net"
        ];
        inherit publicKey;
      }) sshKeys.hosts;

      # Essential programs
      programs.git.enable = lib.mkDefault true;
      programs.nano.enable = lib.mkDefault true;

      # nh - Nix helper tool. Hosts build what is pushed to GitHub; workstations,
      # which keep a checkout in /etc/nixos, override this.
      programs.nh = {
        enable = lib.mkDefault true;
        clean.enable = lib.mkDefault true;
        clean.extraArgs = lib.mkDefault "--keep-since 7d --keep 5";
        flake = lib.mkDefault "github:h0lylag/nix-config";
      };

      # Base system packages
      environment.systemPackages = with pkgs; [
        (lib.hiPrio pkgs.uutils-coreutils-noprefix)
        (lib.hiPrio pkgs.sudo-rs)
        htop
        curl
        wget
        zip
        unzip
        ncdu
        screen
        rsync
        fastfetch
        nano
        nix-prefetch-git
        nixfmt
        cht-sh
        tree
        sops
        age
        jq
        python3
        pv
      ];
    };
}

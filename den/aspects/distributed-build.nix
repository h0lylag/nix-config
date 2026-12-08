# Remote builds on coagulation.
#
# Clients send builds to coagulation's Nix daemon over the tailnet. They log in
# as `nix-ssh`, a user created by nix.sshServe that has no shell and whose SSH
# command is forced to `nix-daemon --stdio`. Each client signs in with its own
# SSH host key, which nix-daemon (root) can already read, so no private key has
# to be distributed or bootstrapped.
#
# If coagulation cannot be reached, Nix builds locally instead. ConnectTimeout
# keeps that fallback quick when the laptop is off the tailnet.
{ ... }:
let
  sshKeys = import ../../ssh-keys.nix;

  builder.hostName = "coagulation.tail97ca.ts.net";

  # Hosts allowed to build on coagulation, by the host keys in ssh-keys.nix.
  # A key there grants nothing until its host is named here.
  clients = {
    inherit (sshKeys.hosts)
      relic
      backwash
      midship
      turf
      warlock
      ;
  };
in
{
  den.aspects.distributed-build-server.nixos =
    { lib, ... }:
    {
      nix.sshServe = {
        enable = true;
        protocol = "ssh-ng";
        # ssh-ng builds need a trusted user to build input-addressed derivations.
        # The forced command keeps that trust inside the Nix protocol.
        trusted = true;
        keys = lib.mapAttrsToList (name: key: "${key} root@${name}") clients;
      };

      # Clients send their own max-jobs and cores with each connection, so the
      # server's settings do not limit remote builds; these limits do. Every
      # client's nix-daemon session runs inside nix-daemon.service. Builds take
      # idle CPU but yield to llama-swap, containers and VMs, and the memory cap
      # leaves room for the largest CPU model plus both Windows guests.
      nix.daemonCPUSchedPolicy = lib.mkDefault "batch";
      systemd.services.nix-daemon.serviceConfig = {
        CPUWeight = lib.mkDefault 20;
        IOWeight = lib.mkDefault 20;
        MemoryHigh = lib.mkDefault "160G";
        MemoryMax = lib.mkDefault "180G";
      };

      # Clients have the builder fetch cached dependencies itself.
      nix.settings = {
        download-buffer-size = lib.mkDefault 268435456;
        http-connections = lib.mkDefault 64;
        max-substitution-jobs = lib.mkDefault 64;
      };
    };

  den.aspects.distributed-build-client.nixos =
    { config, ... }:
    {
      assertions = [
        {
          assertion = clients ? ${config.networking.hostName};
          message = "distributed-build-client: add ${config.networking.hostName}'s SSH host public key to `hosts` in ssh-keys.nix and its name to `clients` in den/aspects/distributed-build.nix.";
        }
      ];

      nix.distributedBuilds = true;
      nix.buildMachines = [
        {
          inherit (builder) hostName;
          system = "x86_64-linux";
          protocol = "ssh-ng";
          sshUser = "nix-ssh";
          sshKey = "/etc/ssh/ssh_host_ed25519_key";
          maxJobs = 32;
          speedFactor = 10;
          supportedFeatures = [
            "nixos-test"
            "benchmark"
            "big-parallel"
            "kvm"
          ];
        }
      ];
      # Let coagulation fetch cached dependencies itself instead of receiving
      # them over the client's uplink.
      nix.settings.builders-use-substitutes = true;

      # coagulation's host key is pinned for every host in the base aspect.
      programs.ssh.extraConfig = ''
        Host ${builder.hostName}
          ConnectTimeout 5
          ServerAliveInterval 30
      '';
    };
}

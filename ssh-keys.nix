# Public SSH keys used in this flake, by owner.
#
# This file is data only: a key listed here grants nothing by itself. Each
# consumer names the keys it accepts, so a host key added for known_hosts
# does not become a login key anywhere.
#
#   base.nix, users/chris: admin logins for root and chris on hosts.
#   container-base.nix, zanzibar: chris inside containers.
#   coagulation, container-base.nix: hldc@colossus, the briefing collector.
#   distributed-build.nix: build clients (`nix-ssh`) and the builder host key.
#   base.nix: programs.ssh.knownHosts from `hosts`.
#   5teak: the Prism release SFTP account.
{
  # Personal keys, named after the machine holding the private half.
  users = {
    "chris@relic" =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMWU3a+HOcu4woQiuMoCSxrW8g916Z9P05DW8o7cGysH chris@relic";
    "chris@coagulation" =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHTBJjBj+lUM/P0ZiRZR2NY5qxXsUO6U/QTOraFGCRTG chris@coagulation";
    "chris@backwash" =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHsbltezi3shyqLwiPwXPaZ+t4VRGWfDevZypt7mMqMr chris@backwash";
  };

  # Public halves of each host's /etc/ssh/ssh_host_ed25519_key, named by
  # hostname. Reinstalling a host regenerates its key, so update its entry
  # afterwards:
  #   ssh-keyscan -t ed25519 <host>
  hosts = {
    coagulation = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICjn/gpQufYLJUPJNdXIR0t4sOUzFe5m6WkzUpbqpTgx";
    relic = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFnDfDzTyeVJRdrH9/AL9v1ka6fneiwWjlTolwJ5aiiK";
    backwash = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFQkwI56Mr3mNcrEgfuSTylphTLKuIyMihMH3nHtQyF7";
    midship = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPB9Ij0bdh4B43PUDfB2zCOSVLJogN/IL33JQmoqKB4a";
    turf = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMVC+H+pmLkOwZJQJOzi8utW1t3ejSGdVeuBDn7r6Til";
    warlock = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID8RSxWGgYQtNdlxGgoxKFuF6O9hWLHksCiDj244u/Jw";
    "343-guilty-spark" =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII+W3m/A8gR+rcLxuO0x8eoZMVtyBg6wNOKJ7tA0VEVy";
    "001-shamed-instrument" =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICob/Tt7QT103oiqZtiqHaBn34D+jmtst8ViQugVmkrK";
    "007-contrite-witness" =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBEkya3D31vLW5lltKV+6slQHmRcvw6nTt8QWvOHXayD";
    "049-abject-testament" =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPWhHUo1+jsXw3n9MCdc30u43nFlOHfffMJ2gJIFNfa5";
    "2401-penitent-tangent" =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN3uke7nxHqramRoZMzSyUf73+lXyyrTx5GCu9AlSPwq";
    "16807-abashed-eulogy" =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDY0zYnRV928dZGCmjSn5i/8cRWpy8V19feR5jHPyYIN";
    "117649-despondent-pyre" =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIH8XL9jJoOeXpfFuh2TdU7HSFF/4Jh+gMOS5d2OvzB3r";
  };

  # Automation keys whose private halves live outside this flake.
  ci = {
    # The briefing collector in colossus; private half in secrets/hldc-ssh-key.
    "hldc@colossus" =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHyJnVMmQBuN/vQzWCitGRDq9BbMQuVAi90MOfcuDS7s hldc@colossus";
    prism-release = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIG9NHsBpx/YIdpCKZwAKmfQ9U2XC7LX8MZG1YAvXaByI prism-release-ci";
  };
}

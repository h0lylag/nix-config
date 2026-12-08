{ den, ... }:
let
  sshKeys = import ../../ssh-keys.nix;
in
{
  den.aspects.chris = {
    # Receive user-class settings from the features selected by this host.
    includes = [ den.batteries.host-aspects ];

    # The user class configures the OS account.
    user = { ... }: {
      isNormalUser = true;
      initialPassword = "chris";
      extraGroups = [
        "networkmanager"
        "wheel"
      ];
      openssh.authorizedKeys.keys = [ sshKeys.users."chris@relic" ];
    };

    homeManager.imports = [ ./home.nix ];
  };
}

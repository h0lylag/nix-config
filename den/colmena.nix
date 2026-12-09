{
  inputs,
  config,
  lib,
  ...
}:
let
  hosts = config.den.hosts.x86_64-linux;

  # Every Den host is a node, tagged with its one role. Select a role with
  # `--on @TAG`; scripts/deploy.sh deploys every node but coagulation unless
  # told otherwise.
  roles = {
    workstation = [
      "backwash"
      "relic"
      "343-guilty-spark"
    ];
    server = [
      "coagulation"
      "midship"
      "turf"
      "warlock"
    ];
    m75q = [
      "001-shamed-instrument"
      "007-contrite-witness"
      "049-abject-testament"
      "2401-penitent-tangent"
      "16807-abashed-eulogy"
      "117649-despondent-pyre"
    ];
  };

  roleOf =
    name:
    let
      found = lib.filter (role: lib.elem name roles.${role}) (lib.attrNames roles);
    in
    if lib.length found == 1 then
      lib.head found
    else
      throw "den/colmena.nix: give ${name} exactly one role in `roles`; it has ${toString (lib.length found)}.";

  unknown = lib.subtractLists (lib.attrNames hosts) (lib.concatLists (lib.attrValues roles));
in
{
  flake.apps.x86_64-linux.colmena = {
    type = "app";
    program = lib.getExe inputs.colmena.packages.x86_64-linux.colmena;
  };

  flake.colmenaHive =
    lib.throwIf (unknown != [ ])
      "den/colmena.nix: `roles` names hosts Den does not define: ${toString unknown}"
      (
        inputs.colmena.lib.makeHive (
          {
            meta = {
              # legacyPackages adds a library overlay that nixosSystem does not use for pkgs.
              nixpkgs = import inputs.nixpkgs { system = "x86_64-linux"; };
              nodeNixpkgs = lib.mapAttrs (_: host: import host.nixpkgs { system = host.system; }) hosts;
              # Match nixosSystem's flake-aware library and version metadata.
              nodeSpecialArgs = lib.mapAttrs (_: host: { lib = host.nixpkgs.lib; } // host.specialArgs) hosts;
            };

            defaults.deployment = {
              # Each host builds its own system: build clients send the work to
              # coagulation, and the rest build it themselves. Only derivations
              # cross the deploying machine's link.
              buildOnTarget = true;
              targetUser = "root";
            };
          }
          // lib.mapAttrs (name: host: {
            # The same modules Den instantiates (den/schema.nix), so both build one system.
            imports = config.flake.nixosConfigurations.${name}.denModules;
            nixpkgs.flake.source = host.nixpkgs.outPath;
            deployment = {
              # Tailscale MagicDNS names also work when the LAN is unreachable.
              targetHost = host.hostName;
              tags = [ (roleOf name) ];
              # The workstation you sit at deploys itself with `colmena apply-local`.
              allowLocalDeployment = roleOf name == "workstation";
            };
          }) hosts
        )
      );
}

final: prev:
let
  # Every top-level pkgs/<name>/package.nix is part of pkgs.local. Discover
  # ordinary recipes from that layout so adding one does not require a second
  # catalogue entry; keep only package-set and argument exceptions below.
  discovered = final.lib.filesystem.packagesFromDirectoryRecursive {
    inherit (final) callPackage;
    directory = ../pkgs;
  };
in
{
  local = discovered // {
    # This package uses libraries from the pinned unstable package set.
    imgcat-django = final.unstable.callPackage ../pkgs/imgcat-django/package.nix { };
    # Harbor pins litellm, filelock, and platformdirs above the stable
    # package set's versions.
    harbor = final.unstable.callPackage ../pkgs/harbor/package.nix { };
    # These override the llama.cpp 1.x recipe (disabledTests, npm UI hooks),
    # which only the unstable package set carries.
    llama-cpp-rdna-boosts = final.unstable.callPackage ../pkgs/llama-cpp-rdna-boosts/package.nix { };
    valinor = final.unstable.callPackage ../pkgs/valinor/package.nix { };
  };
}

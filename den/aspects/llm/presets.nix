# Reads a directory of model presets. Each file is a set of llama-server
# flags that clients select by name: the file name minus .nix is the preset id.
lib: dir:
lib.mapAttrs'
  (file: _: lib.nameValuePair (lib.removeSuffix ".nix" file) (import (dir + "/${file}")))
  (
    lib.filterAttrs (file: type: type == "regular" && lib.hasSuffix ".nix" file) (builtins.readDir dir)
  )

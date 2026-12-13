_final: prev: {
  # nixpkgs' nanopb generator now wraps every script in bin/, so
  # bin/nanopb_generator.py is a bash wrapper that sets PYTHONPATH and PATH.
  # chiaki-ng's FindNanopb finds that file by name and hands it to the Python
  # interpreter, which reads shell as Python and fails with a SyntaxError. Run
  # the wrapper as the program instead; it starts the same generator and already
  # puts protoc on PATH. See NixOS/nixpkgs#599542.
  chiaki-ng = prev.chiaki-ng.overrideAttrs (old: {
    postPatch =
      (old.postPatch or "")
      + "\n"
      + ''
        substituteInPlace lib/protobuf/CMakeLists.txt \
          --replace-fail '"''${PYTHON_EXECUTABLE}" "''${NANOPB_GENERATOR_PY}"' '"''${NANOPB_GENERATOR_PY}"'
      '';
  });
}

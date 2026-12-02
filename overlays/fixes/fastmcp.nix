_final: _prev: {
  # fastmcp's test suite is not sandbox-stable. 3.2.3's stateful proxy client
  # tests failed with a cancel-scope RuntimeError; 3.4.7 (relic's unstable set)
  # timed out 3-9 tests per run in its 5.8K-test suite - different files each
  # run, even with nixpkgs's 5s -> 50s pytest-timeout bump - when the desktop
  # was loaded. It gates mcp-nixos and the whole system-path. Skip the check
  # phase; re-enable once the suite runs deterministically under nixpkgs CI.
  pythonPackagesExtensions = _prev.pythonPackagesExtensions ++ [
    (_pyFinal: pyPrev: {
      fastmcp = pyPrev.fastmcp.overridePythonAttrs (_old: {
        doCheck = false;
      });
    })
  ];
}

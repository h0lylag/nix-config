{
  lib,
  python3Packages,
}:

python3Packages.buildPythonApplication {
  pname = "homelab-data-collector";
  version = "0.1.0-unstable-2026-12-20";

  # Private repository: fetched with the evaluating user's git credentials
  # (`gh` login or SSH key), so no hash is needed. update.sh bumps the rev.
  src = builtins.fetchGit {
    url = "https://github.com/h0lylag/homelab-data-collector.git";
    rev = "a15150c9eb5d46ffb7fbdff79014e7c7b74063c1";
  };

  pyproject = true;

  build-system = [ python3Packages.setuptools ];
  dependencies = [ python3Packages.sqlalchemy ];

  doCheck = false;

  passthru.updateScript = ./update.sh;

  meta = with lib; {
    description = "Homelab collectors, state storage, and chat briefings";
    homepage = "https://github.com/h0lylag/homelab-data-collector";
    platforms = platforms.linux;
    mainProgram = "hldc";
  };
}

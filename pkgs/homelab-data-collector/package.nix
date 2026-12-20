{
  lib,
  python3Packages,
}:

python3Packages.buildPythonApplication rec {
  pname = "homelab-data-collector";
  version = "0.1.0";

  src = builtins.fetchGit {
    url = "https://github.com/h0lylag/homelab-data-collector.git";
    rev = "a15150c9eb5d46ffb7fbdff79014e7c7b74063c1";
  };

  pyproject = true;

  build-system = [ python3Packages.setuptools ];
  dependencies = [ python3Packages.sqlalchemy ];

  doCheck = false;

  meta = with lib; {
    description = "Homelab collectors, state storage, and chat briefings";
    homepage = "https://github.com/h0lylag/homelab-data-collector";
    platforms = platforms.linux;
    mainProgram = "hldc";
  };
}

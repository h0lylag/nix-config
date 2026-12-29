"""Run Pier with its sandbox proxy open to the model server's port.

The proxy admits only the model server's host name, but refuses every port except
80 and 443.
"""

import os

from pier.cli.main import app
from pier.environments import agent_setup

STOCK = "acl Safe_ports port 80 443\n"
bootstrap = agent_setup.squid_bootstrap_command()
if STOCK not in bootstrap:
    raise SystemExit("Pier's proxy configuration changed; update pier.py")
bootstrap = bootstrap.replace(STOCK, f"acl Safe_ports port 80 443 {int(os.environ['MODEL_PORT'])}\n")
agent_setup.squid_bootstrap_command = lambda: bootstrap

app()

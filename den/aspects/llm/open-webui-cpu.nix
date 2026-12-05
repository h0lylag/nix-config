# Open WebUI in front of coagulation's llama-swap. Its model picker lists
# llama-swap's presets; choosing one makes llama-swap start that model,
# stopping the other.
{ config, ... }:
{
  services.open-webui = {
    enable = true;

    # Reachable only over the tailnet, like llama-swap: the firewall opens
    # only tailscale0. Not the module's default 8080, which cadvisor uses here.
    #
    # IPv4, not "::": uvicorn binds "::" IPv6-only, and MagicDNS resolves
    # coagulation to its IPv4 tailnet address, so http://coagulation:3000
    # was refused.
    host = "0.0.0.0";
    port = 3000;

    environment = {
      # The module's defaults, which setting environment replaces.
      SCARF_NO_ANALYTICS = "True";
      DO_NOT_TRACK = "True";
      ANONYMIZED_TELEMETRY = "False";

      # Open WebUI stores these in its database on first start; later
      # changes go through Admin Settings > Connections.
      ENABLE_OLLAMA_API = "False";
      OPENAI_API_BASE_URL = "http://127.0.0.1:${toString config.services.llama-swap.port}/v1";
      OPENAI_API_KEY = "none";

      # Reading a model into RAM takes tens of seconds, and a long answer
      # takes minutes, so wait for the first token far longer than the default.
      AIOHTTP_CLIENT_TIMEOUT = "3600";
    };
  };
}

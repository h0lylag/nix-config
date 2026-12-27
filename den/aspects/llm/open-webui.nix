# Open WebUI chat frontend for relic's llama-swap; its model picker lists every
# engine's models.
{ ... }:
{
  services.open-webui = {
    enable = true;

    # Matches coagulation's Open WebUI port.
    port = 3000;

    environment = {
      # The module's defaults, which setting environment replaces.
      SCARF_NO_ANALYTICS = "True";
      DO_NOT_TRACK = "True";
      ANONYMIZED_TELEMETRY = "False";

      # Open WebUI stores these in its database on first start; later
      # changes go through Admin Settings > Connections.
      ENABLE_OLLAMA_API = "False";
      OPENAI_API_BASE_URL = "http://127.0.0.1:8081/v1";
      OPENAI_API_KEY = "none";

      # Loading a model and reading a long prompt can take minutes.
      AIOHTTP_CLIENT_TIMEOUT = "3600";
    };
  };
}

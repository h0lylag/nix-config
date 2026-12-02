# Open WebUI chat frontend, pointed at relic's llama-server from the browser.
# This was the build-broken one on nixpkgs-unstable's Python 3.14 (open-webui
# 0.12.3, makeWrapper rejecting --set FRONTEND_BUILD_DIR); the recipe builds
# again at the current pin.
{ ... }:
{
  services.open-webui.enable = true;
}

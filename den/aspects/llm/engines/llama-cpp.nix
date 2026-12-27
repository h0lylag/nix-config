# llama.cpp's models for ../llama-swap-gpu.nix, as llama-swap model entries: one per
# preset in ../models/gpu, named <preset>-llama-cpp.
#
# The presets are tuned for relic's 24 GiB GPU. Most set no -ngl, so layer
# placement is left to llama.cpp's autofit: for the MoE presets it keeps the
# attention path and KV cache in VRAM and leaves the expert weights in system RAM.
{
  lib,
  pkgs,
  cacheDir,
  origin,
  mcpSearxngPort,
}:
let
  # Web search in llama-server's own web UI, /upstream/<model>/. llama-server only
  # spawns stdio MCP servers, so mcp-proxy connects it to ../websearch.nix's service.
  mcpServers = (pkgs.formats.json { }).generate "llama-cpp-mcp.json" {
    mcpServers.searxng = {
      command = lib.getExe pkgs.mcp-proxy;
      args = [
        "--log-level"
        "WARNING"
        "--transport"
        "streamablehttp"
        "http://127.0.0.1:${mcpSearxngPort}/mcp"
      ];
    };
  };

  # A preset may override these.
  common = {
    # The free-VRAM margin --fit leaves for the rest of the system. The desktop and
    # games share this GPU; at the default 1 GiB margin their runtime buffers
    # filled VRAM, KWin could not pin framebuffers, and prompt processing stalled
    # at 0.1 tok/s.
    fit-target = 4096;
    flash-attn = "on";
    parallel = 1;
    mcp-servers-config = mcpServers;
    # With MCP servers set, llama-server answers any other host name with 403, and
    # llama-swap passes the client's Host header on.
    cors-origins = origin;
  };

  toArgs = lib.cli.toCommandLine (name: {
    option = "--${name}";
    sep = null;
    explicitBool = false;
  });
in
lib.mapAttrs' (
  preset: flags:
  let
    name = "${preset}-llama-cpp";
    args = toArgs (common // flags // { alias = name; });
  in
  lib.nameValuePair name {
    cmd = "${lib.getExe' pkgs.llama-cpp-rocm "llama-server"} --host 127.0.0.1 --port \${PORT} ${lib.escapeShellArgs args}";
    env = [ "LLAMA_CACHE=${cacheDir}" ];
    # Answers only once the model is loaded.
    checkEndpoint = "/health";
  }
) (import ../presets.nix lib ../models/gpu)

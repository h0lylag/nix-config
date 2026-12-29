# Citri's model for ../llama-swap-gpu.nix, as a llama-swap model entry.
{
  lib,
  pkgs,
  tailnetName,
}:
let
  abliterated = import ../models/glimmer-abliterated.nix pkgs;

  # Muse Glimmer 1.5, abliterated. With a local -m file the launcher resolves no HF
  # preset, so --draft and --mmproj must be files too.
  id = "glimmer-int4-abliterated-citri";
  args = [
    "--engine"
    "MuseGlimmer15/RX7900XTX"
    "-m"
    abliterated.model
    "--draft"
    abliterated.draft
    "--mmproj"
    abliterated.mmproj
    "--model-id"
    id
    # Explicit, so that a start without enough free VRAM fails. By default the
    # context shrinks to fit, and the agents would run past its end.
    "--context-size"
    "262144"
    # One conversation in VRAM. By default Citri fills the VRAM that is free at
    # start with more, and the desktop shares this GPU.
    "--gpu-sessions"
    "1"
    # The others stay in RAM, so that returning to one does not read it all
    # again. A full one takes about 2.5 GiB; the budget, in MiB, holds 16.
    "--cache-size"
    "40960"
    # Also accept calls that stray from the template's format. By default they
    # come back as text, which ends an agent's turn.
    "--enable-tolerant-tool-calls"
  ];
in
{
  ${id} = {
    cmd = "${lib.getExe pkgs.local.citri} ${lib.escapeShellArgs args} --listen 127.0.0.1:\${PORT}";
    # llama-swap passes the client's Host header on.
    env = [ "CITRI_ALLOWED_HOSTS=${tailnetName}" ];
    checkEndpoint = "/health";
  };
}

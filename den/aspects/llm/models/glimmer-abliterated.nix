# Muse Glimmer 1.5's INT4 weights with the refusal subspace projected out of them
# (mrfakename's rank-2 abliteration, measured separately for chat and think mode:
# 0/100 think-mode refusals, first-token KL 0.13), and Meta's drafter and
# projector, unedited. Strata, Citri and Pyroclast serve the same files.
#
# The hashes are that repository's git-LFS OIDs, and the revision is its HEAD
# commit, so a re-upload upstream cannot break a pinned fetch.
pkgs:
let
  repo = "https://huggingface.co/mrfakename/Muse-Glimmer-1.5-30B-abliterated-GGUF/resolve/765cb7ae2727d12af19b7b1ab97ff3bab1cf8e64";
in
{
  model = pkgs.fetchurl {
    url = "${repo}/Muse-Glimmer-1.5-30B-abliterated-INT4-Q4_K.gguf";
    hash = "sha256-L+46NsNtY2UmJgHqeGxDPtA+Pl8qPDhY5fEnbaYdhaM=";
  };
  draft = pkgs.fetchurl {
    url = "${repo}/dflash-Muse-Glimmer-1.5-30B-INT4-Q4_K.gguf";
    hash = "sha256-9gq23uEIfYMM6hYei5qgGQ/k4d2FenjKqJKqJmT0YdI=";
  };
  mmproj = pkgs.fetchurl {
    url = "${repo}/mmproj-Muse-Glimmer-1.5-30B-INT4.gguf";
    hash = "sha256-e3zK8NBXMtQsbEGt0WYWCGz/30JsfFW5Rg24JCnaKCc=";
  };
}

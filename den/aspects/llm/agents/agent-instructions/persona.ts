// The persona for a model, read from the files sops-nix decrypts.
import { readFileSync } from "node:fs";

export const persona = (modelID?: string): string =>
  readFileSync(/glimmer/i.test(modelID ?? "") ? "@glimmer@" : "@default@", "utf8").trim();

// Fills in the placeholder that PERSONALITY.md holds.
export const fillPersona = (text: string, modelID?: string): string =>
  text.replaceAll("%PERSONA%", () => persona(modelID));

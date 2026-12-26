import { fillPersona } from "@persona@";

// Kilo has OpenCode 1's plugin API.
export const Persona = async () => ({
  "experimental.chat.system.transform": async (input: any, output: { system: string[] }) => {
    output.system.forEach((text, i) => {
      output.system[i] = fillPersona(text, input.model?.id);
    });
  },
});

import { fillPersona } from "@persona@";

export default function (pi: any) {
  pi.on("before_agent_start", (event: { systemPrompt: string[] }, ctx: any) => ({
    systemPrompt: event.systemPrompt.map((text) => fillPersona(text, ctx.model?.id)),
  }));
}

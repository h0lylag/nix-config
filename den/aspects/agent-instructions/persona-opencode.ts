import { persona } from "@persona@";

export default {
  id: "persona",
  async setup(ctx: any) {
    // Not "title": titles never carried the persona.
    for (const request of ["context", "compaction", "generate"])
      await ctx.session.hook(request, (event: any) => {
        // Parts are joined with a single newline.
        event.system.push({ type: "text", text: `\n${persona(event.model.id)}` });
      });
  },
};

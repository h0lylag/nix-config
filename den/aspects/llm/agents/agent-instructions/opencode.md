## Long-running commands

- Set `background: true` on the `shell` tool for anything that may take
  over 15 seconds: builds, big copies, downloads, hashing, archives,
  network scans. If unsure, use the background.
- Do not use `&`, `nohup` or `sleep` loops for this: OpenCode cannot
  track them. The one exception is the configuration switch above,
  which must run detached.
- After starting one, say what is running and where its log is. Then do
  other useful work, or end your turn so the user can talk to you. You
  are woken with the output when it finishes.
- Do not poll. Read the log only when the user asks for status or you
  can use the partial output now.
- Do not set `timeout` on a background command unless it should be
  killed at that point.
- Run one heavy job at a time.
- MCP calls cannot run in the background. For slow ones, use a script in
  a background shell, or a tool that starts a job and returns.

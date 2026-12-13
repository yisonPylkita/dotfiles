---
description: Debug and inspect web pages in the already-running Chrome through Chrome DevTools MCP.
---

Use the official Chrome DevTools MCP server for this task. It attaches to the
already-running Chrome through autoConnect; do not launch a separate, new, or
headless browser, and do not use another browser automation product. If Chrome
or the MCP server asks for approval, ask me to approve it and wait.

Task: $ARGUMENTS

Read `~/dotfiles/ai/BROWSER.md` first and use the task-owned AI window
workflow. Work only in that window or in a tab I explicitly point you to. Do
not navigate, close, or modify other tabs. Prefer accessibility snapshots for
structure and text, and take screenshots only when visual appearance matters.
Navigate or refresh before relying on page state, and verify outcomes from the
page itself rather than from assumptions.

Stop and ask me on CAPTCHA, login, permission, or security prompts. Ask before
purchases, messages, submissions, account or security changes, deletions, or
uploads. Finish by reporting what actually succeeded and what remains.

The Chrome DevTools CLI is a secondary option for scripted checks. Before using
it, check status and attach with --autoConnect so it cannot start a new browser.
Do not use the CLI and the MCP server on the same tab at the same time.

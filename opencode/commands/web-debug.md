---
description: Debug and inspect web pages in the workspace's dedicated agent Chrome through Chrome DevTools MCP.
---

Use the official Chrome DevTools MCP server for this task. It connects to the
current repository/workspace's dedicated visible agent Chrome profile through
`~/ai-chrome/bin/ai-chrome`; do not use `--autoConnect`, the personal Chrome
profile, a separate new browser, a headless browser, or another browser
automation product. Work in the background and never activate Chrome windows or
steal OS focus.

Task: $ARGUMENTS

Read `~/ai-chrome/BROWSER.md` first and use the task-owned tab workflow with
`ai-window`. Work only in your session's marker tabs in this workspace's agent
Chrome. Do not navigate, close, or modify other sessions' tabs, other
workspaces' profiles, or the user's personal Chrome.

Keep every operation in the background: target pages by `pageId`, use
`select_page` with `bringToFront: false` or omit it, never pass
`bringToFront: true`, and prefer CDP-based MCP interactions over native
mouse/keyboard automation. With `--backgroundNewPages` enabled, `new_page`
always opens tabs in the background. If foreground interaction is unavoidable,
ask the user first.

Prefer accessibility snapshots for structure and text, and take screenshots
only when visual appearance matters. Navigate or refresh before relying on
page state, and verify outcomes from the page itself rather than from
assumptions.

Stop and ask the user on CAPTCHA, login, site permission, or security prompts.
Ask before purchases, messages, submissions, account or security changes,
deletions, or uploads. Finish by reporting what actually succeeded and what
remains.

The Chrome DevTools CLI is a secondary option for scripted checks. Run it
through `~/ai-chrome/bin/ai-chrome cli <command...>` from the workspace
directory, which manages that workspace's private loopback daemon. Never use
`--autoConnect` or a fixed shared port. Do not use the CLI and the MCP server on
the same tab at the same time.

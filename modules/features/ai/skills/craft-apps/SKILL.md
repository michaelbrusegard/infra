---
name: craft-apps
description: Drive the installed Craft apps (any *Craft app, such as PhotoCraft or SolidCraft) and Blender. Use when a task reads, edits, converts or renders a PDF, image, raw photo, vector drawing, video, audio, layout, document, slide deck, spreadsheet, CAD part or Blender scene, or names one of these apps.
---

# Craft apps

Each app has a window (`photocraft`) and a headless tool (`photocraft-cli`)
that run the same commands.

For one-shot work on files, such as converting, extracting, rendering or
batches, use the headless tool:

1. Run `<app>-cli --help`. Subcommands differ per app and change between
   releases.
2. Write the result to a new file beside the input.
3. Read the result back with the same tool (info, text or a rendered PNG)
   before reporting it done.

For many calls against one open document, or edits the user wants to watch,
use the `apps` MCP server. Blender is the app `blender` there, and only while
Blender is open.

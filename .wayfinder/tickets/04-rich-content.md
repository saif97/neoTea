---
title: Rich content in Neovim
type: research
status: closed
assignee: claude
blocked_by: []
---

## Question

For each rich content type T3 sends (markdown, mermaid, HTML renders, MCP apps, images), what is the best Neovim option: native render (render-markdown.nvim, image.nvim, `vim.ui.img`, mermaid-to-image via CLI), text fallback, or open in an external browser?

## Resolution

Details: [research/rich-content.md](../research/rich-content.md).

- Markdown: render-markdown.nvim, inline.
- Images: snacks.nvim image, inline in Ghostty/Kitty (placeholder mode). Signed asset URLs fetchable for 1 h.
- Mermaid: raw fenced block by default; opt-in inline render via snacks + `mmdc` (Node + headless Chrome, slow).
- HTML renders: `vim.ui.open` on the signed asset URL. Safe: served with a sandbox header.
- MCP Apps: open the thread in the paired web UI. Hosting them in nvim is out of scope.
- `vim.ui.img` too immature for now (experimental, PNG only, screen-positioned).
- No inline images under Zellij: another reason to run plain nvim.

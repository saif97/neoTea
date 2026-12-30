# Rich content in Neovim (2026-12-10)

How to show each T3 content type in a Neovim client on Ghostty and Kitty.
Sources: plugin READMEs and source on `main`/`master`, neovim `runtime/doc`, pingdotgg/t3code `main`.
Dates are last commits from the GitHub API.

## Recommendation

| Type | MVP | Inline? | Cost |
|---|---|---|---|
| Markdown | render-markdown.nvim on a `ft=markdown` thread buffer | Yes | One plugin. Nvim >= 0.10. |
| Images | snacks.nvim `image` | Yes (Kitty, Ghostty) | ImageMagick for non-PNG. Signed URLs download with plain curl. |
| Mermaid | snacks.nvim `image` (built-in `mmdc` step) | Yes, optional | `mmdc` needs Node >= 22.13 plus Puppeteer/Chromium (about 1 s per diagram). Fallback: show the raw fence. |
| HTML renders | `vim.ui.open(<signed asset URL>)` | No | None. The server's CSP sandbox keeps it safe. |
| MCP Apps | `vim.ui.open(<web UI thread URL>)` | No | The browser must be paired with the T3 server. |

Inline is realistic for markdown, images and mermaid. HTML and MCP Apps must go external.

## Markdown
- **render-markdown.nvim**: last commit 2026-12-02. Renders with treesitter and extmarks. Only renders the visible range. Can render "markdown injected into any file". Needs Nvim >= 0.9; 0.10 is recommended. https://github.com/MeanderingProgrammer/render-markdown.nvim
- **markview.nvim**: last commit 2026-12-02. Also covers HTML, LaTeX, Typst and YAML, with hybrid and splitview modes. Needs Nvim >= 0.10.3. Its README recommends `nowrap`, which is a poor fit for chat prose. "Images" means link styling, not pixels. https://github.com/OXY2DEV/markview.nvim
- Pick render-markdown. It is less opinionated and wraps better. Neither plugin draws images or diagrams.

## Images
- **`vim.ui.img`**: shipped in v0.13.0 on 2026-12-09. Marked **EXPERIMENTAL**. Supports "PNG images via the Kitty graphics protocol" only. It takes screen `row`/`col`, and the backend just moves the cursor and places the image (`runtime/lua/vim/ui/img/_kitty.lua`). It has no buffer anchoring, no Unicode placeholders, no format conversion and no tmux handling. You would have to re-place images on every scroll. Revisit once it stabilizes. https://github.com/neovim/neovim/blob/master/runtime/lua/vim/ui/img.lua, https://neovim.io/doc/user/lua.html#vim.ui.img
- **snacks.nvim `image`**: last commit 2026-12-08. Uses the Kitty graphics protocol. Lists kitty and ghostty with `placeholders = true` (`lua/snacks/image/terminal.lua`), so images live inline in the buffer as Unicode placeholders and scroll with the text. Supports tmux via passthrough. **Does not support Zellij** ("no support for passthrough"). That matters because t3code.nvim uses Zellij. Downloads URLs with `curl -L` (`convert.lua`) and has no auth headers, which is fine because T3 asset URLs are signed. Needs ImageMagick for every format except PNG. Also has `Snacks.image.hover()` for a float. https://github.com/folke/snacks.nvim/blob/main/docs/image.md
- **image.nvim**: last commit 2026-09-04; release v1.5.1 on 2026-02-21. Backends are kitty, ueberzugpp and sixel. README says Ghostty support is "not that much information about this yet! SUBJECT TO CHANGE". Needs ImageMagick (CLI or LuaRock). Supports remote URLs via curl. https://github.com/3rd/image.nvim
- T3 side: asset URLs are signed with a 1 h TTL (`ASSET_TOKEN_TTL_MS`, `apps/server/src/assets/AssetAccess.ts`), so they need no bearer header. `vim.net.request` (0.13) can fetch bytes with headers if needed.
- Ghostty draws Kitty Unicode placeholders. Kitty's protocol docs list Ghostty as an implementer. A placeholder-matching fix landed in ghostty-org/ghostty#15086 (2026-11). https://github.com/ghostty-org/ghostty/issues/14843, https://github.com/kovidgoyal/kitty/blob/master/docs/graphics-protocol.rst

## Mermaid
- **mermaid-cli (`mmdc`)**: v12.2.0, last commit 2026-11-02. Outputs SVG, PNG or PDF. Needs Node >= 22.13, plus `puppeteer ^25` as a peer dependency, which downloads headless Chrome. https://github.com/mermaid-js/mermaid-cli
- **snacks image** has a treesitter query for ```` ```mermaid ```` fences (`queries/markdown/images.scm`). It runs `mmdc -i {src} -o {file} -b transparent -t <dark|neutral> -s {scale}`, caches the result, and shows it inline. No extra plugin needed.
- **diagram.nvim**: last commit 2026-09-03. Supports mermaid, plantuml, d2 and gnuplot. **Requires image.nvim**, so it adds a second image stack. Skip it if we use snacks. https://github.com/3rd/diagram.nvim
- Cost: Chromium startup per render, plus streaming churn. Render only after a message finalizes. Make it opt-in, and keep the raw fence (syntax highlighted by render-markdown) as the default.

## HTML renders
- T3 serves HTML assets with `Content-Security-Policy: sandbox allow-scripts allow-forms allow-popups allow-downloads` ("Opaque origin blocks cookies, storage and API access", `apps/server/src/http.ts`). Opening the signed URL as a top-level page in any browser keeps the iframe-equivalent sandbox. So `vim.ui.open(url)` is safe and costs nothing.
- Terminal browsers:
  - **awrit**: Chromium (CEF) drawn over the Kitty protocol. Last commit 2026-04-25. "Works best in Kitty v0.28+". Build is CMake+Ninja; Brew only on macOS. Runs as a full-screen terminal app in a split or tab, not inside a Neovim buffer. https://github.com/chase/awrit
  - **carbonyl**: last commit 2023-02-26, last release v0.0.3. Dead. https://github.com/fathyb/carbonyl
  - **browsh**: headless Firefox rendered to text. Last commit 2026-12-08 (CI only); last release v1.8.3 on 2024-01-29. Text-only output defeats the purpose of an HTML render. https://github.com/browsh-org/browsh
- Verdict: external browser. awrit in a Kitty split is a possible later nicety, not MVP.

## MCP Apps
- They need a host that runs a `ui://` HTML document and relays postMessage JSON-RPC. Even T3 mobile does this with a WebView and a relay document (`apps/mobile/src/features/threads/mcpAppRelayDocument.ts`). No Neovim or terminal option can host one.
- MVP: show a placeholder line ("MCP App: <name> — open in browser"). The action calls `vim.ui.open` on the web UI thread route, `/<environmentId>/<threadId>` (`apps/web/src/routes/_chat.$environmentId.$threadId.tsx`). The browser must already be paired.
- A local relay page served by the plugin would mean reimplementing T3's host bridge. That is scope creep.

## Fallback
- `vim.ui.open(path_or_url)` opens with the system handler (`xdg-open` / `open`). It works everywhere, including Zellij, SSH (with forwarding caveats) and unsupported terminals. https://neovim.io/doc/user/lua.html#vim.ui.open()
- Gate inline rendering on `Snacks.image.supports_terminal()`, or the private `vim.ui.img._supported()` (it blocks for up to 1 s). Otherwise fall back to a link plus `vim.ui.open`.

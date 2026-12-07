# PWeb — PlanetOS Web Browser & Engine

PWeb is the native web browser (`pweb.elf`) and rendering engine (`pweb.dlib`) for PlanetOS, built on `soup.dlib` (HTTP/1.1 & HTTP/2), `pjs.dlib` (ES2020), Cairo/Pango, `StbImage`/`SvgRenderer`, and GTK.

## Architecture

- [dom.plan](dom.plan) — `HtmlParser` & `DomNode` tree, attributes, class matching, `querySelector` / `querySelectorAll`.
- [css.plan](css.plan) — `CssEngine` & `CssStyle` (specificity, cascade, `@media` viewport queries, custom properties `--*` / `var(...)`, box model, per-side borders, Flexbox properties).
- [layout.plan](layout.plan) — `LayoutEngine` & `LayoutBox` (block, inline, `inline-block`, `table`, `flex` / `inline-flex`, `box-sizing: border-box` / `content-box`, percentage widths, `min-width` / `min-height`).
- [paint.plan](paint.plan) — `Painter` (Cairo + Pango rendering, per-side borders, `border-radius`, `overflow: hidden` clipping, raster & SVG images).
- [web_view.plan](web_view.plan) — `WebView` (PJS DOM bindings, parallel resource fetching, progressive loading pipeline, hit testing & navigation).
- [pweb_app.plan](pweb_app.plan) — `PWebApp` (`pweb.elf` GTK browser UI with history, async navigation, and progressive repainting).
- [pweb_test.plan](pweb_test.plan) — End-to-end test suite (`pweb_test.elf`).

## Recent Features

### Progressive Rendering
`WebView` exposes phased loading (`begin_load_html`, `collect_stylesheet_urls`, `apply_external_css`, `collect_script_urls`, `run_scripts_with_sources`, `prepare_images`, `fetch_image_task`, `apply_ready_images`) while keeping `load_html` synchronous for tests and callers.
`BrowserState.start_async_navigate` in `pweb_app.plan` repaints the viewport after each milestone:
1. Initial HTML + inline `<style>`
2. External `<link rel="stylesheet">`
3. External & inline `<script>` execution
4. Incremental `<img>` decoding/rendering as each image finishes downloading

Replacing a navigation cancels its in-flight HTML, CSS, script, and image requests; per-navigation results prevent late responses from being applied to the new page.

Asset memory is bounded: Soup limits response bodies (including decompressed data) to 16 MiB and headers to 64 KiB; PWeb limits fetched CSS/scripts to 16 MiB per batch, decoded images to 4,194,304 pixels each, and retained image surfaces to 16,777,216 pixels per page. SVG surfaces use the same per-image pixel limit.

### HTML/CSS & Layout Improvements
- **Flexbox (`display: flex` / `inline-flex`)**: `flex-direction` (`row`, `row-reverse`, `column`, `column-reverse`), `justify-content`, `align-items`, `flex-wrap`, `gap`, `flex-grow`, and `flex` shorthand.
- **Box Model & Units**: `box-sizing: border-box` / `content-box`, percentage `width` and `max-width`, `min-width`, `min-height`, and `overflow: hidden` clipping.
- **Per-Side Borders**: `border`, `border-top/right/bottom/left`, `border-*-width`, and `border-*-color`.
- **CSS Custom Properties & `@media`**: `--var` inheritance with `var(--name, fallback)` resolution and `@media (min-width / max-width / print / prefers-color-scheme)` evaluation against `viewport_width`.
- **CSS-2026 & Simple.css Support**: combinators (` `, `>`, `+`, `~`), attribute selectors (`[attr]`, `=`, `^=`, `$=`, `*=`, `~=`, `|=`), pseudo-classes (`:root`, `:first-child`, `:last-child`, `:only-child`, `:first-of-type`, `:last-of-type`, `:nth-child`, `:nth-of-type`, `:not`, `:where`, `:is`, `:empty`, `:link`, `:any-link`, `:enabled`, `:disabled`, `:checked`), `!important`, `calc()`, `clamp()`, `min()`, `max()`, `vw`/`vh`, logical box properties (`margin-inline*`, `margin-block*`, `padding-inline*`, `padding-block*`, `border-inline-start`), `display: grid` (`grid-template-columns`, `grid-column`), `float`/`clear`, percentage `border-radius`, `list-style-type: none`, and `<details>`/`<summary>`.
- **WHATWG HTML5 Parsing**: implicit closing for `<p>`, `<li>`, `<dt>`/`<dd>`, `<option>`/`<optgroup>`, `<tr>`/`<td>`/`<th>`/`<thead>`/`<tbody>`/`<tfoot>`; RAWTEXT & RCDATA (`<title>`, `<textarea>`); `<![CDATA[...]]>` preservation; `[hidden]` support; and extended named/numeric character references.
- **`hstring` & Memory/Performance Hardening**: `DomNode.tag_name`, `DomNode.attrs` (`HashTable<hstring, string>` with `hstr_hash`/`hstr_equal`), `CssRuleIndex` (`HashTable<hstring, GenericArray<CssRule>?>`), `CssDecl.prop`, and `CssStyle` state fields use `planc`'s CRC32C-hashed `hstring` for O(1) literal/key comparisons; `matches_selector` uses a `[NoAlloc]` fast-path for simple selectors; and `planc` guards `null` inputs in `__planc_hstr_concat` and frees temporary `hstring <-> string` call arguments.

## Building, Testing & Running

```bash
# Build pweb.dlib, pweb_test.elf, and pweb.elf
bash ports/pweb/build.sh

# Run full QEMU test suite (23 tests)
bash ports/pweb/run_tests.sh

# Launch PlanetOS in QEMU with pweb.elf
./run-qemu.sh --add=pweb.elf --run=pweb.elf
```

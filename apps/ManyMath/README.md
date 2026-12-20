# ManyMath

The ManyMath web distribution contains a website and an editor:

- `/` is the ManyMath LLC website and product directory.
- `/edit/` is the ManyUI LaTeX editor powered by the RaTeX WebAssembly engine.

The editor keeps multiple documents in local device storage, includes built-in
templates, and imports or exports standard `.tex` files. Formatting snippets,
a word count, formula diagnostics, and exact click-to-source selection are
available in desktop and compact layouts. Press `Ctrl`/`Cmd`+`Enter` to update
the preview, or enable Auto render to update it as you type.
This release does not include accounts, collaboration, or cloud storage.

The document parser supports a subset of LaTeX around the RaTeX math engine:
document metadata and `\maketitle`, sections, paragraphs and text styles,
nested lists, theorem and proof environments (including tcolorbox's
`\newtcbtheorem` boxes), tables, figure captions,
footnotes, code listings, simple TikZ diagrams, cross-references, citations to
a `thebibliography` list, comments, and display math. Preamble `\newcommand`
definitions apply to the math, and `\DeclareUrlCommand` commands read like
`\url`. It does not load document classes or packages,
follow `\input` or `\include`, read BibTeX or biblatex files, or show
`\includegraphics` images. Exported `.tex` files hold the source exactly as
written, so a document with its preamble compiles with a TeX distribution.

## Build the web distribution

From the ManyMath repository root:

```sh
./apps/ManyMath/tool/build_web.sh
./apps/ManyMath/tool/verify_web_dist.sh
```

The build script compiles the RaTeX WASM module, builds Flutter with a
`/edit/` base href, and assembles the company site and editor under
`apps/ManyMath/build/dist`.

To preview the build locally:

```sh
python3 -m http.server 8080 --directory apps/ManyMath/build/dist
```

Open `http://127.0.0.1:8080/` for the company home or
`http://127.0.0.1:8080/edit/` for the editor.

The production host must serve `.wasm` files as `application/wasm` and must not
rewrite missing JavaScript or WASM files to either HTML entry point. The smoke
script verifies those conditions using a local static server.

## Site screenshots

The site shows the editor on the desktop, in the browser and on a phone,
from screenshots in `site/assets/shots/`. One script captures them and
rewrites the showcase markup in `site/index.html`:

```sh
./apps/ManyMath/tool/capture_showcase.sh                 # every platform
./apps/ManyMath/tool/capture_showcase.sh --only desktop  # one platform
./apps/ManyMath/tool/capture_showcase.sh --only web --only phone --no-build
```

- `desktop` builds the Linux app and runs it under `xvfb-run` at 1152x720
  with `GDK_SCALE=2` (display `SHOWCASE_DISPLAY`, default 76): the lecture
  notes with the outline open, in all four themes for the hero, and a
  problem set with the file menu open.
- `web` and `phone` build the web distribution and open it in Google Chrome
  with Playwright (found through `NODE_PATH`) on `SHOWCASE_PORT` (default
  8764): find and replace at 1152x720, and the typeset preview and the
  document list at 390x844 on a touch screen. Every shot is captured at
  twice the pixel density.

Each shot starts from fresh storage holding the invented documents in
`tool/showcase_seed.dart`, and the capture makes no request off the machine.
`site/showcase.json` holds the alt text and captions; after editing it, run
`python3 apps/ManyMath/tool/showcase.py apps/ManyMath/site`. It also writes
the header's GitHub link and the open source band from `site/opensource.json`,
and the family list from its own table. The verify script fails when the
markup is out of date. `tool/showcase.py` is copied
from the brand repository; change it there and copy it again.

## Develop the Flutter editor

The workspace uses published RaTeX packages and a ManyUI Git revision from the
Gitea, fetched over SSH from git.manymath.com for now. No sibling checkout is
required. Run
`flutter pub get --enforce-lockfile` and `python3 tool/integration.py` from the
repository root before building. See
[`docs/integration-boundaries.md`](../../docs/integration-boundaries.md).

```sh
bash tool/build_wasm.sh
cd apps/ManyMath
flutter run -d chrome
```

Native desktop targets use the same editor shell; Cargokit builds the Rust
engine for supported platforms.

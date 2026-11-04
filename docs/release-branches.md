# Branch layout

This describes the refs on git.manymath.com as of 2026-11-03.

## Where to start

For editor work, branch from `main`. For review work, branch from `feature/review-on-editor`. History work starts from a preservation branch, and only to read it.

## Refs

`main` is the editor-only release and is identical to `release/editor-without-review` (50c88a9). It sits on `21f031d` (2026-08-28), the last commit before the review dependency was introduced, and squashes the 72 later commits into one. The review dock, `review_ui`, `fp_schemas`, the review fixtures and the `source-demo.tex` fixture are absent from it and from its ancestry. It depends on `ratex` and `ratex_dart` from pub.dev (0.0.1) and on ManyUI at the public revision `d5b8881a8a582ef0f6f5989addd6ab1fd4ef144c`. The bundled FROSTLASS and rage papers are unchanged and keep their pending owner disclosure decision (see `tool/integration-lock.json`).

`feature/review-on-editor` (d661559) is a single child commit of `main` that restores the review workspace. It takes `review_ui` from Proof in the Margins and `fp_schemas` from `formalization-pipeline` over private ssh URLs, so it cannot be mirrored publicly or built without access to those repositories. I do not merge it into `main`. When `main` gains editor fixes, I merge `main` into this branch deliberately.

## Fine-grained history

The original per-commit history was on the integrated `main` before it was replaced by the editor-only release. It is kept on these branches, and none of them was rewritten:

- `maintenance/site-font-notices` (e889f9d) and `preservation/20261029-before-manyui-d5b8881` (e889f9d): the integrated line as it stood before the ManyUI pin moved to `d5b8881`.
- `preservation/20261029-before-review-separation` (094dadb): the integrated line before the review separation.
- `preservation/20261014-feat-review-a764613` (a764613): the commit that the Proof in the Margins `dependencies.lock.json` records for ManyMath. It was otherwise unreachable.

Older lines such as `refactor/monorepo` and `feat/paper-rendering` are history only.

## Rules

- Do not merge an integrated history branch into `main`; that would bring the review ancestry back.
- Public mirroring, public CI and deployment are owner operations. `.github/workflows/ci.yml` is a dispatch-only stub that fails on purpose, and the old sibling workflow is kept inert under `docs/history/`.
- Validation lives in `.gitea/workflows/ci.yml`.

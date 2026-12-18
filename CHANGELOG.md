# Changelog

## 0.1.0 (2026-12-18)

Initial release of `cff-font`, a `#![no_std]` (`alloc`), `#![forbid(unsafe_code)]` reader, outline drawer and subsetter for Adobe's Compact Font Format (Technical Note #5176) and Type 2 charstrings (Technical Note #5177), for untrusted input (MSRV: Rust 1.88).

- **Reading:** `FontSet::read` and `FontSet::font` / `font_as` read a font set and its fonts whole, name-keyed or CIDFonts: the Top, Private and Font DICTs (`dict::Dict`, `dict::Operator`), the charset (`Charset`), the encoding (`Encoding`), the subroutines (`Subrs`), FDSelect and the strings (`Sid`, the 391 standard strings), each structure checked once so that every lookup after it can't fail.
- **Charstrings:** `Font::glyph` analyses a glyph's Type 2 charstring and the subroutines it calls (`charstring::Glyph`: stem hints, advance width, `seac` components), and `Font::closure` a set of glyphs (`charstring::Closure`).
- **Outlines:** `Font::outline` and `Font::outlines` (`Outlines`) draw a glyph's outline to a caller's `Path` in exact 16.16 points, and `Font::matrix` gives the matrix a glyph is drawn by.
- **Subsetting:** `Font::subset` writes a font set of one font keeping the glyphs asked for, their components and `.notdef`, and the subroutines they call, renumbered, keyed as its source or as a CIDFont of the caller's CIDs (`Keying`, `Cids`, `Collection`, `Subset`).
- **Two readings:** `Reading::Strict`, the Technical Notes', and `Reading::Pdfium`, reading and drawing a font as PDFium does as of chromium/8152.
- **Resource bounds & diagnostics:** every call spends a `Budget` of `Limits` (output bytes, working memory and work); the notes' implementation limits are held (the argument stack, stem hints, subroutine depth, a charstring's length, the transient array, a DICT's operands); errors are typed (`Error`, `Refusal`, `Malformed`, `Exhausted`); and damage read past is a `Fault` at its `Place`, given to a `Sink`.

# Comparison with other CFF readers and subsetters

This compares **`cff-font` 0.1.0** with the libraries that read, draw or subset CFF data that a Rust program is likely to weigh it against, as their own documentation describes them (read on 2026-12-18), and times it beside two of them: read-fonts drawing outlines, and subsetter writing subsets. Nothing here comes from reading another project's code; where a project's documentation doesn't settle a cell, it says "not documented", which is not "no".

## Features

| Project | CFF | CFF2 | CID-keyed fonts | PDFium's reading | Bounded memory and work | `no_std` | Subsets, keeping subroutines | License | Read from |
|---|---|---|---|---|---|---|---|---|---|
| **`cff-font` 0.1.0** | Yes | No: refused (`Error::Version`) | Yes | Yes: `Reading::Pdfium`, as of chromium/8152 | Yes: every call spends `Limits` of output, working memory and work | Yes, with `alloc` | Yes, renumbered most-called first | MIT OR Apache-2.0 | This repository's README |
| **read-fonts 0.47.0 / skrifa 0.50.0** | Yes | Yes, with variations | Yes: "Standalone CFF font sets, including CID-keyed fonts" | Not documented | Not documented ("Skrifa should not panic, whatever the font data") | Yes: skrifa without `std`, with `libm` | No: a reader, and a metadata reader and glyph scaler | MIT OR Apache-2.0 | skrifa's README and read-fonts' `ps::cff` module docs (docs.rs) |
| **ttf-parser 0.25.1** | Yes | Yes | Not documented | Not documented | Memory: "Zero heap allocations"; work: not documented ("All recursive methods have a depth limit") | Yes | No: a parser | MIT OR Apache-2.0 | Its README |
| **subsetter 0.2.6** | Yes, in OpenType fonts | No: "CFF2 fonts are not supported" by `subset` (`subset_with_variations` converts one to TrueType outlines) | Not documented | Not documented | Not documented | Not documented | Subsets, "for embedding in PDFs"; subroutines not documented | MIT OR Apache-2.0 | Its README, and `subset`'s docs (docs.rs) |
| **allsorts 0.17.0** | Yes | Yes | Not documented | Not documented | Not documented | Not documented | Subsets, "into fonts suitable for PDF embedding"; subroutines not documented | Apache-2.0 | Its README (docs.rs) |
| **fontTools 4.69.1** (`cffLib`, `fontTools.subset`) | Yes | Yes | Not documented | Not documented | Not documented | n/a (Python) | Yes: by default it leaves "CFF subroutinizes as is, only throw[ing] away unused subroutinizes" (`--no-desubroutinize`) | MIT | `cffLib`'s module docs and `fonttools subset --help` |
| **HarfBuzz 15.2.0, hb-subset** | Yes | Yes | Yes (`HB_SUBSET_FLAGS_CFF_IDENTITY_CHARSET`, since 14.3.0) | Not documented | Not documented | n/a (C++) | Yes: subroutines are removed only under `HB_SUBSET_FLAGS_DESUBROUTINIZE`, and every flag is off by default | "Old MIT" | The hb-subset reference manual (harfbuzz.github.io), and `COPYING` |
| **FreeType 2.15.0, the `cff` driver** | Yes | Yes | Yes | Not documented | Not documented | n/a (C) | No: a font engine | FTL or GPLv2 | `docs/formats.txt`, and freetype.org's license page |

- **CFF** is a font set of Technical Note #5176, bare or as OpenType's `CFF ` table; **CFF2** is OpenType's variable-font successor, `CFF2`.
- **PDFium's reading** is a font read and drawn as PDFium reads and draws it, where that parts from the Technical Notes, for a caller that is to show what a viewer built on PDFium shows.
- **Bounded memory and work** is a bound a caller sets, or the documentation states, on the memory and the time one call on hostile data may take.
- A synthetic font (Technical Note #5176 §17): FreeType's `formats.txt` lists no driver of its for one; `cff-font`'s strict reading refuses one (`Error::Synthetic`), and its PDFium reading reads it, with a fault.

## Timings

Measured on an **AMD EPYC 7302P** (16 cores, 32 threads), Linux 7.0, **Rust 1.99.0**, in release builds, one thread, while other builds ran on the machine. The fonts are the 35 URW base35 fonts as Ubuntu packages them (`fonts-urw-base35` 20200910): 3,188,752 bytes of OpenType, 2,359,738 of it their `CFF ` tables, 28,406 glyphs; and the fonts `benches/cff.rs` builds.

### Drawing outlines

`cargo bench --bench cff -- '^(outline|long-charstring)/'`, with `CFF_FONT_BENCH_TABLES` naming a folder of the 35 fonts' `CFF ` tables: Criterion 0.7.0, a second's warm-up and two seconds' measurement, its mean estimate. Every glyph of a font drawn into a path that counts what it's told, by each of `cff-font`'s readings and by read-fonts 0.47.0 (`CffFontRef::evaluate_charstring`).

| Fonts | Glyphs | `cff-font`, strict | `cff-font`, PDFium's | read-fonts 0.47.0 |
|---|---:|---:|---:|---:|
| Built, name-keyed | 300 | 695 µs | 706 µs | 617 µs |
| Built, a CIDFont | 2,000 | 4.74 ms | 4.80 ms | 4.43 ms |
| The 35 URW base35 fonts, summed | 28,406 | 44.65 ms | 46.22 ms | 41.13 ms |
| Built, one glyph of 9,000 curves | 1 | 286 µs | 305 µs | 287 µs |

read-fonts draws faster: on the median URW font `cff-font`'s strict reading takes 1.08 times read-fonts' time (0.99 to 1.20 by font), and its PDFium reading 1.12. Each of `cff-font`'s points is an exact 16.16 sum in the charstring's units, given to the path as it is made.

### Subsetting

A scratch harness, not part of this repository, timed with `std::time::Instant`: each of the 35 fonts subset to the glyph in its middle, to every tenth glyph, and to all, by `cff-font` 0.1.0 from its `CFF ` table (`Font::subset`, keyed as its source) and by subsetter 0.2.6 (without default features) from the OpenType font, which is what its `subset` takes; each the median of at least seven runs after three warm-up runs, summed over the fonts. The bytes are the subsets' CFF data: `cff-font`'s output, and the `CFF ` table of subsetter's.

| Glyphs kept | `cff-font` | subsetter 0.2.6 | subsetter's time ÷ `cff-font`'s | `cff-font`'s CFF bytes | subsetter's CFF bytes |
|---|---:|---:|---:|---:|---:|
| One | 0.25 ms | 0.68 ms | 2.7 | 18,278 | 19,318 |
| Every tenth | 7.95 ms | 10.10 ms | 1.3 | 339,140 | 315,148 |
| All | 52.25 ms | 127.73 ms | 2.4 | 2,353,298 | 3,141,652 |

subsetter's time includes the rest of an OpenType font, whose other tables it subsets too; `cff-font`'s covers the CFF alone, which a caller places in a font or a PDF itself.

## When another library may fit better

- **CFF2, or a variable font's instances:** read-fonts and skrifa, HarfBuzz, fontTools and FreeType read CFF2; `cff-font` refuses it.
- **Rendering, hinting or a whole OpenType font:** skrifa scales and hints glyphs and reads a font's other tables; FreeType is a font engine; `cff-font` gives an outline's exact points and reads the `CFF ` table alone.
- **No allocation at all:** ttf-parser documents zero heap allocations; `cff-font` allocates, within the `Limits` it's given.
- **Subsetting a whole OpenType font**, its other tables with it: subsetter, allsorts, hb-subset and fontTools.

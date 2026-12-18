# Security Policy

## Supported Versions

Security fixes are released for the latest `0.1.x` version of `cff-font`.

## Reporting a Vulnerability

Please report suspected security vulnerabilities privately through
[GitHub Private Vulnerability Reporting](https://github.com/sheaf-pdf/cff-font/security/advisories/new)
rather than opening a public issue.

## Scope

`cff-font` is `#![forbid(unsafe_code)]` and is built to read, draw and subset
untrusted CFF data under explicit resource bounds. Security-relevant issues
include:

- Panics, arithmetic overflows, or out-of-bounds indexing on crafted inputs.
- Allocations, output growth or work that bypass the `Limits` a call is given
  (`Limits::output`, `Limits::working` or `Limits::work`), or a cap of the
  Technical Notes' (the argument stack, the stem hints, the subroutine depth,
  a charstring's bytes, a DICT's operands) that a font gets past.
- Infinite loops, or CPU or memory amplification on small inputs that
  `Limits` doesn't bound.

Known, and bounded by `Limits` (the README's "Hazards" says how far under
`Limits::DEFAULT`): in a CIDFont whose Font DICTs share one Private DICT, a
closure (`Font::closure`, and `Font::subset` through it) runs that DICT's
subroutines once for each Font DICT its glyphs take, and a subset writes them
once for each, so the work and the output grow with the Font DICTs as well as
the input, the work bounded by `Limits::work` and the output by
`Limits::output`, which is held once the closure is made; a drawing's work
grows with the calls a glyph makes, which an analysis doesn't; a unit of
work's time varies with what's run, some eight times over; and a `Vec` sink
holds a fault for each one given, which grows with the work. Each stops at the
limit it's given. A way past a limit, or a cost of the same kind under it that
the README doesn't name, is in scope.

When reporting an issue, please include the triggering input bytes (or a
minimal reproducer), the call made, and the `Limits` and `Reading` used.

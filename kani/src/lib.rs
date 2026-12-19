//! Proofs by Kani's model checker of cff-font through its public API alone,
//! over every value of their inputs, where a test can try only some. Kani
//! also proves each harness free of panics and of arithmetic overflow,
//! cff-font's code it reaches included.
//!
//! - **A budget** ([`Budget`]) under any limits, charged and given back any
//!   amounts in any order, holds to its limits.
//! - **An INDEX of any bytes:** a font set ([`FontSet::read`]) whose Global
//!   Subr INDEX is any [`GSUBR_BYTES`] bytes, of any count and offSize and
//!   any offsets, after the README's header, Name, Top DICT and String
//!   INDEX: where it reads, each of its four INDEXes lies within the input,
//!   each where the one before it ends, and every object each hands back
//!   lies within it, between its two offsets ([`indexes_within`]).
//!
//! What the public API can't reach, or Kani can't prove through it in a
//! few minutes, cff-font's own tests hold for every value instead: the
//! DICT writer's choice of form and the tokenizer's reading of it, every
//! `i32` at every width; every DICT integer of one, two and three bytes
//! read back through a font set; and a Subr INDEX's bias and the subset's
//! renumbering by it, every count to 65,536 and every subroutine of it.
//!
//! Each proof's body is a function here, built and linted on stable and run
//! by the tests below on fixed inputs; the harnesses, under `--cfg kani`,
//! give it every input.

use cff_font::{Budget, FontSet, Limits};

/// The README's first example's font set, `Tiny`, of three glyphs: its
/// header, Name INDEX, Top DICT INDEX and String INDEX are the first
/// [`PREFIX`] bytes, its Global Subr INDEX the two after them.
pub const TINY: [u8; 47] = [
    1, 0, 4, 1, 0, 1, 1, 1, 5, b'T', b'i', b'n', b'y', 0, 1, 1, 1, 8, 168, 15, 173, 17, 142, 183,
    18, 0, 0, 0, 0, 0, 0, 34, 0, 35, 0, 3, 1, 1, 2, 3, 4, 14, 14, 14, 248, 136, 20,
];

/// Where [`TINY`]'s Global Subr INDEX begins: the length of what comes
/// before it.
pub const PREFIX: usize = 27;

/// The bytes the INDEX proof's Global Subr INDEX is read from: twelve,
/// room for a count, an offSize and offsets of each size, and short enough
/// to prove in a few minutes.
pub const GSUBR_BYTES: usize = 12;

/// [`TINY`]'s first [`PREFIX`] bytes, then `gsubr`, the bytes its Global
/// Subr INDEX is read from.
#[must_use]
pub fn with_global_subrs(gsubr: [u8; GSUBR_BYTES]) -> [u8; PREFIX + GSUBR_BYTES] {
    let mut data = [0; PREFIX + GSUBR_BYTES];
    data[..PREFIX].copy_from_slice(&TINY[..PREFIX]);
    data[PREFIX..].copy_from_slice(&gsubr);
    data
}

/// A font set read from `data` ([`FontSet::read`]), where it reads: each of
/// its four INDEXes, the Name, Top DICT, String and Global Subr INDEX, lies
/// within `data`, the first at the header's size and each other where the
/// one before it ends; and each one's object `i`, where it has one, lies
/// within it, the input's own bytes at its offset, its end where the next
/// begins or, for the last, where the INDEX ends.
///
/// # Panics
///
/// Where any of that doesn't hold.
pub fn indexes_within(data: &[u8], i: usize) {
    let mut budget = Budget::new(Limits::DEFAULT);
    let Ok(set) = FontSet::read(data, &mut budget, ()) else {
        return;
    };
    let mut at = usize::from(set.header().header_size);
    for index in [
        set.names(),
        set.top_dicts(),
        set.strings(),
        set.global_subrs(),
    ] {
        assert!(index.start() == at);
        assert!(index.start() < index.end() && index.end() <= data.len());
        match (index.get(i), index.offset(i)) {
            (Some(bytes), Some(begins)) => {
                assert!(i < index.len());
                assert!(index.start() < begins && begins <= index.end());
                let ends = index.offset(i + 1).unwrap_or(index.end());
                assert!(begins + bytes.len() == ends && ends <= index.end());
                assert!(core::ptr::eq(bytes.as_ptr(), data[begins..].as_ptr()));
            }
            (None, None) => assert!(i >= index.len()),
            _ => panic!("an object with no offset, or an offset with no object"),
        }
        at = index.end();
    }
}

#[cfg(kani)]
mod proofs {
    use cff_font::{Budget, Exhausted, Limits};

    use super::{GSUBR_BYTES, indexes_within, with_global_subrs};

    /// A [`Budget`] under any limits, charged and given back any amounts in
    /// any order, three times: a charge it grants adds exactly what was
    /// asked, one it refuses changes nothing and says so with what was held
    /// and asked; a release gives back no more than is held; what's used
    /// never passes its limit, and what remains is the limit less what's
    /// used.
    #[kani::proof]
    #[kani::unwind(4)]
    fn a_budget_holds_to_its_limits() {
        let limits = Limits::DEFAULT
            .with_working(kani::any())
            .with_work(kani::any());
        let mut budget = Budget::new(limits);
        for _ in 0..3 {
            let (working, work) = (budget.working_used(), budget.work_used());
            match kani::any::<u8>() % 3 {
                0 => {
                    let bytes: usize = kani::any();
                    let fits = working
                        .checked_add(bytes)
                        .is_some_and(|n| n <= limits.working);
                    match budget.charge_working(bytes) {
                        Ok(()) => assert!(fits && budget.working_used() == working + bytes),
                        Err(Exhausted::Working {
                            used,
                            requested,
                            limit,
                        }) => {
                            assert!(!fits && budget.working_used() == working);
                            assert!((used, requested, limit) == (working, bytes, limits.working));
                        }
                        Err(_) => panic!("a charge of memory refused as another"),
                    }
                }
                1 => {
                    let bytes: usize = kani::any();
                    budget.release_working(bytes);
                    assert!(budget.working_used() == working.saturating_sub(bytes));
                }
                _ => {
                    let units: u64 = kani::any();
                    let fits = work.checked_add(units).is_some_and(|n| n <= limits.work);
                    match budget.charge_work(units) {
                        Ok(()) => assert!(fits && budget.work_used() == work + units),
                        Err(Exhausted::Work {
                            used,
                            requested,
                            limit,
                        }) => {
                            assert!(!fits && budget.work_used() == work);
                            assert!((used, requested, limit) == (work, units, limits.work));
                        }
                        Err(_) => panic!("a charge of work refused as another"),
                    }
                }
            }
            assert!(budget.working_used() <= limits.working);
            assert!(budget.working_remaining() == limits.working - budget.working_used());
            assert!(budget.work_used() <= limits.work);
            assert!(budget.work_remaining() == limits.work - budget.work_used());
        }
    }

    /// A font set whose Global Subr INDEX is any [`GSUBR_BYTES`] bytes
    /// ([`with_global_subrs`]): every INDEX it reads, and any object of
    /// each, lies within the input ([`indexes_within`]).
    #[kani::proof]
    #[kani::unwind(14)]
    fn a_global_subr_index_of_any_bytes_lies_within_them() {
        indexes_within(&with_global_subrs(kani::any()), kani::any());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The README's font set reads, its Global Subr INDEX empty, and every
    /// INDEX of it and of each cut of it lies within it.
    #[test]
    fn the_indexes_of_the_readmes_font_set_and_its_cuts_lie_within_it() {
        let set = FontSet::read(&TINY, &mut Budget::default(), ()).unwrap();
        assert_eq!(set.global_subrs().start(), PREFIX);
        assert_eq!(set.global_subrs().end(), PREFIX + 2);
        for cut in 0..=TINY.len() {
            for i in (0..12).chain([usize::MAX]) {
                indexes_within(&TINY[..cut], i);
            }
        }
    }

    /// Global Subr INDEXes of each offSize and of a spread of counts and
    /// offsets, whole, cut, and with each byte set to each value, lie
    /// within the bytes they're read from.
    #[test]
    fn global_subr_indexes_of_each_offset_size_lie_within_their_bytes() {
        let indexes: [[u8; GSUBR_BYTES]; 6] = [
            [0, 1, 1, 1, 8, 0, 0, 0, 0, 0, 0, 0],
            [0, 2, 1, 1, 3, 4, 0, 0, 0, 0, 0, 0],
            [0, 1, 2, 0, 1, 0, 5, 0, 0, 0, 0, 0],
            [0, 1, 3, 0, 0, 1, 0, 0, 3, 0, 0, 0],
            [0, 1, 4, 0, 0, 0, 1, 0, 0, 0, 2, 0],
            [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        ];
        for gsubr in indexes {
            let data = with_global_subrs(gsubr);
            let read = FontSet::read(&data, &mut Budget::default(), ());
            assert!(read.is_ok_and(|set| set.global_subrs().end() <= data.len()));
            for at in 0..GSUBR_BYTES {
                let mut changed = gsubr;
                for byte in 0..=255 {
                    changed[at] = byte;
                    let data = with_global_subrs(changed);
                    for i in 0..4 {
                        indexes_within(&data, i);
                    }
                }
            }
            for cut in PREFIX..=data.len() {
                for i in 0..4 {
                    indexes_within(&data[..cut], i);
                }
            }
        }
    }
}

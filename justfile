# Development tasks. Every job of CI runs one of these recipes, so a local
# `just ci` checks what CI checks of every pull request but what `ci` says
# it leaves out. Each recipe builds where CARGO_TARGET_DIR says, `target/`
# by default; a tool that doesn't read it (cargo-fuzz, cargo-kani,
# cargo-mutants, the package's verification, pdfium-oracle's fetch) is
# given a folder under it.
#
# Every recipe's cargo builds without incremental state, as CI's does;
# CARGO_INCREMENTAL set by the caller wins.
export CARGO_INCREMENTAL := env("CARGO_INCREMENTAL", "0")

# Where the recipes build: CARGO_TARGET_DIR, or target/ beside this file.
target_dir := absolute_path(env("CARGO_TARGET_DIR", "target"))

# The oldest Rust supported: Cargo.toml's `rust-version`.
msrv := `sed -n 's/^rust-version = "\(.*\)"$/\1/p' Cargo.toml | head -n 1`

# The nightly the fuzz targets build on, and `unlocked`'s minimal versions
# are checked on: a pinned one, or the toolchain FUZZ_TOOLCHAIN names.
fuzz_toolchain := env("FUZZ_TOOLCHAIN", "nightly-2026-10-16")

# The pdfium-oracle `test-pdfium` and `pdfium-answers` run: the one
# PDFIUM_ORACLE names, or the one on PATH, held to the version
# pdfium-oracle.lock's `tool` names, which CI installs through the tool's
# action.
pdfium_oracle := env("PDFIUM_ORACLE", "pdfium-oracle")
pdfium_oracle_version := `sed -n 's/^tool[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' pdfium-oracle.lock | head -n 1`
pdfium_build := `sed -n 's/^build[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' pdfium-oracle.lock | head -n 1`

# List the recipes.
default:
    @just --list --unsorted

# Everything CI runs on every pull request but five jobs: the tests on
# Windows, a Windows runner's; `fuzz-pr`, a fuzz target's corpus replayed
# and fuzzed live, and `mutants-diff`, the mutants of the lines a change
# touches, which CI runs a target or a shard a job, and which take a
# target, or a base and a shard, by hand; and `audit` and `unlocked`,
# which ask the advisory database and the registry as they are that day,
# so their result is that day's and not the tree's. Needs cargo-nextest,
# cargo-semver-checks, cargo-kani, pdfium-oracle and Python 3, the MSRV
# toolchain, the fuzz nightly, and the thumbv6m-none-eabi and
# wasm32-unknown-unknown targets.
ci: fmt clippy fuzzing test exhaustive doc no-std msrv package semver test-pdfium kani

# Check the formatting of the crate (its tests and benchmarks among it),
# of the fuzz targets and of the Kani proofs.
fmt:
    cargo fmt --all -- --check
    cargo fmt --all --manifest-path fuzz/Cargo.toml -- --check
    cargo fmt --all --manifest-path kani/Cargo.toml -- --check

# Lint the crate with every target, then the library alone; then the Kani
# proofs' crate, its proofs' bodies and their tests, as stable builds it
# (without `--cfg kani`, which only cargo-kani sets).
clippy:
    cargo clippy --locked --all-targets -- -D warnings
    cargo clippy --locked --lib -- -D warnings
    cargo clippy --locked --manifest-path kani/Cargo.toml --all-targets --target-dir "{{ target_dir }}/kani" -- -D warnings

# The cfg that compiles the crate's `fuzz` module, which the fuzz targets
# call: set by the fuzz recipes beside cargo-fuzz's `--cfg fuzzing`, which
# compiles nothing of the crate's, so that a crate that fuzzes itself
# builds this one as any caller does.
fuzz_cfg := "--cfg cff_font_fuzzing"

# Build the fuzz targets as the fuzz recipes do (cargo-fuzz's `--cfg
# fuzzing` and the crate's `fuzz_cfg`), on stable, and lint the library
# so, its `fuzz` and `fixture` modules among it, from the package's files
# alone.
fuzzing:
    RUSTFLAGS="--cfg fuzzing {{ fuzz_cfg }}" cargo check --locked --manifest-path fuzz/Cargo.toml --target-dir "{{ target_dir }}/fuzzing"
    RUSTFLAGS="--cfg fuzzing {{ fuzz_cfg }}" cargo clippy --locked --lib --target-dir "{{ target_dir }}/fuzzing" -- -D warnings

# Run the unit and integration tests through cargo-nextest (extra
# arguments pass through).
test-unit *args="":
    cargo nextest run --locked {{ args }}

# Run every test, then the doctests (the README's among them), then the
# Kani proofs' bodies on fixed inputs, on stable.
test:
    cargo nextest run --locked
    RUSTDOCFLAGS="-D warnings" cargo test --locked --doc
    cargo test --locked --manifest-path kani/Cargo.toml --target-dir "{{ target_dir }}/kani"

# The exhaustive test too long for the default suite: every `i32` written
# as a DICT integer at each width and read back, with overflow checks on,
# across the machine's cores (about 15 s on 32 threads, a minute and a half
# on four). The default suite holds each form at its ends.
exhaustive:
    cargo test --locked --lib -- --ignored --exact write::tests::every_dict_integer_reads_back_in_each_form

# Build the documentation of the public items, then of the private ones
# too, failing on a warning.
doc:
    RUSTDOCFLAGS="-D warnings" cargo doc --locked --no-deps
    RUSTDOCFLAGS="-D warnings" cargo doc --locked --no-deps --document-private-items

# Build the library without std, for a target that has none
# (thumbv6m-none-eabi, whose `usize` is 32 bits), and lint it for
# wasm32-unknown-unknown.
no-std:
    cargo build --locked --lib --target thumbv6m-none-eabi
    cargo clippy --locked --lib --target wasm32-unknown-unknown -- -D warnings

# On the MSRV (Cargo.toml's `rust-version`, which must be installed with
# the thumbv6m-none-eabi target): build the library for the host and
# without std, then run every test and doctest.
msrv:
    cargo +{{ msrv }} build --locked --lib
    cargo +{{ msrv }} build --locked --lib --target thumbv6m-none-eabi
    cargo +{{ msrv }} test --locked

# Package the crate as `cargo publish` would, in a folder of its own under
# the target directory and an isolated CARGO_HOME, and check that the
# package holds only the files a user needs and its manifest no benchmark.
# The verification's build keeps no debug info (CARGO_PROFILE_DEV_DEBUG=0
# unless set), as nothing it builds is run or packaged. The dry run asks
# the registry, so it needs the network, and a tree with every change
# committed.
package:
    #!/usr/bin/env bash
    set -euo pipefail
    dir="{{ target_dir }}/package"
    rm -rf "$dir"
    cargo_home=${CARGO_HOME:-$HOME/.cargo}
    mkdir -p "$dir/cargo-home/registry/src"
    for f in config.toml config; do
        if [ -e "$cargo_home/$f" ]; then ln -s "$cargo_home/$f" "$dir/cargo-home/$f"; fi
    done
    for d in index cache; do
        if [ -d "$cargo_home/registry/$d" ]; then ln -s "$cargo_home/registry/$d" "$dir/cargo-home/registry/$d"; fi
    done
    for s in "$cargo_home"/registry/src/index.*; do
        if [ -e "$s" ]; then ln -s "$s" "$dir/cargo-home/registry/src/"; fi
    done
    export CARGO_PROFILE_DEV_DEBUG=${CARGO_PROFILE_DEV_DEBUG:-0}
    CARGO_HOME="$dir/cargo-home" CARGO_TARGET_DIR="$dir" cargo publish --dry-run --locked
    CARGO_HOME="$dir/cargo-home" CARGO_TARGET_DIR="$dir" cargo package --list --locked > "$dir/files.txt"
    kinds='src/.*\.rs|README\.md|CHANGELOG\.md|LICENSE-APACHE|LICENSE-MIT|Cargo\.toml|Cargo\.toml\.orig|Cargo\.lock|\.cargo_vcs_info\.json'
    if grep -v -E "^($kinds)\$" "$dir/files.txt"; then
        echo "the package holds unexpected files (above)" >&2
        exit 1
    fi
    for required in LICENSE-APACHE LICENSE-MIT README.md CHANGELOG.md Cargo.toml src/lib.rs; do
        if ! grep -q -x -F "$required" "$dir/files.txt"; then
            echo "the package lacks a file it needs: $required" >&2
            exit 1
        fi
    done
    manifest=("$dir"/package/cff-font-*/Cargo.toml)
    if [ "${#manifest[@]}" -ne 1 ] || [ ! -f "${manifest[0]}" ]; then
        echo "no packaged manifest under $dir/package to read" >&2
        exit 1
    fi
    if grep -q '^\[\[bench\]\]' "${manifest[0]}"; then
        echo "the packaged manifest declares a benchmark the package doesn't hold" >&2
        exit 1
    fi
    echo "package: $(wc -l < "$dir/files.txt") files"
    rm -rf "$dir"

# Check the public API against the version on crates.io with
# cargo-semver-checks. A version not on crates.io passes, said so: the
# first release, or the next pre-release, whose CHANGELOG says what
# changed. A pre-release on crates.io is held unchanged.
semver:
    #!/usr/bin/env bash
    set -euo pipefail
    version=$(sed -n 's/^version = "\(.*\)"$/\1/p' Cargo.toml | head -n 1)
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    status=$(curl -sS --connect-timeout 15 --max-time 60 -o "$tmp" -w '%{http_code}' "https://index.crates.io/cf/f-/cff-font")
    if [ "$status" = "404" ]; then
        echo "cff-font $version isn't on crates.io yet: unpublished"
    elif [ "$status" != "200" ]; then
        echo "index.crates.io returned HTTP $status for cff-font" >&2
        exit 1
    elif [[ "$version" == *-* ]]; then
        if grep -qF "\"vers\":\"$version\"" "$tmp"; then
            cargo semver-checks check-release --baseline-version "$version" --release-type patch
        else
            echo "cff-font $version isn't on crates.io yet: the next pre-release, whose CHANGELOG says what changed"
        fi
    else
        cargo semver-checks check-release
    fi

# Hold the PDFium set (tests/pdfium) to PDFium itself, at the build
# pdfium-oracle.lock pins (`_pdfium` says which library): `cases.py`
# writing the cases as kept and every `as of chromium/N` naming the build;
# every case asked again and its answer the one recorded at that build;
# then the test that holds the crate's reading to those answers.
test-pdfium:
    #!/usr/bin/env bash
    set -euo pipefail
    lib=$("{{ just_executable() }}" _pdfium)
    cache=$(dirname "$(dirname "$(dirname "$lib")")")
    "{{ pdfium_oracle }}" cases
    "{{ pdfium_oracle }}" check --lib "$lib" --build "{{ pdfium_build }}" --cache "$cache"
    cargo test --locked --test pdfium

# Write the PDFium cases again from `tests/pdfium/cases.py`, and record
# PDFium's answer to each at the build pdfium-oracle.lock pins
# (`chromium-N.txt`), for `git diff` to show what moved: when cases are
# added, and at a bump, once each answer that moved has been read.
pdfium-answers:
    #!/usr/bin/env bash
    set -euo pipefail
    lib=$("{{ just_executable() }}" _pdfium)
    cache=$(dirname "$(dirname "$(dirname "$lib")")")
    "{{ pdfium_oracle }}" cases --write
    "{{ pdfium_oracle }}" record --lib "$lib" --build "{{ pdfium_build }}" --cache "$cache"

# The pdfium-oracle held to the lock's version, and the library of the
# lock's build, printed: the one PDFIUM_ORACLE_LIB names, which
# `pdfium-oracle fetch` fetched and verified into a cache of its own (its
# path the cache's pdfium-N/lib/), so that nothing is fetched again; or
# the one fetched and verified into the target directory.
_pdfium:
    #!/usr/bin/env bash
    set -euo pipefail
    version="{{ pdfium_oracle_version }}"
    if [ -z "$version" ] || [ -z "{{ pdfium_build }}" ]; then
        echo "pdfium-oracle.lock names no pdfium-oracle version (tool = \"X.Y.Z\") or no build" >&2
        exit 2
    fi
    install="cargo install --locked --git https://github.com/sheaf-pdf/pdfium-oracle --tag v$version"
    if ! command -v "{{ pdfium_oracle }}" >/dev/null; then
        echo "no pdfium-oracle: install it with \`$install\`, or name one in PDFIUM_ORACLE" >&2
        exit 2
    fi
    have=$("{{ pdfium_oracle }}" --version)
    echo "pdfium-oracle: $(command -v "{{ pdfium_oracle }}"), $have" >&2
    if [ "$have" != "pdfium-oracle $version" ]; then
        echo "pdfium-oracle.lock names pdfium-oracle $version: install it with \`$install\`, or name one in PDFIUM_ORACLE" >&2
        exit 2
    fi
    if [ -n "${PDFIUM_ORACLE_LIB:-}" ]; then
        realpath -e -- "$PDFIUM_ORACLE_LIB"
    else
        "{{ pdfium_oracle }}" fetch --cache "{{ target_dir }}"
    fi

# Prove the Kani proofs (kani/, a workspace of its own outside the
# package, over the crate's public API) with cargo-kani.
kani:
    cargo kani --manifest-path kani/Cargo.toml --target-dir "{{ target_dir }}/kani"

# Write the seeds the fuzz targets begin from into fuzz/seeds: the fonts,
# programs and subsets the crate's `fuzz` module builds.
fuzz-seeds:
    CFF_FONT_FUZZ_SEEDS="$PWD/fuzz/seeds" cargo test --locked --lib -- fuzz::tests::the_seeds_are_written --ignored --exact --quiet

# Fuzz a target for a while, on the fuzz nightly with cargo-fuzz, under
# AddressSanitizer: `cff`, a font set and the fonts it picks read from any
# bytes, a font of any shape built and read back, and a real's exact
# decimal; `charstrings`, glyphs' analyses, closures and drawings; or
# `subset`, a font's subset written and read back (fuzz/Cargo.toml says
# what each holds). From its corpus in fuzz/corpus/<target> and the seeds,
# with its dictionary, in `jobs` processes (libFuzzer's -fork) where
# that's more than one. cargo-fuzz otherwise builds for the target it was
# itself built for, which may be musl, where the sanitizer can't run.
fuzz target="cff" seconds="60" jobs="1":
    #!/usr/bin/env bash
    set -euo pipefail
    target="{{ target }}"
    dict=$("{{ just_executable() }}" _fuzz-dict "$target")
    "{{ just_executable() }}" fuzz-seeds
    host=$(rustc -vV | sed -n 's/^host: //p')
    mkdir -p "fuzz/corpus/$target"
    export RUSTFLAGS="{{ fuzz_cfg }}${RUSTFLAGS:+ $RUSTFLAGS}"
    args=("-dict=$dict" "-max_total_time={{ seconds }}" "-timeout=10")
    if [ "{{ jobs }}" -gt 1 ]; then args+=("-fork={{ jobs }}"); fi
    cargo +{{ fuzz_toolchain }} fuzz run --target "$host" --target-dir "{{ target_dir }}/fuzz" "$target" "fuzz/corpus/$target" fuzz/seeds -- "${args[@]}"

# A pull request's fuzzing of a target: the seeds written; the target's
# corpus (fuzz/corpus/<target>) and the seeds replayed under
# AddressSanitizer, every input once, across the machine's cores (eight at
# the most); then `seconds` of live mutation from the seeds and a sample of
# the corpus whose replay takes about five seconds, into a folder of its own
# under the target directory, so the corpus is never changed, and the
# executions it made in them counted. A crash or a timeout is written to
# fuzz/artifacts/<target>/.
fuzz-pr target seconds="120":
    #!/usr/bin/env bash
    set -euo pipefail
    shopt -s nullglob
    target="{{ target }}"
    seconds="{{ seconds }}"
    dict=$("{{ just_executable() }}" _fuzz-dict "$target")
    "{{ just_executable() }}" fuzz-seeds
    host=$(rustc -vV | sed -n 's/^host: //p')
    RUSTFLAGS="{{ fuzz_cfg }}${RUSTFLAGS:+ $RUSTFLAGS}" cargo +{{ fuzz_toolchain }} fuzz build --target "$host" --target-dir "{{ target_dir }}/fuzz" "$target"
    bin="{{ target_dir }}/fuzz/$host/release/$target"
    corpus="fuzz/corpus/$target"
    artifacts="$PWD/fuzz/artifacts/$target/"
    mkdir -p "$corpus" "$artifacts"
    work="{{ target_dir }}/fuzz-pr/$target"
    rm -rf "$work"
    mkdir -p "$work/mutated"
    # Every input, largest first, dealt to the workers in turn (a corpus
    # input is named by its SHA-1, a seed by what it is, so no two share
    # a name).
    mapfile -t inputs < <(find "$PWD/$corpus" "$PWD/fuzz/seeds" -maxdepth 1 -type f -printf '%s\t%p\n' | sort -t$'\t' -k1,1nr -k2,2 | cut -f2-)
    corpus_count=$(find "$corpus" -maxdepth 1 -type f | wc -l)
    workers=$(nproc)
    if [ "$workers" -gt 8 ]; then workers=8; fi
    if [ "${#inputs[@]}" -lt "$workers" ]; then workers=${#inputs[@]}; fi
    rate=500
    if [ "$workers" -gt 0 ]; then
        for i in $(seq 0 $((workers - 1))); do
            mkdir -p "$work/shard-$i"
            for ((k = i; k < ${#inputs[@]}; k += workers)); do printf '%s\0' "${inputs[$k]}"; done |
                xargs -0 -r ln -s -t "$work/shard-$i"
        done
        start=$(date +%s%N)
        pids=()
        for i in $(seq 0 $((workers - 1))); do
            "$bin" "-artifact_prefix=$artifacts" -runs=0 -timeout=10 "$work/shard-$i" > "$work/replay-$i.log" 2>&1 &
            pids+=($!)
        done
        failed=0
        for i in "${!pids[@]}"; do
            if ! wait "${pids[$i]}"; then
                echo "replay $target: shard $i failed" >&2
                cat "$work/replay-$i.log" >&2
                failed=1
            fi
        done
        ms=$(( ($(date +%s%N) - start) / 1000000 + 1 ))
        rate=$(( ${#inputs[@]} * 1000 / ms / workers ))
        if [ "$rate" -lt 1 ]; then rate=1; fi
        echo "replay $target: ${#inputs[@]} inputs ($corpus_count of the corpus) across $workers workers in $((ms / 1000)) s, $rate a second a worker"
        if [ "$failed" -ne 0 ]; then exit 1; fi
    fi
    # Live: the seeds whole, and a sample of the corpus by size, the
    # sample's replay about five seconds at the rate just measured. The
    # time libFuzzer takes to read them first is timed, by one process
    # reading them as the live one will, and added to `seconds`, so the
    # mutation itself has `seconds`.
    sample=$((5 * rate))
    if [ "$sample" -lt 128 ]; then sample=128; fi
    seeds=$(find fuzz/seeds -maxdepth 1 -type f | wc -l)
    if [ "$sample" -ge "$corpus_count" ]; then
        sample=$corpus_count
        live=("$corpus")
        note="all $corpus_count of the corpus"
    else
        mkdir -p "$work/sample"
        mapfile -t bysize < <(find "$PWD/$corpus" -maxdepth 1 -type f -printf '%s\t%p\n' | sort -t$'\t' -k1,1nr -k2,2 | cut -f2-)
        for ((k = 0; k < sample; k++)); do printf '%s\0' "${bysize[$((k * corpus_count / sample))]}"; done |
            xargs -0 -r ln -s -t "$work/sample"
        live=("$work/sample")
        note="$sample of the corpus's $corpus_count, by size"
    fi
    start=$(date +%s%N)
    if ! "$bin" "-artifact_prefix=$artifacts" -runs=0 -timeout=10 fuzz/seeds "${live[@]}" > "$work/read.log" 2>&1; then
        cat "$work/read.log" >&2
        echo "mutate $target: reading its inputs failed (the input is in $artifacts)" >&2
        exit 1
    fi
    reading=$(( ($(date +%s%N) - start) / 1000000000 + 1 ))
    echo "mutate $target: $seconds s, from the $seeds seeds and $note, after $reading s reading them"
    status=0
    "$bin" "-artifact_prefix=$artifacts" "-dict=$dict" "-max_total_time=$((seconds + reading))" -timeout=10 \
        "$work/mutated" fuzz/seeds "${live[@]}" > "$work/mutate.log" 2>&1 || status=$?
    if [ "$status" -ne 0 ]; then
        tail -n 60 "$work/mutate.log" >&2
        echo "mutate $target: failed, exit $status (the input is in $artifacts)" >&2
        exit "$status"
    fi
    grep -E 'INITED|DONE' "$work/mutate.log" || true
    read_runs=$(sed -n 's/^#\([0-9]*\)[[:space:]]*INITED.*/\1/p' "$work/mutate.log" | tail -n 1)
    all_runs=$(sed -n 's/^#\([0-9]*\)[[:space:]]*DONE.*/\1/p' "$work/mutate.log" | tail -n 1)
    echo "mutate $target: $((${all_runs:-0} - ${read_runs:-0})) executions live in about $seconds s"

# Cut a fuzz target's corpus in fuzz/corpus down to the inputs that keep
# what it covers, as CI's scheduled fuzzing does before keeping it.
fuzz-cmin target="cff":
    #!/usr/bin/env bash
    set -euo pipefail
    target="{{ target }}"
    "{{ just_executable() }}" _fuzz-dict "$target" > /dev/null
    host=$(rustc -vV | sed -n 's/^host: //p')
    before=$(find "fuzz/corpus/$target" -maxdepth 1 -type f 2>/dev/null | wc -l)
    RUSTFLAGS="{{ fuzz_cfg }}${RUSTFLAGS:+ $RUSTFLAGS}" cargo +{{ fuzz_toolchain }} fuzz cmin --target "$host" --target-dir "{{ target_dir }}/fuzz" "$target" "fuzz/corpus/$target"
    echo "fuzz-cmin $target: $before inputs, now $(find "fuzz/corpus/$target" -maxdepth 1 -type f | wc -l)"

# A fuzz target's dictionary, printed; or what the targets are, and a
# failure, for a name that's none.
_fuzz-dict target:
    #!/usr/bin/env bash
    case "{{ target }}" in
    cff) echo fuzz/cff.dict ;;
    charstrings|subset) echo fuzz/charstrings.dict ;;
    *) echo "unknown fuzz target \`{{ target }}\`: cff, charstrings or subset" >&2; exit 2 ;;
    esac

# The full pass of cargo-mutants over the library (.cargo/mutants.toml
# says what's left out, and which mutants are equivalent), as one shard
# `k/n` of n, k counted from 0 as cargo-mutants counts it (`0/1` is the
# whole pass). It passes where every mutant was caught or timed out, as a
# timeout is a loop a mutant made unbounded (cargo-mutants exits 3 then),
# and fails where one was missed (2) or anything else went wrong, and
# says so where no mutant was tested. Its output is in the target
# directory's mutants/; its builds are in copies of the tree under TMPDIR.
# CARGO_MUTANTS_JOBS sets how many mutants are built and tested at once.
mutants shard="0/1":
    #!/usr/bin/env bash
    set -euo pipefail
    "{{ just_executable() }}" _shard "{{ shard }}"
    out="{{ target_dir }}/mutants/$(echo "{{ shard }}" | tr / -)"
    mkdir -p "$out"
    : > "$out/started"
    status=0
    env -u CARGO_TARGET_DIR cargo mutants --shard "{{ shard }}" -o "$out" || status=$?
    if [ "$status" -eq 0 ] && ! [ "$out/mutants.out/outcomes.json" -nt "$out/started" ]; then
        echo "mutants {{ shard }}: no mutant in this shard"
        exit 0
    fi
    case "$status" in
    0) echo "mutants {{ shard }}: every mutant caught" ;;
    3) echo "mutants {{ shard }}: every mutant caught, some by a timeout" ;;
    *) exit "$status" ;;
    esac

# The mutants of the library's lines a change touches since `base` (a
# pull request's base), as one shard `k/n` of n, k counted from 0: `git
# diff base...HEAD` of src/, written to a file for cargo-mutants'
# --in-diff. A change that touches no line of the library runs nothing,
# said so. It passes and fails as `mutants` does.
mutants-diff base="origin/main" shard="0/1":
    #!/usr/bin/env bash
    set -euo pipefail
    "{{ just_executable() }}" _shard "{{ shard }}"
    out="{{ target_dir }}/mutants/diff-$(echo "{{ shard }}" | tr / -)"
    mkdir -p "$out"
    git diff "{{ base }}...HEAD" -- src > "$out/changes.diff"
    if [ ! -s "$out/changes.diff" ]; then
        echo "mutants-diff: no change to src/ since {{ base }}: nothing to mutate"
        exit 0
    fi
    status=0
    env -u CARGO_TARGET_DIR cargo mutants --in-diff "$out/changes.diff" --shard "{{ shard }}" -o "$out" || status=$?
    if [ "$status" -eq 0 ] && ! [ "$out/mutants.out/outcomes.json" -nt "$out/changes.diff" ]; then
        echo "mutants-diff {{ shard }}: no mutant in the lines of src/ changed since {{ base }}, or none in this shard"
        exit 0
    fi
    case "$status" in
    0) echo "mutants-diff {{ shard }}: every mutant caught" ;;
    3) echo "mutants-diff {{ shard }}: every mutant caught, some by a timeout" ;;
    *) exit "$status" ;;
    esac

# How many shards `mutants-diff` takes for the change since `base`: its
# mutants listed (nothing is built), and a shard for each `per` of them,
# rounded up, `most` at the most. Printed as two lines, `count=N` and
# `shards=["0/n", ...]` (`[]` for none), which CI writes to its job's
# output to make one job a shard.
mutants-shards base="origin/main" per="25" most="20":
    #!/usr/bin/env bash
    set -euo pipefail
    out="{{ target_dir }}/mutants/diff-list"
    mkdir -p "$out"
    git diff "{{ base }}...HEAD" -- src > "$out/changes.diff"
    count=0
    if [ -s "$out/changes.diff" ]; then
        env -u CARGO_TARGET_DIR cargo mutants --list --in-diff "$out/changes.diff" > "$out/list.txt"
        count=$(grep -c . "$out/list.txt" || true)
    fi
    n=$(( (count + {{ per }} - 1) / {{ per }} ))
    if [ "$n" -gt {{ most }} ]; then n={{ most }}; fi
    shards=""
    for ((k = 0; k < n; k++)); do shards="$shards${shards:+,}\"$k/$n\""; done
    echo "mutants-shards: $count mutants since {{ base }}, $n shards" >&2
    echo "count=$count"
    echo "shards=[$shards]"

# A shard `k/n`, k counted from 0 and less than n, or a failure that says
# what one is.
_shard shard:
    #!/usr/bin/env bash
    if ! [[ "{{ shard }}" =~ ^([0-9]+)/([1-9][0-9]*)$ ]] || [ "${BASH_REMATCH[1]}" -ge "${BASH_REMATCH[2]}" ]; then
        echo "\`{{ shard }}\` is no shard: give k/n, k counted from 0 and less than n (0/1 is the whole pass)" >&2
        exit 2
    fi

# Check each lock against the RustSec advisory database with cargo-audit.
audit:
    cargo audit --file Cargo.lock
    cargo audit --file fuzz/Cargo.lock
    cargo audit --file kani/Cargo.lock

# What a user who resolves afresh gets, in a copy of the tree under the
# target directory, so the repository's lock is never touched: a fresh
# resolution on the MSRV builds the library for the host and without std;
# the dependencies at the least versions the manifest allows build the
# library (on the fuzz nightly, `-Z direct-minimal-versions`); and a fresh
# resolution's tests and doctests pass on stable, and the Kani proofs'
# crate's tests too, on a fresh resolution of its own.
unlocked:
    #!/usr/bin/env bash
    set -euo pipefail
    copy="{{ target_dir }}/unlocked/tree"
    rm -rf "$copy"
    mkdir -p "$copy"
    git ls-files -z | tar --null -T - -cf - | tar -xf - -C "$copy"
    cd "$copy"
    # The copy is a workspace of its own, so a target directory inside
    # another project's workspace doesn't take it in.
    printf '\n[workspace]\n' >> Cargo.toml
    export CARGO_TARGET_DIR="{{ target_dir }}/unlocked/build"
    rm -f Cargo.lock
    cargo +{{ msrv }} build --lib
    cargo +{{ msrv }} build --lib --target thumbv6m-none-eabi
    rm -f Cargo.lock
    cargo +{{ fuzz_toolchain }} -Z direct-minimal-versions check --lib
    rm -f Cargo.lock
    cargo nextest run
    RUSTDOCFLAGS="-D warnings" cargo test --doc
    rm -f kani/Cargo.lock
    cargo test --manifest-path kani/Cargo.toml --target-dir "{{ target_dir }}/unlocked/kani"

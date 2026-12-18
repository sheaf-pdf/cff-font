//! The README is shown on crates.io and docs.rs, apart from the repository,
//! and its first example is the crate docs': this holds both.
//!
//! - Its licence links are the repository's `https://` URLs, to
//!   `LICENSE-APACHE` and `LICENSE-MIT`, as the manifest's `license` names
//!   both, and both files are in the repository.
//! - No link climbs out of the crate (`](../`), and every Markdown link is
//!   an `https://` URL: a relative path beside the README reaches nothing
//!   where crates.io shows it.
//! - Its first ` ```rust ` block is the first ` ``` ` block of `src/lib.rs`'s
//!   crate docs, line for line, so the example a reader meets first on
//!   crates.io and on docs.rs is one example, which both doctests run.

use std::path::Path;

fn read(file: &str) -> String {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join(file);
    std::fs::read_to_string(&path)
        .unwrap_or_else(|e| panic!("{}: {e}", path.display()))
        .replace("\r\n", "\n")
}

#[test]
fn the_readmes_licence_links_are_the_repositorys() {
    let readme = read("README.md");
    let repository = env!("CARGO_PKG_REPOSITORY");
    assert!(
        repository.starts_with("https://github.com/"),
        "Cargo.toml's repository is a GitHub https:// URL: {repository}"
    );
    let license = env!("CARGO_PKG_LICENSE");
    assert_eq!(license, "MIT OR Apache-2.0");
    for file in ["LICENSE-APACHE", "LICENSE-MIT"] {
        let link = format!("]({repository}/blob/main/{file})");
        assert!(
            readme.contains(&link),
            "README.md: the {file} link must be `{repository}/blob/main/{file}`"
        );
        assert!(
            Path::new(env!("CARGO_MANIFEST_DIR")).join(file).is_file(),
            "{file} isn't in the repository"
        );
    }
}

#[test]
fn every_link_of_the_readme_is_an_https_url() {
    let readme = read("README.md");
    assert!(
        !readme.contains("](../"),
        "README.md: a link climbs out of the crate"
    );
    let mut links = 0;
    for (at, _) in readme.match_indices("](") {
        let after = &readme[at + 2..];
        let end = after
            .find(')')
            .unwrap_or_else(|| panic!("README.md: a Markdown link isn't closed"));
        let target = &after[..end];
        assert!(
            target.starts_with("https://"),
            "README.md: every link is an https:// URL, not {target:?}"
        );
        links += 1;
    }
    assert!(links > 0, "README.md: no link found, so none was checked");
}

#[test]
fn the_readmes_first_example_is_the_crate_docs() {
    let readme = read("README.md");
    let readme_block: Vec<&str> = readme
        .lines()
        .skip_while(|line| *line != "```rust")
        .skip(1)
        .take_while(|line| *line != "```")
        .collect();
    assert!(
        !readme_block.is_empty(),
        "README.md: no ```rust example to hold"
    );
    let lib_rs = read("src/lib.rs");
    let doc_block: Vec<&str> = lib_rs
        .lines()
        .filter_map(|line| line.strip_prefix("//!"))
        .map(|line| line.strip_prefix(' ').unwrap_or(line))
        .skip_while(|line| *line != "```" && *line != "```rust")
        .skip(1)
        .take_while(|line| *line != "```")
        .collect();
    assert_eq!(
        doc_block, readme_block,
        "the first ```rust block of README.md is the first //! ``` block of src/lib.rs, line for line"
    );
}

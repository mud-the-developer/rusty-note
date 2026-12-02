//! A bounded Markdown explorer; collapsed directories are never scanned.
use std::{
    collections::BTreeSet,
    fs, io,
    path::{Path, PathBuf},
};

pub(crate) const MAX_ENTRIES: usize = 4096;
pub(crate) const MAX_DEPTH: usize = 24;

pub fn sidebar_width(window_width: f32) -> f32 {
    (window_width * 0.31).clamp(124.0, 220.0)
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Entry {
    pub path: PathBuf,
    pub directory: bool,
    pub expanded: bool,
    pub depth: usize,
}
pub struct FileTree {
    pub root: PathBuf,
    pub entries: Vec<Entry>,
    expanded: BTreeSet<PathBuf>,
}
impl FileTree {
    pub fn new(root: PathBuf) -> Self {
        Self {
            root: fs::canonicalize(&root)
                .unwrap_or_else(|_| std::path::absolute(&root).unwrap_or(root)),
            entries: Vec::new(),
            expanded: BTreeSet::new(),
        }
    }
    /// Failed scans retain the last usable tree rather than publishing half a scan.
    pub fn refresh(&mut self) -> io::Result<bool> {
        let mut entries = Vec::new();
        append(&self.root, 0, &self.expanded, &mut entries, &mut 0)?;
        let changed = entries != self.entries;
        self.entries = entries;
        Ok(changed)
    }
    pub fn toggle(&mut self, index: usize) -> io::Result<()> {
        let Some(entry) = self.entries.get(index).filter(|entry| entry.directory) else {
            return Ok(());
        };
        let previous = self.expanded.clone();
        if !self.expanded.remove(&entry.path) {
            self.expanded.insert(entry.path.clone());
        }
        if let Err(error) = self.refresh() {
            self.expanded = previous;
            return Err(error);
        }
        Ok(())
    }
    /// Reveal a descendant without replacing the chosen workspace with its parent.
    pub fn reveal(&mut self, path: &Path) -> io::Result<()> {
        let Some(parent) = path
            .parent()
            .filter(|parent| parent.starts_with(&self.root))
        else {
            return self.refresh().map(|_| ());
        };
        let previous = self.expanded.clone();
        for directory in parent.ancestors().take_while(|dir| *dir != self.root) {
            self.expanded.insert(directory.to_owned());
        }
        if let Err(error) = self.refresh() {
            self.expanded = previous;
            return Err(error);
        }
        Ok(())
    }
}
fn append(
    directory: &Path,
    depth: usize,
    expanded: &BTreeSet<PathBuf>,
    output: &mut Vec<Entry>,
    scanned: &mut usize,
) -> io::Result<()> {
    if depth > MAX_DEPTH {
        return Err(io::Error::other(
            "File tree is deeper than 24 folders; choose a smaller root",
        ));
    }
    let mut children = Vec::new();
    for entry in fs::read_dir(directory)? {
        let entry = entry?;
        *scanned += 1;
        if *scanned > MAX_ENTRIES {
            return Err(io::Error::other(
                "File tree exceeds 4096 scanned entries; choose a smaller root",
            ));
        }
        let name = entry.file_name();
        if ignored_name(&name) {
            continue;
        }
        let metadata = entry.metadata()?;
        let path = entry.path();
        if admitted(&path, &metadata) {
            children.push(Entry {
                expanded: metadata.is_dir() && expanded.contains(&path),
                path,
                directory: metadata.is_dir(),
                depth,
            });
        }
    }
    children.sort_by_cached_key(|entry| {
        (
            !entry.directory,
            entry
                .path
                .file_name()
                .unwrap_or_default()
                .to_string_lossy()
                .to_lowercase(),
            entry.path.clone(),
        )
    });
    for child in children {
        let recurse = child.expanded;
        let path = child.path.clone();
        output.push(child);
        if recurse {
            append(&path, depth + 1, expanded, output, scanned)?;
        }
    }
    Ok(())
}
pub(crate) fn ignored_name(name: &std::ffi::OsStr) -> bool {
    if cfg!(windows) {
        name.eq_ignore_ascii_case(".git") || name.eq_ignore_ascii_case(".rusty-note-trash")
    } else {
        name == ".git" || name == ".rusty-note-trash"
    }
}

/// Metadata must describe the entry itself, not a symlink target.
pub(crate) fn admitted(path: &Path, metadata: &fs::Metadata) -> bool {
    !linked(metadata)
        && (metadata.is_dir()
            || (metadata.is_file()
                && metadata.len() <= crate::edit::MAX_NOTE_BYTES
                && path
                    .extension()
                    .is_some_and(|ext| ext.eq_ignore_ascii_case("md"))))
}

pub(crate) fn linked(metadata: &fs::Metadata) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        metadata.is_symlink() || metadata.file_attributes() & 0x400 != 0
    }
    #[cfg(not(windows))]
    {
        metadata.is_symlink()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn root(name: &str) -> PathBuf {
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join(format!(
            "target/sidebar-tests/{name}-{}-{stamp:x}",
            std::process::id()
        ));
        fs::create_dir_all(&root).unwrap();
        fs::canonicalize(root).unwrap()
    }
    fn names(tree: &FileTree) -> Vec<String> {
        tree.entries
            .iter()
            .map(|entry| {
                entry
                    .path
                    .file_name()
                    .unwrap()
                    .to_string_lossy()
                    .into_owned()
            })
            .collect()
    }
    #[test]
    fn folders_first_sorted_markdown_only_and_lazy_expansion() {
        let root = root("order");
        fs::create_dir_all(root.join("zFolder/nested")).unwrap();
        fs::create_dir(root.join("aFolder")).unwrap();
        fs::create_dir(root.join(".git")).unwrap();
        fs::create_dir(root.join(".rusty-note-trash")).unwrap();
        for name in [
            "z.md",
            "A.MD",
            "ignore.txt",
            "picture.png",
            "zFolder/child.md",
        ] {
            fs::write(root.join(name), "# Note").unwrap();
        }
        let mut tree = FileTree::new(root.clone());
        assert!(tree.refresh().unwrap());
        assert_eq!(names(&tree), ["aFolder", "zFolder", "A.MD", "z.md"]);
        assert!(!tree.refresh().unwrap());
        tree.toggle(1).unwrap();
        assert_eq!(
            names(&tree),
            ["aFolder", "zFolder", "nested", "child.md", "A.MD", "z.md"]
        );
        assert_eq!(tree.entries[3].depth, 1);
        tree.toggle(1).unwrap();
        assert_eq!(tree.entries.len(), 4);
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn reveal_keeps_root_and_refresh_retains_expansion_and_new_files() {
        let root = root("reveal");
        fs::create_dir_all(root.join("projects/rust")).unwrap();
        let path = root.join("projects/rust/Plan.md");
        fs::write(
            &path,
            include_str!("../tests/fixtures/file-tree/projects/Plan.md"),
        )
        .unwrap();
        let mut tree = FileTree::new(root.clone());
        tree.reveal(&path).unwrap();
        assert_eq!(tree.root, root);
        assert_eq!(names(&tree), ["projects", "rust", "Plan.md"]);
        assert_eq!(tree.entries.last().unwrap().depth, 2);
        fs::write(root.join("projects/rust/New.md"), "# New").unwrap();
        assert!(tree.refresh().unwrap());
        assert_eq!(names(&tree), ["projects", "rust", "New.md", "Plan.md"]);
        tree.reveal(&root.parent().unwrap().join("outside.md"))
            .unwrap();
        assert_eq!(tree.root, root);
        let mut fresh = FileTree::new(root.clone());
        fresh
            .reveal(&root.parent().unwrap().join("outside.md"))
            .unwrap();
        assert_eq!(names(&fresh), ["projects"]);
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn failed_scan_keeps_the_previous_tree() {
        let root = root("failed");
        fs::create_dir(root.join("folder")).unwrap();
        let mut tree = FileTree::new(root.clone());
        tree.refresh().unwrap();
        let before = tree.entries.clone();
        let moved = root.with_extension("moved");
        fs::rename(&root, &moved).unwrap();
        assert!(tree.toggle(0).is_err());
        assert_eq!(tree.entries, before);
        fs::remove_dir_all(moved).unwrap();
    }
    #[test]
    fn oversized_scan_is_bounded_and_not_partially_published() {
        let root = root("bounded");
        fs::write(root.join("Keep.md"), "# Keep").unwrap();
        let mut tree = FileTree::new(root.clone());
        tree.refresh().unwrap();
        let before = tree.entries.clone();
        for index in 0..MAX_ENTRIES {
            fs::write(root.join(format!("{index}.txt")), "").unwrap();
        }
        assert!(tree.refresh().is_err());
        assert_eq!(tree.entries, before);
        fs::remove_dir_all(root).unwrap();
    }
    #[cfg(windows)]
    #[test]
    fn junctions_are_not_traversed() {
        let root = root("junction");
        fs::write(root.join("Safe.md"), "# Safe").unwrap();
        let link = root.join("cycle");
        let status = std::process::Command::new("cmd")
            .args(["/C", "mklink", "/J"])
            .arg(&link)
            .arg(&root)
            .output()
            .unwrap();
        assert!(
            status.status.success(),
            "{}",
            String::from_utf8_lossy(&status.stderr)
        );
        let mut tree = FileTree::new(root.clone());
        tree.refresh().unwrap();
        assert_eq!(names(&tree), ["Safe.md"]);
        fs::remove_dir(link).unwrap();
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn depth_limit_does_not_publish_a_partial_expansion() {
        let root = root("depth");
        let mut directory = root.clone();
        for _ in 0..=MAX_DEPTH {
            directory.push("d");
        }
        fs::create_dir_all(&directory).unwrap();
        let path = directory.join("Deep.md");
        fs::write(&path, "# Deep").unwrap();
        let mut tree = FileTree::new(root.clone());
        tree.refresh().unwrap();
        let before = tree.entries.clone();
        assert!(tree.reveal(&path).is_err());
        assert_eq!(tree.entries, before);
        assert!(!tree.refresh().unwrap());
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn narrow_sidebar_leaves_room_for_markdown() {
        for width in [340.0, 360.0, 460.0, 600.0, 1000.0] {
            assert!(width - sidebar_width(width) - 68.0 >= 148.0);
        }
    }
}

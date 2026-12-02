//! A snapshot taken when Quick Open is invoked. Filtering never touches the filesystem.
use crate::{file_tree, store::MAX_RECENT_NOTES};
use std::{
    fs, io,
    path::{Path, PathBuf},
};

const MAX_RESULTS: usize = 100;
const INITIALS: [char; 19] = [
    'ㄱ', 'ㄲ', 'ㄴ', 'ㄷ', 'ㄸ', 'ㄹ', 'ㅁ', 'ㅂ', 'ㅃ', 'ㅅ', 'ㅆ', 'ㅇ', 'ㅈ', 'ㅉ', 'ㅊ', 'ㅋ',
    'ㅌ', 'ㅍ', 'ㅎ',
];

struct Note {
    path: PathBuf,
    label: String,
    key: Vec<char>,
    filename: usize,
}

impl Note {
    fn new(path: PathBuf, root: Option<&Path>) -> Self {
        let display = root
            .and_then(|root| path.strip_prefix(root).ok())
            .unwrap_or(&path);
        let text = display.to_string_lossy();
        #[cfg(windows)]
        let label = if let Some(rest) = text.strip_prefix(r"\\?\UNC\") {
            format!(r"\\{rest}")
        } else if let Some(rest) = text.strip_prefix(r"\\?\") {
            rest.to_owned()
        } else {
            text.into_owned()
        };
        #[cfg(not(windows))]
        let label = text.into_owned();
        let key = normalize(&label);
        let filename = key.iter().rposition(|&c| c == '/').map_or(0, |i| i + 1);
        Self {
            path,
            label,
            key,
            filename,
        }
    }

    // Prefer a hit in the filename even if the same text occurred earlier in a folder name.
    fn filename_hit(&self, query: &[char]) -> Option<bool> {
        let mut path_hit = false;
        for (i, span) in self.key.windows(query.len()).enumerate() {
            if span.iter().zip(query).all(|(&c, &q)| {
                c == q || (('가'..='힣').contains(&c) && INITIALS[(c as usize - 0xac00) / 588] == q)
            }) {
                if i >= self.filename {
                    return Some(true);
                }
                path_hit = true;
            }
        }
        path_hit.then_some(false)
    }
}

// Compose modern Hangul L+V(+T), including decomposed filenames and partially composed LV+T.
// An initial without a following vowel is a search consonant, equivalent in either jamo alphabet.
fn normalize(text: &str) -> Vec<char> {
    let mut chars = text.chars().flat_map(char::to_lowercase).peekable();
    let mut key = Vec::new();
    while let Some(mut c) = chars.next() {
        if ('ᄀ'..='ᄒ').contains(&c) {
            let initial = c as u32 - 0x1100;
            if let Some(v) = chars.next_if(|v| ('ᅡ'..='ᅵ').contains(v)) {
                c = char::from_u32(0xac00 + initial * 588 + (v as u32 - 0x1161) * 28).unwrap();
            } else {
                c = INITIALS[initial as usize];
            }
        }
        if ('가'..='힣').contains(&c)
            && (c as u32 - 0xac00).is_multiple_of(28)
            && let Some(t) = chars.next_if(|t| ('ᆨ'..='ᇂ').contains(t))
        {
            c = char::from_u32(c as u32 + (t as u32 - 0x11a7)).unwrap();
        }
        key.push(if c == '\\' { '/' } else { c });
    }
    key
}

pub(crate) struct Catalog {
    notes: Vec<Note>,
    pub(crate) incomplete: bool,
}

// Explicit roots and MRU paths don't pass through the directory walker. Check their ancestors
// before canonicalizing, which would erase evidence of a symlink/junction.
fn checked_location(path: &Path) -> io::Result<Option<(PathBuf, fs::Metadata)>> {
    let path = std::path::absolute(path)?;
    if path
        .components()
        .any(|part| file_tree::ignored_name(part.as_os_str()))
    {
        return Ok(None);
    }
    let metadata = fs::symlink_metadata(&path)?;
    if file_tree::linked(&metadata) {
        return Ok(None);
    }
    for parent in path.ancestors().skip(1) {
        if file_tree::linked(&fs::symlink_metadata(parent)?) {
            return Ok(None);
        }
    }
    let canonical = fs::canonicalize(path)?;
    // A Windows short-name alias may only reveal an excluded folder after resolution.
    if canonical
        .components()
        .any(|part| file_tree::ignored_name(part.as_os_str()))
    {
        return Ok(None);
    }
    Ok(Some((canonical, metadata)))
}

impl Catalog {
    pub(crate) fn load(root: &Path, recent: &[PathBuf]) -> Self {
        let root = match checked_location(root) {
            Ok(Some((path, metadata))) if metadata.is_dir() => Some(path),
            _ => None,
        };
        let mut catalog = Self {
            notes: Vec::new(),
            incomplete: root.is_none(),
        };
        for path in recent.iter().take(MAX_RECENT_NOTES) {
            match checked_location(path) {
                Ok(Some((path, metadata)))
                    if metadata.is_file() && file_tree::admitted(&path, &metadata) =>
                {
                    if root
                        .as_ref()
                        .and_then(|r| path.strip_prefix(r).ok())
                        .is_some_and(|p| p.components().count() > file_tree::MAX_DEPTH + 1)
                    {
                        catalog.incomplete = true;
                    } else if !catalog.notes.iter().any(|n| n.path == path) {
                        catalog.add_file(path, root.as_deref());
                    }
                }
                Err(e) if e.kind() != io::ErrorKind::NotFound => catalog.incomplete = true,
                _ => {}
            }
        }
        if let Some(root) = &root {
            let recent = catalog.notes.len();
            let mut remaining = file_tree::MAX_ENTRIES;
            catalog.scan(root, root, 0, &mut remaining, recent);
            catalog.notes[recent..]
                .sort_unstable_by(|a, b| a.key.cmp(&b.key).then_with(|| a.path.cmp(&b.path)));
        }
        catalog
    }

    fn add_file(&mut self, path: PathBuf, root: Option<&Path>) {
        // Check read access without reading even a prefix of the note.
        if fs::File::open(&path).is_ok() {
            self.notes.push(Note::new(path, root));
        } else {
            self.incomplete = true;
        }
    }

    fn scan(
        &mut self,
        root: &Path,
        dir: &Path,
        depth: usize,
        remaining: &mut usize,
        recent: usize,
    ) {
        if depth > file_tree::MAX_DEPTH {
            self.incomplete = true;
            return;
        }
        let Ok(entries) = fs::read_dir(dir) else {
            self.incomplete = true;
            return;
        };
        for entry in entries {
            if *remaining == 0 {
                self.incomplete = true;
                break;
            }
            *remaining -= 1;
            let Ok(entry) = entry else {
                self.incomplete = true;
                continue;
            };
            if file_tree::ignored_name(&entry.file_name()) {
                continue;
            }
            let Ok(metadata) = entry.metadata() else {
                self.incomplete = true;
                continue;
            };
            let path = entry.path();
            if file_tree::admitted(&path, &metadata) {
                if metadata.is_dir() {
                    self.scan(root, &path, depth + 1, remaining, recent);
                } else if !self.notes[..recent].iter().any(|n| n.path == path) {
                    self.add_file(path, Some(root));
                }
            }
        }
    }

    pub(crate) fn matches(&self, query: &str) -> Vec<usize> {
        let query = normalize(query);
        let limit = self.notes.len().min(MAX_RESULTS);
        if query.is_empty() {
            return (0..limit).collect();
        }
        let mut names = Vec::new();
        let mut paths = Vec::new();
        for (i, note) in self.notes.iter().enumerate() {
            match note.filename_hit(&query) {
                Some(true) => {
                    names.push(i);
                    if names.len() == limit {
                        break;
                    }
                }
                Some(false) if names.len() + paths.len() < limit => paths.push(i),
                _ => {}
            }
        }
        if names.is_empty() {
            return paths;
        }
        let remaining = limit - names.len();
        names.extend(paths.into_iter().take(remaining));
        names
    }

    pub(crate) fn label(&self, index: usize) -> &str {
        &self.notes[index].label
    }

    pub(crate) fn path(&self, index: usize) -> &Path {
        &self.notes[index].path
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Fixture(PathBuf);
    impl Fixture {
        fn new(name: &str) -> Self {
            let stamp = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos();
            let root = Path::new(env!("CARGO_MANIFEST_DIR")).join(format!(
                "target/quick-open-tests/{name}-{}-{stamp:x}",
                std::process::id()
            ));
            fs::create_dir_all(&root).unwrap();
            Self(fs::canonicalize(root).unwrap())
        }
        fn note(&self, path: &str) -> PathBuf {
            let path = self.0.join(path);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(&path, "# 테스트").unwrap();
            fs::canonicalize(path).unwrap()
        }
    }
    impl Drop for Fixture {
        fn drop(&mut self) {
            fs::remove_dir_all(&self.0).unwrap();
        }
    }
    #[cfg(windows)]
    #[test]
    fn read_denied_by_sharing_is_skipped_even_when_metadata_is_visible() {
        use std::os::windows::fs::OpenOptionsExt;
        let f = Fixture::new("sharing");
        let path = f.note("잠김.md");
        let _held = fs::OpenOptions::new()
            .read(true)
            .share_mode(0)
            .open(&path)
            .unwrap();
        let catalog = Catalog::load(&f.0, &[path]);
        assert!(catalog.incomplete);
        assert!(catalog.matches("").is_empty());
    }

    #[cfg(any(unix, windows))]
    #[test]
    fn explicit_recent_and_root_cannot_bypass_link_exclusions() {
        let f = Fixture::new("links");
        let note = f.note("outside/원본.md");
        let workspace = f.0.join("workspace");
        fs::create_dir(&workspace).unwrap();
        let link = workspace.join("alias");
        let target = note.parent().unwrap();
        #[cfg(unix)]
        std::os::unix::fs::symlink(target, &link).unwrap();
        #[cfg(windows)]
        assert!(
            std::process::Command::new("cmd")
                .args(["/C", "mklink", "/J"])
                .arg(&link)
                .arg(target)
                .output()
                .unwrap()
                .status
                .success()
        );
        let recent = [link.join("원본.md")];
        let catalog = Catalog::load(&workspace, &recent);
        assert!(!catalog.incomplete);
        assert!(catalog.matches("").is_empty());
        let catalog = Catalog::load(&link, &recent);
        assert!(catalog.incomplete);
        assert!(catalog.matches("").is_empty());
    }

    fn paths<'a>(catalog: &'a Catalog, query: &str) -> Vec<&'a Path> {
        catalog
            .matches(query)
            .into_iter()
            .map(|i| catalog.path(i))
            .collect()
    }

    #[test]
    fn initials_literals_and_mixed_substrings_match_nested_notes() {
        let f = Fixture::new("search");
        let first = f.note("팀A/회의록.MD");
        let second = f.note("팀B/회의록.MD");
        let mixed = f.note("팀B/Kick-꿀회의.MD");
        let catalog = Catalog::load(&f.0, std::slice::from_ref(&second));
        assert!(!catalog.incomplete);
        assert_eq!(paths(&catalog, "ㅎㅇㄹ"), [&*second, &*first]);
        assert_eq!(paths(&catalog, "ᄒᄋᄅ"), [&*second, &*first]);
        for q in ["CK-ㄲ회", "kick-꿀ㅎ", "ck-ᄁㅎㅇ.md", "팀b/KICK"] {
            assert_eq!(paths(&catalog, q), [&*mixed], "{q}");
        }
        assert!(paths(&catalog, "ㄱㅎㅇ").is_empty());
        let index = catalog.matches("팀a\\ㅎㅇㄹ")[0];
        assert_eq!(
            Path::new(catalog.label(index)),
            first.strip_prefix(&f.0).unwrap()
        );
        assert_eq!(catalog.path(index), first);
    }

    #[test]
    fn recents_precede_workspace_with_distinct_paths_and_readable_labels() {
        let f = Fixture::new("recent");
        let workspace = f.0.join("작업");
        let a = f.note("작업/a/NOTE.md");
        let b = f.note("작업/NOTE/b.md");
        let outside = f.note("다른/NOTE.md");
        let ignored = f.note("작업/.rusty-note-trash/옛날.md");
        let git = f.note(".git/notes/git.md");
        let large = f.note("작업/large.md");
        fs::File::options()
            .write(true)
            .open(&large)
            .unwrap()
            .set_len(crate::edit::MAX_NOTE_BYTES + 1)
            .unwrap();
        f.note("작업/other.txt");
        let recent = [
            b.clone(),
            outside.clone(),
            b.clone(),
            f.0.join("missing.md"),
            ignored,
            git.clone(),
            large,
        ];
        let catalog = Catalog::load(&workspace, &recent);
        assert!(!catalog.incomplete);
        assert_eq!(paths(&catalog, ""), [&*b, &*outside, &*a]);
        assert_eq!(paths(&catalog, "note"), [&*outside, &*a, &*b]);
        let label = catalog.label(catalog.matches("")[1]);
        assert!(Path::new(label).is_absolute());
        assert!(!label.starts_with(r"\\?\"));
        assert_eq!(fs::canonicalize(label).unwrap(), outside);
        assert_eq!(paths(&Catalog::load(&workspace, &[]), ""), [&*a, &*b]);
        for bad in [f.0.join("missing"), git.parent().unwrap().to_owned()] {
            let partial = Catalog::load(&bad, std::slice::from_ref(&outside));
            assert!(partial.incomplete);
            assert_eq!(paths(&partial, ""), [&*outside]);
        }
    }

    #[test]
    fn entry_depth_and_result_limits_keep_usable_partial_results() {
        let f = Fixture::new("bounded");
        let keep = f.note("keep.md");
        let mut dir = f.0.clone();
        for _ in 0..=file_tree::MAX_DEPTH {
            dir.push("d");
        }
        fs::create_dir_all(&dir).unwrap();
        let deep = dir.join("깊은.md");
        fs::write(&deep, "# 깊은").unwrap();
        let catalog = Catalog::load(&f.0, &[deep]);
        assert!(catalog.incomplete);
        assert_eq!(paths(&catalog, ""), [&*keep]);
        let mut partial = Catalog {
            notes: Vec::new(),
            incomplete: false,
        };
        partial.scan(&f.0, &f.0, 0, &mut 1, 0);
        assert!(partial.incomplete);
        let catalog = Catalog {
            notes: (0..MAX_RESULTS + 1)
                .map(|i| Note::new(format!("{i}.md").into(), None))
                .collect(),
            incomplete: false,
        };
        assert_eq!(catalog.matches("").len(), MAX_RESULTS);
        assert_eq!(catalog.matches("md").len(), MAX_RESULTS);
    }
}

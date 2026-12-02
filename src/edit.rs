//! Conflict-aware saves. Source notes are never overwritten silently.
use std::{
    fs::{self, OpenOptions},
    io::{self, Read, Write},
    path::{Path, PathBuf},
};

pub const MAX_NOTE_BYTES: u64 = 2 * 1024 * 1024;
pub fn read_note(path: &Path) -> io::Result<String> {
    if !path.metadata()?.is_file() {
        return Err(io::Error::other("Choose a regular Markdown file"));
    }
    let mut text = String::new();
    fs::File::open(path)?
        .take(MAX_NOTE_BYTES + 1)
        .read_to_string(&mut text)?;
    validate_note(&text)?;
    Ok(text)
}
pub(crate) fn validate_note(text: &str) -> io::Result<()> {
    if text.len() as u64 > MAX_NOTE_BYTES || text.contains('\0') {
        return Err(io::Error::other(
            "Unsupported note: exceeds 2 MiB or contains NUL bytes",
        ));
    }
    Ok(())
}
pub(crate) struct SaveLock(PathBuf);
impl SaveLock {
    pub(crate) fn acquire(path: &Path) -> io::Result<Self> {
        let lock = path.with_extension("md.rusty-lock");
        OpenOptions::new()
            .create_new(true)
            .write(true)
            .open(&lock)
            .map_err(|_| {
                io::Error::other(
                    "Another save is in progress or a stale .rusty-lock needs manual review",
                )
            })?;
        Ok(Self(lock))
    }
}
impl Drop for SaveLock {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}
/// Commit exact UTF-8 source, without newline conversion. An error means replacement
/// did not complete; no fallible work follows the rename. Cooperating writers use
/// SaveLock; the final content check is still optimistic for other writers.
pub(crate) fn save_source(path: &Path, original: &str, saved: &str) -> io::Result<bool> {
    validate_note(saved)?;
    let _lock = SaveLock::acquire(path)?;
    let current = read_note(path)?;
    if current != original {
        return Err(io::Error::other(
            "File changed outside Rusty Note. Save was blocked; copy your edits before reloading.",
        ));
    }
    if saved == original {
        return Ok(false);
    }
    let backup = path.with_extension("md.bak");
    #[cfg(unix)]
    let permissions = Some(
        OpenOptions::new()
            .write(true)
            .open(path)?
            .metadata()?
            .permissions(),
    );
    #[cfg(not(unix))]
    let permissions = None;
    // Replace the backup entry rather than truncating a possibly linked file.
    synced_write(&backup, &current, None, |tmp| fs::rename(tmp, &backup))?;
    synced_write(path, saved, permissions, |tmp| {
        if read_note(path)? != original {
            return Err(io::Error::other(
                "File changed during Save; replacement blocked",
            ));
        }
        fs::rename(tmp, path)
    })?;
    Ok(true)
}

/// Publish an exact, already projected draft to a new Markdown file. The two
/// identity paths come from the open session, not from the save dialog.
pub fn save_markdown_copy(
    original: &Path,
    session_directory: &Path,
    destination: &Path,
    text: &str,
) -> io::Result<()> {
    validate_note(text)?;
    let name = destination
        .file_name()
        .filter(|name| !name.as_encoded_bytes().contains(&b':')) // not a Windows alternate data stream
        .ok_or_else(|| io::Error::other("Choose a regular Markdown filename"))?;
    if !destination
        .extension()
        .is_some_and(|e| e.eq_ignore_ascii_case("md"))
    {
        return Err(io::Error::other("Choose a new .md file"));
    }
    let parent = fs::canonicalize(
        destination
            .parent()
            .ok_or_else(|| io::Error::other("Missing destination folder"))?,
    )?;
    let path = parent.join(name);
    if same_copy_path(&path, original)? {
        return Err(io::Error::other(
            "Choose a path other than the original, even if it is missing",
        ));
    }
    let recovery_root = session_directory
        .parent()
        .ok_or_else(|| io::Error::other("Missing recovery folder"))?;
    // Both directories are canonical. Also account for case/Unicode aliases on
    // filesystems which preserve spelling without distinguishing those names.
    if let Some(levels) = parent
        .components()
        .count()
        .checked_sub(recovery_root.components().count())
        && let Some(ancestor) = parent.ancestors().nth(levels)
        && same_copy_path(ancestor, recovery_root)?
    {
        return Err(io::Error::other(
            "Choose a file outside the recovery folder",
        ));
    }
    synced_write(&path, text, None, |tmp| publish_new(tmp, &path))
}

#[cfg(windows)]
fn same_copy_path(a: &Path, b: &Path) -> io::Result<bool> {
    use std::os::windows::ffi::OsStrExt;
    use windows::Win32::Globalization::{CSTR_EQUAL, CompareStringOrdinal};
    if a == b {
        return Ok(true);
    }
    let a: Vec<_> = a.as_os_str().encode_wide().collect();
    let b: Vec<_> = b.as_os_str().encode_wide().collect();
    let comparison = unsafe { CompareStringOrdinal(&a, &b, true) };
    if comparison.0 == 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(comparison == CSTR_EQUAL)
}
#[cfg(target_os = "macos")]
fn same_copy_path(a: &Path, b: &Path) -> io::Result<bool> {
    use std::{ffi::c_void, ptr};
    type Ref = *const c_void;
    #[link(name = "CoreFoundation", kind = "framework")]
    unsafe extern "C" {
        fn CFStringCreateWithBytes(
            allocator: Ref,
            bytes: *const u8,
            count: isize,
            encoding: u32,
            external: u8,
        ) -> Ref;
        fn CFStringCompare(a: Ref, b: Ref, flags: usize) -> isize;
        fn CFRelease(value: Ref);
    }
    struct StringRef(Ref);
    impl Drop for StringRef {
        fn drop(&mut self) {
            unsafe { CFRelease(self.0) }
        }
    }
    fn string(path: &Path) -> io::Result<StringRef> {
        let bytes = path.as_os_str().as_encoded_bytes();
        // kCFStringEncodingUTF8. CF copies the bytes; reject unrepresentable paths.
        let value = unsafe {
            CFStringCreateWithBytes(
                ptr::null(),
                bytes.as_ptr(),
                bytes.len() as isize,
                0x08000100,
                0,
            )
        };
        if value.is_null() {
            Err(io::Error::other("Cannot compare Markdown path identities"))
        } else {
            Ok(StringRef(value))
        }
    }
    if a == b {
        return Ok(true);
    }
    fn equivalent(a: &Path, b: &Path) -> io::Result<bool> {
        let (a, b) = (string(a)?, string(b)?);
        // kCFCompareCaseInsensitive | kCFCompareNonliteral (canonical equivalents).
        Ok(unsafe { CFStringCompare(a.0, b.0, 1 | 16) } == 0)
    }
    if equivalent(a, b)? {
        return Ok(true);
    }
    // The original was canonical at activation. Its folder may since have moved
    // and been replaced with a link, even though the note itself is still missing.
    if let (Some(parent), Some(name)) = (b.parent(), b.file_name()) {
        match fs::canonicalize(parent) {
            Ok(resolved) if resolved != parent => return equivalent(a, &resolved.join(name)),
            Err(e) if e.kind() != io::ErrorKind::NotFound => return Err(e),
            _ => {}
        }
    }
    Ok(false)
}
#[cfg(not(any(windows, target_os = "macos")))]
fn same_copy_path(a: &Path, b: &Path) -> io::Result<bool> {
    Ok(a == b)
}

#[cfg(windows)]
fn publish_new(tmp: &Path, path: &Path) -> io::Result<()> {
    use windows::{Win32::Storage::FileSystem::MoveFileW, core::HSTRING};
    // MoveFileW within the same directory never replaces an existing entry.
    unsafe {
        MoveFileW(
            &HSTRING::from(tmp.as_os_str()),
            &HSTRING::from(path.as_os_str()),
        )
    }
    .map_err(io::Error::from)
}
#[cfg(not(windows))]
fn publish_new(tmp: &Path, path: &Path) -> io::Result<()> {
    fs::hard_link(tmp, path)?;
    let _ = fs::remove_file(tmp);
    Ok(())
}

fn synced_write(
    path: &Path,
    text: &str,
    permissions: Option<fs::Permissions>,
    publish: impl FnOnce(&Path) -> io::Result<()>,
) -> io::Result<()> {
    let mut tmp = path.as_os_str().to_owned();
    tmp.push(format!(".{}.tmp", std::process::id()));
    let tmp = Path::new(&tmp);
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(tmp)?;
    let result = (|| {
        file.write_all(text.as_bytes())?;
        if let Some(permissions) = permissions {
            file.set_permissions(permissions)?;
        }
        file.sync_all()?;
        drop(file);
        publish(tmp)
    })();
    if result.is_err() {
        let _ = fs::remove_file(tmp);
    }
    result
}
#[derive(Debug)]
pub struct EditBuffer {
    pub path: PathBuf,
    original: String,
    pub text: String,
}
impl EditBuffer {
    pub fn open(path: &Path) -> io::Result<Self> {
        let source = read_note(path)?;
        Ok(Self {
            path: path.to_owned(),
            original: source.clone(),
            text: source.replace("\r\n", "\n"),
        })
    }
    pub fn dirty(&self) -> bool {
        self.text != self.original.replace("\r\n", "\n")
    }
    /// Compare the on-disk bytes to the last open or successful Save, not to
    /// pending edits. A directory notification does not identify the changed file.
    pub fn original_changed(&self) -> io::Result<bool> {
        let mut file = fs::File::open(&self.path)?;
        let mut remaining = self.original.as_bytes();
        let mut chunk = [0; 8192];
        loop {
            let count = match file.read(&mut chunk) {
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                result => result?,
            };
            if count == 0 {
                return Ok(!remaining.is_empty());
            }
            let Some(rest) = remaining.strip_prefix(&chunk[..count]) else {
                return Ok(true);
            };
            remaining = rest;
        }
    }
    pub fn save(&mut self) -> io::Result<()> {
        validate_note(&self.text)?;
        // The source editor intentionally normalizes newlines on an actual edit,
        // but a no-op Save must keep even mixed endings byte-for-byte unchanged.
        let saved = if !self.dirty() {
            self.original.clone()
        } else if self.original.contains("\r\n") {
            self.text.replace("\r\n", "\n").replace('\n', "\r\n")
        } else {
            self.text.clone()
        };
        save_source(&self.path, &self.original, &saved)?;
        self.original = saved;
        Ok(())
    }
}
pub fn create_note(directory: &Path) -> io::Result<PathBuf> {
    fs::create_dir_all(directory)?;
    for index in 1..10000 {
        let path = directory.join(format!("Note-{index:03}.md"));
        match OpenOptions::new().write(true).create_new(true).open(&path) {
            Ok(mut file) => {
                file.write_all(b"# New note\n\n")?;
                file.sync_all()?;
                return Ok(path);
            }
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(error) => return Err(error),
        }
    }
    Err(io::Error::other("No available note filename"))
}
#[cfg(test)]
mod tests {
    use super::*;
    fn test_root(name: &str) -> PathBuf {
        let time = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join(format!(
            "target/v1-m1/tests/edit-{name}-{}-{time:x}",
            std::process::id()
        ));
        fs::create_dir_all(&root).unwrap();
        root
    }
    #[test]
    fn saves_keep_backup_and_reject_external_changes() {
        let root = test_root("save");
        let path = root.join("safe.md");
        fs::write(&path, "# Old\n한국어").unwrap();
        let mut buffer = EditBuffer::open(&path).unwrap();
        buffer.text = "# New\n한국어".into();
        buffer.save().unwrap();
        assert_eq!(
            fs::read_to_string(path.with_extension("md.bak")).unwrap(),
            "# Old\n한국어"
        );
        buffer.text = "unsaved".into();
        fs::write(&path, "external").unwrap();
        assert!(buffer.save().is_err());
        assert_eq!(fs::read_to_string(&path).unwrap(), "external");
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn crlf_is_not_dirty_and_is_preserved_on_save() {
        let root = test_root("crlf");
        let path = root.join("crlf.md");
        fs::write(&path, "# Old\r\n\r\nText\r\n").unwrap();
        let mut buffer = EditBuffer::open(&path).unwrap();
        assert!(!buffer.dirty());
        buffer.text.push_str("More\n");
        buffer.save().unwrap();
        assert_eq!(
            fs::read_to_string(&path).unwrap(),
            "# Old\r\n\r\nText\r\nMore\r\n"
        );
        assert!(!buffer.dirty());
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn source_watch_tracks_committed_bytes_without_adopting_disk_changes() {
        let root = test_root("source-watch");
        let path = root.join("note.md");
        let mixed = include_str!("../tests/fixtures/korean-edit.md").replace("\r\n", "\n");
        let original = format!("\u{feff}{mixed}\r\n{}\n", "한".repeat(3000));
        fs::write(&path, &original).unwrap();
        let mut buffer = EditBuffer::open(&path).unwrap();
        buffer.text.push_str("山\n");
        assert!(!buffer.original_changed().unwrap());
        buffer.save().unwrap();
        let saved = fs::read(&path).unwrap();
        assert!(!buffer.original_changed().unwrap());

        // Same size, different last byte beyond the first read; then an early EOF.
        let mut external = saved.clone();
        *external.last_mut().unwrap() = b'!';
        fs::write(&path, &external).unwrap();
        assert!(buffer.original_changed().unwrap());
        fs::write(&path, &saved[..saved.len() - 1]).unwrap();
        assert!(buffer.original_changed().unwrap());
        fs::remove_file(&path).unwrap();
        assert_eq!(
            buffer.original_changed().unwrap_err().kind(),
            io::ErrorKind::NotFound
        );
        fs::write(&path, &saved).unwrap();
        assert!(!buffer.original_changed().unwrap());
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn bounded_reads_reject_binary_and_oversize_notes() {
        let root = test_root("bounded");
        let path = root.join("bounded.md");
        fs::write(&path, b"bad\0note").unwrap();
        assert!(read_note(&path).is_err());
        fs::write(&path, vec![b'x'; MAX_NOTE_BYTES as usize + 1]).unwrap();
        assert!(read_note(&path).is_err());
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn existing_save_lock_does_not_change_note_or_backup() {
        let root = test_root("lock");
        let path = root.join("locked.md");
        fs::write(&path, "original").unwrap();
        fs::write(path.with_extension("md.rusty-lock"), "").unwrap();
        let mut buffer = EditBuffer::open(&path).unwrap();
        buffer.text = "new".into();
        assert!(buffer.save().is_err());
        assert_eq!(fs::read_to_string(&path).unwrap(), "original");
        assert!(!path.with_extension("md.bak").exists());
        fs::remove_dir_all(root).unwrap();
    }
    #[cfg(unix)]
    #[test]
    fn private_note_stays_private_and_backup_links_are_replaced_not_followed() {
        use std::os::unix::fs::{PermissionsExt, symlink};
        let root = test_root("private-save");
        let path = root.join("private.md");
        fs::write(&path, "before").unwrap();
        fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).unwrap();
        let other = root.join("separate.md");
        fs::write(&other, "untouched").unwrap();
        let backup = path.with_extension("md.bak");
        symlink(&other, &backup).unwrap();
        save_source(&path, "before", "after").unwrap();
        for p in [&path, &backup] {
            assert_eq!(fs::metadata(p).unwrap().permissions().mode() & 0o777, 0o600);
        }
        assert_eq!(fs::read_to_string(other).unwrap(), "untouched");
        assert_eq!(fs::read_to_string(backup).unwrap(), "before");
        fs::remove_dir_all(root).unwrap();
    }
    #[cfg(target_os = "macos")]
    #[test]
    fn missing_original_and_recovery_roots_reject_unicode_case_and_moved_folder_aliases() {
        use std::os::unix::fs::symlink;
        let root = fs::canonicalize(test_root("copy-alias")).unwrap();
        let protected = root.join("한글");
        let session = protected.join("session");
        fs::create_dir_all(&session).unwrap();
        let alias = root.join("한글");
        fs::create_dir_all(&alias).unwrap();
        let old = root.join("old");
        let new = root.join("new");
        fs::create_dir(&new).unwrap();
        symlink(&new, &old).unwrap();
        let original = old.join("Café.md");
        for path in [alias.join("copy.md"), new.join("CAFE\u{301}.MD")] {
            assert!(save_markdown_copy(&original, &session, &path, "private").is_err());
            assert!(!path.exists());
        }
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn new_notes_never_replace_existing_files() {
        let root = test_root("new");
        fs::write(root.join("Note-001.md"), "keep").unwrap();
        let path = create_note(&root).unwrap();
        assert_ne!(path.file_name().unwrap(), "Note-001.md");
        assert_eq!(
            fs::read_to_string(root.join("Note-001.md")).unwrap(),
            "keep"
        );
        fs::remove_dir_all(root).unwrap();
    }
}

use serde::{Deserialize, Serialize};
use std::{
    fs, io,
    path::{Path, PathBuf},
    time::SystemTime,
};

pub(crate) const MAX_RECENT_NOTES: usize = 20;
const MAX_STATE_BYTES: usize = 64 * 1024;

pub struct Note {
    pub path: PathBuf,
    pub title: String,
    pub modified: SystemTime,
}
pub fn default_notes_dir() -> PathBuf {
    PathBuf::from(
        std::env::var_os("USERPROFILE")
            .or_else(|| std::env::var_os("HOME"))
            .unwrap_or_default(),
    )
    .join("Documents/Rusty Note")
}
pub fn list_notes(dir: &Path) -> io::Result<Vec<Note>> {
    let mut notes = Vec::new();
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        let path = entry.path();
        if !entry.file_type()?.is_file()
            || !path
                .extension()
                .is_some_and(|ext| ext.eq_ignore_ascii_case("md"))
        {
            continue;
        }
        let metadata = entry.metadata()?;
        if metadata.len() > crate::edit::MAX_NOTE_BYTES {
            continue;
        } // explicit bounded prototype input
        notes.push(Note {
            title: path
                .file_stem()
                .unwrap_or_default()
                .to_string_lossy()
                .into_owned(),
            path,
            modified: metadata.modified().unwrap_or(SystemTime::UNIX_EPOCH),
        });
    }
    notes.sort_by(|a, b| b.modified.cmp(&a.modified).then(a.path.cmp(&b.path)));
    Ok(notes)
}
#[derive(Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct State {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
    pub pinned: bool,
    pub light: bool,
    pub selected: Option<PathBuf>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub recent_notes: Vec<PathBuf>,
    pub notes_dir: Option<PathBuf>,
    pub tree_root: Option<PathBuf>,
    pub sidebar_open: bool,
    pub scroll: f32,
    pub zoom: f32,
    pub inline_draft: Option<crate::inline_session::Reference>,
}
impl Default for State {
    fn default() -> Self {
        Self {
            x: 160,
            y: 100,
            width: 460,
            height: 700,
            pinned: true,
            light: false,
            selected: None,
            recent_notes: Vec::new(),
            notes_dir: None,
            tree_root: None,
            sidebar_open: true,
            scroll: 0.0,
            zoom: 1.0,
            inline_draft: None,
        }
    }
}
impl State {
    #[cfg(any(windows, target_os = "macos", test))]
    pub(crate) fn remember_note(&mut self, path: &Path) {
        if let Some(i) = self.recent_notes.iter().position(|note| note == path) {
            self.recent_notes[..=i].rotate_right(1);
        } else {
            self.recent_notes.truncate(MAX_RECENT_NOTES - 1);
            self.recent_notes.insert(0, path.to_owned());
        }
    }

    pub fn load(path: &Path) -> Self {
        Self::load_checked(path).unwrap_or_default()
    }
    pub fn load_checked(path: &Path) -> io::Result<Self> {
        use std::io::Read;
        let mut bytes = Vec::new();
        fs::File::open(path)?
            .take(MAX_STATE_BYTES as u64 + 1)
            .read_to_end(&mut bytes)?;
        if bytes.len() > MAX_STATE_BYTES {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "State exceeds 64 KiB; recovery data retained",
            ));
        }
        let mut state: Self = serde_json::from_slice(&bytes)
            .map_err(|error| io::Error::new(io::ErrorKind::InvalidData, error))?;
        state.recent_notes.truncate(MAX_RECENT_NOTES);
        let mut i = 1;
        while i < state.recent_notes.len() {
            if state.recent_notes[..i].contains(&state.recent_notes[i]) {
                state.recent_notes.remove(i);
            } else {
                i += 1;
            }
        }
        state.width = state.width.clamp(340, 1600);
        state.height = state.height.clamp(420, 1600);
        state.x = state.x.clamp(-32000, 32000);
        state.y = state.y.clamp(-32000, 32000);
        state.zoom = crate::layout::reading_zoom(state.zoom);
        state.scroll = if state.scroll.is_finite() {
            state.scroll.max(0.0)
        } else {
            0.0
        };
        Ok(state)
    }
    pub fn save(&self, path: &Path) -> io::Result<()> {
        use std::io::Write;
        match Self::load_checked(path) {
            Ok(_) => {}
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => {
                return Err(io::Error::new(
                    error.kind(),
                    format!("Existing state needs review; not overwritten: {error}"),
                ));
            }
        }
        let mut bytes = Vec::new();
        let result = serde_json::to_writer_pretty(&mut bytes, self);
        if !self.recent_notes.is_empty() && (result.is_err() || bytes.len() > MAX_STATE_BYTES) {
            // History is optional. It must never prevent persisting a recovery association.
            let mut checkpoint = self.clone();
            checkpoint.recent_notes.clear();
            bytes.clear();
            serde_json::to_writer_pretty(&mut bytes, &checkpoint)?;
        } else {
            result?;
        }
        if bytes.len() > MAX_STATE_BYTES {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "State exceeds 64 KiB",
            ));
        }
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent)?;
        }
        let temporary = path.with_extension("json.tmp");
        let mut file = fs::OpenOptions::new()
            .create_new(true)
            .write(true)
            .open(&temporary)?;
        let result = (|| {
            file.write_all(&bytes)?;
            file.sync_all()?;
            drop(file);
            fs::rename(&temporary, path)
        })();
        if result.is_err() {
            let _ = fs::remove_file(&temporary);
        }
        result
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn test_root(name: &str) -> PathBuf {
        let time = std::time::SystemTime::now()
            .duration_since(SystemTime::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join(format!(
            "target/v1-m2-main/state-tests/{name}-{}-{time:x}",
            std::process::id()
        ));
        fs::create_dir_all(&root).unwrap();
        root
    }
    #[test]
    fn malformed_state_is_safe() {
        let state: State = serde_json::from_str("{}").unwrap();
        assert_eq!(state.width, 460);
        assert!(state.pinned);
        assert_eq!(state.scroll, 0.0);
        assert_eq!(state.zoom, 1.0);
        assert!(state.sidebar_open);
        assert!(state.tree_root.is_none());
        assert!(state.recent_notes.is_empty());
    }
    #[test]
    fn recent_notes_promote_without_duplicates_and_evict_the_oldest() {
        let root = test_root("recent");
        let mut state = State::default();
        for i in 0..=MAX_RECENT_NOTES {
            state.remember_note(&root.join(format!("회의록{i}.md")));
        }
        let first = root.join("회의록1.md");
        state.remember_note(&first);
        state.remember_note(&first);
        assert_eq!(state.recent_notes.len(), MAX_RECENT_NOTES);
        assert_eq!(state.recent_notes[0], first);
        assert_eq!(
            state.recent_notes[1],
            root.join(format!("회의록{MAX_RECENT_NOTES}.md"))
        );
        assert!(!state.recent_notes.contains(&root.join("회의록0.md")));
        let file = root.join("state.json");
        state.save(&file).unwrap();
        assert_eq!(
            State::load_checked(&file).unwrap().recent_notes,
            state.recent_notes
        );
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn oversized_recent_history_never_blocks_a_valid_recovery_checkpoint() {
        let root = test_root("recent-size");
        let file = root.join("state.json");
        let original = root.join("원본.md");
        let mut state = State {
            inline_draft: Some(crate::inline_session::Reference {
                original: original.clone(),
                directory: root.join("draft"),
            }),
            ..State::default()
        };
        let large = PathBuf::from("한".repeat(MAX_STATE_BYTES / 3 + 1));
        state.remember_note(&large);
        state.save(&file).unwrap();
        let restored = State::load_checked(&file).unwrap();
        assert_eq!(restored.inline_draft.unwrap().original, original);
        assert!(restored.recent_notes.is_empty());
        state.selected = Some(large);
        assert!(state.save(&file).is_err());
        assert!(State::load_checked(&file).unwrap().selected.is_none());
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn reading_position_round_trips_without_changing_old_state_defaults() {
        let root = std::env::temp_dir().join(format!("rusty-reading-state-{}", std::process::id()));
        let path = root.join("state.json");
        let state = State {
            scroll: 420.0,
            zoom: 1.4,
            selected: Some(PathBuf::from("view.md")),
            tree_root: Some(PathBuf::from("workspace")),
            sidebar_open: false,
            ..Default::default()
        };
        state.save(&path).unwrap();
        let loaded = State::load(&path);
        assert_eq!(loaded.scroll, 420.0);
        assert_eq!(loaded.zoom, 1.4);
        assert_eq!(loaded.selected, state.selected);
        assert_eq!(loaded.tree_root, state.tree_root);
        assert!(!loaded.sidebar_open);
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn malformed_or_oversized_state_is_not_overwritten() {
        let root = test_root("malformed");
        let path = root.join("state.json");
        for bytes in [
            b"{broken".to_vec(),
            br#"{"inline_draft":{"original":17}}"#.to_vec(),
            vec![b' '; 64 * 1024 + 1],
        ] {
            fs::write(&path, &bytes).unwrap();
            assert!(State::load_checked(&path).is_err());
            assert!(State::default().save(&path).is_err());
            assert_eq!(fs::read(&path).unwrap(), bytes);
            assert!(!path.with_extension("json.tmp").exists());
        }
    }
    #[test]
    fn unknown_state_temporary_is_retained_without_changing_active_state() {
        let root = test_root("temporary");
        let path = root.join("state.json");
        State::default().save(&path).unwrap();
        let before = fs::read(&path).unwrap();
        let temporary = path.with_extension("json.tmp");
        fs::write(&temporary, "unknown recovery pointer").unwrap();
        let state = State {
            scroll: 100.0,
            ..State::default()
        };
        assert!(state.save(&path).is_err());
        assert_eq!(fs::read(&path).unwrap(), before);
        assert_eq!(
            fs::read_to_string(temporary).unwrap(),
            "unknown recovery pointer"
        );
    }
    #[test]
    fn inline_association_round_trips_and_old_state_defaults_are_compatible() {
        let root = test_root("association");
        let path = root.join("state.json");
        fs::write(&path, "{}").unwrap();
        assert!(State::load_checked(&path).unwrap().inline_draft.is_none());
        let reference = crate::inline_session::Reference {
            original: root.join("note.md"),
            directory: root.join("inline-drafts/draft-test"),
        };
        let state = State {
            inline_draft: Some(reference.clone()),
            ..State::default()
        };
        state.save(&path).unwrap();
        let restored = State::load_checked(&path).unwrap().inline_draft.unwrap();
        assert_eq!(restored.original, reference.original);
        assert_eq!(restored.directory, reference.directory);
    }
}

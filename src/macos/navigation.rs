use super::*;

impl Model {
    fn tree_view(&self) -> Value {
        let entries: Vec<_> = self
            .tree
            .entries
            .iter()
            .map(|entry| {
                json!({"path":entry.path,
            "directory":entry.directory,"expanded":entry.expanded,"depth":entry.depth})
            })
            .collect();
        json!({"root":self.tree.root,"entries":entries})
    }

    pub(super) fn refresh_tree(&mut self) -> io::Result<Value> {
        match self.tree.refresh() {
            Ok(_) => {}
            // A new default workspace isn't created until the user actually creates a note.
            Err(error)
                if error.kind() == io::ErrorKind::NotFound && !self.tree.root.try_exists()? =>
            {
                self.tree.entries.clear();
            }
            Err(error) => return Err(error),
        }
        Ok(self.tree_view())
    }

    pub(super) fn workspace(&mut self, path: &Path) -> io::Result<Value> {
        let mut tree = FileTree::new(fs::canonicalize(path)?);
        tree.refresh()?;
        let mut next = self.state.clone();
        next.tree_root = Some(tree.root.clone());
        self.persist(next)?;
        self.tree = tree;
        Ok(self.tree_view())
    }

    pub(super) fn toggle_folder(&mut self, path: &Path) -> io::Result<Value> {
        let index = self
            .tree
            .entries
            .iter()
            .position(|e| e.directory && e.path == path)
            .ok_or_else(|| io::Error::other("Folder is no longer visible in this workspace"))?;
        if !fs::symlink_metadata(path)?.is_dir() {
            return Err(io::Error::other("Folder is no longer available"));
        }
        self.tree.toggle(index)?;
        Ok(self.tree_view())
    }

    pub(super) fn quick_matches(&self, query: &str) -> io::Result<Value> {
        let catalog = self
            .catalog
            .as_ref()
            .ok_or_else(|| io::Error::other("Quick Open is closed"))?;
        let matches: Vec<_> = catalog
            .matches(query)
            .into_iter()
            .map(|index| json!({"path":catalog.path(index),"label":catalog.label(index)}))
            .collect();
        Ok(json!({"matches":matches,"incomplete":catalog.incomplete}))
    }

    pub(super) fn rename(&mut self, path: &Path, name: &str) -> io::Result<Value> {
        self.writable()?;
        self.projected()?;
        if self.dirty() || self.missing_original() {
            return Err(io::Error::other("Save the current note before renaming it"));
        }
        let selected = self
            .state
            .selected
            .as_ref()
            .ok_or_else(|| io::Error::other("No note is open"))?;
        let path = fs::canonicalize(path)?;
        if &path != selected || !fs::symlink_metadata(&path)?.is_file() {
            return Err(io::Error::other(
                "Only the currently open note can be renamed",
            ));
        }
        let _lock = edit::SaveLock::acquire(&path)?;
        if edit::read_note(&path)? != self.text() {
            return Err(io::Error::other(
                "File changed outside Rusty Note; reload before renaming",
            ));
        }
        let destination = crate::notes::rename(&path, name)?;
        if destination == path {
            return Ok(self.view());
        }
        // The file has moved. Keep the window attached to its actual name even if the
        // preference store is unavailable. Never move it back over a newly created file.
        if let Some(draft) = self.draft.take() {
            self.original.clear();
            self.original.push_str(draft.text());
        }
        self.editing = None;
        self.unpublished = false;
        self.state.inline_draft = None;
        self.state.recent_notes.retain(|p| p != &path);
        self.state.remember_note(&destination);
        self.state.selected = Some(destination.clone());
        self.reveal(&destination);
        let mut view = self.view();
        if let Err(error) = self.state.save(&self.state_file) {
            view["warning"] = json!(format!(
                "Note renamed; window state could not be saved: {error}"
            ));
        }
        Ok(view)
    }

    pub(super) fn reveal(&mut self, path: &Path) {
        // Scanning the sidebar is best-effort: an oversized or unavailable directory
        // must not make a valid note unreadable. `tree` reports scan errors separately.
        let _ = self.tree.reveal(path);
    }
}

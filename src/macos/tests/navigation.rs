use super::*;

#[test]
fn selection_reveals_once_and_quick_open_filters_one_snapshot() {
    let (mut m, first) = setup(false);
    let root = first.parent().unwrap();
    let workspace = root.join("workspace");
    let folder = workspace.join("plans");
    fs::create_dir_all(&folder).unwrap();
    let note = folder.join("회의록.md");
    fs::write(&note, "# Meeting").unwrap();
    let initial = request(&mut m, json!({"cmd":"workspace","path":workspace})).unwrap();
    assert_eq!(initial["entries"].as_array().unwrap().len(), 1);
    assert_eq!(m.state.selected, Some(first.clone()));
    m.open(&note).unwrap();
    let t = m.command(Command::Tree).unwrap();
    assert_eq!(t["root"], json!(workspace));
    assert_eq!(t["entries"][0]["expanded"], true);
    assert_eq!(t["entries"][1]["depth"], 1);
    assert_eq!(m.state.recent_notes, [note.clone(), first.clone()]);
    let toggled = request(&mut m, json!({"cmd":"toggle_folder","path":folder})).unwrap();
    assert_eq!(toggled["entries"].as_array().unwrap().len(), 1);
    m.open(&note).unwrap(); // Reload isn't navigation.
    assert_eq!(
        m.command(Command::Tree).unwrap()["entries"],
        toggled["entries"]
    );

    let start = m.command(Command::QuickStart).unwrap();
    assert_eq!(start["matches"][0]["path"], json!(note));
    assert_eq!(start["matches"][0]["label"], "plans/회의록.md");
    assert_eq!(start["incomplete"], false);
    let later = workspace.join("Later.md");
    fs::write(&later, "new after opening").unwrap();
    let filter =
        |m: &mut Model, query: &str| request(m, json!({"cmd":"quick_filter","query":query}));
    assert_eq!(
        filter(&mut m, "ㅎㅇㄹ").unwrap()["matches"][0]["path"],
        json!(note)
    );
    assert_eq!(filter(&mut m, "later").unwrap()["matches"], json!([]));
    m.command(Command::QuickEnd).unwrap();
    assert!(filter(&mut m, "").is_err());
    m.command(Command::QuickStart).unwrap();
    assert_eq!(
        filter(&mut m, "later").unwrap()["matches"][0]["path"],
        json!(later)
    );
    m.open(&first).unwrap();
    assert_eq!(m.tree.root, root);
    assert_eq!(m.state.recent_notes, [first.clone(), note]);
}

#[test]
fn workspace_visibility_persist_without_retargeting_dirty_note_and_new_uses_empty_workspace() {
    let (mut m, note) = setup(false);
    let root = note.parent().unwrap();
    let workspace = root.join("library");
    fs::create_dir(&workspace).unwrap();
    m.command(Command::Begin { block: None }).unwrap();
    request(&mut m, json!({"cmd":"update","text":"working"})).unwrap();
    let draft = m.state.inline_draft.as_ref().unwrap().directory.clone();
    m.workspace(&workspace).unwrap();
    assert_eq!(
        m.command(Command::Sidebar { open: false }).unwrap()["sidebarOpen"],
        false
    );
    assert!(m.workspace(&note).is_err());
    let state_file = m.state_file.clone();
    let restart = |notes_dir| {
        Model::new(Options {
            state_file: Some(state_file.clone()),
            notes_dir,
            ..Default::default()
        })
        .unwrap()
    };
    let restored = restart(None);
    assert_eq!(restored.tree.root, workspace);
    assert_eq!(restored.config()["sidebarOpen"], false);
    assert!(restored.dirty());
    assert_eq!(restored.state.selected.as_ref(), Some(&note));
    assert_eq!(restored.draft.as_ref().unwrap().directory(), draft);
    let explicit = root.join("not-created-yet");
    assert_eq!(restart(Some(explicit.clone())).tree.root, explicit);
    let mut blank = Model::new(Options {
        notes_dir: Some(explicit.clone()),
        state_file: Some(root.join("blank.json")),
        ..Default::default()
    })
    .unwrap();
    assert_eq!(blank.command(Command::Tree).unwrap()["entries"], json!([]));
    assert!(!explicit.exists());
    let view = blank.command(Command::New).unwrap();
    assert_eq!(view["path"], json!(explicit.join("Note-001.md")));
    assert!(explicit.join("Note-001.md").is_file());
}

#[test]
fn rename_requires_current_clean_source_and_keeps_collisions_and_drafts_intact() {
    let (mut m, path) = setup(false);
    let other = path.with_file_name("taken.md");
    fs::write(&other, "never replace").unwrap();
    assert!(m.rename(&other, "wrong").is_err());
    assert!(m.rename(&path, "../escape").is_err());
    assert!(m.rename(&path, "taken").is_err());
    assert_eq!(fs::read_to_string(&other).unwrap(), "never replace");
    let before = fs::read(&path).unwrap();
    fs::write(&path, "changed outside the app").unwrap();
    assert!(m.rename(&path, "later").is_err());
    fs::write(&path, before).unwrap();
    m.command(Command::Begin { block: None }).unwrap();
    request(&mut m, json!({"cmd":"update","text":"edited"})).unwrap();
    assert!(m.rename(&path, "later").is_err());
    let saved = m.text().to_owned();
    m.command(Command::Save).unwrap();
    let to = path.with_file_name("renamed.md");
    assert_eq!(m.rename(&path, "renamed").unwrap()["path"], json!(to));
    assert_eq!(m.text(), saved);
    assert_eq!(fs::read_to_string(&to).unwrap(), saved);
    assert!(!path.exists());
    assert!(m.rename(&path, "stale").is_err());
    let state = State::load_checked(&m.state_file).unwrap();
    assert_eq!(state.selected.as_ref(), Some(&to));
    assert_eq!(state.recent_notes, [to]);
    assert!(state.inline_draft.is_none());
}

#[test]
fn renamed_note_remains_attached_on_preference_write_failure() {
    let (mut m, old) = setup(false);
    let to = old.with_file_name("moved.md");
    fs::write(m.state_file.with_extension("json.tmp"), "another writer").unwrap();
    let view = m.rename(&old, "moved").unwrap();
    assert!(view["warning"].is_string());
    assert_eq!(view["path"], json!(to));
    assert_eq!(m.text(), fs::read_to_string(to).unwrap());
    assert!(!old.exists());
}

#[test]
fn dispatch_and_render_share_the_link_policy() {
    let (mut m, _) = setup(true);
    for (url, allowed) in [
        ("https://example.org/", true),
        ("MAILTO:hi@example.org", true),
        ("file:///tmp/document", false),
        ("rustynote-task:1", false),
        ("https://a\nb", false),
    ] {
        assert_eq!(
            request(&mut m, json!({"cmd":"safe_link","url":url})).unwrap()["allowed"],
            allowed
        );
    }
}

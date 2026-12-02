use super::*;

fn raw(m: &mut Model, body: &str) {
    request(m, json!({"cmd":"begin","block":null})).unwrap();
    request(m, json!({"cmd":"update","text":body})).unwrap();
}

#[test]
fn missing_original_stays_editable_and_associated_after_copy_and_graceful_close() {
    let (mut m, path) = setup(false);
    raw(&mut m, "회복\r\n");
    fs::remove_file(&path).unwrap();
    let state_file = m.state_file.clone();
    drop(m);
    let reopen = || {
        Model::new(Options {
            state_file: Some(state_file.clone()),
            ..Default::default()
        })
        .unwrap()
    };
    let mut m = reopen();
    assert_eq!(m.view()["missingOriginal"], true);
    raw(&mut m, "복구 초안\r\n");
    let expected = m.text().to_owned();
    assert!(m.command(Command::Save).is_err());
    assert!(m.rename(&path, "no").is_err());
    assert!(!path.exists());
    let dir = m.draft.as_ref().unwrap().directory().to_owned();
    let copy = path.with_file_name("new.md");
    let export = |m: &mut Model, path: &Path| request(m, json!({"cmd":"export_copy","path":path}));
    for invalid in [
        path.clone(),
        path.with_file_name("한글 NOTE.MD"),
        dir.join("copy.md"),
        dir.parent().unwrap().join("copy.md"),
        path.with_extension("txt"),
    ] {
        assert!(export(&mut m, &invalid).is_err(), "{}", invalid.display());
        assert!(!invalid.exists());
    }
    let alias = path.with_file_name("alias");
    std::os::unix::fs::symlink(&dir, &alias).unwrap();
    assert!(export(&mut m, &alias.join("copy.md")).is_err());
    export(&mut m, &copy).unwrap();
    assert_eq!(fs::read_to_string(&copy).unwrap(), expected);
    fs::write(&copy, "keep the copy").unwrap();
    assert!(export(&mut m, &copy).is_err());
    assert_eq!(fs::read_to_string(&copy).unwrap(), "keep the copy");
    assert!(m.dirty());
    assert_eq!(m.state.selected.as_ref(), Some(&path));
    m.command(Command::Close {
        width: 491,
        height: 712,
    })
    .unwrap();
    let mut restored = reopen();
    assert_eq!(restored.text(), expected);
    assert_eq!(restored.view()["missingOriginal"], true);
    assert_eq!(restored.draft.as_ref().unwrap().directory(), dir);
    assert_eq!(restored.state.width, 491);
    fs::write(&path, "different file now occupies this name").unwrap();
    assert!(restored.command(Command::Save).is_err());
    assert_eq!(
        fs::read_to_string(path).unwrap(),
        "different file now occupies this name"
    );
}

#[test]
fn recovery_identity_wins_over_stored_selection_and_different_requested_file() {
    let (mut m, path) = setup(false);
    raw(&mut m, "recovery");
    let state_file = m.state_file.clone();
    let other = path.with_file_name("other.md");
    fs::write(&other, "untouched").unwrap();
    let mut state = m.state.clone();
    state.selected = Some(other.clone());
    state.save(&state_file).unwrap();
    fs::remove_file(&path).unwrap();
    let init = |file, mode| {
        Model::new(Options {
            state_file: Some(state_file.clone()),
            file,
            mode,
            ..Default::default()
        })
    };
    let restored = init(None, None).unwrap();
    assert!(restored.config()["initial"].is_null());
    let explicit = init(Some(other.clone()), None).unwrap();
    assert_eq!(explicit.view()["path"], json!(path));
    assert_eq!(explicit.config()["initial"], json!(other));
    assert_eq!(explicit.text(), m.text());
    assert_eq!(explicit.view()["missingOriginal"], true);
    assert!(init(None, Some("--read-only".into())).is_err());
    assert!(!path.exists());
    assert_eq!(fs::read_to_string(other).unwrap(), "untouched");
}

#[test]
fn invalid_active_and_pending_companions_do_not_publish_or_detach() {
    for kind in ["malformed", "active", "pending", "association"] {
        let (mut m, path) = setup(false);
        let draft = m.ensure_draft().unwrap();
        let input_path = draft.directory().join("inline-input.json");
        match kind {
            "malformed" => fs::write(&input_path, b"{broken").unwrap(),
            "active" | "pending" => {
                let range = Document::parse(draft.text()).blocks[0]
                    .paragraph_source
                    .clone()
                    .unwrap();
                draft.activate(range).unwrap();
                if kind == "pending" {
                    draft
                        .retain_input(vec![0xd800], 0..0, "unfinished".into())
                        .unwrap();
                }
                draft.checkpoint().unwrap();
            }
            _ => {
                let mut bad = m.state.clone();
                bad.inline_draft.as_mut().unwrap().original = path.with_file_name("wrong.md");
                bad.save(&m.state_file).unwrap();
            }
        }
        let before = fs::read(&m.state_file).unwrap();
        let companion = fs::read(&input_path).unwrap();
        fs::remove_file(&path).unwrap();
        assert!(
            Model::new(Options {
                state_file: Some(m.state_file.clone()),
                ..Default::default()
            })
            .is_err(),
            "{kind}"
        );
        assert_eq!(fs::read(&m.state_file).unwrap(), before);
        assert_eq!(fs::read(&input_path).unwrap(), companion);
        assert!(!path.exists());
    }
}

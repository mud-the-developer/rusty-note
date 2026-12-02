use super::*;
use std::sync::atomic::{AtomicU32, Ordering};

const FIXTURE: &str = include_str!("../../tests/fixtures/macos-sticky.md");
fn setup(reader: bool) -> (Model, PathBuf) {
    static NEXT: AtomicU32 = AtomicU32::new(0);
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join(format!(
        "target/macos-tests/{}-{}-{}",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::Relaxed),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    fs::create_dir_all(&root).unwrap();
    let root = fs::canonicalize(root).unwrap();
    let path = root.join("한글 note.md");
    fs::write(
        &path,
        format!(
            "\u{feff}{}",
            FIXTURE.replace("\r\n", "\n").replace('\n', "\r\n")
        ),
    )
    .unwrap();
    let mut model = Model::new(Options {
        mode: reader.then(|| "--read-only".into()),
        state_file: Some(root.join("state.json")),
        ..Default::default()
    })
    .unwrap();
    model.open(&path).unwrap();
    (model, path)
}

#[test]
fn preview_uses_utf16_and_only_permitted_links() {
    let source = "😀한**Bold** and [bad](file:///tmp/no) or [web](https://example.invalid)\n";
    let doc = Document::parse(source);
    let v = block_view(source, &doc.blocks[0], false);
    assert_eq!(v["editable"], false);
    let runs = v["runs"].as_array().unwrap();
    let bold = runs.iter().find(|r| r["bold"] == true).unwrap();
    assert_eq!(
        (bold["start"].as_u64(), bold["len"].as_u64()),
        (Some(3), Some(4))
    );
    assert_eq!(
        runs.iter()
            .filter_map(|r| r["link"].as_str())
            .collect::<Vec<_>>(),
        ["https://example.invalid"]
    );
}

#[test]
fn edit_recover_save_and_conflict_keep_exact_source() {
    let (mut m, path) = setup(false);
    let before = fs::read_to_string(&path).unwrap();
    let view = m.view();
    let block = view["blocks"]
        .as_array()
        .unwrap()
        .iter()
        .position(|v| v["task"] == false)
        .unwrap();
    let body = m.command(Command::Begin { block: Some(block) }).unwrap();
    assert_eq!(body["text"], "Review the launch checklist");
    let edited = "Save 새 계획 🦀";
    request(
        &mut m,
        json!({"cmd":"update","text":edited,"styles":[
        {"start":0,"len":5,"bold":false,"italic":false},
        {"start":5,"len":4,"bold":true,"italic":false},
        {"start":9,"len":3,"bold":false,"italic":false}]}),
    )
    .unwrap();
    m.command(Command::Task { block }).unwrap();
    m.command(Command::Undo { redo: false }).unwrap();
    m.command(Command::Undo { redo: true }).unwrap();
    let state = m.state_file.clone();
    drop(m);
    assert_eq!(fs::read_to_string(&path).unwrap(), before);
    let mut m = Model::new(Options {
        state_file: Some(state),
        ..Default::default()
    })
    .unwrap();
    assert!(m.dirty());
    let expected = before.replace("[ ] Review the launch checklist", "[x] Save **새 계획** 🦀");
    assert_eq!(m.text(), expected);
    m.command(Command::Save).unwrap();
    assert_eq!(fs::read_to_string(&path).unwrap(), expected);
    assert_eq!(
        fs::read_to_string(path.with_extension("md.bak")).unwrap(),
        before
    );
    let source = m.command(Command::Begin { block: None }).unwrap();
    assert!(!source["text"].as_str().unwrap().starts_with('\u{feff}'));
    m.command(Command::Update {
        text: "source edit".into(),
        styles: None,
    })
    .unwrap();
    fs::write(&path, "changed elsewhere").unwrap();
    assert!(m.command(Command::Save).is_err());
    assert!(m.dirty());
    assert_eq!(fs::read_to_string(&path).unwrap(), "changed elsewhere");
    assert!(m.open(&path.with_file_name("missing.md")).is_err());
    assert_eq!(m.text(), "\u{feff}source edit");
}

#[test]
fn reader_cannot_mutate_source_or_create_drafts() {
    let (mut m, path) = setup(true);
    let bytes = fs::read(&path).unwrap();
    for command in [
        Command::New,
        Command::Begin { block: None },
        Command::Task { block: 2 },
        Command::Update {
            text: "no".into(),
            styles: None,
        },
        Command::Rename {
            path: path.clone(),
            name: "no".into(),
        },
        Command::ExportCopy {
            path: path.with_file_name("copy.md"),
        },
        Command::Save,
    ] {
        assert!(m.command(command).is_err());
    }
    assert_eq!(fs::read(&path).unwrap(), bytes);
    assert!(!m.state_file.with_file_name("inline-drafts").exists());
    assert!(
        m.view()["blocks"]
            .as_array()
            .unwrap()
            .iter()
            .all(|b| b["task"].is_null() && b["editable"] == false)
    );
}

fn request(m: &mut Model, cmd: Value) -> io::Result<Value> {
    m.command(serde_json::from_value(cmd).unwrap())
}

mod navigation;
mod projection;
mod recovery;

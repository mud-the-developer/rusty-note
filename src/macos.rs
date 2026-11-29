//! AppKit owns the window and native text input; Rust alone reads/writes Markdown.
use crate::{
    document::{Block, Document, Kind},
    edit,
    inline_session::Note,
    layout::reading_zoom,
    store::{self, State},
    theme::Palette,
    viewer,
};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    env,
    ffi::{CStr, CString, c_char, c_void},
    fs, io,
    ops::Range,
    os::unix::fs::DirBuilderExt,
    path::{Path, PathBuf},
};

#[derive(Default)]
struct Options {
    file: Option<PathBuf>,
    notes_dir: Option<PathBuf>,
    state_file: Option<PathBuf>,
    smoke_output: Option<PathBuf>,
    mode: Option<String>,
    light: bool,
}
const USAGE: &str = "Rusty Note [--inline-edit | --editor | --read-only] [--light] [--notes-dir DIR] [--state-file PATH] [NOTE.md]";
impl Options {
    fn parse(mut args: impl Iterator<Item = String>) -> io::Result<Self> {
        let mut o = Self::default();
        while let Some(arg) = args.next() {
            match arg.as_str() {
                "--state-file" | "--notes-dir" | "--smoke-output" => {
                    let path = args
                        .next()
                        .ok_or_else(|| io::Error::other(format!("{arg} needs a path")))?;
                    let dest = match arg.as_str() {
                        "--state-file" => &mut o.state_file,
                        "--smoke-output" => &mut o.smoke_output,
                        _ => &mut o.notes_dir,
                    };
                    *dest = Some(std::path::absolute(path)?);
                }
                "--editor" | "--inline-edit" | "--read-only" => {
                    if o.mode.as_ref().is_some_and(|mode| mode != &arg) {
                        return Err(io::Error::other("Choose one editor/view mode"));
                    }
                    o.mode = Some(arg);
                }
                "--light" => o.light = true,
                "--reduced-motion" => {} // No custom animations on macOS.
                _ if arg.starts_with("-psn_") => {} // Older Launch Services launches.
                _ if !arg.starts_with('-') && o.file.is_none() => {
                    o.file = Some(std::path::absolute(arg)?)
                }
                _ => {
                    return Err(io::Error::other(format!(
                        "Unexpected argument: {arg}\n{USAGE}"
                    )));
                }
            }
        }
        if let Some(p) = &o.smoke_output
            && (p.extension().is_none_or(|e| e != "png")
                || o.mode.as_deref() != Some("--read-only")
                || o.file.is_none()
                || o.state_file.is_none())
        {
            return Err(io::Error::other(
                "--smoke-output needs a new .png path, --read-only, --state-file and an explicit note",
            ));
        }
        Ok(o)
    }
}

fn block_view(b: &Block, reader: bool) -> Value {
    let (kind, level) = match b.kind {
        Kind::Heading(n) => ("heading", n),
        Kind::Paragraph => ("paragraph", 0),
        Kind::List => ("list", 0),
        Kind::Quote => ("quote", 0),
        Kind::Code | Kind::Diagram => ("code", 0),
        Kind::Table => ("table", 0),
        Kind::Rule => ("rule", 0),
        Kind::Image => ("image", 0),
    };
    // Runs are sorted UTF-8 ranges; walk once, rather than counting each prefix again.
    let (mut byte, mut unit) = (0, 0);
    let runs: Vec<_> = b.runs.iter().map(|r| {
        let start = unit + b.text[byte..r.start].encode_utf16().count();
        let len = b.text[r.start..r.end].encode_utf16().count();
        (byte, unit) = (r.end, start + len);
        let s = &r.style;
        json!({"start":start,"len":len,"bold":s.bold,"italic":s.italic,"code":s.code,"strike":s.strike,
            "link":s.link.as_deref().filter(|s| viewer::safe_link(s))})
    }).collect();
    let rows = b.table.as_ref().map(|t| {
        t.rows
            .iter()
            .map(|row| row.iter().map(|c| c.text.as_str()).collect::<Vec<_>>())
            .collect::<Vec<_>>()
    });
    json!({"kind":kind, "level":level, "indent":b.indent, "text":b.image.as_ref().map_or(&b.text, |i| &i.alt),
        "runs":runs, "task":b.task.as_ref().filter(|_| !reader).map(|t| t.checked), "rows":rows,"image":b.image.as_ref().map(|i| &i.source)})
}

struct Model {
    state_file: PathBuf,
    state: State,
    options: Options,
    initial: Option<PathBuf>,
    original: String,
    draft: Option<Note>,
    editing: Option<Range<usize>>,
    unpublished: bool,
}
impl Model {
    fn new(options: Options) -> io::Result<Self> {
        let reader = options.mode.as_deref() == Some("--read-only");
        let state_file = match &options.state_file {
            Some(file) => file.clone(),
            None => PathBuf::from(
                env::var_os("HOME").ok_or_else(|| io::Error::other("Missing home directory"))?,
            )
            .join("Library/Application Support/Rusty Note")
            .join(if reader {
                "reader-state.json"
            } else {
                "macos-state.json"
            }),
        };
        let mut state = match State::load_checked(&state_file) {
            Ok(state) => state,
            Err(e) if e.kind() == io::ErrorKind::NotFound => State::default(),
            Err(e) => {
                return Err(io::Error::other(format!(
                    "Cannot read {}; state retained: {e}",
                    state_file.display()
                )));
            }
        };
        state.light |= options.light;
        let initial = options.file.clone().or_else(|| state.selected.take());
        state.selected = None;
        let mut draft = None;
        if let Some(r) = &state.inline_draft {
            if reader {
                return Err(io::Error::other(
                    "This state contains an editable draft; use a separate read-only state file",
                ));
            }
            let note = Note::reopen(&r.original, &state_file, r)?;
            if note.pending() || note.active.is_some() {
                return Err(io::Error::other(format!(
                    "Pending input needs review in {}; recovery was not changed",
                    note.directory().display()
                )));
            }
            state.selected = Some(r.original.clone());
            draft = Some(note);
        }
        Ok(Self {
            state_file,
            state,
            options,
            initial,
            original: String::new(),
            draft,
            editing: None,
            unpublished: false,
        })
    }
    fn reader(&self) -> bool {
        self.options.mode.as_deref() == Some("--read-only")
    }
    fn writable(&self) -> io::Result<()> {
        if self.reader() {
            Err(io::Error::other("This window is read-only"))
        } else {
            Ok(())
        }
    }
    fn text(&self) -> &str {
        self.draft.as_ref().map_or(&self.original, Note::text)
    }
    fn dirty(&self) -> bool {
        self.draft.as_ref().is_some_and(Note::dirty)
    }
    fn persist(&mut self, next: State) -> io::Result<()> {
        next.save(&self.state_file)?;
        self.state = next;
        Ok(())
    }
    fn open(&mut self, path: &Path) -> io::Result<()> {
        // Read the candidate first. A failed open must not drop the active draft.
        let (note, source) = viewer::open(path)?;
        let mut next = self.state.clone();
        next.selected = Some(note.path);
        next.inline_draft = None;
        self.persist(next)?;
        self.original = source;
        self.draft = None;
        self.editing = None;
        self.unpublished = false;
        Ok(())
    }
    fn ensure_draft(&mut self) -> io::Result<&mut Note> {
        self.writable()?;
        if self.draft.is_none() {
            let path = self
                .state
                .selected
                .as_deref()
                .ok_or_else(|| io::Error::other("Open or create a note first"))?;
            fs::DirBuilder::new()
                .recursive(true)
                .mode(0o700)
                .create(crate::inline_session::recovery_root(&self.state_file)?)?;
            let note = Note::create(path, &self.state_file, &self.original)?;
            let mut next = self.state.clone();
            next.inline_draft = Some(note.reference());
            self.persist(next)?;
            self.draft = Some(note);
        }
        Ok(self.draft.as_mut().unwrap())
    }
    fn checkpoint(&mut self) -> io::Result<()> {
        if self.unpublished {
            self.draft.as_mut().unwrap().checkpoint()?;
            self.unpublished = false;
        }
        Ok(())
    }
    fn checkpoint_view(&mut self) -> Value {
        let mut view = self.view();
        if let Err(error) = self.checkpoint() {
            view["warning"] = json!(format!("Draft not checkpointed: {error}"));
        }
        view
    }
    fn view(&self) -> Value {
        let blocks: Vec<_> = Document::parse(self.text())
            .blocks
            .iter()
            .map(|b| block_view(b, self.reader()))
            .collect();
        json!({"path":self.state.selected, "dirty":self.dirty(), "blocks":blocks})
    }
    fn config(&self) -> Value {
        let s = &self.state;
        let p = Palette::new(s.light);
        json!({"initial":self.initial, "capture":self.options.smoke_output, "reader":self.reader(), "sourceMode": self.options.mode.as_deref()==Some("--editor"),
            "light":s.light,"pinned":s.pinned,"zoom":s.zoom,"width":s.width,"height":s.height,
            "palette":{"background":p.background,"panel":p.panel,"card":p.card,"ink":p.ink,"muted":p.muted,
                "accent":p.accent,"line":p.line,"error":p.error}})
    }
    fn command(&mut self, command: Command) -> io::Result<Value> {
        match command {
            Command::Config => Ok(self.config()),
            Command::View => Ok(self.view()),
            Command::Open { path } => {
                self.open(&path)?;
                Ok(self.view())
            }
            Command::New => {
                self.writable()?;
                let dir = self
                    .options
                    .notes_dir
                    .clone()
                    .or_else(|| self.state.selected.as_ref()?.parent().map(Path::to_owned))
                    .unwrap_or_else(store::default_notes_dir);
                self.open(&edit::create_note(&dir)?)?;
                Ok(self.view())
            }
            Command::Begin { block } => {
                self.writable()?;
                if self.state.selected.is_none() {
                    return Err(io::Error::other("Open or create a note first"));
                }
                let range = match block {
                    Some(i) => Document::parse(self.text())
                        .blocks
                        .get(i)
                        .and_then(|b| b.paragraph_source.clone())
                        .ok_or_else(|| io::Error::other("Use Edit Source for this block"))?,
                    None => {
                        self.text().len() - self.text().trim_start_matches('\u{feff}').len()
                            ..self.text().len()
                    }
                };
                let body = self
                    .text()
                    .get(range.clone())
                    .ok_or_else(|| io::Error::other("Use Edit Source for this block"))?;
                let reply = json!({"text": body, "newline": if self.text().contains("\r\n") {"\r\n"} else {"\n"}});
                self.editing = Some(range);
                Ok(reply)
            }
            Command::Update { text } => {
                let range = self
                    .editing
                    .clone()
                    .ok_or_else(|| io::Error::other("No active edit"))?;
                if self.text().get(range.clone()) != Some(text.as_str()) {
                    self.ensure_draft()?.apply_edit(range.clone(), &text)?;
                    self.editing = Some(range.start..range.start + text.len());
                    self.unpublished = true;
                }
                self.checkpoint()?;
                Ok(json!({"dirty":self.dirty()}))
            }
            Command::Task { block } => {
                self.writable()?;
                let task = Document::parse(self.text())
                    .blocks
                    .get(block)
                    .and_then(|b| b.task.clone())
                    .ok_or_else(|| io::Error::other("Not a task"))?;
                self.ensure_draft()?
                    .apply_edit(task.marker, if task.checked { " " } else { "x" })?;
                self.editing = None;
                self.unpublished = true;
                Ok(self.checkpoint_view())
            }
            Command::Undo { redo } => {
                self.writable()?;
                if let Some(draft) = &mut self.draft
                    && draft.undo(redo)?
                {
                    self.unpublished = true;
                }
                self.editing = None;
                Ok(self.checkpoint_view())
            }
            Command::Save => {
                self.writable()?;
                let warning = if let Some(note) = &mut self.draft {
                    note.save_original()?
                        .recovery_error
                        .map(|e| format!("Original saved; recovery checkpoint failed: {e}"))
                } else {
                    None
                };
                self.unpublished = warning.is_some();
                Ok(json!({"warning":warning}))
            }
            Command::Preferences {
                light,
                pinned,
                zoom,
            } => {
                let mut next = self.state.clone();
                next.light = light;
                next.pinned = pinned;
                next.zoom = reading_zoom(zoom);
                self.persist(next)?;
                Ok(self.config())
            }
            Command::Close { width, height } => {
                let mut next = self.state.clone();
                next.inline_draft = None;
                next.width = width;
                next.height = height;
                self.persist(next)?;
                Ok(json!({}))
            }
        }
    }
}

#[derive(Deserialize)]
#[serde(tag = "cmd", rename_all = "snake_case")]
enum Command {
    Config,
    View,
    Open {
        path: PathBuf,
    },
    New,
    Begin {
        block: Option<usize>,
    },
    Update {
        text: String,
    },
    Task {
        block: usize,
    },
    Undo {
        redo: bool,
    },
    Save,
    Preferences {
        light: bool,
        pinned: bool,
        zoom: f32,
    },
    Close {
        width: i32,
        height: i32,
    },
}

unsafe extern "C" {
    fn rn_app(model: *mut c_void);
    fn rn_fatal(message: *const c_char);
}
// AppKit sends synchronous, non-reentrant requests on the main thread while `model` lives.
// The request is NUL-terminated JSON; replies are owned by Rust until rn_free is called.
#[unsafe(no_mangle)]
unsafe extern "C" fn rn_command(model: *mut Model, request: *const c_char) -> *mut c_char {
    let input = unsafe { CStr::from_ptr(request) }.to_bytes();
    let result = serde_json::from_slice(input)
        .map_err(io::Error::other)
        .and_then(|cmd| unsafe { &mut *model }.command(cmd))
        .unwrap_or_else(|e| json!({"error":e.to_string()}));
    CString::new(result.to_string())
        .expect("JSON escapes NUL")
        .into_raw()
}
#[unsafe(no_mangle)]
unsafe extern "C" fn rn_free(reply: *mut c_char) {
    drop(unsafe { CString::from_raw(reply) });
}

pub fn run() -> io::Result<()> {
    if env::args().skip(1).any(|a| a == "--help" || a == "-h") {
        println!("{USAGE}");
        return Ok(());
    }
    let options = Options::parse(env::args().skip(1))?;
    let mut model = Model::new(options).inspect_err(|e| {
        if let Ok(message) = CString::new(e.to_string()) {
            unsafe { rn_fatal(message.as_ptr()) };
        }
    })?;
    unsafe { rn_app((&raw mut model).cast()) };
    Ok(())
}

#[cfg(test)]
mod tests;

use super::*;
use crate::inline_projection::{MAX_PARAGRAPH_UNITS, Projection, Style, Styled};

#[derive(Deserialize)]
pub(super) struct Span {
    start: usize,
    len: usize,
    bold: bool,
    italic: bool,
}

pub(super) struct Input {
    range: Range<usize>,
    block: Option<BlockInput>,
}

struct BlockInput {
    initial: Projection,
    current: Option<Projection>,
    prefix: String,
    newline: &'static str,
}

fn projection(source: &str, block: &Block) -> Option<Projection> {
    let body = source.get(block.paragraph_source.clone()?)?;
    let p = Projection::parse(body).ok()?;
    let displayed = block.text.strip_prefix(&block.edit_prefix)?;
    if !displayed
        .chars()
        .eq(p.text.chars().map(|c| if c == '\r' { '\n' } else { c }))
    {
        return None;
    }
    Some(p)
}

pub(super) fn editable(source: &str, block: &Block) -> bool {
    projection(source, block).is_some()
}

fn styles(p: &Projection) -> impl Iterator<Item = Styled> + '_ {
    p.runs
        .chunk_by(|a, b| a.style == b.style)
        .map(|runs| Styled {
            utf16: runs[0].utf16.start..runs[runs.len() - 1].utf16.end,
            style: runs[0].style,
        })
}

fn control_breaks<'a>(text: &'a str, from: char, to: &str) -> std::borrow::Cow<'a, str> {
    if text.contains(from) {
        text.replace(from, to).into()
    } else {
        text.into()
    }
}

impl Input {
    fn begin(source: &str, index: Option<usize>) -> io::Result<(Self, Value)> {
        let newline = if source.contains("\r\n") {
            "\r\n"
        } else {
            "\n"
        };
        let Some(index) = index else {
            let body = source.trim_start_matches('\u{feff}');
            return Ok((
                Self {
                    range: source.len() - body.len()..source.len(),
                    block: None,
                },
                json!({"text":body,"newline":newline}),
            ));
        };
        let doc = Document::parse(source);
        let unsupported = || io::Error::other("Use Edit Source for this block");
        let b = doc.blocks.get(index).ok_or_else(unsupported)?;
        let p = projection(source, b).ok_or_else(unsupported)?;
        let range = b.paragraph_source.clone().ok_or_else(unsupported)?;
        let prefix = if b.kind == Kind::List {
            let mut prefix = source[b.source_start..range.start].to_owned();
            if let Some(task) = b.task.as_ref().filter(|t| t.checked) {
                let marker = task.marker.start - b.source_start;
                prefix.replace_range(marker..marker + 1, " ");
            }
            prefix
        } else {
            String::new()
        };
        let spans: Vec<_> = styles(&p)
            .map(|r| {
                json!({"start":r.utf16.start,"len":r.utf16.len(),
            "bold":r.style.bold,"italic":r.style.italic})
            })
            .collect();
        let reply =
            json!({"text":control_breaks(&p.text, '\r', "\n"),"styles":spans,"newline":newline});
        Ok((
            Self {
                range,
                block: Some(BlockInput {
                    initial: p,
                    current: None,
                    prefix,
                    newline,
                }),
            },
            reply,
        ))
    }
}

// Merge equivalent neighbouring attributes (AppKit may split a run at a selection).
// Validate even redundant boundaries: they may not split a surrogate pair.
fn native_styles(text: &str, spans: Vec<Span>) -> io::Result<Vec<Styled>> {
    let invalid = || io::Error::other("Invalid UTF-16 style coverage");
    let mut chars = text.chars();
    let mut cursor = 0;
    let mut result: Vec<Styled> = Vec::with_capacity(spans.len().min(MAX_PARAGRAPH_UNITS));
    for span in spans {
        let end = span.start.checked_add(span.len).ok_or_else(invalid)?;
        if span.start != cursor || end <= cursor || end > MAX_PARAGRAPH_UNITS {
            return Err(invalid());
        }
        while cursor < end {
            cursor += chars.next().ok_or_else(invalid)?.len_utf16();
        }
        if cursor != end {
            return Err(invalid());
        }
        let style = Style {
            bold: span.bold,
            italic: span.italic,
        };
        if let Some(last) = result.last_mut().filter(|r| r.style == style) {
            last.utf16.end = end;
        } else {
            result.push(Styled {
                utf16: span.start..end,
                style,
            });
        }
    }
    if chars.next().is_some() {
        return Err(invalid());
    }
    Ok(result)
}

impl Model {
    pub(super) fn begin(&mut self, index: Option<usize>) -> io::Result<Value> {
        self.writable()?;
        self.projected()?;
        if self.state.selected.is_none() {
            return Err(io::Error::other("Open or create a note first"));
        }
        let (input, reply) = Input::begin(self.text(), index)?;
        self.editing = Some(input);
        Ok(reply)
    }

    pub(super) fn neighbor(&self, next: bool) -> io::Result<Value> {
        self.writable()?;
        self.projected()?;
        let input = self
            .editing
            .as_ref()
            .filter(|i| i.block.is_some())
            .ok_or_else(|| io::Error::other("No active block"))?;
        let doc = Document::parse(self.text());
        let eligible = |(_, b): &(usize, &Block)| {
            b.paragraph_source.as_ref().is_some_and(|r| {
                if next {
                    r.start >= input.range.end && r.start > input.range.start
                } else {
                    r.end <= input.range.start && r.start < input.range.start
                }
            }) && editable(self.text(), b)
        };
        let mut blocks = doc.blocks.iter().enumerate();
        let neighbor = if next {
            blocks.find(eligible)
        } else {
            blocks.rfind(eligible)
        };
        Ok(json!({"block":neighbor.map(|(index, _)| index)}))
    }

    pub(super) fn update(&mut self, text: String, spans: Option<Vec<Span>>) -> io::Result<()> {
        self.writable()?;
        let mut input = self
            .editing
            .take()
            .ok_or_else(|| io::Error::other("No active edit"))?;
        let result = input.apply(self, &text, spans);
        self.editing = Some(input);
        self.invalid_input = result.is_err();
        result?;
        self.checkpoint()
    }
}

impl Input {
    fn apply(&mut self, model: &mut Model, text: &str, spans: Option<Vec<Span>>) -> io::Result<()> {
        let range = self.range.clone();
        let mut changed_projection = None;
        let replacement: &str = match &self.block {
            Some(block) => {
                if text.len() > MAX_PARAGRAPH_UNITS * 4
                    || text.contains(['\r', '\0', '\u{fffc}', '\u{feff}'])
                {
                    return Err(io::Error::other("Unsupported or oversized block input"));
                }
                let spans = native_styles(
                    text,
                    spans.ok_or_else(|| io::Error::other("Missing block styles"))?,
                )?;
                let native = control_breaks(text, '\n', "\r");
                let matches =
                    |p: &Projection| p.text == native && styles(p).eq(spans.iter().cloned());
                let current = block.current.as_ref().unwrap_or(&block.initial);
                if model.text().get(range.clone()) != Some(current.source.as_str()) {
                    return Err(io::Error::other("Stale block coordinates"));
                }
                if matches(current) {
                    return Ok(());
                }
                if matches(&block.initial) {
                    &block.initial.source
                } else {
                    let p =
                        Projection::from_native_in(&native, &spans, block.newline, &block.prefix)
                            .map_err(io::Error::other)?;
                    if !matches(&p) {
                        return Err(io::Error::other(
                            "Markdown cannot represent those styles; input retained",
                        ));
                    }
                    &changed_projection.insert(p).source
                }
            }
            None if spans.is_none() => text,
            None => return Err(io::Error::other("Raw Markdown does not accept style spans")),
        };
        if model.text().get(range.clone()) != Some(replacement) {
            model
                .ensure_draft()?
                .apply_edit(range.clone(), replacement)?;
            self.range.end = range.start + replacement.len();
            if let Some(block) = &mut self.block {
                block.current = changed_projection;
            }
            model.unpublished = true;
        }
        Ok(())
    }
}

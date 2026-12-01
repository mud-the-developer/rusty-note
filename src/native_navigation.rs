use super::*;
use crate::inline_projection::Projection;
use std::ops::Range;

#[derive(Clone, Copy)]
pub(super) enum BlockMove {
    Visible,
    Previous,
    Next,
}

/// Use source-mapped blocks, not arrow-key or click emulation. Wrapped lines of one
/// paragraph are one destination; fences, tables and unprojectable text are skipped.
fn destination(
    scene: &Scene,
    text: &str,
    active: Option<&Range<usize>>,
    movement: BlockMove,
    top: f32,
    bottom: f32,
) -> Option<(Range<usize>, f32)> {
    let admissible = |range: &Range<usize>| {
        text.get(range.clone())
            .is_some_and(|body| Projection::parse(body).is_ok())
    };
    if !matches!(movement, BlockMove::Visible) {
        let active = active?;
        // paragraph_sources follows document order. Test admission only on the way
        // to the next candidate, not on every preceding block on each shortcut.
        let (origin, range) = match movement {
            BlockMove::Previous => {
                let end = scene
                    .paragraph_sources
                    .partition_point(|(_, r)| r.start < active.start);
                scene.paragraph_sources[..end]
                    .iter()
                    .rev()
                    .find(|(_, r)| admissible(r))?
            }
            BlockMove::Next => {
                let start = scene
                    .paragraph_sources
                    .partition_point(|(_, r)| r.start < active.end || r.start == active.start);
                scene.paragraph_sources[start..]
                    .iter()
                    .find(|(_, r)| admissible(r))?
            }
            BlockMove::Visible => unreachable!(),
        };
        let first = scene.lines.iter().find(|line| line.origin == *origin)?;
        return Some((range.clone(), first.y));
    }
    let mut last_origin = None;
    for line in &scene.lines {
        if line.y + line.height <= top || line.y >= bottom {
            continue;
        }
        if last_origin == Some(line.origin) {
            continue;
        }
        last_origin = Some(line.origin);
        let Ok(index) = scene
            .paragraph_sources
            .binary_search_by_key(&line.origin, |(id, _)| *id)
        else {
            continue;
        };
        let range = &scene.paragraph_sources[index].1;
        if admissible(range) {
            return Some((range.clone(), line.y));
        }
    }
    None
}

impl App {
    fn reveal_edit_line(&mut self, y: f32) {
        if y < self.scroll - 10.0 || y + 28.0 > self.scroll + self.height - 162.0 {
            self.scroll =
                crate::viewer::reload_scroll(y - 8.0, self.scene.height, self.height - 160.0);
        }
        self.position_inline();
        self.focus_inline_control();
        unsafe {
            let _ = InvalidateRect(Some(self.hwnd), None, false);
        }
    }
    pub(super) fn edit_block(&mut self, movement: BlockMove) {
        if !self.options.inline_edit || self.notes.is_empty() || self.input_composing() {
            return;
        }
        if !self.sync_inline() {
            return;
        }
        let active = self
            .inline
            .note
            .as_ref()
            .and_then(|n| n.active.as_ref())
            .map(|a| &a.source);
        if matches!(movement, BlockMove::Visible)
            && self.inline.control.is_some()
            && let Some(active) = active
        {
            if let Some((id, _)) = self
                .scene
                .paragraph_sources
                .iter()
                .find(|(_, r)| r.start == active.start)
                && let Some(line) = self.scene.lines.iter().find(|l| l.origin == *id)
            {
                self.reveal_edit_line(line.y);
            }
            return;
        }
        let Some(text) = self.viewer_source.as_deref() else {
            return;
        };
        if active.is_none() && !matches!(movement, BlockMove::Visible) {
            return;
        }
        let top = self.scroll - 10.0;
        let bottom = self.scroll + self.height - 162.0;
        let Some((range, y)) = destination(&self.scene, text, active, movement, top, bottom) else {
            if matches!(movement, BlockMove::Visible)
                && text
                    .trim_matches(['\u{feff}', '\r', '\n', '\t', ' '])
                    .is_empty()
            {
                self.start_empty_tail();
            }
            return;
        };
        match self.activate_inline_range(range, 0) {
            Ok(()) => self.reveal_edit_line(y),
            Err(error) => {
                self.error = Some(error.to_string());
                unsafe {
                    let _ = InvalidateRect(Some(self.hwnd), None, false);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn korean_keyboard_navigation_preserves_source_identity_at_both_widths() {
        let fixture = include_str!("../tests/fixtures/korean-edit.md");
        let original = format!(
            "\u{feff}~~보류~~\r\n\r\n{}",
            fixture.replace("\r\n", "\n").replace('\n', "\r\n")
        );
        let fonts = Fonts {
            factory: unsafe { DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED).unwrap() },
            formats: RefCell::new(HashMap::new()),
            measurements: Cell::new(0),
        };
        let mut scene = Scene::new(&Document::parse(&original), &fonts);
        let measured = fonts.measurements.get();
        for width in [168.0, 480.0] {
            scene.reflow(width);
            let (first, _) =
                destination(&scene, &original, None, BlockMove::Visible, 0.0, 400.0).unwrap();
            let raw = &original[first.clone()];
            assert!(raw.contains("__한글__") && raw.contains("한") && raw.contains('😀'));
            let (second, y) =
                destination(&scene, &original, Some(&first), BlockMove::Next, 0.0, 400.0).unwrap();
            assert!(original[second.clone()].contains("**원문**"));
            assert_eq!(
                destination(&scene, &original, None, BlockMove::Visible, y, y + 20.0)
                    .unwrap()
                    .0,
                second
            );
            assert_eq!(
                destination(
                    &scene,
                    &original,
                    Some(&second),
                    BlockMove::Previous,
                    y,
                    y + 20.0
                )
                .unwrap()
                .0,
                first
            );
            assert!(
                destination(
                    &scene,
                    &original,
                    Some(&first),
                    BlockMove::Previous,
                    0.0,
                    400.0
                )
                .is_none()
            );
            assert_eq!(fonts.measurements.get(), measured);
        }
    }
}

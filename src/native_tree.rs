use super::*;
use crate::file_tree::{FileTree, sidebar_width};
use windows::Win32::UI::Controls::{
    HTREEITEM, NMHDR, NMTREEVIEWW, TVE_COLLAPSE, TVE_EXPAND, TVE_TOGGLE, TVN_ITEMEXPANDEDA,
    TVN_ITEMEXPANDEDW, TVN_ITEMEXPANDINGA, TVN_ITEMEXPANDINGW,
};

#[path = "tree_control.rs"]
mod control;
pub(super) use control::TreeView;

const ROW_TOP: f32 = 128.0;
const ROW_HEIGHT: f32 = 28.0;

impl App {
    pub(super) fn install_tree(&mut self) -> Result<()> {
        self.tree_view = Some(TreeView::new(self.hwnd)?);
        self.layout_tree();
        let view = self.tree_view.as_mut().unwrap();
        view.sync(&self.tree, None)?;
        if let Some(note) = self.notes.get(self.selected) {
            view.select(&note.path);
            view.set_active(Some(&note.path));
            view.last_reveal = Some(note.path.clone());
        }
        Ok(())
    }

    pub(super) fn layout_tree(&mut self) {
        let Some(view) = &mut self.tree_view else {
            return;
        };
        let width = sidebar_width(self.width);
        // The empty message and error footer belong to the shell, never underneath the HWND.
        let top = ROW_TOP
            + if self.tree.entries.is_empty() && self.tree_problem.is_none() {
                56.0
            } else {
                0.0
            };
        let bottom = self.height
            - if self.tree_problem.is_some() {
                79.0
            } else {
                56.0
            };
        let px = |dip: f32| (dip * self.scale).round() as i32;
        let bounds = [
            px(23.0),
            px(top),
            px(15.0 + width - 8.0) - px(23.0),
            (px(bottom) - px(top)).max(0),
        ];
        view.layout(
            bounds,
            self.library && self.editor.is_none() && bounds[3] > 0,
            self.scale,
            self.state.light,
        );
        view.set_active(self.notes.get(self.selected).map(|n| n.path.as_path()));
    }

    pub(super) fn focus_tree(&self) {
        if let Some(view) = &self.tree_view {
            unsafe {
                if IsWindowVisible(view.hwnd).as_bool() {
                    let _ = SetFocus(Some(view.hwnd));
                }
            }
        }
    }

    fn focus_tree_document(&self) {
        unsafe {
            if let Some(editor) = &self.editor {
                let _ = SetFocus(Some(editor.hwnd));
            } else if let Some(paragraph) = &self.inline.control
                && IsWindowVisible(paragraph.hwnd).as_bool()
            {
                self.focus_inline_control();
            } else {
                let _ = SetFocus(Some(self.hwnd));
            }
        }
    }

    fn invalidate_tree_shell(&self) {
        if !self.hwnd.0.is_null() {
            unsafe {
                let _ = InvalidateRect(Some(self.hwnd), None, false);
            }
        }
    }

    fn sync_tree(&mut self, expanding: Option<HTREEITEM>) {
        if let Some(view) = &mut self.tree_view
            && let Err(error) = view.sync(&self.tree, expanding)
        {
            self.tree_problem = Some(error.to_string());
        }
        self.layout_tree();
    }

    pub(super) fn refresh_tree(&mut self) {
        let previous = self.tree_problem.take();
        let changed = match self.tree.refresh() {
            Ok(changed) => changed,
            Err(error) => {
                self.tree_problem = Some(error.to_string());
                false
            }
        };
        if changed
            || self
                .tree_view
                .as_ref()
                .is_some_and(|v| v.needs_sync(&self.tree))
        {
            self.sync_tree(None);
            self.invalidate_tree_shell();
        } else if previous != self.tree_problem {
            self.layout_tree();
            self.invalidate_tree_shell();
        }
    }

    pub(super) fn reveal_tree_note(&mut self) {
        let Some(note) = self.notes.get(self.selected) else {
            return;
        };
        if self.tree_view.as_ref().and_then(|v| v.last_reveal.as_ref()) == Some(&note.path) {
            // A reload of the open file is not navigation. Do not reopen a branch that the
            // user collapsed, or move the caret/viewport away from what they are browsing.
            return;
        }
        let path = note.path.clone();
        if !path.starts_with(&self.tree.root)
            && let Some(parent) = path.parent()
        {
            self.tree = FileTree::new(parent.to_owned());
        }
        if !self.tree.entries.iter().any(|e| e.path == path) {
            self.tree_problem = self.tree.reveal(&path).err().map(|e| e.to_string());
            self.sync_tree(None);
        }
        self.state.tree_root = Some(self.tree.root.clone());
        self.layout_tree();
        if let Some(view) = &mut self.tree_view {
            view.select(&path);
            view.last_reveal = Some(path);
        }
    }

    pub(super) fn toggle_tree(&mut self) {
        if !self.end_inline_paragraph() || !self.finish_edit() {
            return;
        }
        self.library = !self.library;
        self.state.sidebar_open = self.library;
        let had_focus = self
            .tree_view
            .as_ref()
            .is_some_and(|v| unsafe { GetFocus() == v.hwnd });
        if self.library {
            self.refresh_tree();
        }
        self.reflow();
        if self.library {
            self.focus_tree();
        } else if had_focus {
            self.focus_tree_document();
        }
        self.invalidate_tree_shell();
    }

    pub(super) fn choose_tree_folder(&mut self) {
        let path = match crate::desktop::choose_folder(self.hwnd, &self.tree.root) {
            Ok(None) => return,
            Err(error) => {
                self.error = Some(format!("Could not choose a folder: {error}"));
                self.invalidate_tree_shell();
                return;
            }
            Ok(Some(path)) => path,
        };
        let mut tree = FileTree::new(path);
        if let Err(error) = tree.refresh() {
            self.tree_problem = Some(error.to_string());
            self.error = Some(format!("Could not open {}: {error}", tree.root.display()));
            self.layout_tree();
        } else {
            if !self.end_inline_paragraph() || !self.finish_edit() {
                return;
            }
            self.tree = tree;
            self.tree_problem = None;
            self.state.tree_root = Some(self.tree.root.clone());
            self.state.sidebar_open = true;
            self.library = true;
            self.sync_tree(None);
            self.reflow();
            self.focus_tree();
        }
        self.invalidate_tree_shell();
    }
    fn activate_tree_item(&mut self, item: HTREEITEM) {
        let Some(index) = self
            .tree_view
            .as_ref()
            .and_then(|v| v.index(&self.tree, item))
        else {
            return;
        };
        let entry = &self.tree.entries[index];
        if entry.directory {
            self.expand_tree_item(item, !entry.expanded, None);
            return;
        }
        self.open_workspace_note(entry.path.clone());
    }

    pub(super) fn open_workspace_note(&mut self, path: PathBuf) {
        if !self.options.editor_mode {
            self.open_markdown(path, true);
            return;
        }
        if !self.finish_edit() {
            return;
        }
        let Some(parent) = path.parent() else { return };
        match store::list_notes(parent) {
            Ok(notes) => {
                if let Some(index) = notes.iter().position(|n| n.path == path) {
                    // select() reads the note before publishing its document. Keep the
                    // previous list and selected path on a concurrent removal/read failure.
                    let old = std::mem::replace(&mut self.notes, notes);
                    unsafe {
                        self.select(index);
                    }
                    if self.error.is_some() {
                        self.notes = old;
                    } else {
                        self.options.notes_dir = parent.to_owned();
                    }
                } else {
                    self.error = Some(format!(
                        "Cannot open {}: file missing or too large",
                        path.display()
                    ));
                }
            }
            Err(error) => self.error = Some(error.to_string()),
        }
        self.invalidate_tree_shell();
    }
    pub(super) fn file_action_matches_selection(
        &self,
        source: LPARAM,
        path: &std::path::Path,
    ) -> bool {
        self.tree_view.as_ref().is_none_or(|tree| {
            (tree.hwnd.0 as isize != source.0 && unsafe { GetFocus() } != tree.hwnd)
                || tree.selects_path(path)
        })
    }

    fn expand_tree_item(
        &mut self,
        item: HTREEITEM,
        expand: bool,
        pending: Option<HTREEITEM>,
    ) -> bool {
        let Some(index) = self
            .tree_view
            .as_ref()
            .and_then(|v| v.index(&self.tree, item))
        else {
            return false;
        };
        let entry = &self.tree.entries[index];
        if !entry.directory {
            return false;
        }
        if entry.expanded == expand {
            return true;
        }
        self.tree_problem = self.tree.toggle(index).err().map(|e| e.to_string());
        if let Some(view) = &mut self.tree_view {
            if pending.is_some()
                && !view
                    .index(&self.tree, item)
                    .is_some_and(|i| self.tree.entries[i].directory)
            {
                // The directory disappeared during the scan. Veto the original gesture.
                // Do not free the notified HTREEITEM until comctl32 unwinds its callback.
                view.incomplete = true;
                unsafe {
                    let _ = PostMessageW(Some(self.hwnd), control::RECONCILE, WPARAM(0), LPARAM(0));
                }
                return false;
            }
            if !expand && self.tree_problem.is_none() {
                view.collapse(item);
            }
        }
        // Also roll back a native collapse if the model could not publish the new snapshot.
        self.sync_tree(pending.filter(|_| expand));
        self.invalidate_tree_shell();
        self.tree_problem.is_none()
    }

    pub(super) fn tree_message(&mut self, msg: u32, w: WPARAM, l: LPARAM) -> Option<LRESULT> {
        match msg {
            WM_SETTINGCHANGE | WM_SYSCOLORCHANGE | WM_THEMECHANGED => {
                if let Some(view) = &mut self.tree_view {
                    view.update_colors(self.state.light);
                }
                return None;
            }
            control::RECONCILE => {
                if self.tree_view.as_ref().is_some_and(|v| v.incomplete) {
                    self.sync_tree(None);
                    self.invalidate_tree_shell();
                }
            }
            control::DOCUMENT_FOCUS => self.focus_tree_document(),
            control::ACTIVATE => self.activate_tree_item(HTREEITEM(l.0)),
            control::EXPANSION => {
                let item = HTREEITEM(l.0);
                let expand = match (w.0 as u32) & TVE_TOGGLE.0 {
                    n if n == TVE_EXPAND.0 => true,
                    n if n == TVE_COLLAPSE.0 => false,
                    n if n == TVE_TOGGLE.0 => {
                        let index = self.tree_view.as_ref()?.index(&self.tree, item)?;
                        !self.tree.entries[index].expanded
                    }
                    _ => return Some(LRESULT(0)),
                };
                return Some(LRESULT(self.expand_tree_item(item, expand, None) as isize));
            }
            WM_NOTIFY if w.0 == control::ID && l.0 != 0 => unsafe {
                let hdr = &*(l.0 as *const NMHDR);
                if self.tree_view.as_ref()?.hwnd != hdr.hwndFrom {
                    return None;
                }
                match hdr.code {
                    TVN_ITEMEXPANDINGW | TVN_ITEMEXPANDINGA => {
                        let n = &*(l.0 as *const NMTREEVIEWW);
                        if n.action == TVE_EXPAND {
                            let item = n.itemNew.hItem;
                            // Supply children before the common control finishes the gesture.
                            return Some(LRESULT(
                                !self.expand_tree_item(item, true, Some(item)) as isize
                            ));
                        }
                    }
                    TVN_ITEMEXPANDEDW | TVN_ITEMEXPANDEDA => {
                        let n = &*(l.0 as *const NMTREEVIEWW);
                        if n.action == TVE_COLLAPSE {
                            // The control has stopped traversing these native child handles.
                            self.expand_tree_item(n.itemNew.hItem, false, Some(n.itemNew.hItem));
                        }
                    }
                    _ => return None,
                }
            },
            _ => return None,
        }
        Some(LRESULT(0))
    }
    pub(super) unsafe fn draw_tree(&self, palette: &Palette) -> Result<()> {
        unsafe {
            let width = sidebar_width(self.width);
            let tiny = Font {
                size: 11,
                bold: true,
                mono: false,
            };
            let small = Font {
                size: 12,
                bold: false,
                mono: false,
            };
            self.fill(
                rect(15.0, 65.0, width, self.height - 112.0),
                12.0,
                palette.background,
                1.0,
            );
            self.text_wide(
                w!("EXPLORER").as_wide(),
                tiny,
                rect(28.0, 79.0, width - 50.0, 18.0),
                palette.muted,
                1.0,
            )?;
            self.fill(
                rect(15.0 + width - 34.0, 72.0, 26.0, 26.0),
                6.0,
                palette.line,
                0.5,
            );
            self.draw_icon(Icon::More, width - 6.0, 85.0, palette.ink);
            if let Some(view) = &self.tree_view {
                self.text_wide(
                    &view.root_label,
                    tiny,
                    rect(28.0, 105.0, width - 24.0, 18.0),
                    palette.accent,
                    1.0,
                )?;
            }
            if self.tree_problem.is_some() {
                self.text_wide(
                    w!("Folder error · F5").as_wide(),
                    small,
                    rect(28.0, self.height - 70.0, width - 24.0, 18.0),
                    palette.error,
                    1.0,
                )?;
            } else if self.tree.entries.is_empty() {
                self.text_wide(
                    w!("No notes here.\nChoose a folder.").as_wide(),
                    small,
                    rect(28.0, ROW_TOP + 8.0, width - 24.0, 56.0),
                    palette.muted,
                    1.0,
                )?;
            }
            Ok(())
        }
    }
    pub(super) fn tree_metrics(&self) -> serde_json::Value {
        let view = self.tree_view.as_ref();
        let cursor = view
            .and_then(|v| v.index(&self.tree, v.selected()))
            .unwrap_or(0);
        let scroll = view
            .and_then(|v| v.index(&self.tree, v.first_visible()))
            .unwrap_or(0);
        let mut client = RECT::default();
        let visible = view.is_some_and(|v| unsafe {
            IsWindowVisible(v.hwnd).as_bool() && GetClientRect(v.hwnd, &mut client).is_ok()
        });
        serde_json::json!({
            "open":self.library, "root":self.tree.root, "width":sidebar_width(self.width),
            "scroll":scroll, "cursor":cursor, "focused":view.is_some_and(|v| unsafe { GetFocus() == v.hwnd }),
            "error":self.tree_problem, "content_x":self.content_x(),
            "rows":self.tree.entries.iter().enumerate().map(|(index, entry)| {
                let click = view.filter(|_| visible).and_then(|v| v.click_point(&entry.path, client));
                serde_json::json!({
                    "index":index, "path":entry.path, "directory":entry.directory,
                    "expanded":entry.expanded, "depth":entry.depth, "visible":click.is_some(),
                    "click_x":click.map(|p| p.0), "click_y":click.map(|p| p.1)
                })
            }).collect::<Vec<_>>()
        })
    }
}

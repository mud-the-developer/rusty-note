//! Win32 owns item painting, accessibility, selection and scrolling. FileTree owns the data.
use super::{FileTree, Palette, ROW_HEIGHT};
use std::{
    cell::Cell,
    collections::HashMap,
    os::windows::ffi::OsStrExt,
    path::{Path, PathBuf},
};
use windows::{
    Win32::{
        Foundation::*,
        Graphics::Gdi::*,
        UI::{
            Accessibility::{HCF_HIGHCONTRASTON, HIGHCONTRASTW},
            Controls::*,
            Input::KeyboardAndMouse::*,
            Shell::{DefSubclassProc, RemoveWindowSubclass, SetWindowSubclass},
            WindowsAndMessaging::*,
        },
    },
    core::{PCWSTR, PWSTR, Result, w},
};

pub(super) const ID: usize = 102;
pub(super) const ACTIVATE: u32 = WM_APP + 0x30;
pub(super) const DOCUMENT_FOCUS: u32 = WM_APP + 0x31;
pub(super) const EXPANSION: u32 = WM_APP + 0x32;
const APPLY_EXPANSION: u32 = WM_APP + 0x33;
pub(super) const RECONCILE: u32 = WM_APP + 0x34;

fn send(hwnd: HWND, message: u32, w: usize, l: isize) -> isize {
    unsafe { SendMessageW(hwnd, message, Some(WPARAM(w)), Some(LPARAM(l))).0 }
}
fn item_at(hwnd: HWND, relation: u32) -> HTREEITEM {
    HTREEITEM(send(hwnd, TVM_GETNEXTITEM, relation as usize, 0))
}
fn label_at(hwnd: HWND, point: POINT) -> Option<HTREEITEM> {
    let mut hit = TVHITTESTINFO {
        pt: point,
        ..Default::default()
    };
    send(hwnd, TVM_HITTEST, 0, &raw mut hit as isize);
    (hit.hItem.0 != 0 && hit.flags.contains(TVHT_ONITEMLABEL)).then_some(hit.hItem)
}
fn token(hwnd: HWND, item: HTREEITEM) -> isize {
    let mut data = TVITEMW {
        hItem: item,
        mask: TVIF_PARAM,
        ..Default::default()
    };
    send(hwnd, TVM_GETITEMW, 0, &raw mut data as isize);
    data.lParam.0
}

struct Input {
    parent: HWND,
    // An item handle can be recycled between mouse-down and mouse-up; its token cannot.
    pressed: Cell<isize>,
}
unsafe extern "system" fn input_proc(
    hwnd: HWND,
    msg: u32,
    w: WPARAM,
    l: LPARAM,
    id: usize,
    data: usize,
) -> LRESULT {
    unsafe {
        let input = &*(data as *const Input);
        let parent = input.parent;
        match msg {
            WM_LBUTTONDOWN | WM_LBUTTONUP | WM_LBUTTONDBLCLK => {
                let point = POINT {
                    x: l.0 as i16 as i32,
                    y: (l.0 >> 16) as i16 as i32,
                };
                let hit = label_at(hwnd, point);
                if msg == WM_LBUTTONDOWN
                    && let Some(item) = hit
                {
                    input.pressed.set(token(hwnd, item));
                    let _ = SetFocus(Some(hwnd));
                    send(hwnd, TVM_SELECTITEM, TVGN_CARET as usize, item.0);
                    SetCapture(hwnd);
                    return LRESULT(0);
                }
                if msg == WM_LBUTTONUP {
                    let pressed = input.pressed.replace(0);
                    if pressed != 0 {
                        let item = hit.filter(|&item| token(hwnd, item) == pressed);
                        if GetCapture() == hwnd {
                            let _ = ReleaseCapture();
                        }
                        if let Some(item) = item {
                            send(parent, ACTIVATE, ID, item.0);
                        }
                        return LRESULT(0);
                    }
                }
                // The first click already activated this label. Buttons and whitespace keep
                // their normal common-control behavior, including native expander hit testing.
                if msg == WM_LBUTTONDBLCLK && hit.is_some() {
                    return LRESULT(0);
                }
            }
            WM_CAPTURECHANGED | WM_CANCELMODE => input.pressed.set(0),
            WM_KEYDOWN if matches!(w.0, 0x09 | 0x1b | 0x0d | 0x20) => {
                if l.0 & (1 << 30) == 0 {
                    if matches!(w.0, 0x09 | 0x1b) {
                        send(parent, DOCUMENT_FOCUS, ID, 0);
                    } else {
                        send(parent, ACTIVATE, ID, item_at(hwnd, TVGN_CARET).0);
                    }
                }
                return LRESULT(0);
            }
            WM_KEYDOWN if w.0 == 0x71 => {
                return SendMessageW(
                    parent,
                    WM_COMMAND,
                    Some(WPARAM(208)),
                    Some(LPARAM(hwnd.0 as isize)),
                );
            }
            WM_KEYDOWN if matches!(w.0, 0x72 | 0x74) => {
                return SendMessageW(parent, msg, Some(w), Some(l));
            }
            WM_CHAR if matches!(w.0, 0x09 | 0x1b | 0x0d | 0x20) => return LRESULT(0),
            // TVM_EXPAND stops sending TVN_ITEMEXPANDING after TVIS_EXPANDEDONCE.
            // Explicit (e.g. UI Automation) requests must still pass through FileTree.
            TVM_EXPAND => return SendMessageW(parent, EXPANSION, Some(w), Some(l)),
            APPLY_EXPANSION => return DefSubclassProc(hwnd, TVM_EXPAND, w, l),
            WM_NCDESTROY => {
                let _ = RemoveWindowSubclass(hwnd, Some(input_proc), id);
                drop(Box::from_raw(data as *mut Input));
            }
            _ => {}
        }
        DefSubclassProc(hwnd, msg, w, l)
    }
}

#[derive(Clone, Copy)]
struct Node {
    item: HTREEITEM,
    directory: bool,
}

pub(crate) struct TreeView {
    pub(super) hwnd: HWND,
    pub(super) last_reveal: Option<PathBuf>,
    root: PathBuf,
    pub(super) root_label: Vec<u16>,
    nodes: HashMap<PathBuf, Node>,
    next_token: isize,
    bold: HTREEITEM,
    pub(super) incomplete: bool,
    layout: Option<([i32; 4], bool)>,
    dpi: u32,
    light: Option<bool>,
    font: HFONT,
}
impl TreeView {
    pub(super) fn new(parent: HWND) -> Result<Self> {
        unsafe {
            InitCommonControlsEx(&INITCOMMONCONTROLSEX {
                dwSize: size_of::<INITCOMMONCONTROLSEX>() as u32,
                dwICC: ICC_TREEVIEW_CLASSES,
            })
            .ok()?;
            let hwnd = CreateWindowExW(
                WINDOW_EX_STYLE::default(),
                WC_TREEVIEWW,
                w!("Explorer"),
                WS_CHILD
                    | WS_TABSTOP
                    | WINDOW_STYLE(
                        TVS_HASBUTTONS
                            | TVS_HASLINES
                            | TVS_LINESATROOT
                            | TVS_SHOWSELALWAYS
                            | TVS_DISABLEDRAGDROP
                            | TVS_NONEVENHEIGHT,
                    ),
                0,
                0,
                0,
                0,
                Some(parent),
                Some(HMENU(ID as *mut _)),
                None,
                None,
            )?;
            let input = Box::new(Input {
                parent,
                pressed: Cell::new(0),
            });
            let data = Box::into_raw(input);
            if !SetWindowSubclass(hwnd, Some(input_proc), ID, data as usize).as_bool() {
                drop(Box::from_raw(data));
                let _ = DestroyWindow(hwnd);
                return Err(windows::core::Error::new(
                    E_FAIL,
                    "Could not subclass Explorer",
                ));
            }
            send(hwnd, TVM_SETUNICODEFORMAT, 1, 0);
            send(
                hwnd,
                TVM_SETEXTENDEDSTYLE,
                TVS_EX_DOUBLEBUFFER as usize,
                TVS_EX_DOUBLEBUFFER as isize,
            );
            Ok(Self {
                hwnd,
                last_reveal: None,
                root: PathBuf::new(),
                root_label: Vec::new(),
                nodes: HashMap::new(),
                next_token: 0,
                bold: HTREEITEM(0),
                incomplete: false,
                layout: None,
                dpi: 0,
                light: None,
                font: HFONT::default(),
            })
        }
    }
    pub(super) fn needs_sync(&self, tree: &FileTree) -> bool {
        self.incomplete || self.root != tree.root
    }
    pub(super) fn update_colors(&mut self, light: bool) {
        unsafe {
            self.light = Some(light);
            let mut contrast = HIGHCONTRASTW {
                cbSize: size_of::<HIGHCONTRASTW>() as u32,
                ..Default::default()
            };
            let system_colors = SystemParametersInfoW(
                SPI_GETHIGHCONTRAST,
                contrast.cbSize,
                Some((&raw mut contrast).cast()),
                SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
            )
            .is_ok()
                && contrast.dwFlags.contains(HCF_HIGHCONTRASTON);
            let theme = if system_colors {
                PCWSTR::null()
            } else if light {
                w!("Explorer")
            } else {
                w!("DarkMode_Explorer")
            };
            let _ = SetWindowTheme(self.hwnd, theme, PCWSTR::null());
            let (background, text, line) = if system_colors {
                (
                    GetSysColor(COLOR_WINDOW),
                    GetSysColor(COLOR_WINDOWTEXT),
                    GetSysColor(COLOR_WINDOWTEXT),
                )
            } else {
                let p = Palette::new(light);
                let bgr = |rgb: u32| (rgb & 0xff) << 16 | (rgb & 0xff00) | (rgb >> 16);
                (bgr(p.background), bgr(p.ink), bgr(p.muted))
            };
            send(self.hwnd, TVM_SETBKCOLOR, 0, background as isize);
            send(self.hwnd, TVM_SETTEXTCOLOR, 0, text as isize);
            send(self.hwnd, TVM_SETLINECOLOR, 0, line as isize);
        }
    }
    pub(super) fn layout(&mut self, bounds: [i32; 4], show: bool, scale: f32, light: bool) {
        unsafe {
            let dpi = (scale * 96.0).round() as u32;
            if self.dpi != dpi {
                self.dpi = dpi;
                let font = CreateFontW(
                    -(13.0 * scale).round() as i32,
                    0,
                    0,
                    0,
                    400,
                    0,
                    0,
                    0,
                    DEFAULT_CHARSET,
                    OUT_DEFAULT_PRECIS,
                    CLIP_DEFAULT_PRECIS,
                    CLEARTYPE_QUALITY,
                    0,
                    w!("Segoe UI"),
                );
                if !font.0.is_null() {
                    send(self.hwnd, WM_SETFONT, font.0 as usize, 1);
                    if !self.font.0.is_null() {
                        let _ = DeleteObject(self.font.into());
                    }
                    self.font = font;
                }
                send(
                    self.hwnd,
                    TVM_SETITEMHEIGHT,
                    (ROW_HEIGHT * scale).round() as usize,
                    0,
                );
                send(self.hwnd, TVM_SETINDENT, (14.0 * scale).round() as usize, 0);
            }
            if self.light != Some(light) {
                self.update_colors(light);
            }
            if self.layout != Some((bounds, show)) {
                self.layout = Some((bounds, show));
                let [x, y, w, h] = bounds;
                let _ = SetWindowPos(
                    self.hwnd,
                    None,
                    x,
                    y,
                    w,
                    h,
                    SWP_NOZORDER
                        | SWP_NOACTIVATE
                        | if show { SWP_SHOWWINDOW } else { SWP_HIDEWINDOW },
                );
            }
        }
    }
    pub(super) fn index(&self, tree: &FileTree, item: HTREEITEM) -> Option<usize> {
        if item.0 == 0 {
            return None;
        }
        let path = self.path_for(item)?;
        tree.entries.iter().position(|e| e.path == path)
    }
    fn path_for(&self, item: HTREEITEM) -> Option<&Path> {
        self.nodes
            .iter()
            .find_map(|(path, n)| (n.item == item).then_some(path.as_path()))
    }
    fn item(&self, path: &Path) -> Option<HTREEITEM> {
        self.nodes.get(path).map(|n| n.item)
    }
    pub(super) fn selected(&self) -> HTREEITEM {
        item_at(self.hwnd, TVGN_CARET)
    }
    pub(super) fn selects_path(&self, path: &Path) -> bool {
        self.item(path).is_some_and(|item| item == self.selected())
    }
    pub(super) fn first_visible(&self) -> HTREEITEM {
        item_at(self.hwnd, TVGN_FIRSTVISIBLE)
    }
    pub(super) fn collapse(&self, item: HTREEITEM) {
        if send(
            self.hwnd,
            TVM_GETITEMSTATE,
            item.0 as usize,
            TVIS_EXPANDED.0 as isize,
        ) != 0
        {
            send(self.hwnd, APPLY_EXPANSION, TVE_COLLAPSE.0 as usize, item.0);
        }
    }
    pub(super) fn select(&self, path: &Path) {
        if let Some(item) = self.item(path) {
            send(self.hwnd, TVM_SELECTITEM, TVGN_CARET as usize, item.0);
            send(self.hwnd, TVM_ENSUREVISIBLE, 0, item.0);
        }
    }
    pub(super) fn set_active(&mut self, path: Option<&Path>) {
        let item = path.and_then(|p| self.item(p)).unwrap_or_default();
        if self.bold == item {
            return;
        }
        if self.bold.0 != 0 {
            self.set_state(self.bold, TVIS_BOLD, false);
        }
        if item.0 != 0 {
            self.set_state(item, TVIS_BOLD, true);
        }
        self.bold = item;
    }
    fn set_state(&self, item: HTREEITEM, flag: TREE_VIEW_ITEM_STATE_FLAGS, enabled: bool) {
        let data = TVITEMW {
            hItem: item,
            mask: TVIF_STATE,
            stateMask: flag,
            state: if enabled { flag } else { Default::default() },
            ..Default::default()
        };
        send(self.hwnd, TVM_SETITEMW, 0, &raw const data as isize);
    }
    fn insert(
        &mut self,
        path: &Path,
        directory: bool,
        parent: HTREEITEM,
        after: HTREEITEM,
    ) -> Result<HTREEITEM> {
        let mut name: Vec<_> = path
            .file_name()
            .unwrap_or_default()
            .encode_wide()
            .chain([0])
            .collect();
        self.next_token += 1;
        let data = TVINSERTSTRUCTW {
            hParent: parent,
            hInsertAfter: after,
            Anonymous: TVINSERTSTRUCTW_0 {
                item: TVITEMW {
                    mask: TVIF_TEXT | TVIF_CHILDREN | TVIF_PARAM,
                    pszText: PWSTR(name.as_mut_ptr()),
                    cChildren: TVITEMEXW_CHILDREN(directory as i32),
                    lParam: LPARAM(self.next_token),
                    ..Default::default()
                },
            },
        };
        let item = HTREEITEM(send(
            self.hwnd,
            TVM_INSERTITEMW,
            0,
            &raw const data as isize,
        ));
        if item.0 == 0 {
            return Err(windows::core::Error::new(
                E_FAIL,
                "Could not insert Explorer item",
            ));
        }
        self.nodes.insert(path.to_owned(), Node { item, directory });
        Ok(item)
    }
    /// Reconcile only a published model snapshot. Entries are already in sibling order.
    /// `expanding` is the one branch whose original native notification is still on the stack.
    pub(super) fn sync(&mut self, tree: &FileTree, expanding: Option<HTREEITEM>) -> Result<()> {
        self.incomplete = true;
        let caret = self.path_for(self.selected()).map(Path::to_owned);
        let top = self.path_for(self.first_visible()).map(Path::to_owned);
        if self.root != tree.root {
            send(self.hwnd, TVM_DELETEITEM, 0, TVI_ROOT.0);
            self.nodes.clear();
            self.bold = HTREEITEM(0);
            self.root.clone_from(&tree.root);
            self.root_label.clear();
            self.root_label.extend(
                tree.root
                    .file_name()
                    .unwrap_or(tree.root.as_os_str())
                    .encode_wide(),
            );
        }
        let wanted: HashMap<_, _> = tree
            .entries
            .iter()
            .map(|e| (e.path.as_path(), e.directory))
            .collect();
        self.nodes.retain(|path, n| {
            if wanted.get(path.as_path()) == Some(&n.directory) {
                return true;
            }
            if self.bold == n.item {
                self.bold = HTREEITEM(0);
            }
            // Deleting a native item also deletes all descendants; never send a stale handle.
            if path.parent() == Some(tree.root.as_path())
                || path.parent().is_some_and(|p| wanted.get(p) == Some(&true))
            {
                send(self.hwnd, TVM_DELETEITEM, 0, n.item.0);
            }
            false
        });
        let mut siblings: Vec<HTREEITEM> = Vec::new();
        for entry in &tree.entries {
            let depth = entry.depth;
            let parent = depth.checked_sub(1).map_or(TVI_ROOT, |i| siblings[i]);
            let after = siblings.get(depth).copied().unwrap_or(TVI_FIRST);
            let item = match self.item(&entry.path) {
                Some(item) => item,
                None => self.insert(&entry.path, entry.directory, parent, after)?,
            };
            siblings.truncate(depth);
            siblings.push(item);
        }
        for (i, entry) in tree.entries.iter().enumerate().filter(|(_, e)| e.directory) {
            let item = self.nodes[&entry.path].item;
            let mut data = TVITEMW {
                mask: TVIF_STATE | TVIF_CHILDREN,
                hItem: item,
                stateMask: TVIS_EXPANDED,
                ..Default::default()
            };
            send(self.hwnd, TVM_GETITEMW, 0, &raw mut data as isize);
            // Deleting the last child may clear the expand button. A directory always has
            // the lazy-children hint, without inserting a phantom accessible child item.
            if data.cChildren.0 == 0 {
                data.mask = TVIF_CHILDREN;
                data.cChildren = TVITEMEXW_CHILDREN(1);
                send(self.hwnd, TVM_SETITEMW, 0, &raw const data as isize);
            }
            if (data.state.0 & TVIS_EXPANDED.0 != 0) == entry.expanded {
                continue;
            }
            if tree
                .entries
                .get(i + 1)
                .is_none_or(|e| e.depth <= entry.depth)
            {
                // TVM_EXPAND can fail on an empty branch; retain the (watched) model state.
                self.set_state(item, TVIS_EXPANDED, entry.expanded);
            } else if expanding != Some(item) {
                let action = if entry.expanded {
                    TVE_EXPAND
                } else {
                    TVE_COLLAPSE
                };
                send(self.hwnd, APPLY_EXPANSION, action.0 as usize, item.0);
            }
        }
        if let Some(item) = caret.as_deref().and_then(|p| self.item(p))
            && self.selected() != item
        {
            send(self.hwnd, TVM_SELECTITEM, TVGN_CARET as usize, item.0);
        } else if self.selected().0 == 0
            && let Some(first) = tree.entries.first()
        {
            self.select(&first.path);
        }
        if let Some(item) = top.as_deref().and_then(|p| self.item(p))
            && self.first_visible() != item
        {
            send(
                self.hwnd,
                TVM_SELECTITEM,
                TVGN_FIRSTVISIBLE as usize,
                item.0,
            );
        }
        self.incomplete = false;
        Ok(())
    }
    pub(super) fn click_point(&self, path: &Path, client: RECT) -> Option<(i32, i32)> {
        let item = self.item(path)?;
        // TreeView_GetItemRect packs a pointer-sized HTREEITEM into the first bytes of RECT.
        let mut rect = RECT::default();
        unsafe {
            (&raw mut rect).cast::<HTREEITEM>().write_unaligned(item);
        }
        if send(self.hwnd, TVM_GETITEMRECT, 1, &raw mut rect as isize) == 0 {
            return None;
        }
        let (left, right) = (rect.left.max(client.left), rect.right.min(client.right));
        let (top, bottom) = (rect.top.max(client.top), rect.bottom.min(client.bottom));
        if right <= left || bottom <= top {
            return None;
        }
        let point = POINT {
            x: left + (right - left) / 2,
            y: top + (bottom - top) / 2,
        };
        (label_at(self.hwnd, point) == Some(item)).then_some((point.x, point.y))
    }
}
impl Drop for TreeView {
    fn drop(&mut self) {
        // The parent owns the child HWND, and WM_NCDESTROY releases its subclass state.
        if !self.font.0.is_null() {
            unsafe {
                let _ = DeleteObject(self.font.into());
            }
        }
    }
}

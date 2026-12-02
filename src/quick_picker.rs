//! Workspace note picker. The dialog manager owns modality, tab order and the modal loop.
use crate::{ime::Composition, quick_open::Catalog, theme::Palette};
use std::{cell::Cell, path::PathBuf};
use windows::{
    Win32::{
        Foundation::*,
        Graphics::{Dwm::*, Gdi::*},
        System::LibraryLoader::GetModuleHandleW,
        UI::{
            Accessibility::{HCF_HIGHCONTRASTON, HIGHCONTRASTW},
            Controls::SetWindowTheme,
            HiDpi::GetDpiForWindow,
            Input::{
                Ime::{IMN_CLOSECANDIDATE, IMN_OPENCANDIDATE},
                KeyboardAndMouse::*,
            },
            Shell::{DefSubclassProc, RemoveWindowSubclass, SetWindowSubclass},
            WindowsAndMessaging::*,
        },
    },
    core::{Error, PCWSTR, Result, w},
};

const SEARCH_LABEL: i32 = 10;
const SEARCH: i32 = 11;
const RESULTS_LABEL: i32 = 12;
const RESULTS: i32 = 13;
const STATUS: i32 = 14;
const KEY_ACTION: u32 = WM_APP + 1;

// DLGTEMPLATE must be DWORD aligned. Three zero WORDs select no menu, the stock
// dialog class, and an empty caption. All child HWNDs are created in tab order.
#[repr(C, align(4))]
struct Template {
    header: DLGTEMPLATE,
    menu_class_title: [u16; 3],
}

struct Picker<'a> {
    owner: HWND,
    catalog: &'a Catalog,
    light: bool,
    colors: Palette,
    high_contrast: Cell<bool>,
    font: Cell<HFONT>,
    ready: Cell<bool>,
    filtering: Cell<bool>,
    refilter: Cell<bool>,
    chosen: Cell<Option<usize>>,
    error: Cell<Option<Error>>,
    composition: Composition,
    candidates: Cell<usize>,
    ime_key: Cell<bool>,
    generation: Cell<isize>,
    armed: Cell<usize>,
}

fn send(hwnd: HWND, msg: u32, w: usize, l: isize) -> isize {
    unsafe { SendMessageW(hwnd, msg, Some(WPARAM(w)), Some(LPARAM(l))).0 }
}
fn item(hwnd: HWND, id: i32) -> HWND {
    unsafe { GetDlgItem(Some(hwnd), id).unwrap_or_default() }
}
fn px(dpi: u32, dip: i32) -> i32 {
    (dip * dpi as i32 + 48) / 96
}
fn color(rgb: u32) -> COLORREF {
    COLORREF((rgb & 0xff) << 16 | (rgb & 0xff00) | (rgb >> 16))
}
fn nav_key(key: usize) -> bool {
    matches!(key, 0x0d | 0x1b | 0x26 | 0x28)
}

impl Picker<'_> {
    fn fail(&self, hwnd: HWND, error: Error) {
        self.error.set(Some(error));
        unsafe {
            let _ = EndDialog(hwnd, 0);
        }
    }

    fn accept(&self, hwnd: HWND) {
        if self.filtering.get() {
            return;
        }
        let list = item(hwnd, RESULTS);
        let row = send(list, LB_GETCURSEL, 0, 0);
        if row >= 0 {
            let index = send(list, LB_GETITEMDATA, row as usize, 0);
            if index >= 0 {
                self.chosen.set(Some(index as usize));
                unsafe {
                    let _ = EndDialog(hwnd, 1);
                }
            }
        }
    }

    fn filter(&self, hwnd: HWND) -> Result<()> {
        // Never activate a row from a query that changed between keyup and dispatch.
        self.generation.set(self.generation.get().wrapping_add(1));
        self.armed.set(0);
        if self.filtering.replace(true) {
            self.refilter.set(true);
            return Ok(());
        }
        let edit = item(hwnd, SEARCH);
        let list = item(hwnd, RESULTS);
        unsafe {
            loop {
                self.refilter.set(false);
                let mut query = vec![0; GetWindowTextLengthW(edit).max(0) as usize + 1];
                let n = GetWindowTextW(edit, &mut query).max(0) as usize;
                let matches = self.catalog.matches(&String::from_utf16_lossy(&query[..n]));
                // Keep LB_ADDSTRING's native strings (including accessibility) and attach
                // catalog IDs to rows. A label is presentation, never a filesystem key.
                send(list, LB_RESETCONTENT, 0, 0);
                let dc = GetDC(Some(list));
                let prev = SelectObject(dc, self.font.get().into());
                let mut widest = 0;
                let mut wide = Vec::new();
                let mut failed = false;
                for &index in &matches {
                    wide.clear();
                    wide.extend(self.catalog.label(index).encode_utf16());
                    let mut size = SIZE::default();
                    if GetTextExtentPoint32W(dc, &wide, &mut size).as_bool() {
                        widest = widest.max(size.cx);
                    }
                    wide.push(0);
                    let row = send(list, LB_ADDSTRING, 0, wide.as_ptr() as isize);
                    if row < 0 || send(list, LB_SETITEMDATA, row as usize, index as isize) < 0 {
                        failed = true;
                        break;
                    }
                }
                SelectObject(dc, prev);
                ReleaseDC(Some(list), dc);
                if failed {
                    return Err(Error::new(E_FAIL, "Could not display the note list"));
                }
                send(
                    list,
                    LB_SETHORIZONTALEXTENT,
                    (widest + px(GetDpiForWindow(hwnd), 8)) as usize,
                    0,
                );
                if !matches.is_empty() {
                    send(list, LB_SETCURSEL, 0, 0);
                }
                let _ = EnableWindow(item(hwnd, IDOK.0), !matches.is_empty());
                let mut text = match matches.len() {
                    0 => "No matching notes".to_owned(),
                    1 => "1 match".to_owned(),
                    n => format!("{n} matches"),
                };
                if self.catalog.incomplete {
                    text.push_str(" · Partial index");
                }
                let wide: Vec<_> = text.encode_utf16().chain([0]).collect();
                SetWindowTextW(item(hwnd, STATUS), PCWSTR(wide.as_ptr()))?;
                if !self.refilter.get() {
                    break;
                }
            }
        }
        self.filtering.set(false);
        Ok(())
    }

    fn appearance(&self, hwnd: HWND) {
        unsafe {
            let mut hc = HIGHCONTRASTW {
                cbSize: size_of::<HIGHCONTRASTW>() as u32,
                ..Default::default()
            };
            let high = SystemParametersInfoW(
                SPI_GETHIGHCONTRAST,
                hc.cbSize,
                Some((&raw mut hc).cast()),
                SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
            )
            .is_ok()
                && hc.dwFlags.contains(HCF_HIGHCONTRASTON);
            self.high_contrast.set(high);
            let dark = i32::from(!high && !self.light);
            let _ = DwmSetWindowAttribute(
                hwnd,
                DWMWA_USE_IMMERSIVE_DARK_MODE,
                (&raw const dark).cast(),
                size_of::<i32>() as u32,
            );
            let theme = if high {
                PCWSTR::null()
            } else if self.light {
                w!("Explorer")
            } else {
                w!("DarkMode_Explorer")
            };
            for id in [SEARCH, RESULTS, IDOK.0, IDCANCEL.0] {
                let _ = SetWindowTheme(item(hwnd, id), theme, PCWSTR::null());
            }
            let _ = RedrawWindow(
                Some(hwnd),
                None,
                None,
                RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN,
            );
        }
    }

    fn set_font(&self, hwnd: HWND, dpi: u32) {
        unsafe {
            let font = CreateFontW(
                -px(dpi, 15),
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
            if font.0.is_null() {
                return;
            }
            for id in [
                SEARCH_LABEL,
                SEARCH,
                RESULTS_LABEL,
                RESULTS,
                STATUS,
                IDOK.0,
                IDCANCEL.0,
            ] {
                send(item(hwnd, id), WM_SETFONT, font.0 as usize, 1);
            }
            let old = self.font.replace(font);
            if !old.0.is_null() {
                let _ = DeleteObject(old.into());
            }
        }
    }

    fn layout(&self, hwnd: HWND) {
        unsafe {
            let mut r = RECT::default();
            if GetClientRect(hwnd, &mut r).is_err() {
                return;
            }
            let dpi = GetDpiForWindow(hwnd);
            let u = |n| px(dpi, n);
            let margin = u(16);
            let width = (r.right - 2 * margin).max(1);
            let buttons = r.bottom - margin - u(30);
            let status = buttons - u(28);
            let place = |id, x, y, w, h| {
                let _ = SetWindowPos(
                    item(hwnd, id),
                    None,
                    x,
                    y,
                    w,
                    h,
                    SWP_NOACTIVATE | SWP_NOZORDER,
                );
            };
            place(SEARCH_LABEL, margin, u(12), width, u(22));
            place(SEARCH, margin, u(36), width, u(29));
            place(RESULTS_LABEL, margin, u(77), width, u(23));
            place(RESULTS, margin, u(101), width, (status - u(109)).max(1));
            place(STATUS, margin, status, width, u(23));
            place(IDOK.0, r.right - margin - u(162), buttons, u(77), u(30));
            place(IDCANCEL.0, r.right - margin - u(77), buttons, u(77), u(30));
        }
    }

    fn init(&self, hwnd: HWND) -> Result<()> {
        unsafe {
            SetWindowTextW(hwnd, w!("Quick Open"))?;
            let child = |id: i32, class, name, style, frame| {
                CreateWindowExW(
                    if frame {
                        WS_EX_CLIENTEDGE
                    } else {
                        WINDOW_EX_STYLE(0)
                    },
                    class,
                    name,
                    WS_CHILD | WS_VISIBLE | style,
                    0,
                    0,
                    1,
                    1,
                    Some(hwnd),
                    Some(HMENU(id as usize as *mut _)),
                    None,
                    None,
                )
            };
            // Stock UIA/MSAA proxies use the preceding STATIC text as the accessible label.
            child(
                SEARCH_LABEL,
                w!("STATIC"),
                w!("Search notes"),
                WINDOW_STYLE(0),
                false,
            )?;
            let edit = child(
                SEARCH,
                w!("EDIT"),
                w!(""),
                WS_TABSTOP | WINDOW_STYLE(ES_AUTOHSCROLL as u32),
                true,
            )?;
            child(
                RESULTS_LABEL,
                w!("STATIC"),
                w!("Matching notes"),
                WINDOW_STYLE(0),
                false,
            )?;
            let list = child(
                RESULTS,
                w!("LISTBOX"),
                w!("Matching notes"),
                WS_TABSTOP
                    | WS_VSCROLL
                    | WS_HSCROLL
                    | WINDOW_STYLE((LBS_NOTIFY | LBS_NOINTEGRALHEIGHT) as u32),
                true,
            )?;
            child(STATUS, w!("STATIC"), w!(""), WINDOW_STYLE(0), false)?;
            child(
                IDOK.0,
                w!("BUTTON"),
                w!("Open"),
                WS_TABSTOP | WINDOW_STYLE(BS_DEFPUSHBUTTON as u32),
                false,
            )?;
            child(IDCANCEL.0, w!("BUTTON"), w!("Cancel"), WS_TABSTOP, false)?;
            for control in [edit, list] {
                if !SetWindowSubclass(control, Some(input), 1, self as *const _ as usize).as_bool()
                {
                    return Err(Error::new(E_FAIL, "Could not prepare picker input"));
                }
            }
            let mut r = RECT::default();
            GetWindowRect(self.owner, &mut r)?;
            let dpi = GetDpiForWindow(self.owner);
            let w = (r.right - r.left).clamp(px(dpi, 300), px(dpi, 560));
            let h = (r.bottom - r.top).clamp(px(dpi, 285), px(dpi, 404));
            SetWindowPos(
                hwnd,
                None,
                r.left + (r.right - r.left - w) / 2,
                r.top + (r.bottom - r.top - h) / 2,
                w,
                h,
                SWP_NOZORDER | SWP_NOACTIVATE,
            )?;
            crate::desktop::fit_window_to_work_area(hwnd);
            self.set_font(hwnd, GetDpiForWindow(hwnd));
            self.layout(hwnd);
            self.appearance(hwnd);
            self.ready.set(true);
            self.filter(hwnd)?;
            let _ = SetFocus(Some(edit));
        }
        Ok(())
    }
}

unsafe extern "system" fn input(
    hwnd: HWND,
    msg: u32,
    w: WPARAM,
    l: LPARAM,
    id: usize,
    data: usize,
) -> LRESULT {
    unsafe {
        let p = &*(data as *const Picker<'_>);
        let search = GetDlgCtrlID(hwnd) == SEARCH;
        if search {
            let candidate_change = msg == WM_IME_NOTIFY
                && matches!(w.0 as u32, IMN_OPENCANDIDATE | IMN_CLOSECANDIDATE);
            if candidate_change {
                let mask = l.0 as usize;
                p.candidates.set(if w.0 as u32 == IMN_OPENCANDIDATE {
                    p.candidates.get() | mask
                } else {
                    p.candidates.get() & !mask
                });
            }
            if candidate_change
                || matches!(
                    msg,
                    WM_IME_COMPOSITION
                        | WM_IME_STARTCOMPOSITION
                        | WM_IME_ENDCOMPOSITION
                        | WM_IME_CHAR
                )
            {
                p.ime_key.set(true);
                p.generation.set(p.generation.get().wrapping_add(1));
                p.armed.set(0);
            }
            if let Some(result) = p.composition.dispatch(hwnd, msg, w, l, || {}) {
                return result;
            }
        }
        let ime =
            || search && (p.ime_key.get() || p.candidates.get() != 0 || p.composition.active(hwnd));
        match msg {
            WM_GETDLGCODE if nav_key(w.0) || (search && w.0 == 9 && ime()) => {
                return LRESULT(DefSubclassProc(hwnd, msg, w, l).0 | DLGC_WANTMESSAGE as isize);
            }
            WM_KEYDOWN if nav_key(w.0) => {
                if ime() {
                    p.armed.set(0);
                } else {
                    if l.0 & (1 << 30) == 0 {
                        p.armed.set(w.0);
                    }
                    return LRESULT(0);
                }
            }
            WM_CHAR if matches!(w.0, 0x0d | 0x1b) && !ime() => return LRESULT(0),
            WM_KEYUP => {
                let armed = p.armed.replace(0);
                let blocked = nav_key(w.0) && ime();
                p.ime_key.set(false);
                if armed == w.0 && !blocked && nav_key(w.0) {
                    // Result/end messages already queued for this physical key run before
                    // this action; any composition update invalidates its generation.
                    if let Ok(dialog) = GetParent(hwnd) {
                        let _ =
                            PostMessageW(Some(dialog), KEY_ACTION, w, LPARAM(p.generation.get()));
                    }
                    return LRESULT(0);
                }
            }
            WM_KILLFOCUS => {
                p.armed.set(0);
                p.ime_key.set(false);
                p.candidates.set(0);
                p.generation.set(p.generation.get().wrapping_add(1));
            }
            WM_NCDESTROY => {
                let _ = RemoveWindowSubclass(hwnd, Some(input), id);
            }
            _ => {}
        }
        DefSubclassProc(hwnd, msg, w, l)
    }
}

unsafe extern "system" fn dialog(hwnd: HWND, msg: u32, w: WPARAM, l: LPARAM) -> isize {
    unsafe {
        if msg == WM_INITDIALOG {
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, l.0);
        }
        let ptr = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *const Picker<'_>;
        if ptr.is_null() {
            return 0;
        }
        let p = &*ptr;
        match msg {
            WM_INITDIALOG => {
                if let Err(e) = p.init(hwnd) {
                    p.fail(hwnd, e);
                }
                0 // Explicit focus on the search EDIT.
            }
            WM_NCDESTROY => {
                SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
                0
            }
            WM_CLOSE => {
                let _ = EndDialog(hwnd, 0);
                1
            }
            WM_COMMAND if p.ready.get() => {
                let id = (w.0 & 0xffff) as i32;
                let event = (w.0 >> 16) as u32;
                if id == SEARCH && event == EN_CHANGE {
                    if let Err(e) = p.filter(hwnd) {
                        p.fail(hwnd, e);
                    }
                } else if id == IDOK.0 || (id == RESULTS && event == LBN_DBLCLK) {
                    p.accept(hwnd);
                } else if id == IDCANCEL.0 {
                    let _ = EndDialog(hwnd, 0);
                } else {
                    return 0;
                }
                1
            }
            KEY_ACTION => {
                let edit = item(hwnd, SEARCH);
                if l.0 != p.generation.get()
                    || (GetFocus() == edit
                        && (p.candidates.get() != 0 || p.composition.active(edit)))
                {
                    return 1;
                }
                let list = item(hwnd, RESULTS);
                match w.0 {
                    0x0d => p.accept(hwnd),
                    0x1b => {
                        let _ = EndDialog(hwnd, 0);
                    }
                    0x26 | 0x28 => {
                        let count = send(list, LB_GETCOUNT, 0, 0);
                        if count > 0 {
                            let row =
                                send(list, LB_GETCURSEL, 0, 0) + if w.0 == 0x26 { -1 } else { 1 };
                            send(list, LB_SETCURSEL, row.clamp(0, count - 1) as usize, 0);
                        }
                    }
                    _ => {}
                }
                1
            }
            WM_DPICHANGED if p.ready.get() => {
                let r = &*(l.0 as *const RECT);
                let _ = SetWindowPos(
                    hwnd,
                    None,
                    r.left,
                    r.top,
                    r.right - r.left,
                    r.bottom - r.top,
                    SWP_NOACTIVATE | SWP_NOZORDER,
                );
                p.set_font(hwnd, (w.0 & 0xffff) as u32);
                p.layout(hwnd);
                if let Err(e) = p.filter(hwnd) {
                    p.fail(hwnd, e);
                }
                1
            }
            WM_SIZE if p.ready.get() => {
                p.layout(hwnd);
                0
            }
            WM_SETTINGCHANGE | WM_SYSCOLORCHANGE if p.ready.get() => {
                p.appearance(hwnd);
                0
            }
            WM_CTLCOLORDLG | WM_CTLCOLORSTATIC | WM_CTLCOLOREDIT | WM_CTLCOLORLISTBOX
                if !p.high_contrast.get() =>
            {
                let panel = matches!(msg, WM_CTLCOLORDLG | WM_CTLCOLORSTATIC);
                let bg = color(if panel { p.colors.panel } else { p.colors.card });
                let dc = HDC(w.0 as *mut _);
                let ink = if msg == WM_CTLCOLORSTATIC && GetDlgCtrlID(HWND(l.0 as *mut _)) == STATUS
                {
                    p.colors.accent
                } else {
                    p.colors.ink
                };
                SetTextColor(dc, color(ink));
                SetBkColor(dc, bg);
                SetDCBrushColor(dc, bg);
                GetStockObject(DC_BRUSH).0 as isize
            }
            _ => 0,
        }
    }
}

pub(crate) fn choose(owner: HWND, catalog: &Catalog, light: bool) -> Result<Option<PathBuf>> {
    unsafe {
        if !IsWindowEnabled(owner).as_bool() {
            return Ok(None);
        }
        let focus = GetFocus();
        let p = Picker {
            owner,
            catalog,
            light,
            colors: Palette::new(light),
            high_contrast: Cell::new(true),
            font: Cell::default(),
            ready: Cell::new(false),
            filtering: Cell::new(false),
            refilter: Cell::new(false),
            chosen: Cell::new(None),
            error: Cell::new(None),
            composition: Composition::new(),
            candidates: Cell::new(0),
            ime_key: Cell::new(false),
            generation: Cell::new(0),
            armed: Cell::new(0),
        };
        let template = Template {
            header: DLGTEMPLATE {
                style: (WS_POPUP | WS_CAPTION | WS_SYSMENU | WS_CLIPCHILDREN).0
                    | DS_MODALFRAME as u32,
                cx: 220,
                cy: 180,
                ..Default::default()
            },
            menu_class_title: [0; 3],
        };
        let instance = GetModuleHandleW(None)?;
        // No mutable borrow ever crosses Win32 dispatch. Both dialog and subclass
        // callbacks borrow this stack frame only until the modal API destroys the HWNDs.
        let rc = DialogBoxIndirectParamW(
            Some(HINSTANCE(instance.0)),
            &template.header,
            Some(owner),
            Some(dialog),
            LPARAM(&raw const p as isize),
        );
        let creation_error = (rc == -1).then(Error::from_thread);
        if !p.font.get().0.is_null() {
            let _ = DeleteObject(p.font.get().into());
        }
        if GetActiveWindow() == owner
            && IsWindow(Some(owner)).as_bool()
            && (focus == owner || IsChild(owner, focus).as_bool())
            && IsWindowVisible(focus).as_bool()
            && IsWindowEnabled(focus).as_bool()
        {
            let _ = SetFocus(Some(focus));
        }
        if let Some(error) = p.error.take().or(creation_error) {
            return Err(error);
        }
        Ok(p.chosen.get().map(|i| catalog.path(i).to_path_buf()))
    }
}

//! Native Unicode editor: Windows supplies selection, undo, clipboard and IME.
use crate::{edit::EditBuffer, ime::Composition, theme::Palette};
use std::{io, path::Path};
use windows::{
    Win32::{
        Foundation::*,
        Graphics::Gdi::*,
        UI::{
            Controls::EM_SETLIMITTEXT,
            Input::KeyboardAndMouse::*,
            Shell::{DefSubclassProc, RemoveWindowSubclass, SetWindowSubclass},
            WindowsAndMessaging::*,
        },
    },
    core::{PCWSTR, Result, w},
};

fn colorref(rgb: u32) -> COLORREF {
    // GDI stores BGR; Direct2D and the shared palette use RGB.
    COLORREF((rgb & 255) << 16 | (rgb & 0xff00) | (rgb >> 16 & 255))
}

// LF in a valid Markdown file can occupy two UTF-16 units in the multiline EDIT.
const MAX_NATIVE_UNITS: usize = crate::edit::MAX_NOTE_BYTES as usize * 2;

fn decode_source(mut units: Vec<u16>, expected: usize, copied: usize) -> io::Result<String> {
    if copied != expected || copied >= units.len() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "Incomplete native source read",
        ));
    }
    units.truncate(copied);
    // Collapse only CRLF. The classic EDIT counts and returns UTF-16 units.
    units.dedup_by(|next, prev| {
        if (*prev, *next) == (13, 10) {
            *prev = 10;
            true
        } else {
            false
        }
    });
    let source = String::from_utf16(&units)
        .map_err(|error| io::Error::new(io::ErrorKind::InvalidData, error))?;
    crate::edit::validate_note(&source)?;
    Ok(source)
}

unsafe extern "system" fn subclass(
    hwnd: HWND,
    message: u32,
    w: WPARAM,
    l: LPARAM,
    id: usize,
    data: usize,
) -> LRESULT {
    unsafe {
        let composition = &*(data as *const Composition);
        if let Some(result) = composition.dispatch(hwnd, message, w, l, || {}) {
            return result;
        }
        if message == WM_NCDESTROY {
            let _ = RemoveWindowSubclass(hwnd, Some(subclass), id);
        }
        DefSubclassProc(hwnd, message, w, l)
    }
}

pub struct Editor {
    pub hwnd: HWND,
    composition: Box<Composition>,
    font: HFONT,
    background: HBRUSH,
    background_light: bool,
    pub buffer: EditBuffer,
    pub(crate) disk_notice: Option<&'static str>,
}
impl Editor {
    pub fn open(parent: HWND, path: &Path, width: f32, height: f32, scale: f32) -> Result<Self> {
        let buffer = EditBuffer::open(path)
            .map_err(|error| windows::core::Error::new(E_FAIL, error.to_string()))?;
        let text: Vec<u16> = buffer
            .text
            .replace('\n', "\r\n")
            .encode_utf16()
            .chain([0])
            .collect();
        unsafe {
            let hwnd = CreateWindowExW(
                WINDOW_EX_STYLE(0),
                w!("EDIT"),
                PCWSTR(text.as_ptr()),
                WS_CHILD
                    | WS_VISIBLE
                    | WS_VSCROLL
                    | WS_TABSTOP
                    | WINDOW_STYLE((ES_MULTILINE | ES_AUTOVSCROLL | ES_WANTRETURN) as u32),
                (24.0 * scale) as i32,
                (112.0 * scale) as i32,
                ((width - 48.0) * scale) as i32,
                ((height - 160.0) * scale) as i32,
                Some(parent),
                Some(HMENU(100usize as *mut _)),
                None,
                None,
            )?;
            let composition = Box::new(Composition::new());
            if GetWindowTextLengthW(hwnd) as usize != text.len() - 1
                || !SetWindowSubclass(
                    hwnd,
                    Some(subclass),
                    1,
                    (&*composition as *const Composition) as usize,
                )
                .as_bool()
            {
                let _ = DestroyWindow(hwnd);
                return Err(windows::core::Error::new(
                    E_FAIL,
                    "Unable to initialize the complete native source editor",
                ));
            }
            let font = CreateFontW(
                -(16.0 * scale) as i32,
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
                w!("Cascadia Mono"),
            );
            if !font.0.is_null() {
                SendMessageW(
                    hwnd,
                    WM_SETFONT,
                    Some(WPARAM(font.0 as usize)),
                    Some(LPARAM(1)),
                );
            }
            SendMessageW(hwnd, EM_SETLIMITTEXT, Some(WPARAM(MAX_NATIVE_UNITS)), None);
            let _ = SetFocus(Some(hwnd));
            Ok(Self {
                hwnd,
                composition,
                font,
                buffer,
                disk_notice: None,
                background: HBRUSH::default(),
                background_light: false,
            })
        }
    }
    pub fn resize(&self, width: f32, height: f32, scale: f32) {
        unsafe {
            let _ = SetWindowPos(
                self.hwnd,
                None,
                (24.0 * scale) as i32,
                (112.0 * scale) as i32,
                ((width - 48.0).max(100.0) * scale) as i32,
                ((height - 160.0).max(100.0) * scale) as i32,
                SWP_NOZORDER | SWP_NOACTIVATE,
            );
        }
    }
    pub fn paint_background(&mut self, dc: HDC, light: bool) -> HBRUSH {
        let palette = Palette::new(light);
        let background = colorref(palette.card);
        unsafe {
            if self.background.0.is_null() || self.background_light != light {
                if !self.background.0.is_null() {
                    let _ = DeleteObject(HGDIOBJ(self.background.0));
                }
                self.background = CreateSolidBrush(background);
                self.background_light = light;
            }
            let _ = SetBkColor(dc, background);
            let _ = SetTextColor(dc, colorref(palette.ink));
            self.background
        }
    }
    pub fn composing(&self) -> bool {
        self.composition.active(self.hwnd)
    }
    pub fn sync(&mut self) -> io::Result<()> {
        if self.composing() {
            return Err(io::Error::new(
                io::ErrorKind::WouldBlock,
                "Finish IME composition before leaving or saving the source",
            ));
        }
        let source = unsafe {
            SetLastError(ERROR_SUCCESS);
            let length = GetWindowTextLengthW(self.hwnd);
            if length == 0 && GetLastError() != ERROR_SUCCESS {
                return Err(io::Error::last_os_error());
            }
            if !(0..=MAX_NATIVE_UNITS as i32).contains(&length) {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "Native source exceeds its size bound",
                ));
            }
            // One spare unit beyond the terminator distinguishes growth/truncation
            // from a complete read. Zero can mean an empty editor or a Win32 error.
            let mut units = vec![0; length as usize + 2];
            SetLastError(ERROR_SUCCESS);
            let count = GetWindowTextW(self.hwnd, &mut units);
            if count == 0 && GetLastError() != ERROR_SUCCESS {
                return Err(io::Error::last_os_error());
            }
            decode_source(units, length as usize, count as usize)?
        };
        self.buffer.text = source;
        Ok(())
    }
    pub(crate) fn refresh_disk_notice(&mut self) {
        self.disk_notice = match self.buffer.original_changed() {
            Ok(false) => None,
            Ok(true) => Some("Source changed on disk — Save checks for conflicts"),
            Err(_) => Some("Source is missing or unreadable — Save cannot verify the original"),
        };
    }
    pub fn save(&mut self) -> std::io::Result<()> {
        self.sync()?;
        self.buffer.save()?;
        self.disk_notice = None;
        Ok(())
    }
}
impl Drop for Editor {
    fn drop(&mut self) {
        unsafe {
            let _ = RemoveWindowSubclass(self.hwnd, Some(subclass), 1);
            let _ = DestroyWindow(self.hwnd);
            if !self.background.0.is_null() {
                let _ = DeleteObject(HGDIOBJ(self.background.0));
            }
            if !self.font.0.is_null() {
                let _ = DeleteObject(HGDIOBJ(self.font.0));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn palette_rgb_converts_to_native_editor_bgr() {
        assert_eq!(colorref(0x123456), COLORREF(0x563412));
        assert_eq!(colorref(0xffffff), COLORREF(0xffffff));
        assert_eq!(colorref(0), COLORREF(0));
    }
    #[test]
    fn source_reads_preserve_hangul_and_reject_partial_utf16() {
        let mut units: Vec<_> = "한한😀\r\n\r\r\n".encode_utf16().collect();
        let length = units.len();
        units.push(0);
        assert_eq!(
            decode_source(units, length, length).unwrap(),
            "한한😀\n\r\n"
        );
        assert_eq!(decode_source(vec![0], 0, 0).unwrap(), "");
        assert!(decode_source(vec![0xd83d, 0], 1, 1).is_err());
        assert!(decode_source(vec![0xd83d, 0xde00, 0], 3, 2).is_err());
        assert!(decode_source(vec![0x41, 0], 0, 1).is_err());
    }
}

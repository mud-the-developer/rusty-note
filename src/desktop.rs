//! Native shell integration. No background polling/render timers.
use std::{
    ffi::OsString,
    os::windows::ffi::{OsStrExt, OsStringExt},
    path::{Component, Path, PathBuf, Prefix},
};
use windows::{
    Win32::{
        Foundation::*,
        Graphics::Gdi::*,
        Storage::FileSystem::*,
        System::{Com::*, LibraryLoader::GetModuleHandleW},
        UI::{Shell::*, WindowsAndMessaging::*},
    },
    core::{PCWSTR, Result, w},
};
pub const TRAY_MESSAGE: u32 = 0x8005;

pub fn app_icon(small: bool) -> Result<HICON> {
    unsafe {
        let instance = GetModuleHandleW(None)?;
        // Shared module resources live for the process; callers must not destroy them.
        let icon = LoadImageW(
            Some(HINSTANCE(instance.0)),
            PCWSTR(std::ptr::without_provenance(1)),
            IMAGE_ICON,
            GetSystemMetrics(if small { SM_CXSMICON } else { SM_CXICON }),
            GetSystemMetrics(if small { SM_CYSMICON } else { SM_CYICON }),
            LR_SHARED,
        )?;
        Ok(HICON(icon.0))
    }
}

pub struct Tray {
    data: NOTIFYICONDATAW,
}
impl Tray {
    pub fn new(hwnd: HWND) -> Result<Self> {
        unsafe {
            let mut data = NOTIFYICONDATAW {
                cbSize: std::mem::size_of::<NOTIFYICONDATAW>() as u32,
                hWnd: hwnd,
                uID: 1,
                uFlags: NIF_MESSAGE | NIF_ICON | NIF_TIP,
                uCallbackMessage: TRAY_MESSAGE,
                hIcon: app_icon(true)?,
                ..Default::default()
            };
            for (dst, src) in data
                .szTip
                .iter_mut()
                .zip("Rusty Note — double-click to restore".encode_utf16())
            {
                *dst = src;
            }
            if !Shell_NotifyIconW(NIM_ADD, &data).as_bool() {
                return Err(windows::core::Error::new(
                    E_FAIL,
                    "Could not register tray icon",
                ));
            }
            Ok(Self { data })
        }
    }
}
impl Drop for Tray {
    fn drop(&mut self) {
        unsafe {
            let _ = Shell_NotifyIconW(NIM_DELETE, &self.data);
        }
    }
}
pub struct Watch {
    handle: HANDLE,
}
impl Watch {
    pub fn new(path: &Path) -> Result<Self> {
        Self::with_changes(
            path,
            false,
            FILE_NOTIFY_CHANGE_FILE_NAME | FILE_NOTIFY_CHANGE_LAST_WRITE | FILE_NOTIFY_CHANGE_SIZE,
        )
    }
    pub fn tree(path: &Path) -> Result<Self> {
        Self::with_changes(
            path,
            true,
            FILE_NOTIFY_CHANGE_FILE_NAME | FILE_NOTIFY_CHANGE_DIR_NAME,
        )
    }
    fn with_changes(path: &Path, subtree: bool, changes: FILE_NOTIFY_CHANGE) -> Result<Self> {
        let wide: Vec<u16> = path
            .as_os_str()
            .to_string_lossy()
            .encode_utf16()
            .chain([0])
            .collect();
        unsafe {
            Ok(Self {
                handle: FindFirstChangeNotificationW(PCWSTR(wide.as_ptr()), subtree, changes)?,
            })
        }
    }
    pub fn handle(&self) -> HANDLE {
        self.handle
    }
    pub fn rearm(&self) -> bool {
        unsafe { FindNextChangeNotification(self.handle).is_ok() }
    }
}
impl Drop for Watch {
    fn drop(&mut self) {
        unsafe {
            let _ = FindCloseChangeNotification(self.handle);
        }
    }
}
/// Diagnostic payload creation in the receiving process: HGLOBAL is process-local.
/// Used only with explicit native-validation options, never to inject another process.
pub fn diagnostic_drop(files: &[PathBuf]) -> std::io::Result<HDROP> {
    use windows::Win32::System::Memory::*;
    let mut text = Vec::<u16>::new();
    for path in files {
        text.extend(path.to_string_lossy().encode_utf16());
        text.push(0);
    }
    text.push(0);
    if text.len() > 32768 {
        return Err(std::io::Error::other("Drop payload exceeds test limit"));
    }
    unsafe {
        let handle = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, 20 + text.len() * 2)
            .map_err(|e| std::io::Error::other(e.to_string()))?;
        let pointer = GlobalLock(handle);
        if pointer.is_null() {
            let _ = GlobalFree(Some(handle));
            return Err(std::io::Error::other("Could not lock diagnostic drop"));
        }
        let pointer = pointer as *mut u8;
        std::ptr::write_unaligned(pointer as *mut u32, 20);
        std::ptr::write_unaligned(pointer.add(16) as *mut u32, 1);
        std::ptr::copy_nonoverlapping(text.as_ptr() as *const u8, pointer.add(20), text.len() * 2);
        let _ = GlobalUnlock(handle);
        Ok(HDROP(handle.0))
    }
}
/// Consume exactly one Unicode file drop, always releasing the shell allocation.
pub fn dropped_markdown(drop: HDROP) -> std::io::Result<PathBuf> {
    unsafe {
        let count = DragQueryFileW(drop, u32::MAX, None);
        let result = if count != 1 {
            Err(std::io::Error::other(
                "Drop one Markdown (.md) file at a time",
            ))
        } else {
            let length = DragQueryFileW(drop, 0, None);
            if length == 0 || length > 32767 {
                Err(std::io::Error::other(
                    "Dropped filename is unavailable or too long",
                ))
            } else {
                let mut text = vec![0u16; length as usize + 1];
                let copied = DragQueryFileW(drop, 0, Some(&mut text));
                String::from_utf16(&text[..copied as usize])
                    .map(PathBuf::from)
                    .map_err(|_| std::io::Error::other("Dropped filename is not valid Unicode"))
            }
        };
        DragFinish(drop);
        result
    }
}

pub fn fit_window_to_work_area(hwnd: HWND) {
    unsafe {
        let mut r = RECT::default();
        if GetWindowRect(hwnd, &mut r).is_err() {
            return;
        }
        let monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
        let mut info = MONITORINFO {
            cbSize: std::mem::size_of::<MONITORINFO>() as u32,
            ..Default::default()
        };
        if !GetMonitorInfoW(monitor, &mut info).as_bool() {
            return;
        }
        let fitted = crate::placement::Placement {
            x: r.left,
            y: r.top,
            width: r.right - r.left,
            height: r.bottom - r.top,
        }
        .fit(
            info.rcWork.left,
            info.rcWork.top,
            info.rcWork.right,
            info.rcWork.bottom,
        );
        if fitted.x != r.left
            || fitted.y != r.top
            || fitted.width != r.right - r.left
            || fitted.height != r.bottom - r.top
        {
            let _ = SetWindowPos(
                hwnd,
                None,
                fitted.x,
                fitted.y,
                fitted.width,
                fitted.height,
                SWP_NOZORDER | SWP_NOACTIVATE,
            );
        }
    }
}
/// The shell rejects the verbatim drive and UNC prefixes returned by canonicalize().
/// Keep the filesystem path unchanged; translate only the name handed to the shell.
pub(crate) fn shell_path(path: &Path) -> Vec<u16> {
    let prefix = path.components().next().and_then(|part| match part {
        Component::Prefix(prefix) => Some(prefix.kind()),
        _ => None,
    });
    let (leader, skip): (&[u16], usize) = match prefix {
        Some(Prefix::VerbatimDisk(_)) => (&[], 4),
        Some(Prefix::VerbatimUNC(_, _)) => (&[b'\\' as u16; 2], 8),
        _ => (&[], 0),
    };
    leader
        .iter()
        .copied()
        .chain(path.as_os_str().encode_wide().skip(skip))
        .chain([0])
        .collect()
}
pub fn open_folder(hwnd: HWND, path: &Path) {
    let wide = shell_path(path);
    unsafe {
        ShellExecuteW(
            Some(hwnd),
            w!("open"),
            PCWSTR(wide.as_ptr()),
            None,
            None,
            SW_SHOWNORMAL,
        );
    }
}
pub fn open_link(hwnd: HWND, url: &str) -> std::io::Result<()> {
    if !safe_link(url) {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidInput,
            "Only http, https and mailto links can be opened",
        ));
    }
    let wide: Vec<u16> = url.encode_utf16().chain([0]).collect();
    let result = unsafe {
        ShellExecuteW(
            Some(hwnd),
            w!("open"),
            PCWSTR(wide.as_ptr()),
            None,
            None,
            SW_SHOWNORMAL,
        )
    };
    if result.0 as isize <= 32 {
        return Err(std::io::Error::other(format!(
            "Windows could not open this link (ShellExecute error {})",
            result.0 as isize
        )));
    }
    Ok(())
}
pub use crate::viewer::safe_link;
pub fn choose_markdown(hwnd: HWND, directory: &Path) -> Result<Option<PathBuf>> {
    pick_path(hwnd, directory, false)
}

pub fn choose_folder(hwnd: HWND, directory: &Path) -> Result<Option<PathBuf>> {
    pick_path(hwnd, directory, true)
}

const MARKDOWN_FILTER: Common::COMDLG_FILTERSPEC = Common::COMDLG_FILTERSPEC {
    pszName: w!("Markdown (*.md)"),
    pszSpec: w!("*.md"),
};

pub(crate) fn choose_markdown_copy(hwnd: HWND, directory: &Path) -> Result<Option<PathBuf>> {
    unsafe {
        let dialog: IFileSaveDialog =
            CoCreateInstance(&FileSaveDialog, None, CLSCTX_INPROC_SERVER)?;
        // Only our create-only publication may write. In particular the shell
        // must not create a test file at the path of a missing original.
        dialog.SetOptions(
            (dialog.GetOptions()? & !FOS_OVERWRITEPROMPT)
                | FOS_NOTESTFILECREATE
                | FOS_FORCEFILESYSTEM
                | FOS_PATHMUSTEXIST
                | FOS_NOCHANGEDIR
                | FOS_DONTADDTORECENT,
        )?;
        dialog.SetFileTypes(&[MARKDOWN_FILTER])?;
        dialog.SetDefaultExtension(w!("md"))?;
        dialog.SetTitle(w!("Save draft as new Markdown"))?;
        show_path_dialog(&dialog, hwnd, directory)
    }
}

fn pick_path(hwnd: HWND, directory: &Path, folder: bool) -> Result<Option<PathBuf>> {
    unsafe {
        let dialog: IFileOpenDialog =
            CoCreateInstance(&FileOpenDialog, None, CLSCTX_INPROC_SERVER)?;
        let options = dialog.GetOptions()?
            | FOS_FORCEFILESYSTEM
            | FOS_PATHMUSTEXIST
            | FOS_NOCHANGEDIR
            | FOS_DONTADDTORECENT;
        if folder {
            dialog.SetOptions(options | FOS_PICKFOLDERS)?;
            dialog.SetTitle(w!("Choose notes folder"))?;
        } else {
            dialog.SetOptions(options | FOS_FILEMUSTEXIST)?;
            dialog.SetFileTypes(&[MARKDOWN_FILTER])?;
            dialog.SetTitle(w!("Open Markdown"))?;
        }
        show_path_dialog(&dialog, hwnd, directory)
    }
}

fn show_path_dialog(dialog: &IFileDialog, hwnd: HWND, directory: &Path) -> Result<Option<PathBuf>> {
    unsafe {
        // A first-run or removed workspace may not resolve. Let the shell choose its
        // normal starting folder in that case; it can still open a different note.
        let wide = shell_path(directory);
        let initial: Result<IShellItem> = SHCreateItemFromParsingName(PCWSTR(wide.as_ptr()), None);
        if let Ok(item) = initial {
            let _ = dialog.SetFolder(&item);
        }
        if let Err(error) = dialog.Show(Some(hwnd)) {
            if error.code() == windows::core::HRESULT::from_win32(ERROR_CANCELLED.0) {
                return Ok(None);
            }
            return Err(error);
        }
        let path = dialog.GetResult()?.GetDisplayName(SIGDN_FILESYSPATH)?;
        let selected = OsString::from_wide(path.as_wide());
        CoTaskMemFree(Some(path.as_ptr().cast()));
        Ok(Some(selected.into()))
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn shell_paths_preserve_unicode_drive_and_unc_names() {
        for (native, shell) in [
            (r"\\?\C:\회의 & notes", r"C:\회의 & notes"),
            (r"\\?\UNC\server\share\자료", r"\\server\share\자료"),
            (r"\\server\share\note", r"\\server\share\note"),
        ] {
            assert_eq!(
                shell_path(Path::new(native)),
                shell.encode_utf16().chain([0]).collect::<Vec<_>>()
            );
        }
    }
    #[test]
    fn shell_drop_decodes_unicode_and_rejects_multiple_files() {
        let path = PathBuf::from("C:/fixture/한글 스티커.md");
        let payload = diagnostic_drop(std::slice::from_ref(&path)).unwrap();
        assert_eq!(dropped_markdown(payload).unwrap(), path);
        let payload = diagnostic_drop(&[path.clone(), path]).unwrap();
        assert!(dropped_markdown(payload).is_err());
    }
    #[test]
    fn only_explicit_web_and_mail_schemes_are_opened() {
        assert!(safe_link("https://example.com"));
        assert!(safe_link("mailto:hello@example.com"));
        for url in [
            "javascript:alert(1)",
            "file:///C:/private",
            "shell:startup",
            "https://example.com\nfile:bad",
        ] {
            assert!(!safe_link(url));
        }
    }
}

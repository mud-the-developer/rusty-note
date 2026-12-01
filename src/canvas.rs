use std::ops::Deref;
use windows::{
    Win32::{
        Foundation::{HWND, RECT},
        Graphics::{
            Direct2D::{Common::*, *},
            Dxgi::Common::DXGI_FORMAT_B8G8R8A8_UNORM,
            Gdi::HDC,
        },
        UI::WindowsAndMessaging::GetClientRect,
    },
    core::Result,
};

pub(crate) enum Target {
    Window(ID2D1HwndRenderTarget),
    Print(ID2D1DCRenderTarget),
}
impl Deref for Target {
    type Target = ID2D1RenderTarget;
    fn deref(&self) -> &ID2D1RenderTarget {
        match self {
            Self::Window(target) => target,
            Self::Print(target) => target,
        }
    }
}
impl Target {
    /// Draw into the caller's WM_PRINTCLIENT DC, not the desktop or the window swap chain.
    pub(crate) fn print(factory: &ID2D1Factory, hwnd: HWND, dc: HDC, dpi: f32) -> Result<Self> {
        unsafe {
            let mut bounds = RECT::default();
            GetClientRect(hwnd, &mut bounds)?;
            let target = factory.CreateDCRenderTarget(&D2D1_RENDER_TARGET_PROPERTIES {
                pixelFormat: D2D1_PIXEL_FORMAT {
                    format: DXGI_FORMAT_B8G8R8A8_UNORM,
                    alphaMode: D2D1_ALPHA_MODE_IGNORE,
                },
                dpiX: dpi,
                dpiY: dpi,
                ..Default::default()
            })?;
            target.BindDC(dc, &bounds)?;
            Ok(Self::Print(target))
        }
    }
}

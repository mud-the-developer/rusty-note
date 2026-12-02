//! Observe one native edit control. Windows alone owns its composition and result text.
use std::cell::{Cell, RefCell};
use windows::{
    Win32::{
        Foundation::{HWND, LPARAM, LRESULT, WPARAM},
        System::Com::{CLSCTX_INPROC_SERVER, CoCreateInstance},
        UI::{
            Controls::EM_GETSEL,
            Input::{Ime::*, KeyboardAndMouse::GetFocus},
            Shell::DefSubclassProc,
            TextServices::{CLSID_TF_ThreadMgr, ITfContextComposition, ITfThreadMgr},
            WindowsAndMessaging::*,
        },
    },
    core::Interface,
};

#[derive(Clone, Copy, Debug, PartialEq)]
enum Phase {
    Idle,
    Started,
    Unbracketed,
}

impl Phase {
    fn update(self, flags: u32) -> Self {
        if self == Self::Started {
            return self; // A bracketed composition stays active until END, even after a result.
        }
        // Korean inline input can combine the previous result and new preedit
        // in one message. Legacy CS_INSERTCHAR can also precede the result.
        if flags & GCS_RESULTSTR.0 != 0 && flags & (GCS_COMPSTR.0 | CS_INSERTCHAR) == 0 {
            return Self::Idle;
        }
        let preedit = GCS_COMPSTR.0
            | GCS_COMPATTR.0
            | GCS_COMPCLAUSE.0
            | GCS_COMPREADSTR.0
            | GCS_COMPREADATTR.0
            | GCS_COMPREADCLAUSE.0
            | GCS_CURSORPOS.0
            | GCS_DELTASTART.0
            | CS_INSERTCHAR;
        if flags & preedit != 0 {
            Self::Unbracketed
        } else {
            Self::Idle
        }
    }
}

pub(crate) struct Composition {
    phase: Cell<Phase>,
    dispatching: Cell<bool>,
    start_selection: Cell<Option<(u32, u32)>>,
    tsf: Option<ITfThreadMgr>,
    blurred: RefCell<Option<ITfContextComposition>>,
}

impl Composition {
    pub(crate) fn new() -> Self {
        Self {
            phase: Cell::new(Phase::Idle),
            dispatching: Cell::new(false),
            start_selection: Cell::new(None),
            // The UI thread is an STA. Do not activate TSF or change its focus/profile.
            tsf: unsafe { CoCreateInstance(&CLSID_TF_ThreadMgr, None, CLSCTX_INPROC_SERVER).ok() },
            blurred: RefCell::new(None),
        }
    }

    fn focused_context(&self, hwnd: HWND) -> Option<ITfContextComposition> {
        unsafe {
            let context = self.tsf.as_ref()?.GetFocus().ok()?.GetTop().ok()?;
            // Focus changes can be reentrant. Never retain another HWND's TSF
            // context just because it happened to be current on the same thread.
            if context.GetActiveView().ok()?.GetWnd().ok()? != hwnd {
                return None;
            }
            context.cast().ok()
        }
    }

    /// Observe the selection before the IME replaces it, not at the later
    /// posted EN_CHANGE (which may arrive after the entire composition).
    fn capture_start(&self, hwnd: HWND, at_caret: impl FnOnce()) {
        if self.start_selection.get().is_none() {
            let (mut start, mut end) = (0u32, 0u32);
            unsafe {
                SendMessageW(
                    hwnd,
                    EM_GETSEL,
                    Some(WPARAM((&raw mut start) as usize)),
                    Some(LPARAM((&raw mut end) as isize)),
                );
            }
            self.start_selection.set(Some((start, end)));
            if start == end {
                at_caret();
            }
        }
    }

    pub(crate) fn take_start(&self) -> Option<std::ops::Range<usize>> {
        self.start_selection
            .take()
            .map(|(start, end)| start as usize..end as usize)
    }

    pub(crate) fn active(&self, hwnd: HWND) -> bool {
        if self.dispatching.get() || self.phase.get() != Phase::Idle {
            return true;
        }
        unsafe {
            let context = if GetFocus() == hwnd {
                let imm = ImmGetContext(hwnd);
                if !imm.0.is_null() {
                    let bytes = ImmGetCompositionStringW(imm, GCS_COMPSTR, None, 0);
                    let _ = ImmReleaseContext(hwnd, imm);
                    if bytes > 0 {
                        return true;
                    }
                }
                self.focused_context(hwnd)
            } else {
                self.blurred.borrow().clone()
            };
            // Native TSF text stores need not send legacy WM_IME_* messages. Query
            // the current edit context on demand, not the IME's language/open mode.
            context.is_some_and(|ctx| {
                let mut fetched = 0;
                ctx.EnumCompositions()
                    .and_then(|views| views.Next(&mut [None], &mut fetched))
                    .is_ok()
                    && fetched != 0
            })
        }
    }

    /// Called by the control subclass. Consume only the IME messages we actually
    /// forwarded, exactly once. Keep reentrant reads guarded during native dispatch.
    pub(crate) unsafe fn dispatch(
        &self,
        hwnd: HWND,
        message: u32,
        w: WPARAM,
        l: LPARAM,
        at_caret: impl FnOnce(),
    ) -> Option<LRESULT> {
        match message {
            WM_SETFOCUS => {
                self.blurred.replace(None);
                return None;
            }
            WM_KILLFOCUS => {
                self.blurred.replace(self.focused_context(hwnd));
                return None;
            }
            WM_IME_STARTCOMPOSITION => {
                self.capture_start(hwnd, at_caret);
                self.phase.set(Phase::Started);
            }
            WM_IME_ENDCOMPOSITION => self.phase.set(Phase::Idle),
            WM_IME_COMPOSITION => {
                let prior = self.phase.get();
                let flags = l.0 as u32;
                let next = prior.update(flags);
                if prior == Phase::Idle && (next != Phase::Idle || flags & GCS_RESULTSTR.0 != 0) {
                    self.capture_start(hwnd, at_caret);
                }
                self.phase.set(next);
            }
            _ => return None,
        }
        let previous = self.dispatching.replace(true);
        let result = unsafe { DefSubclassProc(hwnd, message, w, l) };
        self.dispatching.set(previous);
        Some(result)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unbracketed_result_and_next_syllable_can_share_a_message() {
        let interim = Phase::Idle.update(CS_INSERTCHAR);
        assert_eq!(interim, Phase::Unbracketed);
        assert_eq!(interim.update(GCS_RESULTSTR.0 | GCS_COMPSTR.0), interim);
        assert_eq!(interim.update(GCS_RESULTSTR.0), Phase::Idle);
        assert_eq!(
            interim.update(GCS_RESULTSTR.0 | GCS_CURSORPOS.0),
            Phase::Idle
        );
        assert_eq!(interim.update(0), Phase::Idle);
        assert_eq!(Phase::Started.update(GCS_RESULTSTR.0), Phase::Started);
    }
}

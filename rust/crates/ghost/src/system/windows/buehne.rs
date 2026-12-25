//! Die Bühne als eigenes Fenster: bildschirmgroß, immer oben, nie aktiv und
//! für die Maus durchlässig. Jeder Pixel hat seine Durchsicht
//! (`UpdateLayeredWindow`), was mit einem Fenster von winit nicht geht.

use std::cell::RefCell;

use windows::core::w;
use windows::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, POINT, SIZE, WPARAM};
use windows::Win32::Graphics::Gdi::{
    CreateCompatibleDC, CreateDIBSection, DeleteDC, DeleteObject, SelectObject, AC_SRC_ALPHA,
    AC_SRC_OVER, BITMAPINFO, BITMAPINFOHEADER, BI_RGB, BLENDFUNCTION, DIB_RGB_COLORS, HBITMAP, HDC,
};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::WindowsAndMessaging::*;

use crate::overlay::Overlay;
use crate::system::buehnenbild::Leinwand;

struct Fenster {
    griff: HWND,
    dc: HDC,
    bitmap: HBITMAP,
    pixel: *mut u8,
    leinwand: Leinwand,
    mass: (i32, i32, f64),
}

thread_local! {
    /// Lebt im Fensterfaden, dessen Nachrichtenschleife es mitbedient.
    static FENSTER: RefCell<Option<Fenster>> = const { RefCell::new(None) };
}

unsafe extern "system" fn meldung(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    // SAFETY: Standardbehandlung mit unveränderten Werten.
    unsafe { DefWindowProcW(h, m, w, l) }
}

impl Fenster {
    fn neu(mass: (i32, i32, f64)) -> Option<Self> {
        let (b, h, massstab) = mass;
        let leinwand = Leinwand::neu(b as u32, h as u32, massstab as f32)?;
        // SAFETY: Klasse und Fenster entstehen im selben Faden; schlägt etwas
        // fehl, räumt `Drop` nicht auf, was es nicht gibt.
        unsafe {
            let ich = GetModuleHandleW(None).ok()?;
            let klasse = WNDCLASSW {
                lpfnWndProc: Some(meldung),
                hInstance: ich.into(),
                lpszClassName: w!("GhostBuehne"),
                ..Default::default()
            };
            // Beim zweiten Mal gibt es die Klasse schon.
            RegisterClassW(&klasse);
            let griff = CreateWindowExW(
                WS_EX_LAYERED
                    | WS_EX_TRANSPARENT
                    | WS_EX_TOPMOST
                    | WS_EX_NOACTIVATE
                    | WS_EX_TOOLWINDOW,
                w!("GhostBuehne"),
                w!("Ghost-Zeiger"),
                WS_POPUP,
                0,
                0,
                b,
                h,
                None,
                None,
                Some(ich.into()),
                None,
            )
            .ok()?;
            let info = BITMAPINFO {
                bmiHeader: BITMAPINFOHEADER {
                    biSize: size_of::<BITMAPINFOHEADER>() as u32,
                    biWidth: b,
                    biHeight: -h,
                    biPlanes: 1,
                    biBitCount: 32,
                    biCompression: BI_RGB.0,
                    ..Default::default()
                },
                ..Default::default()
            };
            let dc = CreateCompatibleDC(None);
            let mut pixel = std::ptr::null_mut();
            let Ok(bitmap) = CreateDIBSection(Some(dc), &info, DIB_RGB_COLORS, &mut pixel, None, 0)
            else {
                let _ = DeleteDC(dc);
                let _ = DestroyWindow(griff);
                return None;
            };
            SelectObject(dc, bitmap.into());
            Some(Self {
                griff,
                dc,
                bitmap,
                pixel: pixel.cast(),
                leinwand,
                mass,
            })
        }
    }

    fn zeigen(&mut self, o: &Overlay) {
        self.leinwand.zeichnen(o);
        let rgba = self.leinwand.pixel();
        // SAFETY: Die DIB fasst genau so viele Bytes wie die Leinwand.
        let ziel = unsafe { std::slice::from_raw_parts_mut(self.pixel, rgba.len()) };
        for (z, q) in ziel
            .as_chunks_mut::<4>()
            .0
            .iter_mut()
            .zip(rgba.as_chunks::<4>().0)
        {
            *z = [q[2], q[1], q[0], q[3]];
        }
        let mischen = BLENDFUNCTION {
            BlendOp: AC_SRC_OVER as u8,
            BlendFlags: 0,
            SourceConstantAlpha: 255,
            AlphaFormat: AC_SRC_ALPHA as u8,
        };
        let groesse = SIZE {
            cx: self.mass.0,
            cy: self.mass.1,
        };
        // SAFETY: alle Zeiger leben während des Aufrufs.
        unsafe {
            let _ = UpdateLayeredWindow(
                self.griff,
                None,
                Some(&POINT::default()),
                Some(&groesse),
                Some(self.dc),
                Some(&POINT::default()),
                COLORREF(0),
                Some(&mischen),
                ULW_ALPHA,
            );
            let _ = ShowWindow(self.griff, SW_SHOWNOACTIVATE);
        }
    }
}

impl Drop for Fenster {
    fn drop(&mut self) {
        // SAFETY: jeder Griff gehört uns und wird genau einmal freigegeben.
        unsafe {
            let _ = DestroyWindow(self.griff);
            let _ = DeleteDC(self.dc);
            let _ = DeleteObject(self.bitmap.into());
        }
    }
}

/// Zeigt die Bühne oder blendet sie aus. Windows zeichnet sie immer selbst.
pub fn buehne_nativ(o: Option<&Overlay>) -> bool {
    FENSTER.with_borrow_mut(|f| {
        let Some(o) = o else {
            if let Some(f) = f {
                // SAFETY: eigenes Fenster im eigenen Faden.
                let _ = unsafe { ShowWindow(f.griff, SW_HIDE) };
            }
            return;
        };
        let Some((b, h)) = super::pixel() else { return };
        let mass = (b, h, super::massstab());
        if f.as_ref().is_none_or(|f| f.mass != mass) {
            *f = Fenster::neu(mass);
        }
        if let Some(f) = f {
            f.zeigen(o);
        }
    });
    true
}

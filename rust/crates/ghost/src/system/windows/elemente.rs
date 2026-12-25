//! Die benannten Bedienelemente des Fensters vorn über UI Automation. Gelesen
//! werden nur Namen und Lage, nie der Inhalt von Feldern.

use windows::Win32::Foundation::HWND;
use windows::Win32::System::Com::{
    CoCreateInstance, CoInitializeEx, CoUninitialize, CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED,
};
use windows::Win32::UI::Accessibility::*;

use crate::system::Element;

fn art(t: UIA_CONTROLTYPE_ID) -> Option<&'static str> {
    #[allow(non_upper_case_globals)]
    Some(match t {
        UIA_ButtonControlTypeId | UIA_SplitButtonControlTypeId => "Knopf",
        UIA_HyperlinkControlTypeId => "Link",
        UIA_EditControlTypeId | UIA_ComboBoxControlTypeId => "Feld",
        UIA_CheckBoxControlTypeId => "Haken",
        UIA_RadioButtonControlTypeId => "Auswahl",
        UIA_MenuItemControlTypeId => "Menü",
        UIA_TabItemControlTypeId => "Reiter",
        UIA_ListItemControlTypeId | UIA_TreeItemControlTypeId | UIA_DataItemControlTypeId => {
            "Zeile"
        }
        _ => return None,
    })
}

/// Mitten in Bildschirmpixeln.
pub fn lesen(fenster: HWND) -> windows::core::Result<Vec<Element>> {
    // SAFETY: COM für diesen Faden; alle Objekte fallen vor CoUninitialize.
    unsafe {
        CoInitializeEx(None, COINIT_MULTITHREADED).ok()?;
        let liste = abfragen(fenster);
        CoUninitialize();
        liste
    }
}

unsafe fn abfragen(fenster: HWND) -> windows::core::Result<Vec<Element>> {
    // SAFETY: dokumentierte Reihenfolge; alles kommt in einer Antwort (Cache).
    unsafe {
        let uia: IUIAutomation = CoCreateInstance(&CUIAutomation, None, CLSCTX_INPROC_SERVER)?;
        let cache = uia.CreateCacheRequest()?;
        for p in [
            UIA_NamePropertyId,
            UIA_ControlTypePropertyId,
            UIA_BoundingRectanglePropertyId,
        ] {
            cache.AddProperty(p)?;
        }
        let zu_sehen = uia.CreatePropertyCondition(UIA_IsOffscreenPropertyId, &false.into())?;
        let bedienbar = uia.CreateAndCondition(&zu_sehen, &uia.ControlViewCondition()?)?;
        let alle = uia.ElementFromHandle(fenster)?.FindAllBuildCache(
            TreeScope_Descendants,
            &bedienbar,
            &cache,
        )?;
        let mut aus = Vec::new();
        for i in 0..alle.Length()?.min(4000) {
            let e = alle.GetElement(i)?;
            let (Some(art), Ok(name), Ok(r)) = (
                e.CachedControlType().ok().and_then(art),
                e.CachedName(),
                e.CachedBoundingRectangle(),
            ) else {
                continue;
            };
            let name = name.to_string();
            let name = name.trim();
            if name.is_empty() || r.right - r.left < 4 || r.bottom - r.top < 4 {
                continue;
            }
            aus.push(Element {
                art,
                name: name.chars().take(60).collect(),
                mitte: (
                    f64::from(r.left + r.right) / 2.0,
                    f64::from(r.top + r.bottom) / 2.0,
                ),
            });
        }
        Ok(aus)
    }
}

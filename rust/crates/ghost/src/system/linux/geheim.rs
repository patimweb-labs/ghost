//! Der Schlüsselbund des Desktops (Secret Service: KWallet, GNOME Keyring).

use std::collections::HashMap;

use zbus::blocking::{Connection, Proxy};
use zbus::zvariant::{OwnedObjectPath, OwnedValue, Value};

const ZIEL: &str = "org.freedesktop.secrets";
const DIENST: &str = "org.freedesktop.Secret.Service";
const WURZEL: &str = "/org/freedesktop/secrets";

/// Sitzung, Parameter, Wert, Art.
type Geheimnis = (OwnedObjectPath, Vec<u8>, Vec<u8>, String);

struct Bund {
    bus: Connection,
    sitzung: OwnedObjectPath,
}

fn merkmale(konto: &str) -> HashMap<&str, &str> {
    HashMap::from([("dienst", "de.weppelmann.ghost"), ("konto", konto)])
}

impl Bund {
    fn oeffnen() -> zbus::Result<Self> {
        let bus = Connection::session()?;
        let (_, sitzung): (OwnedValue, OwnedObjectPath) = bus
            .call_method(
                Some(ZIEL),
                WURZEL,
                Some(DIENST),
                "OpenSession",
                &("plain", Value::from("")),
            )?
            .body()
            .deserialize()?;
        Ok(Self { bus, sitzung })
    }

    /// Lässt den Nutzer etwas bestätigen, wenn der Schlüsselbund es verlangt.
    fn bestaetigen(&self, frage: &OwnedObjectPath) -> zbus::Result<bool> {
        if frage.as_str() == "/" {
            return Ok(true);
        }
        let p = Proxy::new(
            &self.bus,
            ZIEL,
            frage.clone(),
            "org.freedesktop.Secret.Prompt",
        )?;
        let mut signale = p.receive_signal("Completed")?;
        p.call_method("Prompt", &("",))?;
        let Some(m) = signale.next() else {
            return Ok(false);
        };
        let (abgelehnt, _): (bool, OwnedValue) = m.body().deserialize()?;
        Ok(!abgelehnt)
    }

    fn entsperren(&self, was: &[OwnedObjectPath]) -> zbus::Result<bool> {
        let (_, frage): (Vec<OwnedObjectPath>, OwnedObjectPath) = self
            .bus
            .call_method(Some(ZIEL), WURZEL, Some(DIENST), "Unlock", &(was,))?
            .body()
            .deserialize()?;
        self.bestaetigen(&frage)
    }

    fn lesen(&self, konto: &str) -> zbus::Result<Option<String>> {
        let (offen, zu): (Vec<OwnedObjectPath>, Vec<OwnedObjectPath>) = self
            .bus
            .call_method(
                Some(ZIEL),
                WURZEL,
                Some(DIENST),
                "SearchItems",
                &(merkmale(konto),),
            )?
            .body()
            .deserialize()?;
        let eintrag = match (offen.into_iter().next(), zu.into_iter().next()) {
            (Some(e), _) => e,
            (None, Some(e)) if self.entsperren(std::slice::from_ref(&e))? => e,
            _ => return Ok(None),
        };
        let m = self.bus.call_method(
            Some(ZIEL),
            eintrag,
            Some("org.freedesktop.Secret.Item"),
            "GetSecret",
            &(&self.sitzung,),
        )?;
        let ((_, _, wert, _),): (Geheimnis,) = m.body().deserialize()?;
        Ok(String::from_utf8(wert).ok())
    }

    fn schreiben(&self, konto: &str, titel: &str, wert: &str) -> zbus::Result<bool> {
        // Der wirkliche Pfad, nicht der Alias: Den kennt nicht jeder Dienst.
        let sammlung: OwnedObjectPath = self
            .bus
            .call_method(Some(ZIEL), WURZEL, Some(DIENST), "ReadAlias", &("default",))?
            .body()
            .deserialize()?;
        if sammlung.as_str() == "/" {
            return Err(zbus::Error::Failure(
                "Es ist kein Standard-Schlüsselbund eingerichtet.".into(),
            ));
        }
        if !self.entsperren(std::slice::from_ref(&sammlung))? {
            return Ok(false);
        }
        let felder: HashMap<&str, Value> = HashMap::from([
            ("org.freedesktop.Secret.Item.Label", titel.into()),
            (
                "org.freedesktop.Secret.Item.Attributes",
                merkmale(konto).into(),
            ),
        ]);
        let geheimnis = (
            &self.sitzung,
            Vec::<u8>::new(),
            wert.as_bytes().to_vec(),
            "text/plain; charset=utf8",
        );
        let (_, frage): (OwnedObjectPath, OwnedObjectPath) = self
            .bus
            .call_method(
                Some(ZIEL),
                &sammlung,
                Some("org.freedesktop.Secret.Collection"),
                "CreateItem",
                &(felder, geheimnis, true),
            )?
            .body()
            .deserialize()?;
        self.bestaetigen(&frage)
    }
}

pub fn laden(konto: &str) -> Option<String> {
    Bund::oeffnen()
        .and_then(|b| b.lesen(konto))
        .unwrap_or_else(|f| {
            eprintln!("schlüsselbund: {f}");
            None
        })
}

pub fn sichern(konto: &str, titel: &str, wert: &str) -> Result<(), String> {
    match Bund::oeffnen().and_then(|b| b.schreiben(konto, titel, wert)) {
        Ok(true) => Ok(()),
        Ok(false) => Err("Der Schlüsselbund wurde nicht entsperrt.".into()),
        Err(f) => Err(format!("Der Schlüsselbund nimmt den Eintrag nicht an: {f}")),
    }
}

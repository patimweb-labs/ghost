//! Das Sprachmodell: Phonon-2.5 aus dem eigenen Spiegel `patimweb/phonon-2.5`
//! auf Hugging Face, dasselbe wie in Tonfeder. Der Mac rechnet mit CoreML,
//! Windows und Linux mit ONNX.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Datei {
    pub pfad: &'static str,
    pub bytes: u64,
    /// Muss vorhanden sein, damit das Modell startet (Lizenztexte nicht).
    pub noetig: bool,
}

const fn d(pfad: &'static str, bytes: u64) -> Datei {
    Datei {
        pfad,
        bytes,
        noetig: true,
    }
}

const fn beiwerk(pfad: &'static str, bytes: u64) -> Datei {
    Datei {
        pfad,
        bytes,
        noetig: false,
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Modell {
    pub id: &'static str,
    pub titel: &'static str,
    pub beschreibung: &'static str,
    /// Basis-URL, unter der die Modelldateien liegen.
    pub repo: &'static str,
    /// Ordner unter dem Modellverzeichnis.
    pub ordner: &'static str,
    pub dateien: &'static [Datei],
    /// Ob `SHA256SUMS` veröffentlicht ist und geprüft wird.
    pub pruefsummen: bool,
}

impl Modell {
    pub fn bytes(&self) -> u64 {
        self.dateien.iter().map(|d| d.bytes).sum()
    }

    pub fn url(&self, datei: &str) -> String {
        format!("{}/{}", self.repo.trim_end_matches('/'), datei)
    }
}

pub const PHONON_25: Modell = Modell {
    id: "phonon-2.5",
    titel: "Phonon-2.5",
    beschreibung: "25 Sprachen, rechnet lokal auf der Neural Engine",
    repo: "https://huggingface.co/patimweb/phonon-2.5/resolve/main/coreml",
    ordner: "Phonon-2.5-CoreML",
    pruefsummen: true,
    dateien: &[
        d("manifest.json", 577),
        d("decoder.bin", 13_301_279),
        beiwerk("SHA256SUMS", 1_982),
        beiwerk("NOTICE", 1_908),
        beiwerk("LICENSE-WEIGHTS-CC-BY-4.0.txt", 0),
        beiwerk("LICENSE-RUNTIME-Apache-2.0.txt", 0),
        d("Phonon-2.5.mlpackage/Manifest.json", 617),
        d(
            "Phonon-2.5.mlpackage/Data/com.apple.CoreML/model.mlmodel",
            2_500_522,
        ),
        d(
            "Phonon-2.5.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
            330_118_656,
        ),
    ],
};

/// Dieselben Gewichte als sherpa-onnx-Modell (int8), CC-BY-4.0.
pub const PHONON_25_ONNX: Modell = Modell {
    id: "phonon-2.5-onnx",
    titel: "Phonon-2.5",
    beschreibung: "25 Sprachen, rechnet lokal auf dem Prozessor",
    repo: "https://huggingface.co/patimweb/phonon-2.5/resolve/main/onnx",
    ordner: "sherpa-onnx-phonon-2.5-int8",
    pruefsummen: true,
    dateien: &[
        d("encoder.int8.onnx", 652_200_642),
        d("decoder.int8.onnx", 11_845_274),
        d("joiner.int8.onnx", 6_352_027),
        d("tokens.txt", 93_939),
        d("SHA256SUMS", 328),
        beiwerk("LICENSE.txt", 0),
    ],
};

/// Das Modell für diesen Rechner.
#[cfg(target_os = "macos")]
pub const MODELL: Modell = PHONON_25;
#[cfg(not(target_os = "macos"))]
pub const MODELL: Modell = PHONON_25_ONNX;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn groesse_passt_zur_veroeffentlichten_summe() {
        assert_eq!(PHONON_25.bytes(), 345_925_541);
        assert_eq!(PHONON_25_ONNX.bytes(), 670_492_210);
    }
}

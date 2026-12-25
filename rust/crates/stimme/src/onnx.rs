//! Phonon-2.5 als ONNX über sherpa-onnx auf der CPU (aus Tonfeder).

use std::path::Path;
use std::sync::Mutex;

use sherpa_onnx::{OfflineRecognizer, OfflineRecognizerConfig, OfflineTransducerModelConfig};

use crate::aufnahme::TARGET_RATE;

const RATE: i32 = TARGET_RATE as i32;

pub struct Innen {
    erkenner: Mutex<OfflineRecognizer>,
}

impl Innen {
    pub fn laden(
        ordner: &Path,
        fortschritt: &mut dyn FnMut(&str, Option<f32>),
    ) -> Result<Self, String> {
        fortschritt("Modell wird geladen …", None);
        let datei = |name: &str| Some(ordner.join(name).to_string_lossy().into_owned());
        // Vier Fäden sind schneller als alle Kerne: Die Effizienzkerne bremsen.
        let faeden = std::thread::available_parallelism()
            .map(|n| n.get().min(4) as i32)
            .unwrap_or(2);
        let mut c = OfflineRecognizerConfig::default();
        let m = &mut c.model_config;
        m.transducer = OfflineTransducerModelConfig {
            encoder: datei("encoder.int8.onnx"),
            decoder: datei("decoder.int8.onnx"),
            joiner: datei("joiner.int8.onnx"),
        };
        m.tokens = datei("tokens.txt");
        m.model_type = Some("nemo_transducer".into());
        m.num_threads = faeden;
        c.feat_config.sample_rate = RATE;
        let erkenner = OfflineRecognizer::create(&c)
            .ok_or("Die Modelldateien sind unvollständig oder beschädigt.")?;
        // Warmlaufen, damit der erste Auftrag nicht wartet.
        let s = erkenner.create_stream();
        s.accept_waveform(RATE, &vec![0.0; RATE as usize]);
        erkenner.decode(&s);
        Ok(Self {
            erkenner: Mutex::new(erkenner),
        })
    }

    pub fn erkennen(&self, samples: &[f32]) -> Result<String, String> {
        let e = self.erkenner.lock().map_err(|_| "Erkenner blockiert")?;
        let s = e.create_stream();
        s.accept_waveform(RATE, samples);
        e.decode(&s);
        Ok(s.get_result().map(|r| r.text).unwrap_or_default())
    }
}

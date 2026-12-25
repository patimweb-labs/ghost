//! macOS: die App muss die Swift-Brücke um Phonon zur Laufzeit finden — im
//! Build-Ordner (Entwicklung) und im Bündel unter Contents/Frameworks.

fn main() {
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        println!("cargo:rerun-if-changed=../../packaging/windows/ghost.ico");
        let mut r = winresource::WindowsResource::new();
        r.set_icon("../../packaging/windows/ghost.ico");
        if let Err(f) = r.compile() {
            println!("cargo:warning=Die EXE bleibt ohne Icon: {f}");
        }
    }
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("macos") {
        return;
    }
    if let Ok(ordner) = std::env::var("DEP_PHONONBRUECKE_BRUECKE") {
        println!("cargo:rustc-link-arg=-Wl,-rpath,{ordner}");
    }
    println!("cargo:rustc-link-arg=-Wl,-rpath,@executable_path/../Frameworks");
}

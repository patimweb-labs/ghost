import AppKit

let delegat = MainActor.assumeIsolated { Delegat() }
MainActor.assumeIsolated {
    let a = NSApplication.shared
    a.delegate = delegat
    a.setActivationPolicy(.accessory)
    a.run()
}

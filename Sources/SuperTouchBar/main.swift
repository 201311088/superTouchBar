import Cocoa

// SPM executable entry. We construct NSApplication manually so we can run as
// an LSUIElement-style accessory without a bundled Info.plist (handy for dev).
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

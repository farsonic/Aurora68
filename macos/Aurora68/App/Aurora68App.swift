// SPDX-License-Identifier: MPL-2.0
//
// Aurora68App.swift - Aurora68 as a native Mac application (docs/native/01-plan.md, phase 3): the Power Macintosh
// G3 of emu68/src/ppcsys in a window, without QEMU or a Pi kernel. The machine is the engine library
// (engine/aurora_engine.h), which runs it on a thread of its own; this file is only the Mac around it: the
// settings, the window that shows the picture, the keyboard and the mouse, the menus.
//
// The keyboard goes to the Macintosh whenever the window is in front. The mouse is the Macintosh's once the
// window has been clicked: the pointer is hidden and held, and its movements go to the guest as an ADB mouse's;
// Control-Command gives it back. While the mouse is held, Command-key combinations go to the guest too; otherwise
// the application's menus take the ones they have.
//
// Built by build-app.sh with swiftc alone (no Xcode project): macOS 12 or later.

import AppKit
import SwiftUI

// MARK: - Settings

let ramChoices: [UInt32] = [64, 128, 192, 256, 384, 512, 768]

final class Settings: ObservableObject {
    private static let d = UserDefaults.standard
    @Published var rom: String = Settings.d.string(forKey: "rom") ?? "" { didSet { Settings.d.set(rom, forKey: "rom") } }
    @Published var cd: String = Settings.d.string(forKey: "cd") ?? "" { didSet { Settings.d.set(cd, forKey: "cd") } }
    @Published var hd: String = Settings.d.string(forKey: "hd") ?? "" { didSet { Settings.d.set(hd, forKey: "hd") } }
    @Published var hd2: String = Settings.d.string(forKey: "hd2") ?? "" { didSet { Settings.d.set(hd2, forKey: "hd2") } }
    @Published var ram: Int = Settings.d.object(forKey: "ram") as? Int ?? 256 { didSet { Settings.d.set(ram, forKey: "ram") } }
    @Published var speed: Int = Settings.d.object(forKey: "speed") as? Int ?? 0 { didSet { Settings.d.set(speed, forKey: "speed") } }
    @Published var jit: Bool = Settings.d.object(forKey: "jit") as? Bool ?? false { didSet { Settings.d.set(jit, forKey: "jit") } }
    @Published var hdReadOnly: Bool = Settings.d.object(forKey: "hdReadOnly") as? Bool ?? false { didSet { Settings.d.set(hdReadOnly, forKey: "hdReadOnly") } }
    @Published var largeModes: Bool = Settings.d.object(forKey: "largeModes") as? Bool ?? false { didSet { Settings.d.set(largeModes, forKey: "largeModes") } }
    @Published var smooth: Bool = Settings.d.object(forKey: "smooth") as? Bool ?? false { didSet { Settings.d.set(smooth, forKey: "smooth") } }
    @Published var running = false         // not kept: whether the Macintosh runs now

    // NVRAM and parameter RAM live here between runs (two files: nvram, nvram.pram)
    static var supportFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Aurora68", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

struct FileRow: View {
    let title: String
    @Binding var path: String
    var optional = true
    var body: some View {
        HStack {
            Text(title).frame(width: 110, alignment: .trailing)
            TextField(optional ? "none" : "required", text: $path)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 320)
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = false
                if panel.runModal() == .OK, let url = panel.url {
                    path = url.path
                }
            }
            if optional {
                Button("Clear") { path = "" }.disabled(path.isEmpty)
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: Settings
    let start: () -> Void
    let stop: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Power Macintosh G3").font(.headline)
            FileRow(title: "ROM", path: $settings.rom, optional: false)
            Text("The Beige G3's 4 MB ROM, checksum 79D68D63 (yours: it is not part of Aurora68).")
                .font(.caption).foregroundColor(.secondary).padding(.leading, 118)
            FileRow(title: "CD-ROM", path: $settings.cd)
            Text("A disc image of 2048-byte sectors (.iso, .cdr, .toast), for example a Mac OS 9 install CD.")
                .font(.caption).foregroundColor(.secondary).padding(.leading, 118)
            FileRow(title: "Hard disk", path: $settings.hd)
            FileRow(title: "Second disk", path: $settings.hd2)
            HStack {
                Text("Memory").frame(width: 110, alignment: .trailing)
                Picker("", selection: $settings.ram) {
                    ForEach(ramChoices, id: \.self) { mib in
                        Text("\(mib) MB").tag(Int(mib))
                    }
                }
                .labelsHidden()
                .frame(width: 120)
            }
            HStack {
                Text("Speed").frame(width: 110, alignment: .trailing)
                Picker("", selection: $settings.speed) {
                    Text("A G3/233, or as fast as this Mac can").tag(0)
                    Text("33 MIPS").tag(33)
                    Text("67 MIPS (a G3/233)").tag(67)
                    Text("100 MIPS").tag(100)
                    Text("200 MIPS").tag(200)
                }
                .labelsHidden()
                .frame(width: 300)
            }
            HStack {
                Text("").frame(width: 110)
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("PowerPC translator (faster; experimental)", isOn: $settings.jit)
                    Toggle("Keep the hard disks unchanged (writes are lost at Stop)", isOn: $settings.hdReadOnly)
                    Toggle("Offer 1600×1200 and 1920×1080 in the Monitors control panel", isOn: $settings.largeModes)
                    Toggle("Smooth the picture when it is scaled", isOn: $settings.smooth)
                }
            }
            Text("Changes take effect at the next Start.")
                .font(.caption).foregroundColor(.secondary).padding(.leading, 118)
            HStack {
                Spacer()
                if settings.running {
                    Text("The Macintosh is running.").foregroundColor(.secondary)
                    Button("Stop") { stop() }
                } else {
                    Button("Start") { start() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(settings.rom.isEmpty)
                }
            }
            .padding(.top, 6)
        }
        .padding(20)
        .frame(minWidth: 640)
    }
}

// MARK: - The log

// Lines from the machine's thread, into ~/Library/Logs/Aurora68.log and the last few kept for the log window
final class Log {
    static let shared = Log()
    private let lock = NSLock()
    private var handle: FileHandle?
    private(set) var lines: [String] = []
    let url: URL

    init() {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        url = logs.appendingPathComponent("Aurora68.log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
    }

    func add(_ line: String) {
        lock.lock()
        lines.append(line)
        if lines.count > 2000 {
            lines.removeFirst(lines.count - 2000)
        }
        handle?.write((line + "\n").data(using: .utf8) ?? Data())
        lock.unlock()
    }

    func text() -> String {
        lock.lock()
        defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }
}

private let logCallback: AuroraLogFn = { _, line in
    if let line = line {
        Log.shared.add(String(cString: line))
    }
}

// MARK: - Keys

// macOS's virtual key codes are ADB's for almost every key (they began as ADB's). The ones that differ: the arrows
// and the left Control key, and the right-hand modifiers, which ADB keyboards report as the left ones.
func adbCode(forKeyCode code: UInt16) -> UInt8? {
    switch code {
    case 0x7B: return 0x3B      // left arrow
    case 0x7C: return 0x3C      // right arrow
    case 0x7D: return 0x3D      // down arrow
    case 0x7E: return 0x3E      // up arrow
    case 0x3B: return 0x36      // Control
    case 0x3E: return 0x36      // right Control
    case 0x3C: return 0x38      // right Shift
    case 0x3D: return 0x3A      // right Option
    case 0x36: return 0x37      // right Command
    case 0x3F: return nil       // fn: no ADB key
    case 0x00...0x7F: return UInt8(code)
    default: return nil
    }
}

// The modifier keys, each with its device-dependent flag (IOLLEvent.h's NX_DEVICE...KEYMASK): flagsChanged says
// only that some modifier changed; the flag says whether this one is down now
let modifierMasks: [UInt16: UInt] = [
    0x38: 0x0002,   // left Shift
    0x3C: 0x0004,   // right Shift
    0x3B: 0x0001,   // left Control
    0x3E: 0x2000,   // right Control
    0x3A: 0x0020,   // left Option
    0x3D: 0x0040,   // right Option
    0x37: 0x0008,   // left Command
    0x36: 0x0010,   // right Command
]

// MARK: - The screen

final class ScreenView: NSView {
    var machine: OpaquePointer?
    private var pixels = [UInt32](repeating: 0, count: 1920 * 1200)
    private var lastSequence: UInt32 = 0
    private(set) var frameSize = NSSize(width: 0, height: 0)
    private var captured = false
    private var buttonDown = false
    private var restX: CGFloat = 0
    private var restY: CGFloat = 0
    var onSizeChange: ((NSSize) -> Void)?
    var onCaptureChange: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.contentsGravity = .resizeAspect
        layer?.magnificationFilter = .nearest
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    var smooth = false {
        didSet {
            layer?.magnificationFilter = smooth ? .linear : .nearest
        }
    }

    // Called 60 times a second: a new picture, if the engine has one
    func refresh() {
        guard let machine = machine else {
            return
        }
        var width: UInt32 = 0
        var height: UInt32 = 0
        let sequence = aurora_frame(machine, nil, 0, &width, &height)
        if sequence == 0 || sequence == lastSequence || width == 0 || height == 0 {
            return
        }
        let count = Int(width) * Int(height)
        if pixels.count < count {
            pixels = [UInt32](repeating: 0, count: count)
        }
        let got = pixels.withUnsafeMutableBufferPointer { buffer in
            aurora_frame(machine, buffer.baseAddress, buffer.count, &width, &height)
        }
        if got == 0 {
            return
        }
        lastSequence = got
        // 0x00RRGGBB words in this Mac's (little-endian) order: bytes B, G, R, x
        let data = pixels.withUnsafeBufferPointer { buffer in
            Data(bytes: buffer.baseAddress!, count: Int(width) * Int(height) * 4)
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: Int(width), height: Int(height), bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: Int(width) * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue |
                                                           CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false,
                                  intent: .defaultIntent) else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = image
        CATransaction.commit()
        let size = NSSize(width: CGFloat(width), height: CGFloat(height))
        if size != frameSize {
            frameSize = size
            onSizeChange?(size)
        }
    }

    func clear() {
        lastSequence = 0
        frameSize = NSSize(width: 0, height: 0)
        layer?.contents = nil
    }

    // MARK: the mouse

    func holdMouse() {
        if captured || machine == nil {
            return
        }
        captured = true
        restX = 0
        restY = 0
        NSCursor.hide()
        CGAssociateMouseAndMouseCursorPosition(0)
        onCaptureChange?(true)
    }

    func freeMouse() {
        if !captured {
            return
        }
        captured = false
        if buttonDown, let machine = machine {
            buttonDown = false
            aurora_mouse(machine, 0, 0, 0)
        }
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
        onCaptureChange?(false)
    }

    var isCaptured: Bool { captured }

    private func move(_ event: NSEvent) {
        guard captured, let machine = machine else {
            return
        }
        restX += event.deltaX
        restY += event.deltaY
        let dx = Int32(restX.rounded(.towardZero))
        let dy = Int32(restY.rounded(.towardZero))
        restX -= CGFloat(dx)
        restY -= CGFloat(dy)
        if dx != 0 || dy != 0 {
            aurora_mouse(machine, dx, dy, buttonDown ? 1 : 0)
        }
    }

    override func mouseDown(with event: NSEvent) {
        _ = window?.makeFirstResponder(self)
        if !captured {
            holdMouse()
            return
        }
        buttonDown = true
        if let machine = machine {
            aurora_mouse(machine, 0, 0, 1)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if captured && buttonDown {
            buttonDown = false
            if let machine = machine {
                aurora_mouse(machine, 0, 0, 0)
            }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        move(event)
    }

    override func mouseDragged(with event: NSEvent) {
        move(event)
    }

    // The one-button Macintosh: the right button is the button with Control held
    override func rightMouseDown(with event: NSEvent) {
        guard captured, let machine = machine else {
            return
        }
        aurora_key(machine, 0x36, 1)
        buttonDown = true
        aurora_mouse(machine, 0, 0, 1)
    }

    override func rightMouseUp(with event: NSEvent) {
        guard captured, let machine = machine else {
            return
        }
        buttonDown = false
        aurora_mouse(machine, 0, 0, 0)
        aurora_key(machine, 0x36, 0)
    }

    override func rightMouseDragged(with event: NSEvent) {
        move(event)
    }

    // MARK: the keyboard

    override func keyDown(with event: NSEvent) {
        guard let machine = machine else {
            return
        }
        if event.isARepeat {
            return              // the Macintosh repeats keys itself
        }
        if let code = adbCode(forKeyCode: event.keyCode) {
            aurora_key(machine, code, 1)
            // AppKit sends no key-up while Command is held: the guest gets the release at once
            if event.modifierFlags.contains(.command) {
                aurora_key(machine, code, 0)
            }
        }
    }

    override func keyUp(with event: NSEvent) {
        guard let machine = machine, let code = adbCode(forKeyCode: event.keyCode) else {
            return
        }
        aurora_key(machine, code, 0)
    }

    override func flagsChanged(with event: NSEvent) {
        let flags = event.modifierFlags
        if captured && flags.contains(.control) && flags.contains(.command) {
            freeMouse()
        }
        guard let machine = machine else {
            return
        }
        if event.keyCode == 0x39 {
            // Caps Lock locks on the ADB keyboard too: down while it is on
            aurora_key(machine, 0x39, flags.contains(.capsLock) ? 1 : 0)
            return
        }
        guard let mask = modifierMasks[event.keyCode], let code = adbCode(forKeyCode: event.keyCode) else {
            return
        }
        aurora_key(machine, code, (flags.rawValue & mask) != 0 ? 1 : 0)
    }

    // Command-key combinations: the guest's while the mouse is held, else the menus' (and the guest's when no
    // menu item has them)
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if captured && machine != nil && window?.firstResponder === self {
            if event.type == .keyDown {
                keyDown(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

// MARK: - The application

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let settings = Settings()
    var window: NSWindow!
    var screen: ScreenView!
    var machine: OpaquePointer?
    var timer: Timer?
    var statusTick = 0
    var settingsWindow: NSWindow?
    var logWindow: NSWindow?
    var logView: NSTextView?
    var paused = false
    var quitting = false
    var pauseItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        makeMenus()
        screen = ScreenView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        screen.smooth = settings.smooth
        screen.onSizeChange = { [weak self] size in self?.fit(size) }
        screen.onCaptureChange = { [weak self] _ in self?.updateTitle() }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
                          defer: false)
        window.contentView = screen
        window.acceptsMouseMovedEvents = true
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        _ = window.setFrameAutosaveName("Aurora68Screen")
        updateTitle()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        NSApp.activate(ignoringOtherApps: true)
        showSettings()
    }

    // The application stays when its windows are closed; the Dock icon brings the right one back
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if machine != nil {
                window.makeKeyAndOrderFront(nil)
            } else {
                showSettings()
            }
        }
        return true
    }

    // The screen window's close button stops the Macintosh
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === window {
            stop()
            return false        // stop() has taken it away already
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        quitting = true
        stop()
    }

    func windowDidResignKey(_ notification: Notification) {
        if (notification.object as? NSWindow) === window {
            screen.freeMouse()
        }
    }

    // MARK: running

    @objc func start() {
        if machine != nil {
            return
        }
        var config = AuroraPpcConfig()
        let storage = Settings.supportFolder.appendingPathComponent("nvram").path
        let strings = [settings.rom, settings.cd, settings.hd, settings.hd2, storage].map { path -> UnsafeMutablePointer<CChar>? in
            path.isEmpty ? nil : strdup((path as NSString).expandingTildeInPath)
        }
        defer {
            strings.forEach { free($0) }
        }
        config.rom_path = UnsafePointer(strings[0])
        config.cd_path = UnsafePointer(strings[1])
        config.hd_path = UnsafePointer(strings[2])
        config.hd2_path = UnsafePointer(strings[3])
        config.storage_path = UnsafePointer(strings[4])
        config.ram_mib = UInt32(settings.ram)
        config.speed = UInt32(settings.speed)
        config.jit = settings.jit ? 1 : 0
        config.hd_read_only = settings.hdReadOnly ? 1 : 0
        config.large_modes = settings.largeModes ? 1 : 0
        var error = [CChar](repeating: 0, count: 512)
        guard let made = aurora_ppc_create(&config, &error, error.count) else {
            alert("The Macintosh cannot be started", String(cString: error))
            return
        }
        Log.shared.add("[app] starting: \(settings.ram) MB, ROM \(settings.rom)")
        aurora_set_log(made, logCallback, nil)
        if aurora_start(made) != 0 {
            aurora_destroy(made)
            alert("The Macintosh cannot be started", "Its thread could not be made.")
            return
        }
        machine = made
        settings.running = true
        screen.machine = made
        screen.smooth = settings.smooth
        paused = false
        pauseItem?.title = "Pause"
        settingsWindow?.orderOut(nil)
        window.makeKeyAndOrderFront(nil)
        _ = window.makeFirstResponder(screen)
        updateTitle()
    }

    @objc func stop() {
        guard let running = machine else {
            return
        }
        screen.freeMouse()
        screen.machine = nil
        machine = nil
        aurora_destroy(running)        // waits for its thread; NVRAM and PRAM are saved
        settings.running = false
        screen.clear()
        updateTitle()
        window.orderOut(nil)
        if !quitting {
            showSettings()
        }
    }

    @objc func restart() {
        if let machine = machine {
            aurora_reset(machine)
        } else {
            start()
        }
    }

    @objc func togglePause() {
        guard let machine = machine else {
            return
        }
        paused.toggle()
        aurora_pause(machine, paused ? 1 : 0)
        pauseItem?.title = paused ? "Continue" : "Pause"
        updateTitle()
    }

    @objc func insertDisc() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.message = "A disc image of 2048-byte sectors (.iso, .cdr, .toast)"
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        settings.cd = url.path
        guard let machine = machine else {
            return
        }
        var error = [CChar](repeating: 0, count: 512)
        if aurora_insert_cd(machine, url.path, &error, error.count) != 0 {
            alert("The disc cannot be used", String(cString: error))
        }
    }

    @objc func ejectDisc() {
        settings.cd = ""
        if let machine = machine {
            var error = [CChar](repeating: 0, count: 64)
            _ = aurora_insert_cd(machine, nil, &error, error.count)
        }
    }

    // A disk of zeros, for the Mac OS installer's Drive Setup to initialise
    @objc func newDisk() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Macintosh HD.img"
        panel.message = "A blank hard disk image (Drive Setup on the Mac OS CD initialises it)"
        let sizes = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 200, height: 26), pullsDown: false)
        for gib in [1, 2, 4, 8] {            // a Beige G3 starts only from a volume within the first 8 GB
            sizes.addItem(withTitle: "\(gib) GB")
            sizes.lastItem?.tag = gib
        }
        sizes.selectItem(withTag: 2)
        panel.accessoryView = sizes
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        let bytes = UInt64(sizes.selectedTag()) << 30
        if FileManager.default.createFile(atPath: url.path, contents: nil),
           let handle = try? FileHandle(forWritingTo: url) {
            handle.truncateFile(atOffset: bytes)          // sparse: takes room only as the guest writes
            handle.closeFile()
            attachDisk(url.path)
        } else {
            alert("The disk image cannot be made", url.path)
        }
    }

    // A new disk goes in the first free place; with the Macintosh running, it is fitted now and found at a restart
    func attachDisk(_ path: String) {
        var which: Int32 = 0
        if settings.hd.isEmpty || settings.hd == path {
            settings.hd = path
        } else if settings.hd2.isEmpty || settings.hd2 == path {
            settings.hd2 = path
            which = 1
        } else {
            alert("Both hard disk places are in use",
                  "The new disk image was made, but not attached. Choose it as a hard disk in Settings to use it.")
            return
        }
        guard let machine = machine else {
            return
        }
        var error = [CChar](repeating: 0, count: 512)
        if aurora_set_disk(machine, which, path, &error, error.count) != 0 {
            alert("The disk cannot be attached", String(cString: error))
            return
        }
        let ask = NSAlert()
        ask.messageText = "Restart the Macintosh now?"
        ask.informativeText = "The new disk is found when the Macintosh starts. It starts again from the CD; open " +
            "Drive Setup (in the CD's Utilities folder) to initialise the disk, then run Mac OS Install."
        ask.addButton(withTitle: "Restart")
        ask.addButton(withTitle: "Later")
        if ask.runModal() == .alertFirstButtonReturn {
            aurora_reset(machine)
        }
    }

    // MARK: the window

    func tick() {
        screen.refresh()
        statusTick += 1
        if statusTick % 30 == 0 {
            // Shut Down in the guest closes the window as Stop does; a fatal error stays on screen with its reason
            if let machine = machine {
                var status = AuroraStatus()
                aurora_status(machine, &status)
                let why = withUnsafeBytes(of: status.why) { raw in
                    String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
                }
                if status.stopped != 0 && why == "switched off" {
                    stop()
                    return
                }
            }
            updateTitle()
            if let view = logView, logWindow?.isVisible == true {
                view.string = Log.shared.text()
                view.scrollToEndOfDocument(nil)
            }
        }
    }

    func updateTitle() {
        var parts = ["Aurora68"]
        if let machine = machine {
            var status = AuroraStatus()
            aurora_status(machine, &status)
            if status.stopped != 0 {
                let why = withUnsafeBytes(of: status.why) { raw in
                    String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
                }
                parts.append("stopped: \(why)")
            } else if paused {
                parts.append("paused")
            } else {
                if screen.frameSize.width > 0 {
                    parts.append("\(Int(screen.frameSize.width))×\(Int(screen.frameSize.height))")
                }
                if status.mips > 0 {
                    parts.append("\(status.mips) MIPS")
                }
            }
            if screen.isCaptured {
                parts.append("Control-Command releases the mouse")
            }
        } else {
            parts.append("not running (Machine ▸ Start)")
        }
        window.title = parts.joined(separator: " — ")
    }

    // The window takes the guest's size, as large as fits at whole multiples
    func fit(_ size: NSSize) {
        guard size.width > 0, size.height > 0, let visible = window.screen?.visibleFrame else {
            return
        }
        window.contentAspectRatio = size
        var scale: CGFloat = 1
        while size.width * (scale + 1) <= visible.width - 40 && size.height * (scale + 1) <= visible.height - 60 &&
                scale < 2 {
            scale += 1
        }
        if size.width > visible.width - 40 || size.height > visible.height - 60 {
            scale = min((visible.width - 40) / size.width, (visible.height - 60) / size.height)
        }
        setContentSize(NSSize(width: size.width * scale, height: size.height * scale))
    }

    func setContentSize(_ content: NSSize) {
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: content))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true, animate: false)
    }

    @objc func actualSize() {
        if screen.frameSize.width > 0 {
            setContentSize(screen.frameSize)
        }
    }

    @objc func doubleSize() {
        if screen.frameSize.width > 0 {
            setContentSize(NSSize(width: screen.frameSize.width * 2, height: screen.frameSize.height * 2))
        }
    }

    @objc func toggleSmooth() {
        settings.smooth.toggle()
        screen.smooth = settings.smooth
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(settings: settings, start: { [weak self] in _ = self?.start() },
                                    stop: { [weak self] in _ = self?.stop() })
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Aurora68"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        screen.freeMouse()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func showLog() {
        if logWindow == nil {
            let scroll = NSTextView.scrollableTextView()
            let view = scroll.documentView as! NSTextView
            view.isEditable = false
            view.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 420),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.title = "Aurora68 Log — \(Log.shared.url.path)"
            w.contentView = scroll
            w.isReleasedWhenClosed = false
            logWindow = w
            logView = view
        }
        logView?.string = Log.shared.text()
        logView?.scrollToEndOfDocument(nil)
        logWindow?.center()
        logWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func releaseMouse() {
        screen.freeMouse()
    }

    func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    // MARK: menus

    func makeMenus() {
        let bar = NSMenu()
        func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "",
                 _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = action == nil ? nil : self
            menu.addItem(item)
            return item
        }
        func top(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            item.submenu = menu
            bar.addItem(item)
            return menu
        }

        let app = top("Aurora68")
        let about = NSMenuItem(title: "About Aurora68",
                               action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(about)
        app.addItem(.separator())
        _ = add(app, "Settings…", #selector(showSettings), ",")
        app.addItem(.separator())
        let hide = NSMenuItem(title: "Hide Aurora68", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(hide)
        app.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Aurora68", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.addItem(quit)

        let machineMenu = top("Machine")
        _ = add(machineMenu, "Start", #selector(start), "r")
        _ = add(machineMenu, "Restart", #selector(restart), "r", [.command, .option])
        pauseItem = add(machineMenu, "Pause", #selector(togglePause), "p", [.command, .option])
        _ = add(machineMenu, "Stop", #selector(stop), ".")
        _ = add(machineMenu, "Settings…", #selector(showSettings), "")
        machineMenu.addItem(.separator())
        _ = add(machineMenu, "Insert Disc…", #selector(insertDisc), "o")
        _ = add(machineMenu, "Eject Disc", #selector(ejectDisc), "e")
        _ = add(machineMenu, "New Blank Disk Image…", #selector(newDisk), "n", [.command, .option])
        machineMenu.addItem(.separator())
        _ = add(machineMenu, "Release the Mouse", #selector(releaseMouse), "")
        _ = add(machineMenu, "Log", #selector(showLog), "l", [.command, .option])

        let view = top("View")
        _ = add(view, "Actual Size", #selector(actualSize), "1")
        _ = add(view, "Double Size", #selector(doubleSize), "2")
        _ = add(view, "Smooth Scaling", #selector(toggleSmooth), "")

        let windowMenu = top("Window")
        let minimise = NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)),
                                  keyEquivalent: "m")
        windowMenu.addItem(minimise)
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = bar
    }
}

@main
enum Aurora68Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}

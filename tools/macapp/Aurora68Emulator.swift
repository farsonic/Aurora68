// SPDX-License-Identifier: MPL-2.0
//
// Aurora68Emulator.swift - "Aurora68 Emulator", a Mac application that runs an Aurora68 kernel8.img in QEMU's
// Raspberry Pi 3 model, so a change can be tried on the development Mac before the card goes into a Pi.
//
// Written 5 December 2026 at the owner's request: one application for both machines (the 68k Macintosh and the
// Power Macintosh, chosen with a switch), settings for memory, screen size, the ROM, the disk images and file
// sharing. The application only collects settings and shows the log; aurora68-qemu.py (in the bundle's Resources)
// prepares the files and starts QEMU and the network helper (tools/pinet.py), and can be run without the
// application. QEMU itself comes from Homebrew ("brew install qemu"); the ROMs, disk images and the Raspberry Pi
// device tree are the user's or fetched on first use, never in the bundle.
//
// Built by build-app.sh with swiftc alone (no Xcode project): macOS 12 or later.

import AppKit
import SwiftUI

// MARK: - Settings

enum Machine: String, CaseIterable, Identifiable {
    case m68k = "68k"
    case ppc = "ppc"
    var id: String { rawValue }
    var title: String { self == .m68k ? "68k Macintosh" : "Power Macintosh" }
}

let screenSizes = ["512x342", "640x480", "800x600", "1024x768", "1152x870", "1280x720", "1280x1024", "1440x900",
                   "1600x900", "1920x1080"]
let ram68kChoices = [0, 8, 16, 32, 64, 128]
let ramPPCChoices = [0, 64, 128, 192, 256, 384, 512]

final class Settings: ObservableObject {
    private static let d = UserDefaults.standard
    @Published var machine: String = Settings.d.string(forKey: "machine") ?? Machine.m68k.rawValue { didSet { Settings.d.set(machine, forKey: "machine") } }
    @Published var kernel: String = Settings.d.string(forKey: "kernel") ?? "" { didSet { Settings.d.set(kernel, forKey: "kernel") } }
    @Published var qemu: String = Settings.d.string(forKey: "qemu") ?? "" { didSet { Settings.d.set(qemu, forKey: "qemu") } }
    @Published var screen: String = Settings.d.string(forKey: "screen") ?? "1024x768" { didSet { Settings.d.set(screen, forKey: "screen") } }
    @Published var rom68k: String = Settings.d.string(forKey: "rom68k") ?? "" { didSet { Settings.d.set(rom68k, forKey: "rom68k") } }
    @Published var declrom: String = Settings.d.string(forKey: "declrom") ?? "" { didSet { Settings.d.set(declrom, forKey: "declrom") } }
    @Published var disk68k: String = Settings.d.string(forKey: "disk68k") ?? "" { didSet { Settings.d.set(disk68k, forKey: "disk68k") } }
    @Published var disk68k2: String = Settings.d.string(forKey: "disk68k2") ?? "" { didSet { Settings.d.set(disk68k2, forKey: "disk68k2") } }
    @Published var ram68k: Int = Settings.d.object(forKey: "ram68k") as? Int ?? 0 { didSet { Settings.d.set(ram68k, forKey: "ram68k") } }
    @Published var extra68k: String = Settings.d.string(forKey: "extra68k") ?? "" { didSet { Settings.d.set(extra68k, forKey: "extra68k") } }
    @Published var romPPC: String = Settings.d.string(forKey: "romPPC") ?? "" { didSet { Settings.d.set(romPPC, forKey: "romPPC") } }
    @Published var diskPPC: String = Settings.d.string(forKey: "diskPPC") ?? "" { didSet { Settings.d.set(diskPPC, forKey: "diskPPC") } }
    @Published var cdPPC: String = Settings.d.string(forKey: "cdPPC") ?? "" { didSet { Settings.d.set(cdPPC, forKey: "cdPPC") } }
    @Published var ramPPC: Int = Settings.d.object(forKey: "ramPPC") as? Int ?? 0 { didSet { Settings.d.set(ramPPC, forKey: "ramPPC") } }
    @Published var jit: Bool = Settings.d.object(forKey: "jit") as? Bool ?? true { didSet { Settings.d.set(jit, forKey: "jit") } }
    @Published var extraPPC: String = Settings.d.string(forKey: "extraPPC") ?? "" { didSet { Settings.d.set(extraPPC, forKey: "extraPPC") } }
    @Published var zoom: Bool = Settings.d.object(forKey: "zoom") as? Bool ?? true { didSet { Settings.d.set(zoom, forKey: "zoom") } }
    @Published var smooth: Bool = Settings.d.object(forKey: "smooth") as? Bool ?? true { didSet { Settings.d.set(smooth, forKey: "smooth") } }
    @Published var fullScreen: Bool = Settings.d.object(forKey: "fullScreen") as? Bool ?? false { didSet { Settings.d.set(fullScreen, forKey: "fullScreen") } }
    @Published var network: Bool = Settings.d.object(forKey: "network") as? Bool ?? true { didSet { Settings.d.set(network, forKey: "network") } }
    @Published var fileSharing: Bool = Settings.d.object(forKey: "fileSharing") as? Bool ?? true { didSet { Settings.d.set(fileSharing, forKey: "fileSharing") } }
    @Published var remote: Bool = Settings.d.object(forKey: "remote") as? Bool ?? false { didSet { Settings.d.set(remote, forKey: "remote") } }
    @Published var remotePort: Int = Settings.d.object(forKey: "remotePort") as? Int ?? 18068 { didSet { Settings.d.set(remotePort, forKey: "remotePort") } }
    @Published var remoteToken: String = Settings.d.string(forKey: "remoteToken") ?? "aurora68" { didSet { Settings.d.set(remoteToken, forKey: "remoteToken") } }

    var json: [String: Any] {
        [
            "machine": machine, "kernel": kernel, "qemu": qemu, "screen": screen,
            "rom68k": rom68k, "declrom": declrom, "disk68k": disk68k, "disk68k2": disk68k2, "ram68k": ram68k,
            "extra68k": extra68k, "romPPC": romPPC, "diskPPC": diskPPC, "cdPPC": cdPPC, "ramPPC": ramPPC,
            "jit": jit, "extraPPC": extraPPC, "zoom": zoom, "smooth": smooth, "fullScreen": fullScreen, "network": network, "fileSharing": fileSharing, "remote": remote,
            "remotePort": remotePort, "remoteToken": remoteToken,
        ]
    }
}

// MARK: - The runner process

final class Runner: ObservableObject {
    @Published var running = false
    @Published var log = ""
    private var process: Process?
    private let maxLog = 400_000

    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Aurora68 Emulator", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func start(_ settings: Settings) {
        guard !running else { return }
        let resources = Bundle.main.resourceURL!
        let script = resources.appendingPathComponent("aurora68-qemu.py")
        let settingsURL = Runner.supportDir.appendingPathComponent("settings.json")
        do {
            let data = try JSONSerialization.data(withJSONObject: settings.json, options: [.prettyPrinted])
            try data.write(to: settingsURL)
        } catch {
            append("[app] could not write the settings: \(error.localizedDescription)\n")
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = [script.path, "--settings", settingsURL.path, "--resources", resources.path]
        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty, let s = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) else { return }
            DispatchQueue.main.async { self?.append(s) }
        }
        p.terminationHandler = { [weak self] proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                self?.running = false
                self?.process = nil
                self?.append("[app] stopped (status \(proc.terminationStatus))\n")
            }
        }
        log = ""
        do {
            try p.run()
            process = p
            running = true
        } catch {
            append("[app] could not start /usr/bin/python3: \(error.localizedDescription). "
                   + "Install the Command Line Tools with: xcode-select --install\n")
        }
    }

    func stop() {
        process?.terminate()        // the runner stops QEMU and the network helper on SIGTERM
    }

    func stopAndWait() {
        guard let p = process, p.isRunning else { return }
        p.terminate()
        let deadline = Date().addingTimeInterval(6)
        while p.isRunning && Date() < deadline {
            usleep(50_000)
        }
    }

    private func append(_ s: String) {
        log += s
        if log.count > maxLog {
            log = String(log.suffix(maxLog * 3 / 4))
        }
    }
}

// MARK: - Views

struct FileField: View {
    let label: String
    @Binding var path: String
    var types: [String] = []
    var optional = false

    var body: some View {
        HStack {
            Text(label).frame(width: 130, alignment: .trailing)
            TextField(optional ? "(none)" : "choose a file", text: $path)
                .textFieldStyle(.roundedBorder)
                .truncationMode(.head)
            Button("Choose…") { choose() }
            if optional && !path.isEmpty {
                Button("Clear") { path = "" }
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = label
        if !path.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: (path as NSString).deletingLastPathComponent)
        }
        if panel.runModal() == .OK, let url = panel.url {
            path = url.path
        }
    }
}

struct RamPicker: View {
    let label: String
    @Binding var value: Int
    let choices: [Int]

    var body: some View {
        HStack {
            Text(label).frame(width: 130, alignment: .trailing)
            Picker("", selection: $value) {
                ForEach(choices, id: \.self) { mb in
                    Text(mb == 0 ? "Automatic" : "\(mb) MB").tag(mb)
                }
            }
            .labelsHidden()
            .frame(width: 160)
            Spacer()
        }
    }
}

struct MachineView: View {
    @ObservedObject var s: Settings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if s.machine == Machine.m68k.rawValue {
                FileField(label: "IIci ROM:", path: $s.rom68k)
                FileField(label: "Declaration ROM:", path: $s.declrom, optional: true)
                FileField(label: "Disk (SCSI 0):", path: $s.disk68k)
                FileField(label: "Disk (SCSI 1):", path: $s.disk68k2, optional: true)
                RamPicker(label: "Memory:", value: $s.ram68k, choices: ram68kChoices)
                HStack {
                    Text("Extra options:").frame(width: 130, alignment: .trailing)
                    TextField("kernel options, e.g. mac.fpu=on", text: $s.extra68k).textFieldStyle(.roundedBorder)
                }
            } else {
                FileField(label: "G3 ROM (4 MB):", path: $s.romPPC)
                FileField(label: "Disk (IDE):", path: $s.diskPPC)
                FileField(label: "CD image:", path: $s.cdPPC, optional: true)
                RamPicker(label: "Memory:", value: $s.ramPPC, choices: ramPPCChoices)
                HStack {
                    Text("").frame(width: 130)
                    Toggle("Translator (mac.jit=on)", isOn: $s.jit)
                }
                HStack {
                    Text("Extra options:").frame(width: 130, alignment: .trailing)
                    TextField("kernel options", text: $s.extraPPC).textFieldStyle(.roundedBorder)
                }
            }
        }
    }
}

struct SharedView: View {
    @ObservedObject var s: Settings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Screen:").frame(width: 130, alignment: .trailing)
                Picker("", selection: $s.screen) {
                    ForEach(screenSizes, id: \.self) { Text($0.replacingOccurrences(of: "x", with: " × ")).tag($0) }
                }
                .labelsHidden()
                .frame(width: 160)
                Spacer()
            }
            HStack {
                Text("Window:").frame(width: 130, alignment: .trailing)
                Toggle("Resizable, the picture scaled to fit", isOn: $s.zoom)
                Toggle("Smooth", isOn: $s.smooth).disabled(!s.zoom)
                Toggle("Start full screen", isOn: $s.fullScreen)
            }
            HStack {
                Text("Network:").frame(width: 130, alignment: .trailing)
                Toggle("Ethernet (this Mac is 192.168.68.1)", isOn: $s.network)
            }
            HStack {
                Text("").frame(width: 130)
                Toggle("File sharing: this Mac's SMB and AFP shares at 192.168.68.1", isOn: $s.fileSharing)
                    .disabled(!s.network)
            }
            HStack {
                Text("").frame(width: 130)
                Toggle("Remote control at http://127.0.0.1:", isOn: $s.remote).disabled(!s.network)
                TextField("", value: $s.remotePort, formatter: NumberFormatter())
                    .frame(width: 60).textFieldStyle(.roundedBorder).disabled(!s.network || !s.remote)
                Text("token")
                TextField("", text: $s.remoteToken).frame(width: 100).textFieldStyle(.roundedBorder)
                    .disabled(!s.network || !s.remote)
            }
        }
    }
}

struct AdvancedView: View {
    @ObservedObject var s: Settings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FileField(label: "Kernel:", path: $s.kernel, optional: true)
            Text("Empty: the kernel8.img inside the application. Choose your own build (Emu68.img or .img.gz) to try it.")
                .font(.caption).foregroundColor(.secondary).padding(.leading, 138)
            FileField(label: "QEMU:", path: $s.qemu, optional: true)
            Text("Empty: Homebrew's qemu-system-aarch64 (brew install qemu).")
                .font(.caption).foregroundColor(.secondary).padding(.leading, 138)
            HStack {
                Text("").frame(width: 130)
                Button("Show the Work Folder") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.aurora68-emu"))
                }
                Text("logs, the device tree and the Power Macintosh's NVRAM").font(.caption).foregroundColor(.secondary)
            }
        }
    }
}

struct LogView: View {
    let text: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                Color.clear.frame(height: 1).id("end")
            }
            .background(Color(NSColor.textBackgroundColor))
            .onChange(of: text) { _ in proxy.scrollTo("end", anchor: .bottom) }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var s: Settings
    @EnvironmentObject var runner: Runner
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Picker("", selection: $s.machine) {
                    ForEach(Machine.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 320)
                .disabled(runner.running)
                Spacer()
                if runner.running {
                    Button("Stop") { runner.stop() }.keyboardShortcut(".", modifiers: .command)
                } else {
                    Button("Start") { runner.start(s) }.keyboardShortcut("r", modifiers: .command)
                }
            }
            TabView(selection: $tab) {
                MachineView(s: s).padding().tabItem { Text("Machine") }.tag(0)
                SharedView(s: s).padding().tabItem { Text("Screen & Network") }.tag(1)
                AdvancedView(s: s).padding().tabItem { Text("Advanced") }.tag(2)
            }
            .frame(height: 230)
            .disabled(runner.running)
            LogView(text: runner.log)
                .border(Color(NSColor.separatorColor))
        }
        .padding()
        .frame(minWidth: 760, minHeight: 560)
    }
}

// MARK: - The application

final class AppDelegate: NSObject, NSApplicationDelegate {
    var runner: Runner?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        runner?.stopAndWait()
    }
}

@main
struct Aurora68EmulatorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var settings = Settings()
    @StateObject private var runner = Runner()

    var body: some Scene {
        WindowGroup("Aurora68 Emulator") {
            ContentView()
                .environmentObject(settings)
                .environmentObject(runner)
                .onAppear { delegate.runner = runner }
        }
        .commands {
            CommandMenu("Machine") {
                Button("Start") { runner.start(settings) }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(runner.running)
                Button("Stop") { runner.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!runner.running)
                Divider()
                Button("68k Macintosh") { settings.machine = Machine.m68k.rawValue }
                    .keyboardShortcut("1", modifiers: .command)
                    .disabled(runner.running)
                Button("Power Macintosh") { settings.machine = Machine.ppc.rawValue }
                    .keyboardShortcut("2", modifiers: .command)
                    .disabled(runner.running)
            }
        }
    }
}

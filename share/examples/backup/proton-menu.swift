// Build with swiftc proton-menu.swift -o proton-menu on macOS.
import AppKit
import Foundation

final class SyncMenu: NSObject, NSApplicationDelegate {
    private let program: URL
    private let state: URL
    private var item: NSStatusItem!
    private let summary = NSMenuItem(title: "Reading sync status…", action: nil, keyEquivalent: "")
    private let pause = NSMenuItem(title: "Pause sync", action: #selector(togglePause(_:)), keyEquivalent: "")
    private let resume = NSMenuItem(title: "Resume sync", action: #selector(togglePause(_:)), keyEquivalent: "")
    private var busy = false
    private var timer: Timer?

    init(program: URL, state: URL) {
        self.program = program
        self.state = state
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "Drive"
        let menu = NSMenu()
        menu.autoenablesItems = false
        summary.isEnabled = false
        menu.addItem(summary)
        menu.addItem(.separator())
        for control in [pause, resume] {
            control.target = self
            menu.addItem(control)
        }
        let refreshItem = menu.addItem(withTitle: "Refresh", action: #selector(refresh(_:)), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit menu", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        update(nil)
        timer = Timer.scheduledTimer(timeInterval: 15, target: self, selector: #selector(refresh(_:)),
                                     userInfo: nil, repeats: true)
    }

    @objc private func togglePause(_ sender: NSMenuItem) {
        update(sender === pause ? "--sync-pause" : "--sync-resume")
    }

    @objc private func refresh(_ sender: Any) { update(nil) }

    private func update(_ command: String?) {
        guard !busy else { return }
        busy = true
        pause.isEnabled = false
        resume.isEnabled = false
        let binary = program
        let directory = state
        DispatchQueue.global(qos: .utility).async {
            func invoke(_ option: String) -> String? {
                let task = Process()
                let output = Pipe()
                task.executableURL = binary
                task.arguments = [option, directory.path]
                task.standardInput = FileHandle.nullDevice
                task.standardOutput = output
                task.standardError = FileHandle.nullDevice
                do { try task.run() } catch { return nil }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                guard task.terminationStatus == 0 else { return nil }
                return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let failed = command.map { invoke($0) == nil } ?? false
            let status = invoke("--sync-status") ?? "No recorded sync result"
            let paused = FileManager.default.fileExists(atPath: directory.appendingPathComponent("sync.paused").path)
            DispatchQueue.main.async {
                self.summary.title = failed ? "Could not change pause state" : status
                self.pause.isEnabled = !paused
                self.resume.isEnabled = paused
                self.item.button?.title = paused ? "Drive ‖" : "Drive"
                self.item.button?.toolTip = status
                self.busy = false
            }
        }
    }
}

guard CommandLine.arguments.count == 3 else {
    FileHandle.standardError.write(Data("Usage: proton-menu BACKUP_EXECUTABLE STATE_DIRECTORY\n".utf8))
    exit(2)
}
let program = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
let state = URL(fileURLWithPath: CommandLine.arguments[2]).standardizedFileURL
guard FileManager.default.isExecutableFile(atPath: program.path),
      (try? state.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
    FileHandle.standardError.write(Data("Check the backup executable and state directory.\n".utf8))
    exit(2)
}
let app = NSApplication.shared
let controller = SyncMenu(program: program, state: state)
app.setActivationPolicy(.accessory)
app.delegate = controller
app.run()

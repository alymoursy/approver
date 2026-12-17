// Approver.app: one window to turn the approver engine (approver.py) on and off.
// Build and install with ./build.sh.

import AppKit
import SwiftUI

enum Mode: String, CaseIterable, Identifiable {
    case off, approve, deny
    var id: Self { self }

    var title: String {
        switch self {
        case .off: return "Off"
        case .approve: return "Approve all"
        case .deny: return "Deny all"
        }
    }

    var status: String {
        switch self {
        case .off: return "Off. Your AI agents wait for you."
        case .approve: return "On. Approving every AI prompt it finds."
        case .deny: return "On. Denying every AI prompt it finds."
        }
    }

    var color: Color {
        switch self {
        case .off: return .secondary
        case .approve: return .green
        case .deny: return .red
        }
    }
}

/// Where approver.py and its .venv live (set by build.sh).
let engineDir = Bundle.main.object(forInfoDictionaryKey: "ApproverEngineDir") as? String ?? ""

func engineEnvironment() -> [String: String] {
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = NSHomeDirectory() + "/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"  // cua-driver
    return env
}

/// Runs `approver.py <mode>` while a mode is on and collects what it prints.
final class Engine: ObservableObject {
    @Published private(set) var mode: Mode = .off
    @Published private(set) var lines: [String] = []
    /// Cua draws a purple "agent cursor" where it acts. Off by default; changing it restarts a running engine.
    @Published var showCursor = UserDefaults.standard.bool(forKey: "showCursor") {
        didSet {
            UserDefaults.standard.set(showCursor, forKey: "showCursor")
            if process != nil {
                stop()
                start(mode)
            }
        }
    }
    private var process: Process?
    private let dir = engineDir

    func set(_ newMode: Mode) {
        guard newMode != mode else { return }
        stop()
        mode = newMode
        NSApp.dockTile.badgeLabel = newMode == .off ? nil : (newMode == .approve ? "ON" : "DENY")
        if newMode == .off {
            add("Turned off.")
        } else {
            start(newMode)
        }
    }

    func stop() {
        guard let running = process else { return }
        process = nil
        running.terminate()
    }

    private func start(_ mode: Mode) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: dir + "/.venv/bin/python")
        p.arguments = ["-u", "approver.py", mode.rawValue]
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        var env = engineEnvironment()
        env["APPROVER_SHOW_CURSOR"] = showCursor ? "1" : "0"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { self?.add(text) }
        }
        p.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async {
                guard let self, self.process === ended else { return }  // we stopped it on purpose
                self.process = nil
                self.mode = .off
                NSApp.dockTile.badgeLabel = nil
                self.add("Stopped unexpectedly (exit code \(ended.terminationStatus)), so it's off now.")
            }
        }
        do {
            try p.run()
            process = p
        } catch {
            self.mode = .off
            NSApp.dockTile.badgeLabel = nil
            add("Couldn't start the engine in \(dir): \(error.localizedDescription)")
        }
    }

    private func add(_ text: String) {
        // Keep Claude's own words; the raw click/key lines and token counts stay in ~/Library/Logs/Approver.log.
        lines += text.split(separator: "\n").map(String.init).filter { !$0.dropFirst(9).hasPrefix("  ") }
        if lines.count > 500 { lines.removeFirst(lines.count - 500) }
    }
}

/// Which apps, and which threads in them, Approver works in. Saved to the file the engine reads on every check.
struct AppChoice: Codable, Equatable {
    var name: String
    var on: Bool
    var threads: [String]  // thread names it may answer in; empty means every thread
}

struct AppRow: Identifiable {
    let id: String  // bundle id
    let name: String
    let icon: NSImage?
    let running: Bool
}

final class Scope: ObservableObject {
    private struct File: Codable {
        var all: Bool
        var apps: [String: AppChoice]
    }

    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Approver/scope.json")
    /// On until you untick them, like APPS in approver.py.
    static let aiApps: Set<String> = ["ChatGPT", "Codex", "Claude", "Cursor", "Paradev", "Superset", "Conductor",
                                     "Terminal", "iTerm2", "Ghostty", "Warp", "Code", "Windsurf", "Zed"]
    /// Real people ask questions here, so "All apps" leaves them out (same list as MESSAGING in approver.py).
    static let messaging: Set<String> = ["net.whatsapp.WhatsApp", "com.apple.MobileSMS", "com.tinyspeck.slackmacgap",
                                        "com.hnc.Discord", "com.apple.mail", "ru.keepcoder.Telegram",
                                        "org.telegram.desktop", "org.whispersystems.signal-desktop",
                                        "com.microsoft.teams2", "com.apple.FaceTime", "com.facebook.archon"]

    @Published var all = false { didSet { save() } }
    @Published var apps: [String: AppChoice] = [:] { didSet { save() } }
    @Published private(set) var rows: [AppRow] = []

    init() {
        if let data = try? Data(contentsOf: Self.url), let file = try? JSONDecoder().decode(File.self, from: data) {
            all = file.all
            apps = file.apps
        }
        refresh()
    }

    /// Open apps with a Dock icon, plus ticked apps that aren't open right now.
    func refresh() {
        var seen = Set<String>()
        var list: [AppRow] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier, seen.insert(id).inserted else { continue }
            list.append(AppRow(id: id, name: app.localizedName ?? id, icon: app.icon, running: true))
        }
        for (id, choice) in apps where choice.on && !seen.contains(id) {
            let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.path) }
            list.append(AppRow(id: id, name: choice.name, icon: icon, running: false))
        }
        rows = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func isOn(_ row: AppRow) -> Bool {
        all ? !Self.messaging.contains(row.id) : (apps[row.id]?.on ?? Self.aiApps.contains(row.name))
    }

    func on(_ row: AppRow) -> Binding<Bool> {
        Binding(get: { self.isOn(row) }, set: { on in
            var choice = self.apps[row.id] ?? AppChoice(name: row.name, on: on, threads: [])
            choice.on = on
            self.apps[row.id] = choice
        })
    }

    func threads(_ row: AppRow) -> [String] {
        apps[row.id]?.threads ?? []
    }

    func setThreads(_ row: AppRow, _ names: [String]) {
        var choice = apps[row.id] ?? AppChoice(name: row.name, on: isOn(row), threads: [])
        choice.threads = names
        apps[row.id] = choice
    }

    func thread(_ row: AppRow, _ name: String) -> Binding<Bool> {
        Binding(get: { self.threads(row).contains(name) }, set: { picked in
            let others = self.threads(row).filter { $0 != name }
            self.setThreads(row, picked ? others + [name] : others)
        })
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(File(all: all, apps: apps)).write(to: Self.url, options: .atomic)
    }
}

struct ContentView: View {
    @ObservedObject var engine: Engine
    @StateObject private var scope = Scope()
    @State private var picking: String?  // bundle id of the app whose thread picker is open

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Approver").font(.title2.weight(.semibold))
                    Text("Answers your AI agents' permission prompts in the background, without touching your mouse.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Mode", selection: Binding(get: { engine.mode }, set: { engine.set($0) })) {
                        ForEach(Mode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.large)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Circle().fill(engine.mode.color).frame(width: 8, height: 8)
                            Text(engine.mode.status).font(.callout)
                        }
                        Text("Closing this window turns it off.").font(.caption).foregroundStyle(.secondary)
                    }

                    Toggle("Show the purple cursor where it clicks", isOn: $engine.showCursor)
                        .toggleStyle(.switch)
                        .controlSize(.small)

                    Divider()

                    worksIn
                }
                .frame(width: 400)

                activity
            }
        }
        .padding(20)
        .frame(minWidth: 860, minHeight: 600)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in scope.refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in scope.refresh() }
    }

    private var worksIn: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Works in").font(.headline)
                Spacer()
                Picker("Works in", selection: $scope.all) {
                    Text("Selected apps").tag(false)
                    Text("All apps").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Text(scope.all
                 ? "Every open app except messaging apps like WhatsApp, Slack and Messages."
                 : "Only the apps you tick.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List(scope.rows) { row in
                HStack(spacing: 8) {
                    Toggle(row.name, isOn: scope.on(row))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .disabled(scope.all)
                    Image(nsImage: row.icon ?? NSImage())
                        .resizable()
                        .frame(width: 18, height: 18)
                    Text(row.name)
                        .lineLimit(1)
                        .foregroundStyle(row.running ? .primary : .secondary)
                    Spacer(minLength: 8)
                    if scope.isOn(row) {
                        let count = scope.threads(row).count
                        Button(count == 0 ? "All threads" : "\(count) thread\(count == 1 ? "" : "s")") { picking = row.id }
                            .controlSize(.small)
                            .popover(isPresented: Binding(get: { picking == row.id }, set: { if !$0 { picking = nil } }),
                                     arrowEdge: .trailing) {
                                ThreadPicker(scope: scope, row: row)
                            }
                    }
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(minHeight: 220)

            Text("To limit an app to some threads, click All threads next to it and tick them from its sidebar.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Activity").font(.headline)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(engine.lines.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                    .padding(10)
                }
                .overlay {
                    if engine.lines.isEmpty {
                        Text("Nothing yet. Pick Approve all or Deny all, and everything it answers shows up here.")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(24)
                    }
                }
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
                .onChange(of: engine.lines.count) { _, count in
                    if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                }
            }
        }
    }
}

/// What `approver.py threads <bundle id>` reports: the app's threads, read from its sidebar or tabs.
struct ThreadList: Decodable {
    var pinned: [String]?
    var recent: [String]?
    var title_shows_thread: Bool?
    var error: String?
}

/// Tick the threads Approver may answer in, picked from the app's own sidebar. None ticked = every thread.
struct ThreadPicker: View {
    @ObservedObject var scope: Scope
    let row: AppRow
    @State private var list: ThreadList?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Threads in \(row.name)").font(.headline)
            Text("Tick the threads it may answer in. With none ticked it answers in every thread.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let list {
                if let error = list.error {
                    Text(error).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    if list.title_shows_thread == false {
                        Label("\(row.name)'s window title doesn't show which thread is open, so after you pick threads "
                              + "Approver can't confirm it's in one of them and won't answer in \(row.name) at all.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    let shown = (list.pinned ?? []) + (list.recent ?? [])
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            section("Pinned", list.pinned ?? [])
                            section("Recent", list.recent ?? [])
                            section("Picked before, not in the sidebar now", scope.threads(row).filter { !shown.contains($0) })
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 340)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading \(row.name)'s threads…").foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }

            HStack {
                Button("Every thread") { scope.setThreads(row, []) }
                    .disabled(scope.threads(row).isEmpty)
                Spacer()
                Button("Reload") { load() }
                    .disabled(list == nil)
            }
            .controlSize(.small)
        }
        .padding(16)
        .frame(width: 360)
        .onAppear(perform: load)
    }

    @ViewBuilder
    private func section(_ title: String, _ names: [String]) -> some View {
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(names, id: \.self) { name in
                    Toggle(name, isOn: scope.thread(row, name))
                        .toggleStyle(.checkbox)
                        .lineLimit(1)
                }
            }
        }
    }

    private func load() {
        list = nil
        let id = row.id
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: engineDir + "/.venv/bin/python")
            p.arguments = ["approver.py", "threads", id]
            p.currentDirectoryURL = URL(fileURLWithPath: engineDir)
            p.environment = engineEnvironment()
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            var result = ThreadList(error: "Couldn't read the threads.")
            if (try? p.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if let decoded = try? JSONDecoder().decode(ThreadList.self, from: data) { result = decoded }
            }
            DispatchQueue.main.async { list = result }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let engine = Engine()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true  // closing the window turns everything off
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.stop()
    }
}

@main
struct ApproverApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Approver", id: "main") {
            ContentView(engine: appDelegate.engine)
        }
        .defaultSize(width: 920, height: 640)
    }
}

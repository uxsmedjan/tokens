import AppKit
import SwiftUI
import ServiceManagement

let usesSwedish = Bundle.main.preferredLocalizations.first == "sv"
let displayLocale = Locale(identifier: usesSwedish ? "sv_SE" : "en_US")

func localized(_ key: String, _ arguments: CVarArg...) -> String {
    let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    return arguments.isEmpty ? format : String(format: format, locale: displayLocale, arguments: arguments)
}

enum BarColor: String, CaseIterable {
    case turquoise, system, blue, purple, pink, orange, green, graphite

    var title: String {
        switch self {
        case .turquoise: localized("Turquoise")
        case .system: localized("System accent")
        case .blue: localized("Blue")
        case .purple: localized("Purple")
        case .pink: localized("Pink")
        case .orange: "Orange"
        case .green: localized("Green")
        case .graphite: localized("Graphite")
        }
    }

    func color(_ scheme: ColorScheme) -> Color {
        switch self {
        case .turquoise:
            scheme == .dark ? Color(red: 0.54, green: 0.85, blue: 0.76)
                            : Color(red: 0.06, green: 0.47, blue: 0.41)
        case .system: Color(nsColor: .controlAccentColor)
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .orange: .orange
        case .green: .green
        case .graphite: .primary.opacity(0.75)
        }
    }
}

struct BarColorPicker: View {
    @Binding var selection: BarColor
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Picker(localized("Bar color"), selection: $selection) {
            ForEach(BarColor.allCases, id: \.self) { option in
                Label {
                    Text(option.title)
                } icon: {
                    Image(systemName: "circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(option.color(scheme))
                }.tag(option)
            }
        }
    }
}

func number(_ value: Double, digits: Int = 0) -> String {
    value.formatted(.number.locale(displayLocale).precision(.fractionLength(digits)))
}

func short(_ count: Int) -> String {
    for (unit, suffix) in [(1_000_000_000, usesSwedish ? "md" : "B"), (1_000_000, usesSwedish ? "mn" : "M"), (1_000, usesSwedish ? "tn" : "K")] where count >= unit {
        let n = Double(count) / Double(unit)
        return number(n, digits: n >= 100 ? 0 : n >= 10 ? 1 : 2) + (usesSwedish ? " " : "") + suffix
    }
    return String(count)
}

func currency(_ value: Double) -> String {
    if value > 0 && value < 0.01 { return usesSwedish ? "<0,01 kr" : "<0.01 SEK" }
    return number(value, digits: value > 0 && value < 100 ? 2 : 0) + (usesSwedish ? " kr" : " SEK")
}

@MainActor
final class Store: ObservableObject {
    @Published var snapshot: Snapshot?
    @Published var reading = false
    @Published var error: String?
    @Published var login = SMAppService.mainApp.status
    @Published var rate = Prices.base
    @Published var hour = false
    @Published var days = 1
    @Published var barColor = BarColor(rawValue: UserDefaults.standard.string(forKey: "barColor") ?? "") ?? .turquoise {
        didSet { UserDefaults.standard.set(barColor.rawValue, forKey: "barColor") }
    }
    @Published var interval = UserDefaults.standard.integer(forKey: "minutes") {
        didSet {
            UserDefaults.standard.set(interval, forKey: "minutes")
            schedule()
        }
    }
    @Published var showCount = UserDefaults.standard.bool(forKey: "showCount") {
        didSet {
            UserDefaults.standard.set(showCount, forKey: "showCount")
        }
    }
    private let collector = Collector()
    private var timer: Timer?
    var openOverview: ((Int?) -> Void)?

    init() {
        if ![1, 5, 15, 30].contains(interval) { interval = 5 }
    }

    func schedule() {
        timer?.invalidate()
        let timer = Timer(timeInterval: Double(interval * 60), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        guard !reading else { return }
        reading = true
        Task {
            defer { reading = false }
            do {
                let next = try await collector.read()
                if next.rows.isEmpty && snapshot != nil {
                    error = localized("No new history. Showing the last successful snapshot.")
                    return
                }
                snapshot = next
                error = next.skipped.contains(where: { $0 > 0 }) ? localized("Some records could not be read.") : nil
            } catch ReadError.unavailable {
                error = localized("Install Python 3.14 or later with Homebrew.")
            } catch {
                self.error = localized("Could not read history. Check Python 3.14+ and file access.")
            }
        }
    }

    func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = localized("Could not change the login setting.")
            alert.informativeText = localized("Check Tokenvakt in Login Items in System Settings.")
            alert.runModal()
        }
        login = service.status
    }
}

struct Summary: View {
    @ObservedObject var store: Store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    private var accent: Color { store.barColor.color(scheme) }

    var body: some View {
        VStack(spacing: 10) {
            header
            Picker(localized("Period"), selection: $store.days) {
                Text(localized("Today")).tag(1)
                Text("7 d").accessibilityLabel(localized("7 days")).tag(7)
                Text("30 d").accessibilityLabel(localized("30 days")).tag(30)
                Text(localized("All")).tag(0)
            }.labelsHidden().pickerStyle(.segmented).fullWidthSegments()
            if let snapshot = store.snapshot, !snapshot.rows.isEmpty {
                stats(snapshot)
            } else if store.reading {
                Text(localized("Reading local history…")).foregroundStyle(.secondary).card()
            } else if store.error == nil {
                Text(localized("No local history yet. Tokenvakt will check again automatically."))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).card()
            }
            if let error = store.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).card()
            }
            footer
        }
        .padding(12).frame(width: 340)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            store.login = SMAppService.mainApp.status
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(localized("Token usage")).font(.headline)
            Spacer()
            if store.reading {
                ProgressView().controlSize(.small).accessibilityLabel(localized("Reading history"))
            }
            Button(action: store.refresh) {
                Label(localized("Refresh now"), systemImage: "arrow.clockwise")
            }.keyboardShortcut("r").disabled(store.reading).help(localized("Refresh now"))
            settings
        }
        .labelStyle(.iconOnly).glassButtons(.circle).padding(.leading, 4)
    }

    private var footer: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                if let s = store.snapshot {
                    Text(localized("Updated %@", s.time)).help(s.today + " · Stockholm")
                }
                Text(store.interval == 1 ? localized("Every minute") : localized("Every %d minutes", store.interval))
            }.font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(localized("Open overview")) { open(nil) }
                .glassButtons(.capsule).disabled(store.snapshot?.rows.isEmpty != false)
        }.padding(.leading, 4)
    }

    private func open(_ tool: Int?) {
        dismiss()
        store.openOverview?(tool)
    }

    @ViewBuilder private func stats(_ snapshot: Snapshot) -> some View {
        let items = snapshot.summary(days: store.days, rate: store.rate, hour: store.hour)
        let count = items.reduce(0) { $0 + $1.tokens }
        let cost = items.reduce(0.0) { $0 + $1.cost }
        let missing = items.reduce(0) { $0 + $1.missing }
        VStack(alignment: .leading, spacing: 4) {
            Text(number(Double(count))).font(.system(size: 28, weight: .semibold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityLabel(localized("%@ tokens", number(Double(count))))
            HStack(spacing: 5) {
                Text(count > 0 && missing == count ? localized("Price unavailable") : "≈ " + currency(cost))
                    .fontWeight(.semibold)
                Text(localized("estimated API cost")).foregroundStyle(.secondary)
            }.font(.callout)
                .help(missing > 0 ? localized("No price for %@ tokens.", number(Double(missing))) : localized("Estimate based on API prices in USD."))
        }.card()
        VStack(alignment: .leading, spacing: 9) {
            ForEach(items) { item in
                Button { open(item.id) } label: {
                    HStack(spacing: 8) {
                        Text(item.name).frame(width: 82, alignment: .leading)
                        GeometryReader { geo in
                            let share = Double(item.tokens) / Double(max(1, count))
                            Capsule().fill(.primary.opacity(0.2)).overlay(alignment: .leading) {
                                Capsule().fill(accent).frame(width: geo.size.width * share)
                            }
                        }.frame(height: 6).accessibilityHidden(true)
                        Text(short(item.tokens)).frame(width: 52, alignment: .trailing)
                        Text(item.missing == item.tokens && item.tokens > 0 ? "—" : currency(item.cost))
                            .foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
                    }.lineLimit(1).minimumScaleFactor(0.8).contentShape(Rectangle())
                }.buttonStyle(.plain).font(.callout).monospacedDigit()
                    .help(localized("Show %@ in the overview", item.name))
                    .accessibilityLabel(localized("%@, %@ tokens, show in overview", item.name, number(Double(item.tokens))))
            }
            if missing > 0 {
                Text(localized("%@ unpriced tokens", number(Double(missing)))).font(.caption).foregroundStyle(.secondary)
            }
        }.card()
    }

    private var settings: some View {
        Menu {
            BarColorPicker(selection: $store.barColor)
            Picker(localized("Refresh interval"), selection: $store.interval) {
                ForEach([1, 5, 15, 30], id: \.self) { value in
                    Text(value == 1 ? localized("Every minute") : localized("Every %d minutes", value)).tag(value)
                }
            }
            Toggle(localized("Show today's count in the menu bar"), isOn: $store.showCount)
            if store.login == .requiresApproval {
                Button(localized("Approve in System Settings…"), action: store.toggleLogin)
            } else {
                Toggle(localized("Open at login"), isOn: Binding(
                    get: { store.login == .enabled }, set: { _ in store.toggleLogin() }))
            }
            Divider()
            Button(localized("Quit Tokenvakt")) { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            Label(localized("Settings"), systemImage: "gearshape")
        }.menuStyle(.button).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(localized("Settings")).help(localized("Settings"))
    }
}

extension View {
    /// Content sits on a plain fill. Liquid Glass belongs to the window and its controls.
    func card() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder func fullWidthSegments() -> some View {
        if #available(macOS 26, *) { buttonSizing(.flexible) } else { self }
    }

    @ViewBuilder func glassButtons(_ shape: ButtonBorderShape) -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glass).buttonBorderShape(shape)
        } else {
            buttonStyle(.bordered).buttonBorderShape(shape)
        }
    }
}

@main
struct Tokenvakt: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    init() { signal(SIGPIPE, SIG_IGN) }

    var body: some Scene {
        MenuBarExtra {
            Summary(store: delegate.store)
        } label: {
            MenuBarLabel(store: delegate.store)
        }.menuBarExtraStyle(.window)
    }
}

private struct MenuBarLabel: View {
    @ObservedObject var store: Store
    private static let owl: NSImage = {
        let image = NSImage(named: "OwlTemplate") ?? NSImage()
        image.isTemplate = true
        return image
    }()

    var body: some View {
        let count = short(store.snapshot?.summary(days: 1, rate: store.rate, hour: store.hour)
            .reduce(0) { $0 + $1.tokens } ?? 0)
        HStack {
            Image(nsImage: Self.owl)
            if store.showCount { Text(count) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localized("Tokenvakt · %@ tokens today", count) + (store.error.map { " · " + $0 } ?? ""))
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    private var dashboard: Dashboard?

    func applicationDidFinishLaunching(_ notification: Notification) {
        store.openOverview = { [weak self] tool in self?.showOverview(tool) }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
            name: NSWorkspace.didWakeNotification, object: nil)
        store.schedule()
        store.refresh()
    }

    private func showOverview(_ tool: Int?) {
        guard store.snapshot != nil else { return }
        if dashboard == nil { dashboard = Dashboard(store: store) }
        dashboard?.show(tool: tool, days: store.days)
    }

    @objc private func refresh() { store.refresh() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if store.snapshot?.rows.isEmpty == false { showOverview(nil) }
        return true
    }
}

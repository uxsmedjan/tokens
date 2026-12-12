import AppKit
import SwiftUI
import UniformTypeIdentifiers

typealias Entry = Snapshot.Row

enum Dates {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return c
    }()
    static let iso: DateFormatter = {
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static let label: DateFormatter = {
        let f = DateFormatter()
        f.locale = displayLocale
        f.timeZone = calendar.timeZone
        f.dateFormat = "d MMM"
        return f
    }()
    static func date(_ key: String) -> Date { iso.date(from: key) ?? Date() }
    static func key(_ date: Date) -> String { iso.string(from: date) }
    static func add(_ n: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: n, to: date) ?? date
    }
    static func text(_ key: String) -> String {
        label.string(from: date(key)).replacingOccurrences(of: ".", with: "")
    }
}

struct Prices {
    static let base = 11.2785 / 1.082
    let rate: Double
    let hour: Bool

    func cost(_ row: Entry) -> Double {
        (row.usd.reduce(0, +) + (hour ? row.premium : 0)) * rate
    }
}

struct Totals {
    static let labels = [localized("Input"), localized("Cache reads"), localized("Cache writes"), localized("Output"), localized("Reasoning"), localized("Unallocated")]
    static let order = [1, 2, 0, 3, 4, 5]
    var tokens = [Int](repeating: 0, count: 6)
    var costs = [Double](repeating: 0, count: 6)
    var missing = 0
    var count: Int { tokens.reduce(0, +) }
    var cost: Double { costs.reduce(0, +) }
    var displayCost: String { missing > 0 && missing == count ? "—" : currency(cost) }

    init(_ rows: [Entry], _ prices: Prices) {
        for row in rows {
            for i in row.tokens.indices { tokens[i] += row.tokens[i] }
            for i in row.usd.indices { costs[i] += row.usd[i] * prices.rate }
            if prices.hour { costs[2] += row.premium * prices.rate }
            if row.method == "missing" { missing += row.tokens.reduce(0, +) }
        }
    }

    func value(_ money: Bool) -> Double { money ? cost : Double(count) }
}

struct Group: Identifiable {
    let name: String
    let rows: [Entry]
    let totals: Totals
    let byModel: Bool
    var id: String { name }
    var tool: Int { rows.first?.tool ?? 0 }

    static func make(_ rows: [Entry], tools: [String], prices: Prices, models: Bool, money: Bool) -> [Group] {
        let sets = Dictionary(grouping: rows) { models ? $0.name : tools[$0.tool] }
        return sets.map { Group(name: $0.key, rows: $0.value, totals: Totals($0.value, prices), byModel: models) }
            .sorted {
                let left = $0.totals.value(money), right = $1.totals.value(money)
                return left == right ? $0.name < $1.name : left > right
            }
    }
}

struct Query {
    let from: String
    let to: String
    let rows: [Entry]
    let prices: Prices
    let totals: Totals
    let tools: [String]

    @MainActor init(_ s: Snapshot, store: Store, selection: Selection) {
        let last = selection.days == -1 ? Dates.key(selection.end) : s.today
        let first: String
        switch selection.days {
        case -1: first = Dates.key(selection.start)
        case 0: first = s.rows.first?.date ?? last
        default: first = Dates.key(Dates.add(1-selection.days, to: Dates.date(last)))
        }
        let included = s.rows.filter {
            $0.date >= first && $0.date <= last && (selection.tool == -1 || $0.tool == selection.tool)
                && (selection.model == nil || selection.model == $0.name)
        }
        from = first
        to = last
        rows = included
        prices = Prices(rate: store.rate, hour: store.hour)
        totals = Totals(included, prices)
        tools = s.tools
    }

    var caption: String {
        from == to ? Dates.text(to) : Dates.text(from) + " – " + Dates.text(to)
    }

    var csv: String {
        let names = ["api":"API", "local":localized("Local"), "free":localized("Free"), "log":localized("Reported"), "missing":localized("Price unavailable")]
        func decimal(_ n: Double) -> String {
            String(format: "%.6f", n).replacingOccurrences(of: ".", with: usesSwedish ? "," : ".")
        }
        var result = [[localized("Date"),localized("Tool"),localized("Model"),localized("Price source"),localized("Input"),localized("Cache reads"),localized("Cache writes"),
                       localized("Output"),localized("Reasoning"),localized("Total"),"SEK","SEK/USD"]]
        for row in rows {
            var fields = [row.date, tools[row.tool], row.name, names[row.method] ?? ""]
            fields += row.tokens.map(String.init)
            fields += [String(row.tokens.reduce(0, +)), row.method == "missing" ? "" : decimal(prices.cost(row)), decimal(prices.rate)]
            result.append(fields)
        }
        return "\u{FEFF}" + result.map { row in
            row.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ";")
        }.joined(separator: "\r\n")
    }

    @MainActor func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Tokenvakt_\(from)_\(to).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try csv.write(to: url, atomically: true, encoding: .utf8) }
        catch { NSAlert(error: error).runModal() }
    }
}

struct PriceSheet: View {
    @ObservedObject var store: Store
    let query: Query
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var hour = false
    @State private var barColor = BarColor.turquoise
    private var rate: Double? {
        guard let n = Double(draft.replacingOccurrences(of: ",", with: ".")), n > 0, n <= 1000 else { return nil }
        return n
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(localized("Settings")).font(.title2.bold()).padding(20)
            Form {
                if query.totals.missing > 0 {
                    Section(localized("Unpriced usage")) {
                        let missing = query.rows.filter { $0.method == "missing" }
                        ForEach(Group.make(missing, tools: query.tools, prices: query.prices,
                                           models: false, money: false)) { tool in
                            VStack(alignment: .leading, spacing: 10) {
                                LabeledContent(tool.name, value: localized("%@ tokens", number(Double(tool.totals.count))))
                                    .fontWeight(.medium)
                                ForEach(Group.make(tool.rows, tools: query.tools, prices: query.prices,
                                                   models: true, money: false)) { model in
                                    LabeledContent(model.name, value: number(Double(model.totals.count)))
                                        .font(.callout).foregroundStyle(.secondary).padding(.leading, 12)
                                }
                            }
                        }
                        Text(localized("The token count includes these records. The cost estimate only includes usage with a known price."))
                            .foregroundStyle(.secondary)
                    }
                }
                Section(localized("Appearance")) {
                    BarColorPicker(selection: $barColor)
                }
                Section(localized("Cost estimates")) {
                    TextField("SEK per USD", text: $draft).multilineTextAlignment(.trailing)
                    Toggle(localized("Assume one hour for unknown cache durations"), isOn: $hour)
                    Text(localized("Claude cache writes default to five minutes when duration is unknown. This affects %@ tokens in the selection.", short(query.rows.reduce(0) { $0 + $1.unspecified })))
                        .foregroundStyle(.secondary)
                    Text(localized("API prices as of 12 December 2026. The ECB rate is from 11 December 2026. Estimates exclude subscriptions, VAT and separate tool fees. Price settings reset when you quit Tokenvakt."))
                        .foregroundStyle(.secondary)
                }
                Section(localized("Local history")) {
                    if let s = store.snapshot {
                        ForEach(s.tools.indices, id: \.self) { i in
                            let sum = s.rows.filter { $0.tool == i }.flatMap(\.tokens).reduce(0,+)
                            LabeledContent(s.tools[i], value: localized("%@ tokens", number(Double(sum))))
                        }
                        if let n = s.unclassified["tokens"] {
                            Text(localized("The app excludes %@ Codex tokens with no input or output breakdown.", number(Double(n))))
                        }
                    }
                    Text(localized("Local profiles share a total per tool. Dates use Stockholm time. Antigravity's log format is unofficial. Its usage appears on the day the conversation started."))
                    Text(localized("Codex Auto Review, local models and recognized free models have no API fee. When OpenCode reports only a cost, the app lists it as unallocated."))
                }
                Section(localized("Pricing sources")) {
                    Link("Anthropic", destination: URL(string: "https://platform.claude.com/docs/en/about-claude/pricing")!)
                    Link("OpenAI", destination: URL(string: "https://developers.openai.com/api/docs/pricing/")!)
                    Link("Google", destination: URL(string: "https://ai.google.dev/gemini-api/docs/pricing")!)
                    Link("OpenCode", destination: URL(string: "https://opencode.ai/docs/console/models")!)
                    Link("ECB", destination: URL(string: "https://www.ecb.europa.eu/stats/exchange/eurofxref/shared/pdf/2026/12/20261211.pdf")!)
                }
            }.formStyle(.grouped)
            HStack {
                Button(localized("Reset")) { draft = number(Prices.base, digits: 6); hour = false; barColor = .turquoise }
                Spacer()
                Button(localized("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(localized("Apply")) {
                    if let rate {
                        store.rate = abs(rate-Prices.base) < 0.0000005 ? Prices.base : rate
                        store.hour = hour
                        store.barColor = barColor
                        dismiss()
                    }
                }.disabled(rate == nil).keyboardShortcut(.defaultAction)
            }.padding(18)
        }.frame(width: 520, height: 570).onAppear { draft = number(store.rate, digits: 6); hour = store.hour; barColor = store.barColor }
    }
}

struct DetailSheet: View {
    let group: Group
    let query: Query
    let select: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(group.name).font(.title.bold())
            Text(query.caption + "   ·   " + localized("%@ tokens", number(Double(group.totals.count))) + "   ·   " + group.totals.displayCost)
                .foregroundStyle(.secondary)
            Divider()
            Grid(horizontalSpacing: 18, verticalSpacing: 12) {
                ForEach(Totals.order, id: \.self) { i in
                    if i < 5 || group.totals.costs[i] > 0 {
                        GridRow {
                            Text(Totals.labels[i]).gridColumnAlignment(.leading)
                            Spacer()
                            Text(i == 5 ? "–" : number(Double(group.totals.tokens[i]))).gridColumnAlignment(.trailing)
                            Text(currency(group.totals.costs[i])).gridColumnAlignment(.trailing).foregroundStyle(.secondary)
                        }
                    }
                }
            }.monospacedDigit()
            if group.totals.missing > 0 {
                Text(localized("%@ unpriced tokens", number(Double(group.totals.missing)))).foregroundStyle(.secondary)
            }
            Divider()
            Text(group.byModel ? localized("Tools") : localized("Models")).font(.headline)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(Group.make(group.rows, tools: query.tools, prices: query.prices, models: !group.byModel, money: false)) { item in
                        HStack {
                            Text(item.name)
                            Spacer()
                            Text(short(item.totals.count))
                            Text(item.totals.displayCost).frame(width: 95, alignment: .trailing).foregroundStyle(.secondary)
                        }
                    }
                }
            }.frame(maxHeight: 128)
            HStack {
                Spacer()
                Button(localized("Close")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(localized("Filter by %@", group.name)) { dismiss(); select() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 485)
    }
}

struct TypeRow<Content: View>: View {
    let index: Int
    let query: Query
    @ViewBuilder let content: () -> Content
    @State private var show = false

    private let explanations = [
        localized("New input, excluding separate cache reads and writes."),
        localized("The model reuses cached input. Each read counts."),
        localized("The model stores input in the cache for reuse."),
        localized("Responses and tool calls, excluding reasoning when the log reports it separately."),
        localized("Reasoning tokens when the log reports them separately. They use the output rate."),
        localized("For some requests OpenCode reports only the total cost.")
    ]

    var body: some View {
        Button { show = true } label: { content() }
            .buttonStyle(.plain)
            .help(localized("Show %@ by tool", Totals.labels[index].lowercased()))
            .popover(isPresented: $show) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(Totals.labels[index]).font(.headline)
                    Text(explanations[index]).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ForEach(Group.make(query.rows, tools: query.tools, prices: query.prices,
                                       models: false, money: false)) { g in
                        line(g.name, g.totals)
                    }
                    Divider()
                    line(localized("Total"), query.totals).fontWeight(.semibold)
                }.frame(width: 356).padding(18)
            }
    }

    private func line(_ name: String, _ totals: Totals) -> some View {
        HStack {
            Text(name)
            Spacer()
            if index != 5 { Text(number(Double(totals.tokens[index]))) }
            Text(currency(totals.costs[index])).frame(width: 88, alignment: .trailing)
        }.monospacedDigit()
    }
}

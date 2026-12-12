import AppKit
import Charts
import SwiftUI

@MainActor
final class Selection: ObservableObject {
    @Published var days = 0
    @Published var start = Date()
    @Published var end = Date()
    @Published var tool = -1
    @Published var model: String?
    @Published var models = false
    @Published var money = false

    func select(_ id: Int) {
        tool = id
        model = nil
        models = id >= 0
    }
}

@MainActor
final class Dashboard {
    private let window: NSWindow
    private let selection = Selection()

    init(store: Store) {
        let view = Overview(store: store, selection: selection)
        let controller = NSHostingController(rootView: view)
        window = NSWindow(contentViewController: controller)
        window.title = "Tokenvakt"
        window.toolbarStyle = .unified
        window.styleMask.insert(.fullSizeContentView)
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 720, height: 525)
        let frame = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1320, height: 940)
        window.setContentSize(NSSize(width: min(1190, frame.width - 64), height: min(820, frame.height - 70)))
        window.center()
        window.setFrameAutosaveName("TokenvaktNativeOverview")
    }

    func show(tool: Int?, days: Int) {
        if let tool {
            selection.select(tool)
            selection.days = days
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

private struct Bucket: Identifiable {
    let id: String
    let label: String
    let totals: Totals
    let current: Bool

    static func build(_ query: Query, today: String) -> [Bucket] {
        if query.from == query.to {
            return query.tools.enumerated().map { index, name in
                Bucket(id: name, label: name, totals: Totals(query.rows.filter { $0.tool == index }, query.prices), current: false)
            }.filter { $0.totals.count > 0 }
        }
        let start = Dates.date(query.from), end = Dates.date(query.to)
        let days = max(1, (Dates.calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1)
        let stride = days <= 90 ? 1 : days <= 520 ? 7 : max(28, (days + 84)/85)
        return Swift.stride(from: 0, to: days, by: stride).map { offset in
            let first = Dates.key(Dates.add(offset, to: start))
            let last = Dates.key(Dates.add(min(days-1, offset+stride-1), to: start))
            let rows = query.rows.filter { $0.date >= first && $0.date <= last }
            return Bucket(id: first, label: Dates.text(first) + (first == last ? "" : " – " + Dates.text(last)),
                          totals: Totals(rows, query.prices), current: last == today)
        }
    }
}

private struct ActivityChart: View {
    let query: Query
    let today: String
    let money: Bool
    let accent: Color
    @State private var hovered: String?

    var body: some View {
        let buckets = Bucket.build(query, today: today)
        let interval = max(1, (buckets.count + 8)/9)
        let labels = buckets.enumerated().compactMap { $0.offset.isMultiple(of: interval) ? $0.element.id : nil }
        Chart(buckets) { item in
            BarMark(x: .value(localized("Period"), item.id),
                    y: .value(money ? localized("SEK") : localized("Tokens"), item.totals.value(money)),
                    width: buckets.count < 8 ? .fixed(39) : .ratio(0.68))
                .foregroundStyle(accent.opacity(hovered == nil || hovered == item.id ? (item.current ? 0.67 : 1) : 0.35))
                .cornerRadius(3)
                .accessibilityLabel(item.label)
                .accessibilityValue(money ? item.totals.displayCost : localized("%@ tokens", number(Double(item.totals.count))))
            if hovered == item.id {
                RuleMark(x: .value(localized("Period"), item.id))
                    .foregroundStyle(.secondary.opacity(0.35))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.label).foregroundStyle(.secondary).font(.caption)
                            Text(localized("%@ tokens", number(Double(item.totals.count)))).fontWeight(.semibold)
                            Text(item.totals.displayCost).monospacedDigit()
                        }.padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    }
            }
        }
        .chartXAxis {
            AxisMarks { value in
                if let id = value.as(String.self), labels.contains(id) {
                    AxisValueLabel { Text(query.from == query.to ? id : Dates.text(id)).font(.caption) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                if let n = value.as(Double.self) {
                    AxisValueLabel {
                        Text(money ? currency(n) : short(Int(n))).font(.caption).monospacedDigit()
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                    if case let .active(point) = phase, let frame = proxy.plotFrame,
                       geo[frame].contains(point) {
                        hovered = proxy.value(atX: point.x-geo[frame].minX, as: String.self)
                    } else { hovered = nil }
                }
            }
        }
        .frame(height: 212)
    }
}

private struct ToolIcon: View {
    let tool: Int
    var selected = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let symbols = ["sun.max", "terminal", "square.inset.filled", "triangle"]
        Image(systemName: symbols[tool])
            .font(.system(size: 14, weight: .medium))
            .frame(width: 18, height: 18)
            .foregroundStyle(scheme == .dark || selected ? Color.white : .primary)
            .accessibilityHidden(true)
    }
}

private struct Overview: View {
    @ObservedObject var store: Store
    @ObservedObject var selection: Selection
    @Environment(\.colorScheme) private var scheme
    @State private var detail: Group?
    @State private var prices = false
    @State private var dates = false
    @State private var start = Date()
    @State private var end = Date()
    private var accent: Color { store.barColor.color(scheme) }

    var body: some View {
        if let snapshot = store.snapshot {
            let query = Query(snapshot, store: store, selection: selection)
            NavigationSplitView {
                List(selection: Binding<Int?>(get: { selection.tool }, set: { if let id = $0 { selection.select(id) } })) {
                    Label(localized("Overview"), systemImage: "chart.bar.xaxis").tag(-1)
                    Section(localized("Tools")) {
                        ForEach(snapshot.tools.indices, id: \.self) { i in
                            Label {
                                Text(snapshot.tools[i])
                            } icon: {
                                ToolIcon(tool: i, selected: selection.tool == i)
                            }.tag(i)
                        }
                    }
                }
                .listStyle(.sidebar)
                .navigationSplitViewColumnWidth(min: 155, ideal: 186, max: 250)
                .safeAreaInset(edge: .bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Tokenvakt", systemImage: "square.3.layers.3d").fontWeight(.medium)
                        Text(store.reading ? localized("Refreshing…") : localized("Updated %@", snapshot.time))
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
                }
            } detail: {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        controls(query, snapshot)
                        if let error = store.error {
                            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        if query.rows.isEmpty {
                            ContentUnavailableView(localized("No activity"), systemImage: "chart.bar",
                                description: Text(localized("Choose a different tool or date range.")))
                                .frame(maxWidth: .infinity, minHeight: 315)
                        } else {
                            metrics(query)
                            ActivityChart(query: query, today: snapshot.today, money: selection.money, accent: accent)
                                .id("\(selection.tool)-\(query.from)-\(query.to)-\(selection.model ?? "")")
                            Divider()
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .top, spacing: 30) {
                                    ranking(query).frame(minWidth: 420)
                                    distribution(query).frame(minWidth: 325, maxWidth: 375)
                                }
                                VStack(alignment: .leading, spacing: 26) {
                                    ranking(query)
                                    distribution(query)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 28).padding(.vertical, 22)
                }
                .frame(minWidth: 500)
                .navigationTitle(selection.tool == -1 ? localized("Overview") : snapshot.tools[selection.tool])
                .navigationSubtitle(query.caption)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button(action: store.refresh) {
                            Label(localized("Refresh"), systemImage: "arrow.clockwise")
                        }.disabled(store.reading).help(localized("Refresh now"))
                        Button(action: query.export) {
                            Label(localized("Export CSV"), systemImage: "square.and.arrow.up")
                        }.disabled(query.rows.isEmpty).help(localized("Export the selection as CSV"))
                        Button { prices = true } label: {
                            Label(localized("Settings"), systemImage: "slider.horizontal.3")
                        }.help(localized("Appearance, pricing and data sources"))
                    }
                }
                .sheet(isPresented: $prices) { PriceSheet(store: store, query: query) }
                .sheet(item: $detail) { group in
                    DetailSheet(group: group, query: query) {
                        if group.byModel { selection.model = group.name; selection.models = false }
                        else { selection.select(group.tool) }
                    }
                }
            }
            .environment(\.locale, displayLocale)
            .environment(\.timeZone, Dates.calendar.timeZone)
        }
    }

    private func controls(_ query: Query, _ snapshot: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Picker(localized("Period"), selection: $selection.days) {
                    Text(localized("Today")).tag(1)
                    Text("7 d").tag(7)
                    Text("30 d").tag(30)
                    Text("90 d").tag(90)
                    Text(localized("All")).tag(0)
                    if selection.days == -1 { Text(localized("Custom")).tag(-1) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Button {
                    start = Dates.date(query.from)
                    end = Dates.date(query.to)
                    dates = true
                } label: { Label(localized("Custom range"), systemImage: "calendar").labelStyle(.iconOnly) }
                .help(localized("Choose dates"))
                .popover(isPresented: $dates) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(localized("Choose date range")).font(.headline)
                        DatePicker(localized("From"), selection: $start, in: ...Dates.date(snapshot.today), displayedComponents: .date)
                        DatePicker(localized("To"), selection: $end, in: ...Dates.date(snapshot.today), displayedComponents: .date)
                        HStack {
                            Spacer()
                            Button(localized("Apply range")) {
                                selection.start = start
                                selection.end = end
                                selection.days = -1
                                dates = false
                            }.keyboardShortcut(.defaultAction).disabled(end < start)
                        }
                    }.frame(width: 240).padding()
                }
                Spacer()
                Picker(localized("Show"), selection: $selection.money) {
                    Text(localized("Tokens")).tag(false)
                    Text("SEK").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if let model = selection.model {
                Button { selection.model = nil } label: { Label(model, systemImage: "xmark.circle.fill") }
                    .help(localized("Remove model filter"))
            }
        }
    }

    private func metrics(_ q: Query) -> some View {
        HStack(spacing: 20) {
            metric(localized("Total tokens"), number(Double(q.totals.count)))
            metric(localized("Estimated API cost"), q.totals.displayCost)
            metric(localized("Cache share"), percent(Double(q.totals.tokens[1]), Double(q.totals.count)))
        }.padding(.bottom, 4)
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.system(size: 30, weight: .medium, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func percent(_ value: Double, _ all: Double) -> String {
        guard all > 0 else { return "—" }
        let part = value * 100 / all
        return part > 0 && part < 0.1 ? (usesSwedish ? "<0,1 %" : "<0.1%") : number(part, digits: 1) + (usesSwedish ? " %" : "%")
    }

    private func ranking(_ q: Query) -> some View {
        let groups = Group.make(q.rows, tools: q.tools, prices: q.prices, models: selection.models, money: selection.money)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(localized("Ranking")).font(.title3.bold())
                Spacer()
                Picker(localized("Group by"), selection: $selection.models) {
                    Text(localized("Tools")).tag(false)
                    Text(localized("Models")).tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }.frame(height: 30).padding(.bottom, 10)
            HStack {
                Text(selection.models ? localized("Model") : localized("Tools"))
                Spacer()
                Button(selection.money ? localized("Tokens") : localized("Tokens ↓")) { selection.money = false }
                    .frame(width: 86, alignment: .trailing)
                Button(selection.money ? localized("Cost ↓") : localized("Cost")) { selection.money = true }
                    .frame(width: 86, alignment: .trailing)
            }.font(.caption).foregroundStyle(.secondary).buttonStyle(.plain).padding(.trailing, 17).frame(height: 27)
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, g in
                Divider()
                Button { detail = g } label: {
                    HStack(spacing: 7) {
                        Text(String(index+1)).font(.caption).foregroundStyle(.secondary).frame(width: 14)
                        ToolIcon(tool: g.tool)
                        Text(g.name).fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        Text(short(g.totals.count)).frame(width: 86, alignment: .trailing)
                        Text(g.totals.displayCost).frame(width: 86, alignment: .trailing)
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }.monospacedDigit().frame(height: 43).contentShape(Rectangle())
                }.buttonStyle(.plain).help(localized("Show details for %@", g.name))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func distribution(_ q: Query) -> some View {
        let colors: [Color] = [.secondary.opacity(0.78), accent, .primary.opacity(0.82),
                               .secondary, .indigo.opacity(0.85), .brown]
        let all = q.totals.value(selection.money)
        let values = selection.money ? q.totals.costs : q.totals.tokens.map(Double.init)
        let keys = Totals.order.filter { $0 < 5 || values[5] > 0 }
        return VStack(alignment: .leading, spacing: 0) {
            Text(localized("Token types")).font(.title3.bold()).frame(height: 30)
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(keys, id: \.self) { i in
                        Rectangle().fill(colors[i]).frame(width: all == 0 ? 0 : geo.size.width * values[i] / all)
                    }
                }.clipShape(Capsule())
            }.frame(height: 9).padding(.vertical, 16)
            ForEach(keys, id: \.self) { i in
                TypeRow(index: i, query: q) {
                    HStack(spacing: 7) {
                        Circle().fill(colors[i]).frame(width: 8, height: 8)
                        Text(Totals.labels[i]).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 3)
                        Text(selection.money ? currency(values[i]) : short(Int(values[i])))
                        Text(percent(values[i], all)).foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
                    }.frame(height: 35).monospacedDigit().contentShape(Rectangle())
                }
            }
            if q.totals.missing > 0 {
                Button { prices = true } label: {
                    Label(localized("%@ unpriced tokens", short(q.totals.missing)), systemImage: "info.circle")
                }.font(.caption).foregroundStyle(.secondary).buttonStyle(.plain).padding(.top, 12)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

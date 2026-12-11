import SwiftUI
import QueBitCore

struct SidebarView: View {
    let session: ServerSession
    @Binding var filter: SidebarFilter
    // Collapsible like Finder's sidebar groups; remembered across launches.
    @AppStorage("sidebar.expanded.categories") private var categoriesExpanded = true
    @AppStorage("sidebar.expanded.tags") private var tagsExpanded = true
    @AppStorage("sidebar.expanded.trackers") private var trackersExpanded = false
    /// Filters a long tracker list; the selected tracker always stays visible.
    @State private var trackerQuery = ""
    @State private var counts: SidebarCounts
    /// The filter field appears from this many trackers on (same as Windows).
    private static let trackerSearchThreshold = 6

    init(session: ServerSession, filter: Binding<SidebarFilter>) {
        self.session = session
        _filter = filter
        _counts = State(initialValue: SidebarCounts(session: session))
    }

    var body: some View {
        List(selection: Binding(get: { filter }, set: { if let v = $0 { filter = v } })) {
            ServerCard(session: session)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 10, trailing: 0))
                .listRowSeparator(.hidden)
                .selectionDisabled()

            Section("Status") {
                ForEach(StatusFilter.allCases, id: \.self) { status in
                    row(Text(status.titleResource), status.symbol, counts.status[status] ?? 0)
                        .tag(SidebarFilter.status(status))
                }
            }
            // Our own header rows own collapsing. Sections without a system header get no hover disclosure
            // (that one sat at the very edge, next to ours) and never remember a collapsed state.
            if session.capabilities.contains(.categories) {
                Section {
                    headerRow(CollapsibleHeader(title: "Categories", count: counts.categoryNames.count, isExpanded: $categoriesExpanded))
                    ForEach(categoriesExpanded ? [""] + counts.categoryNames : [], id: \.self) { name in
                        row(name.isEmpty ? Text("Uncategorized") : Text(verbatim: name),
                            name.isEmpty ? .uncategorized : .category, counts.category[name] ?? 0)
                            .tag(SidebarFilter.category(name))
                    }
                }
            }
            if session.capabilities.contains(.tags) {
                Section {
                    headerRow(CollapsibleHeader(title: "Tags", count: counts.tagNames.count, isExpanded: $tagsExpanded))
                    ForEach(tagsExpanded ? [""] + counts.tagNames : [], id: \.self) { tag in
                        row(tag.isEmpty ? Text("Untagged") : Text(verbatim: tag),
                            tag.isEmpty ? .untagged : .tag, tag.isEmpty ? counts.untagged : (counts.tag[tag] ?? 0))
                            .tag(SidebarFilter.tag(tag))
                    }
                }
            }
            if !counts.trackerHosts.isEmpty {
                Section {
                    headerRow(CollapsibleHeader(title: "Trackers", count: counts.trackerHosts.count, isExpanded: $trackersExpanded))
                    if trackersExpanded && counts.trackerHosts.count >= Self.trackerSearchThreshold {
                        TrackerFilterField(text: $trackerQuery)
                            .selectionDisabled()
                            .listRowSeparator(.hidden)
                    }
                    ForEach(trackersExpanded ? visibleTrackers(counts.trackerHosts) : [], id: \.self) { host in
                        row(Text(verbatim: host), .tracker, counts.tracker[host] ?? 0)
                            .tag(SidebarFilter.tracker(host))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .onChange(of: session.storeVersion) { _, _ in
            counts = SidebarCounts(session: session)
        }
    }

    private func visibleTrackers(_ hosts: [String]) -> [String] {
        let query = trackerQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return hosts }
        return hosts.filter { $0.localizedCaseInsensitiveContains(query) || filter == .tracker($0) }
    }

    private func headerRow(_ header: CollapsibleHeader) -> some View {
        header
            .padding(.top, 10)
            .selectionDisabled()
            .listRowSeparator(.hidden)
    }

    private func row(_ title: Text, _ symbol: AppSymbol, _ count: Int) -> some View {
        Label { title.lineLimit(1) } icon: { SymbolIcon(symbol) }
            .badge(count)
            .opacity(count == 0 ? 0.45 : 1)   // empty filters step back
    }
}

/// Section header that toggles on a click anywhere on it and shows how many entries hide inside when
/// collapsed. (The system sidebar disclosure only reacts to its small chevron, which appears on hover.)
struct CollapsibleHeader: View {
    let title: LocalizedStringKey
    let count: Int
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                if !isExpanded {
                    Text(verbatim: "\(count)")
                        .numeric(.caption2, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: .capsule)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 16)
            }
            // The chevron lines up with the row counters below instead of hugging the sidebar edge.
            .padding(.trailing, 2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed, \(count) items"))
    }
}

/// All sidebar counters, computed in one pass.
struct SidebarCounts {
    var status: [StatusFilter: Int] = [:]
    var category: [String: Int] = [:]
    var tag: [String: Int] = [:]
    var untagged = 0
    var tracker: [String: Int] = [:]
    var categoryNames: [String] = []
    var tagNames: [String] = []
    var trackerHosts: [String] = []

    init(session: ServerSession) {
        let store = session.store
        for t in store.torrents.values {
            for s in StatusFilter.allCases where s.matches(t) { status[s, default: 0] += 1 }
            category[t.category, default: 0] += 1
            if t.tags.isEmpty { untagged += 1 }
            for tg in t.tags { tag[tg, default: 0] += 1 }
        }
        let byHost = store.hashesByTrackerHost
        for (host, hashes) in byHost { tracker[host] = hashes.count }
        categoryNames = Set(store.categories.keys).union(category.keys.filter { !$0.isEmpty })
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        tagNames = store.tags.union(tag.keys).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        trackerHosts = byHost.keys.filter { !$0.isEmpty && !$0.hasPrefix("**") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// Live server summary at the top of the sidebar (as in the style mockup): name and version badge,
/// big download/upload speeds, a bar graph of recent speeds, free space and ratio.
struct ServerCard: View {
    let session: ServerSession

    var body: some View {
        let s = session.store.serverState
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Circle().fill(dotColor).frame(width: 8, height: 8)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: session.config.name)
                        .font(.headline)
                        .lineLimit(1)
                    if let version = session.versionLabel {
                        Text(verbatim: version)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if s.useAltSpeedLimits {
                    Image(systemName: "tortoise.fill")
                        .font(.caption)
                        .foregroundStyle(Color("IconAltSpeed"))
                        .help(Text("Alternative limits"))
                }
            }

            HStack(alignment: .top, spacing: 14) {
                speed(title: "↓ download", value: s.downloadSpeed, color: Color.download)
                speed(title: "↑ upload", value: s.uploadSpeed, color: Color("StatusSeeding"))
            }

            SpeedBars(samples: session.speedHistory)
                .frame(height: 40)

            Text("Free \(Fmt.bytes(s.freeSpaceOnDisk)) · ratio \(Fmt.ratio(s.globalRatio))")
                .numeric(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(14)
        .background {
            // Cool teal → sky wash from the style mockup; keeps the amber speeds readable as the accent.
            RoundedRectangle(cornerRadius: 16)
                .fill(LinearGradient(colors: [Color(red: 45 / 255, green: 212 / 255, blue: 191 / 255).opacity(0.16),
                                              Color(red: 56 / 255, green: 189 / 255, blue: 248 / 255).opacity(0.06)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color(red: 94 / 255, green: 234 / 255, blue: 212 / 255).opacity(0.22)))
        }
        .accessibilityElement(children: .combine)
    }

    private var dotColor: Color {
        switch session.status {
        case .connected: Color("StatusSeeding")
        case .connecting: Color("StatusStalled")
        case .failed: Color("StatusError")
        case .disconnected: .secondary
        }
    }

    /// Caption above, big rounded number with a smaller unit.
    private func speed(title: LocalizedStringKey, value: Int64, color: Color) -> some View {
        let (number, unit) = SpeedParts.split(Fmt.speed(value, showZero: true))
        return VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            (Text(verbatim: number).font(.system(size: 22, weight: .bold, design: .rounded))
             + Text(verbatim: " " + unit).font(.system(size: 12, weight: .semibold, design: .rounded)))
                .monospacedDigit()
                .foregroundStyle(value > 0 ? color : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

enum SpeedParts {
    /// "7,4 МБ/с" → ("7,4", "МБ/с")
    static func split(_ text: String) -> (String, String) {
        guard let space = text.lastIndex(where: { $0 == " " || $0 == "\u{00A0}" }) else { return (text, "") }
        return (String(text[..<space]), String(text[text.index(after: space)...]))
    }
}

/// Mirrored bars around a center line: upload (green) grows up, download (amber) grows down.
/// Both halves share one scale so the two directions are comparable. Newest bar on the right.
struct SpeedBars: View {
    let samples: [SpeedSample]
    var barCount = 36

    var body: some View {
        Canvas { context, size in
            let recent = Array(samples.suffix(barCount))
            let gap: CGFloat = 2
            let width = (size.width - gap * CGFloat(barCount - 1)) / CGFloat(barCount)
            let mid = size.height / 2
            let half = mid - 1
            let peak = CGFloat(max(recent.map { max($0.download, $0.upload) }.max() ?? 1, 1))
            let radius = min(1.5, width / 2)

            // Center line
            context.fill(Path(CGRect(x: 0, y: mid - 0.5, width: size.width, height: 1)),
                         with: .color(.secondary.opacity(0.25)))

            for slot in 0..<barCount {
                let index = slot - (barCount - recent.count)
                guard index >= 0 else { continue }
                let x = CGFloat(slot) * (width + gap)
                let s = recent[index]
                if s.upload > 0 {
                    let h = max(2, CGFloat(s.upload) / peak * half)
                    context.fill(Path(roundedRect: CGRect(x: x, y: mid - 1 - h, width: width, height: h), cornerRadius: radius),
                                 with: .color(Color("StatusSeeding")))
                }
                if s.download > 0 {
                    let h = max(2, CGFloat(s.download) / peak * half)
                    context.fill(Path(roundedRect: CGRect(x: x, y: mid + 1, width: width, height: h), cornerRadius: radius),
                                 with: .color(Color.download))
                }
            }
        }
        .accessibilityHidden(true)
    }
}


/// Search field with a clear button above the tracker list; Esc clears it.
private struct TrackerFilterField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).imageScale(.small)
            TextField("Filter trackers", text: $text)
                .textFieldStyle(.plain)
                .onKeyPress(.escape) {
                    guard !text.isEmpty else { return .ignored }
                    text = ""
                    return .handled
                }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Clear")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
    }
}

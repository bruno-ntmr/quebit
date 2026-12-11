import SwiftUI
import QueBitCore

/// Folder/file tree built from flat `/`-separated paths.
struct FileNode: Identifiable, Hashable {
    let id: String          // full path
    let name: String
    var children: [FileNode]?
    var fileIndex: Int?
    var size: Int64 = 0
    var downloadedBytes: Double = 0
    var priorities: Set<FilePriority> = []

    var isFolder: Bool { children != nil }
    var progress: Double { size > 0 ? downloadedBytes / Double(size) : 0 }
    var isWanted: Bool { priorities.contains { $0 != .doNotDownload } }
    var priority: FilePriority? { priorities.count == 1 ? priorities.first : nil }

    var fileIndexes: [Int] {
        if let fileIndex { return [fileIndex] }
        return children?.flatMap(\.fileIndexes) ?? []
    }

    struct Entry: Equatable {
        let index: Int
        let path: String
        let size: Int64
        let progress: Double
        let priority: FilePriority
    }

    static func tree(_ entries: [Entry]) -> [FileNode] {
        final class Builder {
            var folders: [String: Builder] = [:]
            var folderOrder: [String] = []
            var files: [FileNode] = []
        }
        let root = Builder()
        for e in entries {
            let parts = e.path.split(separator: "/").map(String.init)
            var node = root
            for folder in parts.dropLast() {
                if node.folders[folder] == nil { node.folders[folder] = Builder(); node.folderOrder.append(folder) }
                node = node.folders[folder]!
            }
            node.files.append(FileNode(id: e.path, name: parts.last ?? e.path, children: nil, fileIndex: e.index,
                                       size: e.size, downloadedBytes: Double(e.size) * e.progress, priorities: [e.priority]))
        }
        func build(_ b: Builder, prefix: String) -> [FileNode] {
            let folders = b.folderOrder.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { name -> FileNode in
                let path = prefix.isEmpty ? name : "\(prefix)/\(name)"
                let children = build(b.folders[name]!, prefix: path)
                return FileNode(id: path + "/", name: name, children: children, fileIndex: nil,
                                size: children.reduce(0) { $0 + $1.size },
                                downloadedBytes: children.reduce(0) { $0 + $1.downloadedBytes },
                                priorities: children.reduce(into: Set()) { $0.formUnion($1.priorities) })
            }
            let files = b.files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return folders + files
        }
        return build(root, prefix: "")
    }
}

extension FilePriority {
    var title: LocalizedStringKey {
        switch self {
        case .doNotDownload: "Do not download"
        case .normal: "Normal"
        case .high: "High"
        case .maximum: "Maximum"
        }
    }
}

struct FilesTab: View {
    let session: ServerSession
    let torrent: Torrent
    let details: TorrentDetails

    var body: some View {
        let nodes = FileNode.tree(details.files.map {
            .init(index: $0.index, path: $0.name, size: $0.size, progress: $0.progress, priority: $0.priority)
        })
        VStack(spacing: 0) {
            if !torrent.hasMetadata {
                ContentUnavailableView("Waiting for metadata", systemImage: "hourglass",
                                       description: Text("The file list appears once the torrent's metadata is downloaded."))
            } else {
                HStack {
                    let wanted = details.files.filter { $0.priority != .doNotDownload }
                    Text("\(wanted.count) of \(details.files.count) files · \(Fmt.bytes(wanted.reduce(0) { $0 + $1.size }))")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("All") { set(details.files.map(\.index), .normal) }
                    Button("None") { set(details.files.map(\.index), .doNotDownload) }
                }
                .font(.caption)
                .buttonStyle(.link)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)

                List {
                    OutlineGroup(nodes, children: \.children) { node in
                        FileRow(node: node, allowMaximum: session.capabilities.contains(.maximumFilePriority),
                                setPriority: { set(node.fileIndexes, $0) })
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func set(_ indexes: [Int], _ priority: FilePriority) {
        let hash = torrent.hash
        Task {
            do {
                try await session.run { try await $0.setFilePriority(hash: hash, fileIndexes: indexes, priority) }
                await details.refresh(.files, client: session.client)
            } catch is CancellationError {
            } catch {
                session.commandError = userMessage(for: error)
            }
        }
    }
}

private struct FileRow: View {
    let node: FileNode
    var allowMaximum = true
    let setPriority: (FilePriority) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { node.isWanted }, set: { setPriority($0 ? .normal : .doNotDownload) })) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()

            Image(systemName: node.isFolder ? "folder" : "doc")
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: node.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(node.isWanted ? .primary : .secondary)
                HStack(spacing: 6) {
                    ProgressView(value: min(max(node.progress, 0), 1))
                        .controlSize(.mini)
                        .frame(width: 70)
                    Text(Fmt.percent(node.progress))
                    Text(Fmt.bytes(node.size))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)

            Menu {
                ForEach(FilePriority.allCases.filter { $0 != .maximum || allowMaximum }, id: \.self) { p in
                    Button { setPriority(p) } label: { Text(p.title) }
                }
            } label: {
                if let p = node.priority { Text(p.title) } else { Text("Mixed") }
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .controlSize(.small)
            .fixedSize()
        }
        .help(Text(verbatim: node.id))
    }
}

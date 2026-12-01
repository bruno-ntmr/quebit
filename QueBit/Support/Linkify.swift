import SwiftUI
import QueBitCore

/// Plain text with its http(s) URLs turned into links (torrent comments often carry the release page).
enum Linkify {
    static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return result }
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  let range = Range(match.range, in: text),
                  let attributed = Range<AttributedString.Index>(range, in: result) else { continue }
            result[attributed].link = url
        }
        return result
    }
}

/// A torrent's save path. When the server's folder is mapped to this Mac (Settings › Servers) it is a link that
/// opens the folder in Finder; otherwise selectable text.
struct SavePathText: View {
    let session: ServerSession
    let torrent: Torrent

    var body: some View {
        if session.config.hasLocalFolders {
            Button {
                Task {
                    do {
                        NSWorkspace.shared.open(try await LocalFiles.localURL(for: torrent.savePath, config: session.config))
                    } catch {
                        session.commandError = error.localizedDescription
                    }
                }
            } label: {
                Text(verbatim: torrent.savePath).lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(.link)
            .help("Open in Finder")
        } else {
            Text(verbatim: torrent.savePath).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
        }
    }
}

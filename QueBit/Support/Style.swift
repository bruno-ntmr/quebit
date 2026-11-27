import SwiftUI
import QueBitCore

// QueBit's own look on top of native controls:
// rounded numerals, file-type glyphs, quiet "done" rows, loud active downloads, attention chips.

// MARK: - Numbers

extension View {
    /// SF Rounded with tabular digits: speeds, sizes, ratios, counters.
    func numeric(_ style: Font.TextStyle = .body, weight: Font.Weight = .regular) -> some View {
        font(.system(style, design: .rounded, weight: weight)).monospacedDigit()
    }
}

// MARK: - Selection-aware tint

/// Colored text that turns plain on a selected (accent-filled) table row, where tints lose contrast.
struct SelectionAwareTint: ViewModifier {
    let color: Color
    @Environment(\.backgroundProminence) private var prominence

    func body(content: Content) -> some View {
        content.foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(color))
    }
}

extension View {
    func tint(unlessSelected color: Color) -> some View { modifier(SelectionAwareTint(color: color)) }
}

// MARK: - File type

enum FileKind {
    case video, disc, archive, audio, folder, other

    static func of(_ torrent: Torrent) -> FileKind {
        let ext = (torrent.name as NSString).pathExtension.lowercased()
        switch ext {
        case "mkv", "mp4", "avi", "mov", "m4v", "ts", "webm", "wmv": return .video
        case "iso", "img", "dmg", "vhd", "vmdk": return .disc
        case "zip", "rar", "7z", "tar", "gz", "bz2", "xz": return .archive
        case "mp3", "flac", "m4a", "aac", "wav", "ogg", "ape": return .audio
        case "": return .folder          // multi-file torrents are named after their folder
        default: return ext.count <= 4 && !ext.contains(" ") ? .other : .folder
        }
    }

    var symbol: String {
        switch self {
        case .video: "film"
        case .disc: "opticaldisc"
        case .archive: "archivebox"
        case .audio: "music.note"
        case .folder: "folder"
        case .other: "doc"
        }
    }

    var color: Color {
        switch self {
        case .video: Color("GlyphVideo")
        case .disc: Color("GlyphDisc")
        case .archive: Color("GlyphArchive")
        case .audio: Color("GlyphAudio")
        case .folder: Color("GlyphFolder")
        case .other: Color("GlyphOther")
        }
    }
}

struct FileGlyph: View {
    let kind: FileKind
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(kind.color)
            .frame(width: size, height: size)
            .background(kind.color.opacity(0.15), in: .rect(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

// MARK: - Status

extension TorrentState {
    /// States that deserve attention get a chip; calm states are plain text.
    var needsAttention: Bool {
        switch self {
        case .error, .missingFiles, .stalledDL, .checkingDL, .checkingUP, .checkingResumeData, .moving, .metaDL, .forcedMetaDL:
            true
        default:
            false
        }
    }

    var isActivelyDownloading: Bool {
        self == .downloading || self == .forcedDL
    }
}

struct StatusChip: View {
    let title: LocalizedStringKey
    let color: Color

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: .capsule)
    }
}

// MARK: - Progress

/// Gradient capsule with moving diagonal stripes and the percentage inside — for downloads in progress.
struct ActiveProgressBar: View {
    let fraction: Double

    var body: some View {
        let f = min(max(fraction, 0), 1)
        TimelineView(.animation(minimumInterval: 1 / 20)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
            GeometryReader { geo in
                let filled = geo.size.width * f
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(LinearGradient(colors: [Color.systemAccent.opacity(0.85), Color.systemAccent],
                                             startPoint: .leading, endPoint: .trailing))
                        .overlay(Stripes(phase: phase).clipShape(.capsule))
                        .frame(width: max(filled, geo.size.height))
                    label(filled: filled)
                }
            }
        }
        .frame(height: 15)
    }

    private func label(filled: CGFloat) -> some View {
        let text = Text(Fmt.percent(fraction)).font(.system(size: 10, weight: .bold, design: .rounded)).monospacedDigit()
        return ZStack {
            text.foregroundStyle(.secondary)
            text.foregroundStyle(.white).mask(alignment: .leading) { Rectangle().frame(width: filled) }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct Stripes: View {
    let phase: Double

    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 12
            let offset = CGFloat(phase) * step
            var path = Path()
            var x = -size.height - step + offset
            while x < size.width + step {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                path.addLine(to: CGPoint(x: x + size.height + step / 2, y: 0))
                path.addLine(to: CGPoint(x: x + step / 2, y: size.height))
                path.closeSubpath()
                x += step
            }
            context.fill(path, with: .color(.white.opacity(0.18)))
        }
        .allowsHitTesting(false)
    }
}

/// Muted capsule with the percentage inside — paused / queued / stalled downloads.
struct QuietProgressBar: View {
    let fraction: Double
    var tint: Color = .secondary

    var body: some View {
        let f = min(max(fraction, 0), 1)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(tint.opacity(0.45)).frame(width: max(geo.size.width * f, f > 0 ? geo.size.height : 0))
                Text(Fmt.percent(f))
                    .font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 15)
    }
}

struct ProgressRing: View {
    let fraction: Double
    let color: Color
    var size: CGFloat = 54
    var lineWidth: CGFloat = 6

    var body: some View {
        let f = min(max(fraction, 0), 1)
        ZStack {
            Circle().stroke(.quaternary, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: f)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(verbatim: f >= 1 ? "✓" : "\(Int(f * 100))%")
                .font(.system(size: size * (f >= 1 ? 0.34 : 0.24), weight: .bold, design: .rounded))
                .foregroundStyle(f >= 1 ? color : .primary)
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(Text("Progress"))
        .accessibilityValue(Text(Fmt.percent(f)))
    }
}

// MARK: - Speed graph

struct SpeedSample: Equatable {
    let download: Int64
    let upload: Int64
}

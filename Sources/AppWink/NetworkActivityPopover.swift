import AppWinkCore
import SwiftUI

@MainActor
final class NetworkTrafficIconCache {
    private let cache = NSCache<NSURL, NSImage>()
    private let loadIcon: (String) -> NSImage

    init(loadIcon: @escaping (String) -> NSImage = { NSWorkspace.shared.icon(forFile: $0) }) {
        self.loadIcon = loadIcon
        cache.countLimit = 64
    }

    func icon(for owner: NetworkTrafficOwner) -> NSImage? {
        guard let url = owner.applicationURL else { return nil }
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        let icon = loadIcon(url.path)
        cache.setObject(icon, forKey: url as NSURL)
        return icon
    }
}

struct NetworkActivityPopover: View {
    @ObservedObject var monitor: NetworkApplicationTrafficMonitor
    @ObservedObject private var localization = LocalizationManager.shared
    private let icons = NetworkTrafficIconCache()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(localization.string(for: .networkMonitorTopApplications))
                .font(.headline)
            switch monitor.state {
            case .sampling:
                message(.networkMonitorSampling)
            case .unavailable:
                message(.networkMonitorUnavailable)
            case .active(let rows) where rows.isEmpty:
                message(.networkMonitorIdle)
            case .active(let rows):
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                    GridRow {
                        Text(localization.string(for: .networkMonitorApplication))
                            .gridColumnAlignment(.leading)
                        Text(localization.string(for: .networkMonitorUpload))
                            .gridColumnAlignment(.trailing)
                        Text(localization.string(for: .networkMonitorDownload))
                            .gridColumnAlignment(.trailing)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    ForEach(rows) { row in
                        let upload = rate(row.throughput.uploadBytesPerSecond)
                        let download = rate(row.throughput.downloadBytesPerSecond)
                        GridRow {
                            HStack(spacing: 6) {
                                if let icon = icons.icon(for: row.owner) {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 18, height: 18)
                                        .accessibilityHidden(true)
                                } else {
                                    Image(systemName: "gearshape.2")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 18, height: 18)
                                        .accessibilityHidden(true)
                                }
                                Text(row.owner.name)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .accessibilityLabel(row.owner.name + ", " + localization.string(
                                        for: .networkMonitorAccessibilityValue, arguments: upload, download
                                    ))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .help(row.owner.name)
                            Text(upload)
                                .accessibilityHidden(true)
                            Text(download)
                                .accessibilityHidden(true)
                        }
                        .monospacedDigit()
                    }
                }
            }
            Spacer(minLength: 0)
            Text(localization.string(for: .networkMonitorRankingBasis))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 352, height: 230, alignment: .topLeading)
    }

    private func message(_ key: LocalizationKey) -> some View {
        Text(localization.string(for: key))
            .foregroundStyle(.secondary)
    }

    private func rate(_ bytes: Double) -> String {
        if bytes < 1_024 { return "\(Int(bytes.rounded())) B/s" }
        return NetworkSpeedFormatter.string(bytesPerSecond: bytes)
    }
}

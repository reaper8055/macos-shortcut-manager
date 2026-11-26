import SwiftUI

struct ImportWarningsBanner: View {
    let containsExecutableScripts: Bool
    let hasMultiLineScripts: Bool
    let hasNonWebURLs: Bool
    let hasCollisions: Bool
    let hasSkippedItems: Bool
    @Binding var disableExecutableScripts: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if containsExecutableScripts {
                Label(
                    "This profile contains custom hotkeys that run shell scripts, AppleScripts, Shortcuts, or local/custom URLs. Inspect the full unclipped actions below before importing.",
                    systemImage: "exclamationmark.shield.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
            if hasMultiLineScripts {
                Label(
                    "One or more actions contain multi-line text. Expand the Action & Script Inspector below to read every line.",
                    systemImage: "text.alignleft"
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
            if hasNonWebURLs {
                Label(
                    "Includes local file or custom URL scheme actions. Executable targets and non-HTTP(S) schemes will be blocked at runtime.",
                    systemImage: "link.badge.plus"
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
            if hasCollisions {
                Label(
                    "One or more custom hotkeys have UUID collisions with existing hotkeys and will be imported as new entries instead of overwriting.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
            if hasSkippedItems {
                Label(
                    "Some entries are invalid or protected and will be skipped during import.",
                    systemImage: "info.circle.fill"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if containsExecutableScripts {
                Toggle("Import script, Shortcut & local URL hotkeys as disabled (recommended)", isOn: $disableExecutableScripts)
                    .font(.caption)
            }
        }
        .padding(10)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct ImportChangesTable: View {
    let changes: [ProfileChange]
    @Binding var selectedChangeID: ProfileChange.ID?

    var body: some View {
        Table(changes, selection: $selectedChangeID) {
            TableColumn("Action") { item in
                Text(item.kind.rawValue)
                    .lineLimit(1)
                    .foregroundStyle(item.kind == .skipped ? .orange : (item.kind == .unchanged ? .secondary : .primary))
            }
            .width(75)
            TableColumn("Section") { item in
                Text(item.section)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .width(min: 90, ideal: 110, max: 140)
            TableColumn("Shortcut") { item in
                Text(item.title)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            TableColumn("Current") { item in
                Text(item.from ?? "—")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .width(min: 85, ideal: 95, max: 120)
            TableColumn("New") { item in
                Text(item.to)
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1)
            }
            .width(min: 85, ideal: 95, max: 120)
            TableColumn("Details") { item in
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if item.warning != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.caption2)
                            .help(item.warning ?? "")
                            .accessibilityLabel(item.warning ?? "Warning")
                    }
                    Text(item.details ?? "—")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .frame(minHeight: 160, maxHeight: .infinity)
    }
}

struct ImportActionInspector: View {
    let inspectableChanges: [ProfileChange]
    @Binding var isExpanded: Bool

    var body: some View {
        DisclosureGroup("Action & Script Inspector (Full Unclipped Text)", isExpanded: $isExpanded) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(inspectableChanges) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(item.section): \(item.title)")
                                .font(.caption.bold())
                            if let warning = item.warning {
                                Text(warning)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if let fullDetails = item.fullDetails {
                                Text(fullDetails)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(8)
                                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
                .padding(.top, 6)
            }
            .frame(maxHeight: 160)
        }
        .font(.caption.bold())
    }
}

#if DEBUG
#Preview("Import Changes Table") {
    ImportChangesTable(
        changes: [
            ProfileChange(
                kind: .add,
                section: "Custom Hotkeys",
                title: "Deploy Script",
                from: nil,
                to: "⌥ ⌘ D",
                details: "Shell: echo hello",
                fullDetails: "Shell Script:\necho hello",
                warning: "Runs a shell script"
            ),
            ProfileChange(
                kind: .change,
                section: "System",
                title: "Spotlight",
                from: "⌘ Space",
                to: "⌥ Space"
            )
        ],
        selectedChangeID: .constant(nil)
    )
    .frame(width: 720, height: 240)
    .padding()
}
#endif

import SwiftUI

struct ImportWarningsBanner: View {
    let hasBlockedItems: Bool
    let hasExecutableScripts: Bool
    let hasLocalFiles: Bool
    let hasMultiLineScripts: Bool
    let hasCollisions: Bool
    let hasOtherSkippedItems: Bool
    let hasEnabledGuardedActions: Bool
    let isInspectorExpanded: Bool
    @Binding var scriptPolicy: ScriptImportPolicy

    private var hasGuardedActions: Bool {
        hasExecutableScripts || hasLocalFiles
    }

    private var backgroundTint: Color {
        if hasGuardedActions || hasCollisions || hasMultiLineScripts {
            return scriptPolicy == .allowGuarded && hasEnabledGuardedActions ? .red : .orange
        }
        if hasBlockedItems {
            return .red
        }
        return .secondary
    }

    private var policyNoteText: String {
        if !hasEnabledGuardedActions {
            switch scriptPolicy {
            case .disableGuarded, .allowGuarded:
                return "All guarded actions in this profile are already disabled."
            case .skipGuarded:
                return scriptPolicy.shortDescription
            }
        }
        if scriptPolicy == .allowGuarded {
            return "Warning: Guarded scripts, Shortcuts, and local file actions will be imported enabled and can trigger immediately."
        }
        return scriptPolicy.shortDescription
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if hasBlockedItems {
                Label(
                    "Blocked actions target disallowed URL schemes, executables, or invalid paths and will always be skipped.",
                    systemImage: "xmark.octagon.fill"
                )
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
            }
            if hasExecutableScripts {
                Label(
                    "Contains custom hotkeys that run shell scripts, AppleScripts, or Shortcuts. Inspect the full actions below before importing.",
                    systemImage: "exclamationmark.shield.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
            if hasLocalFiles {
                Label(
                    "Contains actions that open local files or folders. Non-executable targets are guarded by Script Guard.",
                    systemImage: "doc.badge.gearshape"
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
            if hasMultiLineScripts {
                Label(
                    isInspectorExpanded
                        ? "One or more actions contain multi-line text. Review every line in the Action & Script Inspector below."
                        : "One or more actions contain multi-line text. Expand the Action & Script Inspector below to read every line.",
                    systemImage: "text.alignleft"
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
            if hasOtherSkippedItems {
                Label(
                    "Some entries are invalid or protected and will be skipped during import.",
                    systemImage: "info.circle.fill"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if hasGuardedActions {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Picker("Script Guard", selection: $scriptPolicy) {
                            ForEach(ScriptImportPolicy.allCases) { policy in
                                Text(policy.title).tag(policy)
                            }
                        }
                        .pickerStyle(.menu)
                        .controlSize(.small)
                        .font(.caption)
                        Spacer(minLength: 0)
                    }
                    Text(policyNoteText)
                        .font(.caption2)
                        .foregroundStyle(scriptPolicy == .allowGuarded && hasEnabledGuardedActions ? .red : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(8)
        .background(
            DesignTokens.Surface.tint(backgroundTint),
            in: RoundedRectangle(token: DesignTokens.Radius.banner)
        )
    }
}

struct ImportChangesTable: View {
    let changes: [ProfileChange]
    @Binding var selectedChangeID: ProfileChange.ID?

    private func actionColor(for item: ProfileChange) -> Color {
        if item.isBlocked { return .red }
        switch item.kind {
        case .skipped: return .orange
        case .unchanged: return .secondary
        case .add, .change: return item.disabledByPolicy ? .orange : .primary
        }
    }

    private func detailsBadge(for item: ProfileChange) -> (symbol: String, color: Color, tooltip: String)? {
        if case .blocked(let reason) = item.risk {
            return ("xmark.octagon.fill", .red, item.warning ?? reason)
        }
        if item.risk == .executable {
            return ("exclamationmark.shield.fill", .orange, item.warning ?? "Executable action")
        }
        if item.risk == .localFile {
            return ("doc.badge.gearshape", .orange, item.warning ?? "Local file action")
        }
        if item.hasUUIDCollision {
            return ("exclamationmark.triangle.fill", .orange, item.warning ?? "UUID collision")
        }
        if let warning = item.warning {
            return ("exclamationmark.triangle.fill", .orange, warning)
        }
        if let advisory = item.advisoryNote {
            return ("info.circle.fill", .secondary, advisory)
        }
        return nil
    }

    private func detailsText(for item: ProfileChange) -> String {
        switch (item.details, item.advisoryNote) {
        case (let details?, let note?):
            "\(details) — \(note)"
        case (let details?, nil):
            details
        case (nil, let note?):
            note
        case (nil, nil):
            "—"
        }
    }

    var body: some View {
        Table(changes, selection: $selectedChangeID) {
            TableColumn("Action") { item in
                Text(item.actionDisplayLabel)
                    .lineLimit(1)
                    .foregroundStyle(actionColor(for: item))
            }
            .width(min: 95, ideal: 112, max: 135)
            TableColumn("Section") { item in
                Text(item.section)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .width(min: 80, ideal: 95, max: 130)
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
            .width(min: 105, ideal: 125, max: 145)
            TableColumn("Details") { item in
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let badge = detailsBadge(for: item) {
                        Image(systemName: badge.symbol)
                            .foregroundStyle(badge.color)
                            .font(.caption2)
                            .help(badge.tooltip)
                            .accessibilityLabel(badge.tooltip)
                    }
                    Text(detailsText(for: item))
                        .font(.caption)
                        .foregroundStyle(item.isBlocked ? .red : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .frame(minHeight: 80, idealHeight: 120, maxHeight: .infinity)
    }
}

struct ImportActionInspector: View {
    let inspectableChanges: [ProfileChange]
    let contextHeader: String
    @Binding var isExpanded: Bool

    var body: some View {
        DisclosureGroup("Action & Script Inspector (Full Unclipped Text)", isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 6) {
                Text(contextHeader)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(inspectableChanges) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text("\(item.section): \(item.title)")
                                        .font(.caption.bold())
                                    if item.disabledByPolicy {
                                        Text("Disabled by Script Guard")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(.orange.opacity(DesignTokens.Opacity.pillFill), in: Capsule())
                                    } else if item.isBlocked {
                                        Text("Blocked")
                                            .font(.caption2)
                                            .foregroundStyle(.red)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(.red.opacity(DesignTokens.Opacity.pillFill), in: Capsule())
                                    }
                                }
                                if let warning = item.warning {
                                    Text(warning)
                                        .font(.caption)
                                        .foregroundStyle(item.isBlocked ? .red : .orange)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                if let advisory = item.advisoryNote {
                                    Text(advisory)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                if let fullDetails = item.fullDetails {
                                    Text(fullDetails)
                                        .font(.system(.caption, design: .monospaced))
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(8)
                                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(token: DesignTokens.Radius.chip))
                                }
                            }
                        }
                    }
                }
                .frame(minHeight: 40, idealHeight: 72, maxHeight: 100)
            }
            .padding(.top, 4)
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
                section: "Custom",
                title: "Deploy Script",
                from: nil,
                to: "⌥ ⌘ D (off)",
                details: "Shell: echo hello",
                fullDetails: "Shell Script:\necho hello",
                warning: "Executes Run Shell Script.",
                risk: .executable,
                disabledByPolicy: true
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

import Foundation

/// One line of the profile import preview.
struct ProfileChange: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case add = "Add"
        case change = "Change"
        case unchanged = "Unchanged"
        case skipped = "Skipped"
    }

    let id: UUID
    let kind: Kind
    let section: String
    let title: String
    let from: String?
    let to: String
    let details: String?
    let fullDetails: String?
    let warning: String?
    let hasUUIDCollision: Bool
    let risk: ActionImportRisk?
    let disabledByPolicy: Bool
    let isMultiLine: Bool
    let advisoryNote: String?

    var actionDisplayLabel: String {
        guard disabledByPolicy else { return kind.rawValue }
        switch kind {
        case .add: return "Add (Disabled)"
        case .change: return "Change (Disabled)"
        case .unchanged, .skipped: return kind.rawValue
        }
    }

    var isBlocked: Bool {
        risk?.isBlocked == true
    }

    init(
        id: UUID = UUID(),
        kind: Kind,
        section: String,
        title: String,
        from: String?,
        to: String,
        details: String? = nil,
        fullDetails: String? = nil,
        warning: String? = nil,
        hasUUIDCollision: Bool = false,
        risk: ActionImportRisk? = nil,
        disabledByPolicy: Bool = false,
        isMultiLine: Bool = false,
        advisoryNote: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.section = section
        self.title = title
        self.from = from
        self.to = to
        self.details = details
        self.fullDetails = fullDetails
        self.warning = warning
        self.hasUUIDCollision = hasUUIDCollision
        self.risk = risk
        self.disabledByPolicy = disabledByPolicy
        self.isMultiLine = isMultiLine
        self.advisoryNote = advisoryNote
    }
}

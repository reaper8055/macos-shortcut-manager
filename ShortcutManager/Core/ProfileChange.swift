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
        hasUUIDCollision: Bool = false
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
    }
}

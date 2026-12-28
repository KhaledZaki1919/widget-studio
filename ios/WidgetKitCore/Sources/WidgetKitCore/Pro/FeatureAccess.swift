import Foundation

/// Why Pro is offered; the app shows a localized sentence for each (`pro.reason.<rawValue>`).
public enum UpgradeReason: String, Sendable, CaseIterable, Codable {
    case general, designLimit, bulkImport, batchShare, premiumDesign, advancedStyle
}

public enum AccessDecision: Sendable, Equatable {
    case allow
    /// It can be looked at, not saved.
    case preview(UpgradeReason)
    /// Allowed, but the widget needs something set up first (no App Group on this install).
    case setup
    /// StoreKit hasn't answered yet: wait, don't sell and don't refuse.
    case loading
    case upgrade(UpgradeReason)
}

/// A refused change. Nothing was written.
public struct AccessDenied: Error, Sendable, Equatable {
    public let decision: AccessDecision

    public init(_ decision: AccessDecision) { self.decision = decision }
}

/// The one policy for Free and Pro (ADR-048), used by the screens and again by the code that writes.
public struct FeatureAccess: Sendable, Equatable {
    /// Active saved designs on Free. Templates, the bin and the sizes of one design don't count.
    public static let freeDesigns = 5

    public let membership: Membership
    public let activeDesigns: Int
    /// The owner's changes to the Free plan (ADR-053).
    public let terms: AccessTerms

    public init(membership: Membership, activeDesigns: Int, terms: AccessTerms = .standard) {
        self.membership = membership
        self.activeDesigns = activeDesigns
        self.terms = terms
    }

    public var isPro: Bool { membership.isPro }
    public var remaining: Int { max(0, terms.freeDesigns - activeDesigns) }
    /// The cap the store enforces when it writes; nil is no cap.
    public var designLimit: Int? { isPro ? nil : terms.freeDesigns }

    private func needsPro(_ reason: UpgradeReason) -> AccessDecision {
        isPro || terms.open.contains(reason) ? .allow : membership.isKnown ? .upgrade(reason) : .loading
    }

    /// New designs: `premium` for an unchanged design of a Pro collection.
    public func newDesigns(_ count: Int = 1, premium: Bool = false) -> AccessDecision {
        if premium {
            let decision = needsPro(.premiumDesign)
            if decision != .allow || isPro { return decision }
        }
        return count <= remaining ? .allow : needsPro(.designLimit)
    }

    /// Several designs in one import, or any .zip. One design is free, however many files carry it, and
    /// so is the user's own backup coming back.
    public func importing(count: Int, isArchive: Bool, isRecovery: Bool = false) -> AccessDecision {
        !isRecovery && (count > 1 || isArchive) ? needsPro(.bulkImport) : .allow
    }

    /// Several designs in one file. A full backup isn't a share and is always allowed.
    public func sharing(count: Int) -> AccessDecision { count > 1 ? needsPro(.batchShare) : .allow }

    /// Saving a design changed with Pro tools.
    public func style(_ tools: Set<ProTool>) -> AccessDecision { tools.isEmpty ? .allow : needsPro(.advancedStyle) }

    public func template(_ access: TemplateAccess) -> AccessDecision {
        access == .free || isPro || terms.open.contains(.premiumDesign) ? .allow : .preview(.premiumDesign)
    }

    /// Placing a saved design on the Home or Lock Screen is free; it only needs the shared container.
    public func placing(isShared: Bool) -> AccessDecision { isShared ? .allow : .setup }
}

import Foundation
import Testing
@testable import WidgetKitCore

/// The rules of Free and Pro (ADR-048), without StoreKit: `ProStoreTests` in the app covers real transactions.
struct ProTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let day: TimeInterval = 86_400

    func store() -> SharedStore {
        SharedStore(location: StoreLocation(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), appGroupID: nil, source: nil))
    }

    func design(_ name: String = "A", template: String = "mono.clock.digital") throws -> SavedDesign {
        SavedDesign(name: name, template: try #require(TemplateLibrary.template(id: template)))
    }

    func subscription(_ plan: ProPlan = .monthly, ends: TimeInterval) -> ProRight {
        ProRight(plan: plan, purchased: now.addingTimeInterval(-10 * day), expires: now.addingTimeInterval(ends))
    }

    // MARK: Products and prices

    @Test func identifiersAndTypes() {
        #expect(ProPlan.allCases.map(\.productID) == ["com.khaled.widgetstudio.pro.monthly", "com.khaled.widgetstudio.pro.yearly",
                                                      "com.khaled.widgetstudio.pro.lifetime"])
        #expect(ProPlan(productID: "com.khaled.widgetstudio.pro.weekly") == nil)
        #expect(ProPlan.monthly.matches(isSubscription: true, isNonConsumable: false, months: 1))
        #expect(!ProPlan.yearly.matches(isSubscription: true, isNonConsumable: false, months: 1))
        #expect(!ProPlan.lifetime.matches(isSubscription: true, isNonConsumable: false, months: nil))
    }

    @Test func savingsAreHonest() throws {
        func price(_ text: String, _ currency: String = "EGP", group: String? = "g") throws -> ComparablePrice {
            ComparablePrice(amount: try #require(Decimal(string: text)), currency: currency, group: group)
        }
        #expect(ProSavings.percent(monthly: try price("49"), yearly: try price("349")) == 40)
        #expect(ProSavings.percent(monthly: try price("1.99", "USD"), yearly: try price("14.99", "USD")) == 37)
        // Rounded down, never up; hidden when nothing is saved or the two can't be compared.
        #expect(ProSavings.percent(monthly: try price("10"), yearly: try price("119.99")) == nil)
        #expect(ProSavings.percent(monthly: try price("10"), yearly: try price("120")) == nil)
        #expect(ProSavings.percent(monthly: try price("10"), yearly: try price("150")) == nil)
        #expect(ProSavings.percent(monthly: try price("0"), yearly: try price("10")) == nil)
        #expect(ProSavings.percent(monthly: nil, yearly: try price("10")) == nil)
        #expect(ProSavings.percent(monthly: try price("49", "USD"), yearly: try price("349")) == nil)
        #expect(ProSavings.percent(monthly: try price("49", group: nil), yearly: try price("349", group: nil)) == nil)
    }

    // MARK: Membership

    @Test func rightsStandAlone() {
        var lifetime = ProRight(plan: .lifetime, purchased: now)
        let monthly = subscription(ends: day)
        let both = Membership.resolve([monthly, lifetime], now: now)
        #expect(both.plan == .lifetime && both.subscription == monthly && both.validUntil == nil)
        // A refunded lifetime falls back to the subscription, and an expired subscription to lifetime.
        lifetime.revoked = now
        #expect(Membership.resolve([monthly, lifetime], now: now).plan == .monthly)
        lifetime.revoked = nil
        #expect(Membership.resolve([subscription(ends: -1), lifetime], now: now).plan == .lifetime)
        #expect(Membership.resolve([], now: now) == .free)
    }

    @Test func expiryGraceRetryAndCancel() {
        var right = subscription(ends: -60)
        right.isInBillingRetry = true
        let retry = Membership.resolve([right], now: now)
        #expect(!retry.isPro && retry.lapsed?.isInBillingRetry == true)
        right.graceUntil = now.addingTimeInterval(day)
        #expect(Membership.resolve([right], now: now).isPro && right.isInGrace(now))
        #expect(!Membership.resolve([right], now: now.addingTimeInterval(2 * day)).isPro)
        // Turning renewal off changes nothing until the paid time ends.
        var canceled = subscription(.yearly, ends: 30 * day)
        canceled.willRenew = false
        #expect(Membership.resolve([canceled], now: now).plan == .yearly)
        var refunded = subscription(ends: 30 * day)
        refunded.revoked = now
        #expect(!Membership.resolve([refunded], now: now).isPro)
        var replaced = subscription(ends: 30 * day)
        replaced.isUpgraded = true
        #expect(!Membership.resolve([replaced], now: now).isPro)
        // Without a verified expiry a subscription covers nothing.
        #expect(!Membership.resolve([ProRight(plan: .monthly, purchased: now)], now: now).isPro)
    }

    @Test func offlineRightsEndWhenTheirTimeDoes() {
        let member = Membership.resolve([subscription(ends: day)], now: now)
        #expect(member.current(at: now).isPro && !member.current(at: now.addingTimeInterval(2 * day)).isPro)
        #expect(!Membership.unknown.current(at: now).isKnown)
    }

    @Test func snapshotIsBoundedAndNeverTrustedBlindly() throws {
        let location = store().location
        let pro = MembershipSnapshot(Membership.resolve([subscription(ends: day)], now: now), now: now)
        #expect(try pro.write(location))
        #expect(try !pro.write(location))
        let read = try #require(MembershipSnapshot.read(location))
        #expect(read == pro && read.allowsPro(now: now) && !read.allowsPro(now: now.addingTimeInterval(2 * day)))
        let lifetime = MembershipSnapshot(Membership.resolve([ProRight(plan: .lifetime, purchased: now)], now: now), now: now)
        #expect(lifetime.allowsPro(now: now.addingTimeInterval(40 * day)) && !lifetime.allowsPro(now: now.addingTimeInterval(46 * day)))
        #expect(!lifetime.allowsPro(now: now.addingTimeInterval(-day)))
        var future = pro
        future.version = 2
        #expect(!future.allowsPro(now: now))
        try Data("not json".utf8).write(to: MembershipSnapshot.url(location))
        #expect(MembershipSnapshot.read(location) == nil)
    }

    // MARK: Policy

    @Test func policy() {
        let free = FeatureAccess(membership: .free, activeDesigns: 4)
        #expect(free.remaining == 1 && free.newDesigns() == .allow && free.newDesigns(2) == .upgrade(.designLimit))
        #expect(FeatureAccess(membership: .free, activeDesigns: 5).newDesigns() == .upgrade(.designLimit))
        #expect(FeatureAccess(membership: .free, activeDesigns: 9).remaining == 0)
        #expect(FeatureAccess(membership: .unknown, activeDesigns: 5).newDesigns() == .loading)
        #expect(free.importing(count: 1, isArchive: false) == .allow && free.importing(count: 2, isArchive: false) == .upgrade(.bulkImport))
        #expect(free.importing(count: 1, isArchive: true) == .upgrade(.bulkImport))
        #expect(free.importing(count: 9, isArchive: false, isRecovery: true) == .allow)
        #expect(free.sharing(count: 1) == .allow && free.sharing(count: 2) == .upgrade(.batchShare))
        #expect(free.style([]) == .allow && free.style([.gradient]) == .upgrade(.advancedStyle))
        #expect(free.template(.free) == .allow && free.template(.pro) == .preview(.premiumDesign))
        #expect(free.newDesigns(premium: true) == .upgrade(.premiumDesign) && free.placing(isShared: false) == .setup)
        for plan in ProPlan.allCases {
            let right = ProRight(plan: plan, purchased: now, expires: plan.isRecurring ? now.addingTimeInterval(day) : nil)
            let pro = FeatureAccess(membership: .resolve([right], now: now), activeDesigns: 300)
            #expect(pro.newDesigns(50, premium: true) == .allow && pro.importing(count: 50, isArchive: true) == .allow)
            #expect(pro.style(Set(ProTool.allCases)) == .allow && pro.template(.pro) == .allow && pro.designLimit == nil)
        }
    }

    // MARK: Five designs

    @Test func sixthSaveIsRefusedAndEditingIsNot() throws {
        let store = store()
        for index in 0..<5 { try store.save(design("\(index)"), limit: 5) }
        #expect(throws: SharedStore.LimitError.designLimit) { try store.save(design("6"), limit: 5) }
        let first = try #require(store.designs().first)
        #expect(throws: SharedStore.LimitError.designLimit) { try store.duplicate(id: first.id, name: "copy", limit: 5) }
        #expect(throws: SharedStore.LimitError.designLimit) { try store.add([(try design(), nil)], limit: 5) }
        var edited = first
        edited.name = "Edited"
        try store.save(edited, limit: 5)
        #expect(store.designs().count == 5 && store.design(id: first.id)?.name == "Edited")
        try store.save(design("6"))
        // Over the limit nothing is lost and edits still save.
        edited.name = "Again"
        try store.save(edited, limit: 5)
        #expect(store.designs().count == 6)
    }

    /// Many writers at four designs: exactly one gets the last place.
    @Test func concurrentSavesNeverPassTheLimit() async throws {
        let store = store()
        for index in 0..<4 { try store.save(design("\(index)"), limit: 5) }
        let new = try (0..<16).map { try design("new \($0)") }
        let saved = await withTaskGroup(of: Bool.self) { group in
            for item in new {
                group.addTask { (try? SharedStore(location: store.location).add([(item, nil)], limit: 5)) != nil }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(saved == 1 && store.designs().count == 5)
    }

    @Test func severalAreAddedTogetherOrNotAtAll() throws {
        let store = store()
        let items = try (0..<3).map { (design: try design("\($0)"), image: Data?.none) }
        #expect(throws: SharedStore.LimitError.designLimit) { try store.add(items, limit: 2) }
        #expect(store.designs().isEmpty)
        #expect(try store.add(items, limit: 3).count == 3)
        // The same id never lands on a saved design.
        let again = try store.add([items[0]])
        #expect(again[0].id != items[0].design.id && store.designs().count == 4)
    }

    @Test func theBinGivesBackWhatWasThereButMakesNoRoom() throws {
        let store = store()
        for index in 0..<7 { try store.save(design("\(index)")) }
        let ids = Set(store.designs().map(\.id))
        try store.delete(ids: ids)
        for id in ids { try store.restoreFromBin(id: id, limit: 5) }
        #expect(Set(store.designs().map(\.id)) == ids)

        let full = self.store()
        for index in 0..<5 { try full.save(design("\(index)"), limit: 5) }
        let victim = try #require(full.designs().first)
        try full.delete(id: victim.id)
        try full.save(design("new"), limit: 5)
        #expect(throws: SharedStore.LimitError.designLimit) { try full.restoreFromBin(id: victim.id, limit: 5) }
        #expect(full.bin().count == 1 && full.designs().count == 5)
        try full.restoreFromBin(id: victim.id)
        #expect(full.designs().count == 6)
    }

    @Test func onlyOnesOwnBackupIsRecovery() throws {
        let mine = store()
        for index in 0..<6 { try mine.save(design("\(index)")) }
        let backup = try DesignSharing.restore(DesignSharing.backup(mine.designs(), library: mine.libraryID) { _ in nil })
        guard case .backup(let library) = backup.origin else { Issue.record("not a backup"); return }
        #expect(library == mine.libraryID && mine.isRecovery(library: library, designs: []))
        // A new phone: everything comes back, and it stays that library.
        let phone = store()
        #expect(phone.isRecovery(library: library, designs: backup.designs.map(\.0)))
        phone.adopt(library: library)
        try phone.add(backup.designs.map { (design: $0.0, image: $0.1) })
        #expect(phone.designs().count == 6 && phone.isRecovery(library: library, designs: []))
        // Someone else's afterwards is an import like any other.
        let other = try design("other", template: "mono.weather.forecast")
        #expect(!phone.isRecovery(library: "someone", designs: [other]) && phone.isRecovery(library: "someone", designs: phone.designs()))
        // Designs sent together never are.
        #expect(try DesignSharing.restore(DesignSharing.backup([other, other]) { _ in nil }).origin == .bundle)
    }

    // MARK: Pro tools

    @Test func toolsAreFreeAgainWhenTheirEffectIsGone() throws {
        let original = try design(template: "mono.weather.forecast")
        let ember = ProStyle.apply(ProStyle.gradients[0], to: original)
        #expect(ember.spec.allLayouts.allSatisfy { $0.background.type == .gradient })
        #expect(ProStyle.pending([.gradient], from: original, to: ember) == [.gradient])
        #expect(ProStyle.pending([.gradient, .typography], from: original, to: original).isEmpty)
        // A design saved with Pro stays editable without it.
        var renamed = ember
        renamed.name = "Mine"
        #expect(ProStyle.pending([], from: ember, to: renamed).isEmpty)
    }

    @Test(arguments: ["mono.weather.forecast", "mono.battery.gauge", "mono.media.player", "mono.lock.ring", "mono.photo.polaroid", "mono.calendar.month"])
    func everyToolKeepsADesignValid(_ id: String) throws {
        guard let template = TemplateLibrary.template(id: id) else { return }
        let design = SavedDesign(name: "A", template: template)
        var made = ProStyle.gradients.map { ProStyle.apply($0, to: design) }
        made += ProStyle.typefaces.map { ProStyle.apply($0, to: design) }
        made += ProStyle.Depth.allCases.map { ProStyle.apply($0, to: design) }
        made += [0.85, 1.1].map { ProStyle.space(by: $0, in: design) }
        for result in made {
            #expect(DesignEditing.validate(result).isEmpty, "\(DesignEditing.validate(result))")
            #expect(result.spec.layoutFamilies == design.spec.layoutFamilies)
            #expect(result.spec.allLayouts.map(\.layers.count) == design.spec.allLayouts.map(\.layers.count))
        }
    }
}

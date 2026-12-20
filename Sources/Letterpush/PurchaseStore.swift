import Foundation
import Observation
import StoreKit

/// The in-app purchases: a one-time (non-consumable) unlock for connecting more than one site, and tips
/// (consumables) that only say thanks and unlock nothing. Everything else in the app is free.
/// The entitlement is read from StoreKit every launch, never stored by the app.
@Observable
@MainActor
final class PurchaseStore {
    /// The product in App Store Connect (non-consumable)
    static let multipleSitesProductID = "tech.web-apps.letterpush.multisite"

    /// Tips, smallest first: おやつ ¥300, コーヒー ¥800, ランチ ¥1,500 (names and prices are set in App Store Connect) (consumable: the same person can send one again)
    static let tipProductIDs = ["tech.web-apps.letterpush.tip.small", "tech.web-apps.letterpush.tip.medium",
                                "tech.web-apps.letterpush.tip.large"]

    private(set) var product: Product?
    private(set) var tips: [Product] = []
    private(set) var isUnlocked = false
    private(set) var isPurchasing = false
    /// The product could not be loaded (offline, or not set up in App Store Connect yet)
    private(set) var loadFailed = false

    enum Outcome {
        case purchased
        /// Waiting for approval (Ask to Buy) or for the payment to go through; unlocks by itself later
        case pending
        case cancelled
    }

    @ObservationIgnored private var updates: Task<Void, Never>?

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-LetterpushUnlockMultipleSites") { isUnlocked = true }
        #endif
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case let .verified(transaction) = result { await transaction.finish() }
                await self?.refreshEntitlements()
            }
        }
        Task {
            await refreshEntitlements()
            await loadProduct()
        }
    }

    func loadProduct() async {
        do {
            let products = try await Product.products(for: [Self.multipleSitesProductID] + Self.tipProductIDs)
            product = products.first { $0.id == Self.multipleSitesProductID }
            tips = products.filter { Self.tipProductIDs.contains($0.id) }.sorted { $0.price < $1.price }
            loadFailed = product == nil
        } catch {
            loadFailed = true
        }
    }

    func refreshEntitlements() async {
        var unlocked = false
        for await result in Transaction.currentEntitlements {
            if case let .verified(transaction) = result, transaction.productID == Self.multipleSitesProductID,
               transaction.revocationDate == nil {
                unlocked = true
            }
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-LetterpushUnlockMultipleSites") { unlocked = true }
        #endif
        isUnlocked = unlocked
    }

    /// Buys the multiple sites unlock
    func purchase() async throws -> Outcome {
        if product == nil { await loadProduct() }
        guard let product else { throw PurchaseError.unavailable }
        return try await buy(product)
    }

    /// Sends a tip. It unlocks nothing; the transaction is finished at once
    func tip(_ product: Product) async throws -> Outcome {
        try await buy(product)
    }

    private func buy(_ product: Product) async throws -> Outcome {
        guard !isPurchasing else { return .cancelled }
        isPurchasing = true
        defer { isPurchasing = false }
        switch try await product.purchase() {
        case let .success(.verified(transaction)):
            await transaction.finish()
            await refreshEntitlements()
            return .purchased
        case .success(.unverified):
            throw PurchaseError.unverified
        case .pending:
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .cancelled
        }
    }

    /// Asks the App Store for this Apple Account's purchases again (the "Restore Purchases" button)
    func restore() async throws {
        try await AppStore.sync()
        await refreshEntitlements()
    }

    enum PurchaseError: LocalizedError {
        case unavailable
        case unverified
        var errorDescription: String? {
            switch self {
            case .unavailable: String(localized: "App Storeから商品の情報を取れませんでした。通信できる状態でもう一度試してください")
            case .unverified: String(localized: "購入を確かめられませんでした")
            }
        }
    }
}

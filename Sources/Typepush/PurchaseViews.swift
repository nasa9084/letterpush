import StoreKit
import SwiftUI

/// Explains the multiple sites purchase and sells it. Shown when the user tries to add a second site or move to another
struct MultipleSitesSheet: View {
    @Environment(PurchaseStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var restoring = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.largeTitle)
                            .foregroundStyle(Color.accentColor)
                        Text("いくつものサイトを切り替えて書く")
                            .font(.title3.bold())
                        Text("1つのサイトまでは、すべての機能を無料で使えます。一度買うと、サイトをいくつでもつないで、記事の一覧の上から切り替えられるようになります。")
                        Text("買い切りで、毎月の支払いはありません。同じApple Accountの端末なら、「購入を復元」で使えます。")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }
                    .padding(.vertical, 8)
                }
                if store.isUnlocked {
                    Section {
                        Label("購入済みです", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                } else {
                    Section {
                        Button {
                            Task { await buy() }
                        } label: {
                            HStack {
                                Text(buyTitle)
                                if store.isPurchasing {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(store.isPurchasing || restoring || (store.product == nil && !store.loadFailed))
                        .accessibilityIdentifier("buy-multiple-sites")
                        Button {
                            Task { await restore() }
                        } label: {
                            HStack {
                                Text("購入を復元")
                                if restoring {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(store.isPurchasing || restoring)
                    } footer: {
                        if let error { Text(error).foregroundStyle(.red) }
                    }
                }
            }
            .navigationTitle("複数のサイト")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } }
            }
            .task { if store.product == nil { await store.loadProduct() } }
        }
    }

    private var buyTitle: String {
        if let product = store.product { return String(localized: "\(product.displayPrice)で購入") }
        return store.loadFailed ? String(localized: "購入（商品の情報を取り直す）") : String(localized: "商品の情報を取得しています")
    }

    private func buy() async {
        error = nil
        do {
            switch try await store.purchase() {
            case .purchased:
                model.show(String(localized: "複数のサイトを使えるようになりました"))
                dismiss()
            case .pending:
                model.show(String(localized: "承認を待っています。承認されると使えるようになります"))
                dismiss()
            case .cancelled:
                break
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func restore() async {
        error = nil
        restoring = true
        defer { restoring = false }
        do {
            try await store.restore()
            if store.isUnlocked {
                model.show(String(localized: "購入を復元しました"))
                dismiss()
            } else {
                error = String(localized: "このApple Accountでの購入は見つかりませんでした")
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Tips in Settings. They only say thanks and unlock nothing
struct SupportSection: View {
    @Environment(PurchaseStore.self) private var store
    /// How many tips were sent while the screen is open. The thanks show from the first, and the heart bounces for each
    @State private var sentCount = SupportSection.initialSentCount
    @State private var error: String?

    var body: some View {
        Section {
            if sentCount > 0 { TipThanks(sentCount: sentCount) }
            if store.tips.isEmpty {
                Group {
                    if store.loadFailed { Text("App Storeにつながりません") } else { Text("読み込んでいます") }
                }
                .foregroundStyle(.secondary)
            }
            ForEach(store.tips, id: \.id) { product in
                Button {
                    Task { await tip(product) }
                } label: {
                    LabeledContent {
                        Text(product.displayPrice)
                    } label: {
                        Label(product.displayName, systemImage: symbol(for: product))
                    }
                }
                .disabled(store.isPurchasing)
            }
        } header: {
            DescribedSectionHeader(Text("開発を応援する"),
                                   description: Text("Typepushの開発を応援できます。機能は変わりません。何度でも送れます。"))
        } footer: {
            if let error { Text(error).foregroundStyle(.red) }
        }
        .task { if store.tips.isEmpty { await store.loadProduct() } }
    }

    private func symbol(for product: Product) -> String {
        switch PurchaseStore.tipProductIDs.firstIndex(of: product.id) {
        case 0: "birthday.cake"
        case 1: "cup.and.saucer"
        default: "fork.knife"
        }
    }

    private func tip(_ product: Product) async {
        error = nil
        do {
            switch try await store.tip(product) {
            case .purchased:
                withAnimation(.spring) { sentCount += 1 }
                AccessibilityNotification.Announcement(TipThanks.announcement).post()
            case .pending, .cancelled: break
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Screenshots cannot go through a purchase, so they ask for the thanks (Debug builds only)
    private static var initialSentCount: Int {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-TypepushTipThanks") { return 1 }
        #endif
        return 0
    }
}

/// The thanks for a tip, at the top of the section, right above what was tapped. Not an alert: the App Store has just
/// shown its own, and there is nothing to choose in this one
private struct TipThanks: View {
    static var announcement: String {
        String(localized: "ありがとうございます！") + String(localized: "応援を受け取りました！これからの開発の励みにします！")
    }

    let sentCount: Int

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "heart.fill")
                .font(.system(size: 44))
                .foregroundStyle(.pink)
                .symbolEffect(.bounce, value: sentCount)
                .accessibilityHidden(true)
            Text("ありがとうございます！")
                .font(.title2.bold())
            Text("応援を受け取りました！これからの開発の励みにします！")
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tip-thanks")
    }
}

/// The settings rows for the multiple sites purchase
struct MultipleSitesSection: View {
    @Environment(PurchaseStore.self) private var store
    @Binding var showingPurchase: Bool

    init(showingPurchase: Binding<Bool>) {
        _showingPurchase = showingPurchase
    }

    var body: some View {
        Section {
            if store.isUnlocked {
                LabeledContent {
                    Text("購入済み")
                } label: {
                    Text("複数のサイト")
                }
            } else {
                Button {
                    showingPurchase = true
                } label: {
                    LabeledContent {
                        // Missing until the App Store answers; the row still opens the sheet, which can retry
                        if let product = store.product { Text(product.displayPrice) }
                    } label: {
                        Text("複数のサイトを使えるようにする")
                    }
                }
            }
        }
    }
}

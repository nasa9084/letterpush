import SwiftUI

@main
struct LetterpushApp: App {
    @State private var model: AppModel
    @State private var store = PurchaseStore()

    init() {
        #if DEBUG
        DemoData.install()
        #endif
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(store)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if model.config == nil {
                SetupView()
            } else {
                MainView()
                    // Another site: start again with nothing selected
                    .id(model.config?.id)
            }
        }
        .overlay(alignment: .bottom) { ToastView() }
        .sheet(item: $model.pendingConflicts) { pending in
            ConflictSheet(pending: pending)
        }
    }
}

/// A short message at the bottom of the screen
struct ToastView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let toast = model.toast {
            Text(toast.message)
                .font(.callout)
                .foregroundStyle(toast.isError ? Color.white : Color.primary)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(toast.isError ? AnyShapeStyle(Color.red) : AnyShapeStyle(.regularMaterial), in: Capsule())
                .padding(.bottom, 24)
                .padding(.horizontal, 16)
                .onTapGesture { model.toast = nil }
                .task(id: toast.id) {
                    try? await Task.sleep(for: .seconds(toast.isError ? 6 : 3))
                    if model.toast?.id == toast.id { model.toast = nil }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityIdentifier("toast")
        }
    }
}

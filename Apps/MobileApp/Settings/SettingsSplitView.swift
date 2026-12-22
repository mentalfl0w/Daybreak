import SwiftUI
import UIKit

extension EnvironmentValues {
    @Entry var settingsDetailNavigation: SettingsDetailNavigation? = nil
}

/// The hosting controller retains the environment, so the return link must be weak.
struct SettingsDetailNavigation: Equatable {
    weak var root: UIViewController?

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.root === rhs.root }

    @MainActor
    func showCapacity(_ selection: Binding<CacheCapacity>, locale: Locale) {
        guard let root, let navigation = root.navigationController,
              navigation.topViewController === root else { return }
        let picker = UIHostingController(rootView: CacheCapacitySelectionView(selection: selection)
            .environment(\.locale, locale))
        picker.title = MobileLocalizedString.resolve("缓存总上限", locale: locale)
        navigation.pushViewController(picker, animated: true)
    }
}

/// Keep both navigation controllers alive while the window changes size or
/// the selected category updates. UIKit owns the bars and sidebar material.
struct SettingsSplitView<Sidebar: View, Detail: View>: UIViewControllerRepresentable {
    let category: SettingsCategory
    let sidebar: Sidebar
    let detail: Detail

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UISplitViewController {
        let split = UISplitViewController(style: .doubleColumn)
        split.preferredSplitBehavior = .tile
        split.preferredDisplayMode = .oneBesideSecondary
        split.primaryBackgroundStyle = .sidebar
        split.view.backgroundColor = .systemGroupedBackground
        let coordinator = context.coordinator
        coordinator.sidebar.navigationItem.largeTitleDisplayMode = .never
        coordinator.detail.navigationItem.largeTitleDisplayMode = .never
        coordinator.sidebar.view.backgroundColor = .clear
        coordinator.detail.view.backgroundColor = .systemGroupedBackground
        split.setViewController(coordinator.sidebar, for: .primary)
        split.setViewController(coordinator.detailNavigation, for: .secondary)
        return split
    }

    func updateUIViewController(_ split: UISplitViewController, context: Context) {
        let coordinator = context.coordinator
        let locale = context.environment.locale
        coordinator.select(category)
        coordinator.sidebar.title = MobileLocalizedString.resolve("设置", locale: locale)
        coordinator.detail.title = MobileLocalizedString.resolve(category.title, locale: locale)
        coordinator.sidebar.rootView = HostedContent(content: sidebar, environment: context.environment)
        coordinator.detail.rootView = HostedContent(
            content: detail,
            environment: context.environment,
            navigation: SettingsDetailNavigation(root: coordinator.detail)
        )
    }

    @MainActor
    final class Coordinator {
        private var category: SettingsCategory?
        let sidebar = UIHostingController<HostedContent<Sidebar>?>(rootView: nil)
        let detail = UIHostingController<HostedContent<Detail>?>(rootView: nil)
        lazy var detailNavigation = UINavigationController(rootViewController: detail)

        func select(_ category: SettingsCategory) {
            guard self.category != category else { return }
            detailNavigation.popToRootViewController(animated: false)
            self.category = category
        }
    }

    struct HostedContent<Content: View>: View {
        let content: Content
        let locale: Locale
        let phase: ScenePhase
        let openURL: OpenURLAction
        let navigation: SettingsDetailNavigation?

        init(
            content: Content,
            environment: EnvironmentValues,
            navigation: SettingsDetailNavigation? = nil
        ) {
            self.content = content
            locale = environment.locale
            phase = environment.scenePhase
            openURL = environment.openURL
            self.navigation = navigation
        }

        var body: some View {
            content
                .environment(\.locale, locale)
                .environment(\.scenePhase, phase)
                .environment(\.openURL, openURL)
                .environment(\.settingsDetailNavigation, navigation)
        }
    }
}

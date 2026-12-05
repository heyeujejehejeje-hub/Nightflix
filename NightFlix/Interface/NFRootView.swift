import SwiftUI

/// The app shell: Home, New & Hot and My Nightflix behind a translucent tab bar. Tabs
/// stay alive once visited (so scroll positions survive switching), tapping the
/// current tab scrolls it back to the top, and the startup intro and update prompt sit
/// above everything.
struct NFRootView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case home
        case newHot
        case my

        var id: String { rawValue }

        var title: String {
            switch self {
            case .home: return "Inicio"
            case .newHot: return "Explorar"
            case .my: return "My WERO"
            }
        }
    }

    @EnvironmentObject private var settings: AppSettingsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    @State private var app = NFAppModel()
    @StateObject private var myList = MyListManager()

    @State private var selectedTab: Tab = .home
    @State private var visitedTabs: Set<Tab> = [.home]
    @State private var scrollToTopTokens: [Tab: Int] = [:]

    @State private var isShowingStartup = true
    @State private var availableUpdate: NightflixAppUpdate?
    @State private var isShowingUpdatePrompt = false
    @State private var hasStartedUpdateCheck = false

    var body: some View {
        ZStack {
            NF.canvas.ignoresSafeArea()

            tabs
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    NFTabBar(selected: selectedTab, onSelect: select)
                }
                .nfRouterHost()

            if let picker = app.picker {
                NFPickerOverlay(request: picker) {
                    app.picker = nil
                }
                .id(picker.id)
                .zIndex(10)
            }

            if isShowingUpdatePrompt, let availableUpdate {
                NightflixUpdatePromptView(
                    update: availableUpdate,
                    onUpdate: { openUpdate(availableUpdate) },
                    onDismiss: { dismissUpdatePrompt() }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .zIndex(20)
            }

            if isShowingStartup && startupEnabled {
                NightflixStartupAnimationView(animationsEnabled: startupEnabled) {
                    finishStartup()
                }
                .ignoresSafeArea()
                .transition(.opacity)
                .zIndex(30)
            }
        }
        .environment(app)
        .environmentObject(myList)
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .environment(\.locale, Locale(identifier: "es_MX"))
        .preferredColorScheme(.dark)
        .onAppear {
            if !startupEnabled {
                finishStartup()
            }
        }
        .task {
            await checkForUpdatesIfNeeded()
        }
    }

    // MARK: - Tabs

    private var tabs: some View {
        ZStack {
            ForEach(Tab.allCases) { tab in
                if visitedTabs.contains(tab) {
                    tabContent(tab)
                        .opacity(selectedTab == tab ? 1 : 0)
                        .allowsHitTesting(selectedTab == tab)
                        .accessibilityHidden(selectedTab != tab)
                        .zIndex(selectedTab == tab ? 1 : 0)
                }
            }
        }
    }

    @ViewBuilder
    private func tabContent(_ tab: Tab) -> some View {
        let token = scrollToTopTokens[tab, default: 0]

        switch tab {
        case .home:
            NFHomeView(scrollToTopToken: token)
        case .newHot:
            NFNewHotView(scrollToTopToken: token)
        case .my:
            NFMyNightflixView(scrollToTopToken: token)
        }
    }

    private func select(_ tab: Tab) {
        guard tab != selectedTab else {
            scrollToTopTokens[tab, default: 0] += 1
            return
        }

        HapticManager.shared.tabChange()
        visitedTabs.insert(tab)

        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            selectedTab = tab
        }
    }

    // MARK: - Startup / updates

    private var startupEnabled: Bool {
        settings.animationMode != .off && !reduceMotion && !settings.skipIntroAnimation
    }

    private func finishStartup() {
        guard isShowingStartup else { return }

        withAnimation(startupEnabled ? .easeOut(duration: 0.28) : nil) {
            isShowingStartup = false
        }

        presentUpdatePromptIfReady()
    }

    private func checkForUpdatesIfNeeded() async {
        guard !hasStartedUpdateCheck else { return }
        hasStartedUpdateCheck = true
        settings.updateAutomaticUpdateCheckPreferenceForInstalledVersion()

        guard settings.automaticUpdateChecksEnabled else { return }

        guard let update = try? await NightflixUpdateChecker.availableUpdate() else {
            return
        }

        availableUpdate = update
        presentUpdatePromptIfReady()
    }

    private func presentUpdatePromptIfReady() {
        guard !isShowingStartup || !startupEnabled,
              availableUpdate != nil,
              !isShowingUpdatePrompt else {
            return
        }

        withAnimation(.easeOut(duration: 0.24)) {
            isShowingUpdatePrompt = true
        }
    }

    private func dismissUpdatePrompt() {
        HapticManager.shared.lightImpact()

        withAnimation(.easeOut(duration: 0.18)) {
            isShowingUpdatePrompt = false
        }

        availableUpdate = nil
    }

    private func openUpdate(_ update: NightflixAppUpdate) {
        HapticManager.shared.lightImpact()

        withAnimation(.easeOut(duration: 0.18)) {
            isShowingUpdatePrompt = false
        }

        availableUpdate = nil
        openURL(update.downloadURL)
    }
}

// MARK: - Tab bar

private struct NFTabBar: View {
    let selected: NFRootView.Tab
    let onSelect: (NFRootView.Tab) -> Void

    @Environment(\.nightflixAccent) private var accent

    var body: some View {
        HStack(spacing: 5) {
            ForEach(NFRootView.Tab.allCases) { tab in
                let isSelected = selected == tab

                Button {
                    onSelect(tab)
                } label: {
                    VStack(spacing: 5) {
                        icon(for: tab)
                            .frame(height: 23)

                        Text(tab.title)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? Color(red: 0.035, green: 0.075, blue: 0.10) : Color.white.opacity(0.62))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [accent, accent.opacity(0.78)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .shadow(color: accent.opacity(0.24), radius: 12, y: 4)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(7)
        .background {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay {
                    Capsule()
                        .fill(Color(red: 0.045, green: 0.065, blue: 0.11).opacity(0.82))
                }
        }
        .overlay {
            Capsule()
                .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.38), radius: 22, y: 8)
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 7)
    }

    @ViewBuilder
    private func icon(for tab: NFRootView.Tab) -> some View {
        let isSelected = selected == tab

        switch tab {
        case .home:
            Image(systemName: isSelected ? "house.fill" : "house")
                .font(.system(size: 19, weight: .semibold))
        case .newHot:
            Image(systemName: isSelected ? "safari.fill" : "safari")
                .font(.system(size: 19, weight: .semibold))
        case .my:
            NFProfileAvatar(size: 23, isSelected: isSelected)
        }
    }
}

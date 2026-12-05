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

/// Floating WERO dock: a compact glass surface with a softly animated active capsule.
private struct NFTabBar: View {
    let selected: NFRootView.Tab
    let onSelect: (NFRootView.Tab) -> Void

    @Environment(\.nightflixAccent) private var accent
    @Namespace private var selectionAnimation

    var body: some View {
        HStack(spacing: 5) {
            ForEach(NFRootView.Tab.allCases) { tab in
                tabButton(tab)
            }
        }
        .padding(7)
        .frame(height: 70)
        .background {
            RoundedRectangle(cornerRadius: 25, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 25, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.10, green: 0.15, blue: 0.23).opacity(0.96),
                                    Color(red: 0.035, green: 0.055, blue: 0.10).opacity(0.98)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 25, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.20), Color.white.opacity(0.045)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .shadow(color: .black.opacity(0.42), radius: 24, y: 10)
        .padding(.horizontal, 19)
        .padding(.top, 9)
        .padding(.bottom, 5)
    }

    private func tabButton(_ tab: NFRootView.Tab) -> some View {
        let isSelected = selected == tab

        return Button {
            onSelect(tab)
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [accent, accent.opacity(0.72)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .matchedGeometryEffect(id: "wero-active-tab", in: selectionAnimation)
                            .shadow(color: accent.opacity(0.25), radius: 10, y: 3)
                    }

                    Image(systemName: symbol(for: tab, selected: isSelected))
                        .font(.system(size: 18, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isSelected ? Color(red: 0.025, green: 0.075, blue: 0.09) : Color.white.opacity(0.68))
                        .frame(width: 48, height: 34)
                        .contentTransition(.symbolEffect(.replace))
                }
                .frame(height: 34)

                Text(tab.title)
                    .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? .white : Color.white.opacity(0.58))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    private func symbol(for tab: NFRootView.Tab, selected: Bool) -> String {
        switch tab {
        case .home:
            return selected ? "house.fill" : "house"
        case .newHot:
            return selected ? "sparkles" : "safari"
        case .my:
            return selected ? "person.crop.circle.fill" : "person.crop.circle"
        }
    }
}

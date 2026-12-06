import Observation
import SwiftUI

/// Full-screen search: "Búsquedas populares" while idle, a poster grid of films and series
/// (including what matching actors are known for) while typing.
struct NFSearchView: View {
    var body: some View {
        NFSearchScreen()
            .nfRouterHost()
            .preferredColorScheme(.dark)
    }
}

@Observable
final class NFSearchModel {
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            scheduleSearch()
        }
    }

    private(set) var results: [MediaItem] = []
    private(set) var isSearching = false
    private(set) var didFail = false
    private(set) var topSearches: [MediaItem] = []

    @ObservationIgnored private var searchTask: Task<Void, Never>?

    var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func loadTopSearches() async {
        guard topSearches.isEmpty else { return }
        let items = (try? await NFCatalogService.list(path: "/3/trending/all/day", fallbackType: nil)) ?? []
        topSearches = Array(items.filter { $0.isBrowsable && $0.backdropPath != nil }.prefix(18))
    }

    func retry() {
        scheduleSearch(debounce: false)
    }

    private func scheduleSearch(debounce: Bool = true) {
        searchTask?.cancel()

        let text = trimmedQuery
        guard !text.isEmpty else {
            results = []
            isSearching = false
            didFail = false
            return
        }

        isSearching = true
        searchTask = Task {
            if debounce {
                try? await Task.sleep(for: .milliseconds(280))
            }
            guard !Task.isCancelled else { return }

            do {
                let found = try await NFCatalogService.search(text)
                guard !Task.isCancelled else { return }
                results = found.filter(\.isListable)
                didFail = false
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                results = []
                didFail = true
            }

            isSearching = false
        }
    }
}

private struct NFSearchScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(NFAppModel.self) private var app
    @Environment(NFRouter.self) private var router

    @State private var model = NFSearchModel()
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                searchBar

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if model.trimmedQuery.isEmpty {
                            topSearches
                        } else {
                            results(width: proxy.size.width)
                        }
                    }
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.immediately)
            }
        }
        .background(NF.canvas.ignoresSafeArea())
        .task {
            await model.loadTopSearches()
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                isFieldFocused = true
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Button {
                HapticManager.shared.lightImpact()
                dismiss()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Volver")

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(NF.textTertiary)

                TextField(
                    "",
                    text: $model.query,
                    prompt: Text("Buscar películas, series y actores").foregroundStyle(NF.textTertiary)
                )
                .font(.system(size: 16))
                .foregroundStyle(.white)
                .tint(.white)
                .focused($isFieldFocused)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)

                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                        isFieldFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(NF.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Borrar búsqueda")
                }
            }
            .padding(.horizontal, 13)
            .frame(height: 46)
            .background(
                LinearGradient(colors: [NF.surfaceRaised, NF.surface], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(model.trimmedQuery.isEmpty ? NF.hairline : Color(red: 0.91, green: 0.77, blue: 0.48).opacity(0.48), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
        }
        .padding(.leading, 6)
        .padding(.trailing, NF.gutter)
        .padding(.vertical, 8)
    }

    // MARK: Idle

    @ViewBuilder
    private var topSearches: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("DESCUBRE MARLON")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .tracking(2.2)
                .foregroundStyle(Color(red: 0.91, green: 0.77, blue: 0.48))
            Text("Búsquedas populares")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
            Text("Historias que todos están viendo")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(NF.textTertiary)
        }
        .padding(.horizontal, NF.gutter)
        .padding(.top, 18)
        .padding(.bottom, 14)

        if model.topSearches.isEmpty {
            ForEach(0..<6, id: \.self) { _ in
                HStack(spacing: 12) {
                    SkeletonView(cornerRadius: 4)
                        .frame(width: 140, height: 78)
                    TextLineSkeletonView(width: 150, height: 12)
                    Spacer()
                }
                .padding(.horizontal, NF.gutter)
                .padding(.bottom, 6)
            }
        } else {
            LazyVStack(spacing: 6) {
                ForEach(model.topSearches, id: \.nfKey) { item in
                    topSearchRow(item)
                }
            }
        }
    }

    private func topSearchRow(_ item: MediaItem) -> some View {
        HStack(spacing: 12) {
            Button {
                isFieldFocused = false
                router.preview(item)
            } label: {
                HStack(spacing: 12) {
                    NFImage(url: NF.imageURL(item.backdropPath, .still))
                        .frame(width: 140, height: 78)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(NF.hairline, lineWidth: 1) }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.displayTitle)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Text(NFMeta.line(for: item))
                            .font(.system(size: 12))
                            .foregroundStyle(NF.textTertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(NFPressableStyle(scale: 0.99))

            Button {
                app.play(item, router: router)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .overlay { Circle().strokeBorder(Color.white, lineWidth: 1.5) }
                    .contentShape(Circle())
            }
            .buttonStyle(NFPressableStyle(scale: 0.9))
            .accessibilityLabel("Reproducir \(item.displayTitle)")
        }
        .padding(9)
        .background(LinearGradient(colors: [NF.surfaceRaised.opacity(0.72), NF.surface.opacity(0.94)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(NF.hairline, lineWidth: 1) }
        .padding(.horizontal, NF.gutter)
    }

    // MARK: Results

    @ViewBuilder
    private func results(width: CGFloat) -> some View {
        let spacing: CGFloat = 8
        let columnWidth = ((width - NF.gutter * 2 - spacing * 2) / 3).rounded(.down)

        if model.results.isEmpty {
            if model.isSearching {
                LazyVGrid(columns: columns(width: columnWidth, spacing: spacing), spacing: spacing) {
                    ForEach(0..<9, id: \.self) { _ in
                        SkeletonView(cornerRadius: NF.posterCorner)
                            .frame(width: columnWidth, height: columnWidth * 1.5)
                    }
                }
                .padding(.horizontal, NF.gutter)
                .padding(.top, 16)
            } else if model.didFail {
                emptyState(
                    title: "La búsqueda no está disponible",
                    message: "Comprueba tu conexión e inténtalo de nuevo.",
                    showsRetry: true
                )
            } else {
                emptyState(
                    title: "No matches for “\(model.trimmedQuery)”",
                    message: "Prueba con otro título, actor o género.",
                    showsRetry: false
                )
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("RESULTADOS")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(2)
                        .foregroundStyle(Color(red: 0.91, green: 0.77, blue: 0.48))
                    Text("Películas y series")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(.white)
                }
                Spacer()
                Text("\\(model.results.count)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(NF.textSecondary)
            }
            .padding(.horizontal, NF.gutter)
            .padding(.top, 16)
            .padding(.bottom, 14)

            LazyVGrid(columns: columns(width: columnWidth, spacing: spacing), alignment: .leading, spacing: spacing) {
                ForEach(model.results, id: \.nfKey) { item in
                    NFPosterButton(item: item, width: columnWidth) { selected in
                        isFieldFocused = false
                        router.preview(selected)
                    }
                }
            }
            .padding(.horizontal, NF.gutter)
        }
    }

    private func columns(width: CGFloat, spacing: CGFloat) -> [GridItem] {
        Array(repeating: GridItem(.fixed(width), spacing: spacing), count: 3)
    }

    private func emptyState(title: String, message: String, showsRetry: Bool) -> some View {
        VStack(spacing: 10) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(NF.textTertiary)
                .multilineTextAlignment(.center)

            if showsRetry {
                Button("Intentar de nuevo") {
                    model.retry()
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(NF.surface.opacity(0.72), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(NF.hairline, lineWidth: 1) }
        .padding(.horizontal, 22)
        .padding(.top, 72)
    }
}

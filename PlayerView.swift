import AVFoundation
import SwiftUI

/// Full-screen player: the provider's web player edge to edge, rotated to landscape on
/// iPhone, with a minimal auto-hiding top bar (back + title) that reappears whenever the
/// user touches the player, plus loading and failure states.
struct PlayerView: View {
    let item: WatchItem
    var continueWatchingManager: ContinueWatchingManager?

    /// Persist progress no more often than every few seconds of playback.
    private static let persistThreshold: Double = 5
    /// Treat playback past this fraction as "finished".
    private static let completionFraction: Double = 0.95
    /// How long the top bar stays up after the last touch.
    private static let chromeTimeout: Duration = .seconds(3.5)

    @Environment(\.dismiss) private var dismiss
    @Environment(\.nightflixAccent) private var accent

    @State private var isCargando = true
    @State private var errorMessage: String?
    @State private var isSourceUnavailable = false
    @State private var reloadToken = 0
    @State private var lastPersistedSeconds: Double = -.greatestFiniteMagnitude
    @State private var playingSeason: Int?
    @State private var playingEpisode: Int?
    @State private var isChromeVisible = true
    @State private var chromeHideTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            WebView(
                url: item.generatedURL,
                reloadToken: reloadToken,
                isLoading: $isCargando,
                errorMessage: $errorMessage,
                onMessage: handle
            )
            .ignoresSafeArea(edges: .bottom)

            if isCargando && errorMessage == nil && !isSourceUnavailable {
                loadingView
                    .transition(.opacity)
            }

            topBar

            if let errorMessage {
                failureCard(
                    title: "No se pudo abrir el reproductor",
                    message: errorMessage
                )
            } else if isSourceUnavailable {
                failureCard(
                    title: "No disponible por ahora",
                    message: "Ninguno de los servidores disponibles pudo reproducir este título. Inténtalo más tarde o elige otro."
                )
            }
        }
        .animation(.easeInOut(duration: 0.25), value: isCargando)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
        .onAppear {
            playingSeason = item.season
            playingEpisode = item.episode
            Self.activatePlaybackAudioSession()
            NFOrientation.enterPlayback()
            showChrome()
        }
        .onDisappear {
            chromeHideTask?.cancel()
            NFOrientation.exitPlayback()
            Self.deactivatePlaybackAudioSession()
        }
        .onChange(of: errorMessage) { _, newValue in
            if newValue != nil {
                HapticManager.shared.error()
            }
        }
    }

    // MARK: - Chrome

    private var topBar: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(titleLine)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 72)
                    .shadow(color: .black.opacity(0.6), radius: 6)
                    .allowsHitTesting(false)

                // The close control sits top-right: VidFast keeps its server picker in
                // the top-left corner.
                HStack {
                    Spacer()

                    Button {
                        close()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color(red: 0.96, green: 0.86, blue: 0.64))
                            .frame(width: 42, height: 42)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay {
                                Circle().strokeBorder(Color(red: 0.91, green: 0.77, blue: 0.48).opacity(0.48), lineWidth: 0.9)
                            }
                            .contentShape(Circle())
                            .shadow(color: .black.opacity(0.6), radius: 8, y: 3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cerrar reproductor")
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .background(alignment: .top) {
                LinearGradient(
                    colors: [Color(red: 0.035, green: 0.032, blue: 0.025).opacity(0.92), .black.opacity(0.38), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 110)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            }

            Spacer(minLength: 0)
        }
        .opacity(isChromeVisible ? 1 : 0)
        .allowsHitTesting(isChromeVisible)
        .animation(.easeInOut(duration: 0.25), value: isChromeVisible)
    }

    private var titleLine: String {
        guard item.type == .tv, let season = playingSeason, let episode = playingEpisode else {
            return item.title
        }

        let isLaunchedEpisode = season == item.season && episode == item.episode
        if isLaunchedEpisode, let name = item.episodeName, !name.isEmpty {
            return "\(item.title)  S\(season):E\(episode) “\(name)”"
        }

        return "\(item.title)  S\(season):E\(episode)"
    }

    private func showChrome() {
        isChromeVisible = true
        chromeHideTask?.cancel()
        chromeHideTask = Task { @MainActor in
            try? await Task.sleep(for: Self.chromeTimeout)
            guard !Task.isCancelled else { return }
            isChromeVisible = false
        }
    }

    // MARK: - Cargando / failure

    private var loadingView: some View {
        VStack(spacing: 18) {
            NFCargandoRing(color: accent)
                .frame(width: 46, height: 46)

            Text(item.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .allowsHitTesting(false)
    }

    private func failureCard(title: String, message: String) -> some View {
        ZStack {
            Color.black.opacity(0.82)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(accent)

                Text(title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)

                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button {
                        close()
                    } label: {
                        Text("Cerrar")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                            }
                    }
                    .buttonStyle(.plain)

                    Button {
                        retry()
                    } label: {
                        Label("Intentar de nuevo", systemImage: "arrow.clockwise")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color(red: 0.14, green: 0.12, blue: 0.08))
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(
                                LinearGradient(colors: [Color(red: 0.96, green: 0.86, blue: 0.64), Color(red: 0.78, green: 0.63, blue: 0.36)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 6)
            }
            .padding(24)
            .frame(maxWidth: 380)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.12, green: 0.105, blue: 0.08).opacity(0.98), Color(red: 0.035, green: 0.034, blue: 0.03).opacity(0.99)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 24, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color(red: 0.91, green: 0.77, blue: 0.48).opacity(0.32), lineWidth: 0.9)
            }
            .shadow(color: .black.opacity(0.55), radius: 28, y: 14)
        }
        .transition(.opacity)
    }

    private func retry() {
        HapticManager.shared.lightImpact()
        isSourceUnavailable = false
        errorMessage = nil
        isCargando = true
        reloadToken += 1
    }

    private func close() {
        HapticManager.shared.lightImpact()
        dismiss()
    }

    // MARK: - Player messages

    private func handle(_ message: PlayerBridgeMessage) {
        switch message {
        case .userInteraction:
            showChrome()
        case .sourceUnavailable:
            withAnimation(.easeOut(duration: 0.2)) {
                isSourceUnavailable = true
            }
        case .progress(let event):
            handleProgress(event)
        }
    }

    private func handleProgress(_ event: PlayerProgressEvent) {
        // Only act on events for the title we launched (ignore unrelated frames).
        guard event.id.isEmpty || event.id == item.tmdbId else { return }

        if item.type == .tv {
            playingSeason = event.season ?? playingSeason
            playingEpisode = event.episode ?? playingEpisode
        }

        guard let continueWatchingManager else { return }

        // A finished movie leaves the Continue Watching rail. Series keep their entry so
        // autoplay can carry on to the next episode.
        if item.type == .movie,
           event.kind == .ended || event.fraction >= Self.completionFraction {
            continueWatchingManager.markFinished(type: item.type, tmdbId: item.tmdbId)
            return
        }

        // Discrete events (pause, seek, end) always persist; the continuous tick stream is
        // throttled to every few seconds.
        let isTick = event.kind == .timeUpdate || event.kind == .progress
        if isTick, abs(event.currentTime - lastPersistedSeconds) < Self.persistThreshold {
            return
        }
        guard event.currentTime > 0 else { return }
        lastPersistedSeconds = event.currentTime

        let season = event.season ?? playingSeason ?? item.season
        let episode = event.episode ?? playingEpisode ?? item.episode
        let matchesLaunchedEpisode = season == item.season && episode == item.episode

        continueWatchingManager.recordProgress(
            type: item.type,
            tmdbId: item.tmdbId,
            title: item.title,
            posterPath: item.posterPath,
            season: season,
            episode: episode,
            episodeName: matchesLaunchedEpisode ? item.episodeName : nil,
            positionSeconds: event.currentTime,
            durationSeconds: event.duration
        )
    }

    // MARK: - Audio session

    /// Lets the stream play with sound even when the ring/silent switch is on.
    private static func activatePlaybackAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }

    private static func deactivatePlaybackAudioSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// A thin spinning ring in the accent colour, used while the player boots.
struct NFCargandoRing: View {
    var color: Color
    var lineWidth: CGFloat = 4

    @State private var isSpinning = false

    var body: some View {
        Circle()
            .trim(from: 0.08, to: 0.78)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(isSpinning ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: isSpinning)
            .onAppear { isSpinning = true }
            .accessibilityLabel("Cargando")
    }
}

#Preview {
    PlayerView(
        item: WatchItem(
            type: .movie,
            title: "Sample Movie",
            tmdbId: "533535",
            generatedURL: URL(string: "https://vidfast.vc/movie/533535?autoPlay=true")!
        )
    )
}

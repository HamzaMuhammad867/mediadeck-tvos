import SwiftUI
import AVKit
import Combine

/// One viewing session: preflight, AVPlayer setup, buffering/stall detection, automatic recovery,
/// external subtitles, quality limits and periodic progress saving.
@MainActor
final class PlayerSession: ObservableObject {
    enum Phase: Equatable {
        case connecting
        case ready
        case failed(String)
        case finished
    }

    let player = AVPlayer()
    let request: PlaybackRequest

    @Published private(set) var phase: Phase = .connecting
    @Published private(set) var isBuffering = false
    @Published private(set) var statusNote: String? = "Connecting…"
    @Published private(set) var cueText: String?
    @Published private(set) var selectedSubtitle: SubtitleRef?
    @Published private(set) var quality: QualityPreset

    private let bufferSeconds: Double
    private let onProgress: @MainActor (Double, Double) -> Void
    private var cues: [SubtitleCue] = []
    private var playerCancellables = Set<AnyCancellable>()
    private var itemCancellables = Set<AnyCancellable>()
    private var timeObserver: Any?
    private var observingPlayer = false
    private var retryCount = 0
    private let maxRetries = 3
    private var waitingSince: Date?
    private var lastSaved = Date.distantPast
    private var lastPosition: Double
    private var lastHTTPStatus: Int?
    private var torndown = false
    private var started = false

    init(request: PlaybackRequest, quality: QualityPreset, bufferSeconds: Double,
         onProgress: @escaping @MainActor (Double, Double) -> Void) {
        self.request = request
        self.quality = quality
        self.bufferSeconds = bufferSeconds
        self.onProgress = onProgress
        self.lastPosition = request.startAt ?? 0
        player.automaticallyWaitsToMinimizeStalling = true
    }

    var subtitleChoices: [SubtitleRef] { request.subtitles }

    var currentPosition: Double {
        let seconds = player.currentTime().seconds
        return seconds.isFinite && seconds > 0 ? seconds : lastPosition
    }

    var duration: Double {
        guard let seconds = player.currentItem?.duration.seconds, seconds.isFinite else { return 0 }
        return seconds
    }

    // MARK: Lifecycle

    func start() async {
        guard !started else { return }
        started = true
        phase = .connecting
        statusNote = "Connecting…"
        if !request.skipPreflight {
            do {
                try await HTTPClient.shared.preflight(request.url)
            } catch is CancellationError {
                return
            } catch {
                fail(error)
                return
            }
        }
        guard !torndown else { return }
        observePlayer()
        loadItem(at: lastPosition > 1 ? lastPosition : nil)
        if request.autoSelectSubtitle, let first = request.subtitles.first {
            selectSubtitle(first)
        }
    }

    func retryAfterError() {
        retryCount = 0
        started = false
        Task { await start() }
    }

    func teardown() {
        guard !torndown else { return }
        torndown = true
        saveProgress()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        playerCancellables.removeAll()
        itemCancellables.removeAll()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    // MARK: Item

    private func loadItem(at seconds: Double?) {
        itemCancellables.removeAll()
        lastHTTPStatus = nil
        let item = AVPlayerItem(asset: AVURLAsset(url: request.url))
        item.preferredForwardBufferDuration = bufferSeconds
        item.externalMetadata = metadataItems()
        apply(quality, to: item)

        item.publisher(for: \.status)
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                MainActor.assumeIsolated {
                    guard let self, status == .failed else { return }
                    self.handleFailure(item.error)
                }
            }
            .store(in: &itemCancellables)

        let center = NotificationCenter.default
        center.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                MainActor.assumeIsolated {
                    let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                    self?.handleFailure(error)
                }
            }
            .store(in: &itemCancellables)

        center.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.finish() }
            }
            .store(in: &itemCancellables)

        center.publisher(for: AVPlayerItem.playbackStalledNotification, object: item)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    Diagnostics.log("Playback stalled at \(TimeText.clock(self?.currentPosition ?? 0))", level: .warning)
                }
            }
            .store(in: &itemCancellables)

        center.publisher(for: AVPlayerItem.newErrorLogEntryNotification, object: item)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let event = item.errorLog()?.events.last else { return }
                    let comment = event.errorComment ?? ""
                    Diagnostics.log("Stream error \(event.errorStatusCode) \(event.errorDomain): \(comment)", level: .warning)
                    if let status = Self.httpStatus(in: comment) { self?.lastHTTPStatus = status }
                }
            }
            .store(in: &itemCancellables)

        player.replaceCurrentItem(with: item)
        if let seconds, seconds > 1 {
            player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        }
        player.play()
    }

    private func metadataItems() -> [AVMetadataItem] {
        func make(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            item.extendedLanguageTag = "und"
            return item
        }
        var items = [make(.commonIdentifierTitle, request.ref.title)]
        if let subtitle = request.ref.subtitle, !subtitle.isEmpty {
            items.append(make(.iTunesMetadataTrackSubTitle, subtitle))
        }
        return items
    }

    // MARK: Observation

    private func observePlayer() {
        guard !observingPlayer else { return }
        observingPlayer = true

        player.publisher(for: \.timeControlStatus)
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                MainActor.assumeIsolated { self?.timeControlChanged(status) }
            }
            .store(in: &playerCancellables)

        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                                                      queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }

        Timer.publish(every: 5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.watchdog() }
            }
            .store(in: &playerCancellables)
    }

    private func timeControlChanged(_ status: AVPlayer.TimeControlStatus) {
        switch status {
        case .playing:
            phase = .ready
            isBuffering = false
            waitingSince = nil
            statusNote = nil
        case .waitingToPlayAtSpecifiedRate:
            isBuffering = true
            if waitingSince == nil { waitingSince = Date() }
        case .paused:
            isBuffering = false
            waitingSince = nil
            saveProgress()
        @unknown default:
            break
        }
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite else { return }
        lastPosition = seconds
        if !cues.isEmpty {
            let text = SubtitleParser.cue(at: seconds, in: cues)?.text
            if text != cueText { cueText = text }
        }
        if Date().timeIntervalSince(lastSaved) > 10 { saveProgress() }
    }

    /// Recovers from long stalls (frozen network, server hiccup) by reloading at the same position.
    private func watchdog() {
        guard let since = waitingSince, phase != .connecting else { return }
        if Date().timeIntervalSince(since) > 25 {
            Diagnostics.log("Stalled for 25 s – reloading stream", level: .warning)
            waitingSince = nil
            recover()
        }
    }

    // MARK: Errors and recovery

    private func handleFailure(_ error: Error?) {
        guard !torndown else { return }
        let error = error ?? HTTPError.invalidResponse
        Diagnostics.log("Playback error: \(Self.describe(error, httpStatus: lastHTTPStatus)) [\((error as NSError).domain) \((error as NSError).code)]",
                        level: .error)
        if Self.isTransient(error), lastHTTPStatus.map({ $0 >= 500 || $0 == 429 }) ?? true {
            recover(error)
        } else {
            fail(error)
        }
    }

    private func recover(_ error: Error? = nil) {
        guard retryCount < maxRetries else {
            fail(error ?? HTTPError.timeout)
            return
        }
        retryCount += 1
        isBuffering = true
        statusNote = "Reconnecting (\(retryCount)/\(maxRetries))…"
        let position = lastPosition
        let delay = pow(2.0, Double(retryCount - 1))
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !self.torndown else { return }
            self.loadItem(at: position)
        }
    }

    private func fail(_ error: Error) {
        player.pause()
        statusNote = nil
        isBuffering = false
        phase = .failed(Self.describe(error, httpStatus: lastHTTPStatus))
    }

    private func finish() {
        lastPosition = duration
        saveProgress()
        phase = .finished
    }

    private func saveProgress() {
        lastSaved = Date()
        let position = currentPosition
        guard position > 0 else { return }
        onProgress(position, duration)
    }

    static func httpStatus(in comment: String) -> Int? {
        guard let range = comment.range(of: "HTTP [0-9]{3}", options: .regularExpression) else { return nil }
        return Int(comment[range].dropFirst(5))
    }

    static func isTransient(_ error: Error) -> Bool {
        var current: NSError? = error as NSError
        while let nsError = current {
            if nsError.domain == NSURLErrorDomain,
               [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet,
                NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed, NSURLErrorResourceUnavailable]
                .contains(nsError.code) {
                return true
            }
            if nsError.domain == AVFoundationErrorDomain, nsError.code == AVError.mediaServicesWereReset.rawValue {
                return true
            }
            if let httpError = error as? HTTPError, httpError.isTransient { return true }
            current = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    static func describe(_ error: Error, httpStatus: Int?) -> String {
        if let httpError = error as? HTTPError { return httpError.localizedDescription }
        if let httpStatus { return HTTPError.message(forStatus: httpStatus) }
        let nsError = error as NSError
        if nsError.domain == AVFoundationErrorDomain {
            switch nsError.code {
            case AVError.contentIsProtected.rawValue, AVError.contentIsNotAuthorized.rawValue:
                return "This content is DRM-protected and can only play in its official app."
            case AVError.fileFormatNotRecognized.rawValue, AVError.decoderNotFound.rawValue,
                 AVError.decodeFailed.rawValue:
                return "This file's format or codec isn't supported by Apple TV. MP4/MOV/HLS with H.264 or HEVC video and AAC/AC-3 audio work best; a Jellyfin or Plex server can convert other files."
            case AVError.contentIsUnavailable.rawValue, AVError.noLongerPlayable.rawValue:
                return "This content is no longer available."
            case AVError.serverIncorrectlyConfigured.rawValue:
                return "The media server is misconfigured (it may not support byte-range requests)."
            default: break
            }
        }
        if nsError.domain == "CoreMediaErrorDomain" {
            switch nsError.code {
            case -12938: return HTTPError.message(forStatus: 404)
            case -12660: return HTTPError.message(forStatus: 403)
            default: break
            }
        }
        if nsError.domain == NSURLErrorDomain, let urlError = error as? URLError {
            return HTTPError(urlError).localizedDescription
        }
        return nsError.localizedDescription
    }

    // MARK: Quality and subtitles

    func setQuality(_ preset: QualityPreset) {
        quality = preset
        if let item = player.currentItem { apply(preset, to: item) }
        Diagnostics.log("Quality limit: \(preset.label)")
    }

    private func apply(_ preset: QualityPreset, to item: AVPlayerItem) {
        item.preferredPeakBitRate = preset.peakBitRate
        item.preferredMaximumResolution = preset.maxResolution
    }

    func selectSubtitle(_ subtitle: SubtitleRef?) {
        selectedSubtitle = subtitle
        cues = []
        cueText = nil
        guard let subtitle else { return }
        Task { [weak self] in
            do {
                let loaded = try await SubtitleParser.load(from: subtitle.url)
                guard let self, self.selectedSubtitle?.id == subtitle.id else { return }
                self.cues = loaded
                Diagnostics.log("Loaded \(loaded.count) subtitle cues (\(subtitle.label))")
            } catch {
                guard let self else { return }
                self.statusNote = "Subtitles unavailable: \(error.localizedDescription)"
                Diagnostics.log("Subtitle load failed: \(error.localizedDescription)", level: .warning)
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if self.statusNote?.hasPrefix("Subtitles") == true { self.statusNote = nil }
            }
        }
    }
}

// MARK: - System player

/// Apple's player UI: Siri Remote play/pause, scrubbing, skip, info panel, embedded audio and subtitle
/// track menus. MediaDeck adds Quality and External Subtitles menus to the transport bar.
struct SystemPlayerController: UIViewControllerRepresentable {
    @ObservedObject var session: PlayerSession
    let subtitlePointSize: CGFloat

    final class Coordinator {
        let label = UILabel()
        var menuSignature = ""
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = session.player
        let label = context.coordinator.label
        label.numberOfLines = 0
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        if let overlay = controller.contentOverlayView {
            overlay.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
                label.widthAnchor.constraint(lessThanOrEqualTo: overlay.widthAnchor, multiplier: 0.86),
                label.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -80)
            ])
        }
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        context.coordinator.label.attributedText = attributedCue(session.cueText)

        let signature = "\(session.quality.rawValue)|\(session.selectedSubtitle?.id.uuidString ?? "off")"
        if signature != context.coordinator.menuSignature {
            context.coordinator.menuSignature = signature
            controller.transportBarCustomMenuItems = menus()
        }
    }

    private func attributedCue(_ text: String?) -> NSAttributedString? {
        guard let text else { return nil }
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.9)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = CGSize(width: 0, height: 2)
        return NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: subtitlePointSize, weight: .semibold),
            .foregroundColor: UIColor.white,
            .strokeColor: UIColor.black,
            .strokeWidth: -2.5,
            .shadow: shadow
        ])
    }

    private func menus() -> [UIMenuElement] {
        let current = session
        let qualityActions = QualityPreset.allCases.map { preset in
            UIAction(title: preset.label, state: preset == current.quality ? .on : .off) { _ in
                Task { @MainActor in current.setQuality(preset) }
            }
        }
        var elements: [UIMenuElement] = [
            UIMenu(title: "Quality", image: UIImage(systemName: "dial.medium"), children: qualityActions)
        ]
        if !current.subtitleChoices.isEmpty {
            var actions = [UIAction(title: "Off", state: current.selectedSubtitle == nil ? .on : .off) { _ in
                Task { @MainActor in current.selectSubtitle(nil) }
            }]
            actions += current.subtitleChoices.map { subtitle in
                UIAction(title: subtitle.label, state: current.selectedSubtitle?.id == subtitle.id ? .on : .off) { _ in
                    Task { @MainActor in current.selectSubtitle(subtitle) }
                }
            }
            elements.append(UIMenu(title: "External subtitles", image: UIImage(systemName: "captions.bubble"),
                                   children: actions))
        }
        return elements
    }
}

// MARK: - Screen

struct PlayerScreen: View {
    let store: LibraryStore
    let onClose: () -> Void

    @StateObject private var session: PlayerSession

    init(request: PlaybackRequest, store: LibraryStore, onClose: @escaping () -> Void) {
        self.store = store
        self.onClose = onClose
        _session = StateObject(wrappedValue: PlayerSession(
            request: request,
            quality: store.defaultQuality,
            bufferSeconds: store.bufferPreset.seconds,
            onProgress: { [weak store] position, duration in
                store?.recordProgress(request.ref, position: position, duration: duration)
            }))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch session.phase {
            case .failed(let message):
                PlaybackErrorPanel(title: session.request.ref.title, message: message,
                                   retry: { session.retryAfterError() }, close: onClose)
            default:
                SystemPlayerController(session: session, subtitlePointSize: store.subtitleSize.points)
                    .ignoresSafeArea()
                StatusOverlay(phase: session.phase, isBuffering: session.isBuffering, note: session.statusNote)
                    .allowsHitTesting(false)
            }
        }
        .task { await session.start() }
        .onChange(of: session.phase) { _, phase in
            if phase == .finished { onClose() }
        }
        .onDisappear {
            let position = session.currentPosition
            let duration = session.duration
            session.teardown()
            session.request.reporter?(position, duration)
            store.playbackEnded()
            Diagnostics.log("Player closed at \(TimeText.clock(position)) / \(TimeText.clock(duration))")
        }
    }
}

private struct StatusOverlay: View {
    let phase: PlayerSession.Phase
    let isBuffering: Bool
    let note: String?

    var body: some View {
        if phase == .connecting {
            VStack(spacing: 24) {
                ProgressView()
                    .scaleEffect(1.6)
                Text(note ?? "Connecting…")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.85))
            }
        } else if isBuffering || note != nil {
            VStack {
                HStack {
                    Spacer()
                    HStack(spacing: 14) {
                        if isBuffering { ProgressView() }
                        Text(note ?? "Buffering…")
                            .font(.callout.weight(.semibold))
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .background(.black.opacity(0.6), in: Capsule())
                    .foregroundStyle(.white)
                }
                Spacer()
            }
            .padding(60)
        }
    }
}

private struct PlaybackErrorPanel: View {
    let title: String
    let message: String
    let retry: () -> Void
    let close: () -> Void

    @FocusState private var retryFocused: Bool

    var body: some View {
        VStack(spacing: 36) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 80))
                .foregroundStyle(.yellow)
            Text("Couldn't play “\(title)”")
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 1100)
            HStack(spacing: 40) {
                Button("Try again", action: retry)
                    .focused($retryFocused)
                Button("Close", action: close)
            }
        }
        .padding(80)
        .onAppear { retryFocused = true }
        .onExitCommand(perform: close)
    }
}

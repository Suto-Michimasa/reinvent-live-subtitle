import AVFoundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// 保存したセッションの一覧。
struct HistoryView: View {
    @State private var sessions: [SavedSession] = []
    @State private var deleting: SavedSession?

    var body: some View {
        List(sessions) { session in
            NavigationLink {
                SavedSessionView(session: session)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.heading).font(.headline).lineLimit(2)
                    HStack {
                        if isFromIPhone(session) { Label("iPhone", systemImage: "iphone") }
                        if let started = session.startedLabel { Text(started) }
                        Text("\(lineCount(session)) 行")
                        if !session.bookmarkedEnglish.isEmpty {
                            Label("\(session.bookmarkedEnglish.count)", systemImage: "star.fill").foregroundStyle(.yellow)
                        }
                        if slideCount(session) > 0 {
                            Label("\(slideCount(session))", systemImage: "photo")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .swipeActions {
                Button("削除", systemImage: "trash", role: .destructive) { deleting = session }
            }
            .contextMenu {
                Button("削除", systemImage: "trash", role: .destructive) { deleting = session }
            }
        }
        // 録音とスライドも一緒に消え、元に戻せないため、確認してから消す。
        .confirmationDialog(
            "このセッションを削除しますか？",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { session in
            Button("字幕、録音、スライドを削除", role: .destructive) {
                try? FileManager.default.removeItem(at: session.directory)
                sessions = Self.loadSessions()
            }
        } message: { session in
            Text(session.heading)
        }
        .overlay {
            if sessions.isEmpty {
                ContentUnavailableView("記録はまだありません", systemImage: "text.bubble")
            }
        }
        .navigationTitle("記録")
        .task { sessions = Self.loadSessions() }
        .refreshable { sessions = Self.loadSessions() }
    }

    /// Mac では、scripts/pull-ios.sh で取り込んだ iPhone の記録も一緒に見せる。
    private static var iPhoneDirectory: URL { SessionRecord.rootDirectory.appending(path: "iPhone") }

    private static func loadSessions() -> [SavedSession] {
        #if os(macOS)
        (SavedSession.loadAll() + SavedSession.loadAll(in: iPhoneDirectory))
            .sorted { $0.directory.lastPathComponent > $1.directory.lastPathComponent }
        #else
        SavedSession.loadAll()
        #endif
    }

    private func isFromIPhone(_ session: SavedSession) -> Bool {
        #if os(macOS)
        session.directory.deletingLastPathComponent().standardizedFileURL == Self.iPhoneDirectory.standardizedFileURL
        #else
        false
        #endif
    }

    private func lineCount(_ session: SavedSession) -> Int {
        session.entries.filter { if case .line = $0 { true } else { false } }.count
    }

    private func slideCount(_ session: SavedSession) -> Int {
        session.entries.filter { if case .slide = $0 { true } else { false } }.count
    }
}

/// 1 セッションの記録。時刻をタップすると、録音のその位置から再生する。
struct SavedSessionView: View {
    let session: SavedSession
    @StateObject private var player = RecordingPlayer()
    @State private var onlyBookmarks = false

    var body: some View {
        List {
            ForEach(Array(visibleEntries.enumerated()), id: \.offset) { _, entry in
                row(for: entry)
            }
        }
        .listStyle(.plain)
        .navigationTitle(session.heading)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            Toggle(isOn: $onlyBookmarks) { Image(systemName: onlyBookmarks ? "star.fill" : "star") }
                .toggleStyle(.button)
                .tint(.yellow)
                .accessibilityLabel("ブックマークだけ表示")
            ShareLink(item: session.directory.appending(path: "transcript.md"))
            #if os(macOS)
            Button("Finder で表示", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([session.directory.appending(path: "transcript.md")])
            }
            #endif
        }
        .safeAreaInset(edge: .bottom) {
            if session.audioURL != nil { playerBar }
        }
        .onAppear { if let url = session.audioURL { player.load(url) } }
        .onDisappear { player.stop() }
    }

    private var visibleEntries: [SavedSession.Entry] {
        guard onlyBookmarks else { return session.entries }
        return session.entries.filter {
            if case .line(_, let english, _) = $0 { session.bookmarkedEnglish.contains(english) } else { false }
        }
    }

    @ViewBuilder
    private func row(for entry: SavedSession.Entry) -> some View {
        switch entry {
        case .line(let time, let english, let japanese):
            HStack(alignment: .top, spacing: 8) {
                timeButton(time)
                VStack(alignment: .leading, spacing: 4) {
                    Text(japanese).font(.body.weight(.semibold))
                    Text(english).font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 2) {
                    CopyButton(text: english)
                    if session.bookmarkedEnglish.contains(english) {
                        Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
                    }
                }
            }
            .textSelection(.enabled)
        case .slide(let time, let path):
            HStack(alignment: .top, spacing: 8) {
                timeButton(time)
                if let image = PlatformImage.load(contentsOf: session.directory.appending(path: path)) {
                    Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 8))
                }
            }
        case .summary(let time, let markdown):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("要約").font(.caption.bold()).foregroundStyle(.secondary)
                    Text("〜\(Self.format(time))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text((try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(markdown))
                    .font(.callout)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.thinMaterial, in: .rect(cornerRadius: 10))
        }
    }

    private func timeButton(_ time: TimeInterval) -> some View {
        Button(Self.format(time)) { player.play(from: time) }
            .font(.caption.monospacedDigit())
            .buttonStyle(.borderless)
            .disabled(session.audioURL == nil)
            .frame(width: 64, alignment: .leading)
    }

    private var playerBar: some View {
        HStack(spacing: 12) {
            Button {
                player.togglePlayback()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3)
            }
            Button {
                player.play(from: max(0, player.currentTime - Self.rewindSeconds))
            } label: {
                Image(systemName: "gobackward.10")
            }
            Text("\(Self.format(player.currentTime)) / \(Self.format(player.duration))")
                .font(.caption.monospacedDigit())
            Spacer()
        }
        .padding(12)
        .background(.bar)
    }

    private static let rewindSeconds: TimeInterval = 10

    static func format(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
    }
}

@MainActor
final class RecordingPlayer: ObservableObject {
    private static let tickInterval: Duration = .milliseconds(500)

    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    private var player: AVAudioPlayer?
    private var ticker: Task<Void, Never>?

    func load(_ url: URL) {
        player = try? AVAudioPlayer(contentsOf: url)
        duration = player?.duration ?? 0
    }

    func play(from time: TimeInterval) {
        guard let player else { return }
        #if os(iOS)
        // 聞き取り中は録音用の設定になっているので、再生のたびに切り替える。
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        player.currentTime = time
        player.play()
        isPlaying = true
        startTicking()
    }

    func togglePlayback() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
        } else {
            play(from: player.currentTime)
        }
    }

    func stop() {
        player?.stop()
        isPlaying = false
        ticker?.cancel()
    }

    private func startTicking() {
        ticker?.cancel()
        ticker = Task {
            while !Task.isCancelled, let player {
                currentTime = player.currentTime
                isPlaying = player.isPlaying
                try? await Task.sleep(for: Self.tickInterval)
            }
        }
    }
}

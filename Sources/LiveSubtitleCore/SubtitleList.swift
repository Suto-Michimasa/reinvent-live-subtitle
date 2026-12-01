import SwiftUI

/// 確定した字幕を日本語を大きく、英語を小さく並べ、確定前の行を末尾に出す。
public struct SubtitleList: View {
    @ObservedObject var model: SubtitleModel
    var japaneseSize: CGFloat
    var englishSize: CGFloat

    public init(model: SubtitleModel, japaneseSize: CGFloat = 22, englishSize: CGFloat = 13) {
        self.model = model
        self.japaneseSize = japaneseSize
        self.englishSize = englishSize
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(model.lines) { line in
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(line.japanese ?? "…")
                                    .font(.system(size: japaneseSize, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text(line.english)
                                    .font(.system(size: englishSize))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(spacing: 2) {
                                CopyButton(text: line.english)
                                if line.isBookmarked {
                                    Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption)
                                }
                            }
                        }
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) {
                            if line.isBookmarked {
                                RoundedRectangle(cornerRadius: 2).fill(.yellow).frame(width: 4)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { model.toggleBookmark(line.id) }
                        .textSelection(.enabled)
                        .id(line.id)
                    }
                    if !model.volatileText.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                if !model.volatileJapanese.isEmpty {
                                    Text(model.volatileJapanese)
                                        .font(.system(size: japaneseSize, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.6))
                                }
                                Text(model.volatileText)
                                    .font(.system(size: englishSize))
                                    .foregroundStyle(.white.opacity(0.45))
                                    .italic()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            CopyButton(text: model.volatileText)
                        }
                        .padding(.leading, 10)
                        .id("volatile")
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.lines.count) {
                withAnimation { proxy.scrollTo(model.lines.last?.id, anchor: .bottom) }
            }
            .onChange(of: model.volatileJapanese) {
                proxy.scrollTo("volatile", anchor: .bottom)
            }
            .onChange(of: model.volatileText) {
                proxy.scrollTo("volatile", anchor: .bottom)
            }
        }
    }
}

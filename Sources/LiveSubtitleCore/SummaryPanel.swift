import SwiftUI

/// 直近の話の要約。途中から字幕を見始めても流れをつかめるように、字幕の上に出す。
/// 字幕の表示域を狭めないよう、普段は話題の見出しだけを出し、タップで要点を開く。
public struct SummaryPanel: View {
    @ObservedObject var model: SubtitleModel
    @State private var isExpanded = false

    public init(model: SubtitleModel) {
        self.model = model
    }

    public var body: some View {
        if let summary = model.summary {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("今の話題")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                    Text(summary.topic)
                        .font(.callout.bold())
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if isExpanded {
                    ForEach(summary.points, id: \.self) { point in
                        Text("・\(point)").font(.callout)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.thinMaterial)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation { isExpanded.toggle() } }
        }
    }
}

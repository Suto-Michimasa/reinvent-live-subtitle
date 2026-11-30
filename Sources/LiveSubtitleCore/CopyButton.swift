import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// 英語の原文をコピーする。押したことが分かるよう、少しの間チェックマークに変える。
public struct CopyButton: View {
    private static let feedbackDuration: Duration = .seconds(1.5)

    let text: String
    @State private var didCopy = false

    public init(text: String) {
        self.text = text
    }

    public var body: some View {
        Button {
            #if os(iOS)
            UIPasteboard.general.string = text
            #else
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #endif
            didCopy = true
            Task {
                try? await Task.sleep(for: Self.feedbackDuration)
                didCopy = false
            }
        } label: {
            Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                .font(.callout)
                .foregroundStyle(didCopy ? .green : .secondary)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("原文をコピー")
    }
}

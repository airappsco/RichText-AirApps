//
//  TextSelectionAction.swift
//  RichText
//
//  Created by Paul Ancajima on 7/31/26.
//


//
//  TextSelectionAction.swift
//  RichText-main
//
//  Created by Paul Ancajima on 7/30/26.
//

import SwiftUI

public struct TextSelectionAction: Identifiable, Sendable {
    public let id = UUID()
    public let title: String
    public let image: UIImage?
    /// Receives the currently selected plain text.
    public let handler: @Sendable (String) -> Void

    public init(
        title: String,
        image: UIImage? = nil,
        handler: @Sendable @escaping (String) -> Void
    ) {
        self.title = title
        self.image = image
        self.handler = handler
    }
}

private struct TextSelectionActionsKey: EnvironmentKey {
    static let defaultValue: [TextSelectionAction] = []
}

public extension EnvironmentValues {
    var textSelectionActions: [TextSelectionAction] {
        get { self[TextSelectionActionsKey.self] }
        set { self[TextSelectionActionsKey.self] = newValue }
    }
}

public extension View {
    /// Adds custom actions to the text selection edit menu in `MarkdownText`.
    func markdownTextSelectionAction(_ actions: [TextSelectionAction]) -> some View {
        environment(\.textSelectionActions, actions)
    }
}

//
//  _TextView_UIKit.swift
//  RichText
//
//  Created by Yanan Li on 2025/10/4.
//

#if canImport(UIKit)
import SwiftUI

struct _TextView_UIKit: UIViewRepresentable {
    var content: TextContent
    
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    
    func makeUIView(context: Context) -> InlineAttachmentTextView {
        let textView = InlineAttachmentTextView(
            usingTextLayoutManager: context.environment.usesTextLayoutManager
        )
        textView.backgroundColor = .clear
        textView.delegate = context.coordinator
        textView.textDragDelegate = context.coordinator
        context.coordinator.textView = textView
        
        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = false
        
        textView.textContainer.lineFragmentPadding = .zero
        textView.textContainerInset = .zero
        textView.contentInset = .zero
        
        let editMenuInteraction = UIEditMenuInteraction(delegate: context.coordinator)
        textView.addInteraction(editMenuInteraction)
        context.coordinator.editMenuInteraction = editMenuInteraction
        
        return textView
    }
    
    func updateUIView(_ textView: InlineAttachmentTextView, context: Context) {
        context.coordinator.parent = self
        // NEW: keep the coordinator's actions in sync with the environment
        context.coordinator.selectionActions = context.environment.textSelectionActions
        
        let configuration = TextViewRenderConfiguration(context: context)
        TextAttributeConverter.mergeRenderConfigurationIntoTextView(
            textView,
            configuration: configuration
        )
        textView.applyAttributedStringPreservingAttachments(
            content.attributedString(configuration: configuration)
        )
    }
    
    // For UITextView, it comes with a UIScrollView
    //
    // Since we have override `intrinsticContentSize` and disabled scrolling, it should act like a normal UIView
    //
    // For better control of SwiftUI View size when place it inside a ScrollView, we use `sizeThatFits` to explicitly calculate a size in SwiftUI.
    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: InlineAttachmentTextView,
        context: Context
    ) -> CGSize? {
        uiView.sizeThatFits(
            proposal.replacingUnspecifiedDimensions(
                by: CGSize(
                    width: UIView.noIntrinsicMetric,
                    height: UIView.noIntrinsicMetric
                )
            )
        )
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard let inlineTextView = textView as? InlineAttachmentTextView else { return }

        let selectedRange = inlineTextView.selectedRange
        guard selectedRange.length > 0 else { return }

        let adjustedRange = inlineTextView.rangeExcludingInlineAttachments(from: selectedRange)

        // Avoid an infinite loop — only reassign if it actually changed
        if adjustedRange != selectedRange {
            inlineTextView.selectedRange = adjustedRange
        }
    }

    
    final class Coordinator: NSObject, UITextViewDelegate, UITextDragDelegate, UIEditMenuInteractionDelegate {
        var parent: _TextView_UIKit
        weak var textView: InlineAttachmentTextView?
        var editMenuInteraction: UIEditMenuInteraction?
        
        var selectionActions: [TextSelectionAction] = []
        
        init(_ parent: _TextView_UIKit) {
            self.parent = parent
        }
        
        func textView(
            _ textView: UITextView,
            editMenuForTextIn range: NSRange,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            guard !selectionActions.isEmpty, range.length > 0 else {
                return UIMenu(children: suggestedActions)
            }
            
            let nsText = textView.text as NSString
            guard NSMaxRange(range) <= nsText.length else {
                return UIMenu(children: suggestedActions)
            }
            
            let selectedText = selectedText(in: range, from: textView)
            let customElements: [UIMenuElement] = selectionActions.map { action in
                UIAction(title: action.title, image: action.image) { _ in
                    action.handler(selectedText)
                }
            }
            
            // Your actions appear BEFORE the system ones (Copy, Look Up, Translate, →)
            return UIMenu(children: customElements + suggestedActions)
        }
        
        private func currentSelectedText() -> String? {
            guard let textView,
                  let range = textView.selectedTextRange else { return nil }
            return textView.text(in: range)
        }
        
        /// Rebuilds the selected text. Attachments (math, etc.) collapse to `\u{FFFC}`
        /// in plain text, so we walk each run and swap in the attachment's `replacement`
        /// (its real source, like LaTeX) — falling back to `[formula]` when there's none.
        private func selectedText(in range: NSRange, from textView: UITextView) -> String {
            let attributed = textView.attributedText ?? NSAttributedString()
            guard NSMaxRange(range) <= attributed.length else { return "" }

            let result = NSMutableString()
            attributed.enumerateAttributes(in: range) { attrs, subrange, _ in
                if let attachment = (attrs[.inlineHostingAttachment] as? InlineHostingAttachment)
                    ?? (attrs[.attachment] as? InlineHostingAttachment) {
                    if let replacement = attachment.replacement {
                        var latex = String(replacement.characters)
                        // Convert LaTeX's backslash delimiters to dollar-sign form — same
                        // meaning, but the notation LLMs parse most reliably.
                        latex = latex
                            .replacingOccurrences(of: "\\[", with: "$$")
                            .replacingOccurrences(of: "\\]", with: "$$")
                            .replacingOccurrences(of: "\\(", with: "$")
                            .replacingOccurrences(of: "\\)", with: "$")
                        result.append(latex)
                    } else {
                        result.append(" [formula] ")
                    }
                } else {
                    result.append((attributed.string as NSString).substring(with: subrange))
                }
            }

            return normalizeWhitespace(result as String)
        }

        /// Collapses all whitespace (spaces, tabs, newlines) into single spaces and trims.
        /// Keeps the selection on one clean line for LLM prompts without breaking LaTeX.
        private func normalizeWhitespace(_ text: String) -> String {
            text
                .replacingOccurrences(
                    of: #"\s+"#,
                    with: " ",
                    options: .regularExpression
                )
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        
        func textDraggableView(
            _ textDraggableView: UIView & UITextDraggable,
            itemsForDrag dragRequest: UITextDragRequest
        ) -> [UIDragItem] {
            guard let textView = textDraggableView as? InlineAttachmentTextView else {
                return dragRequest.suggestedItems
            }

            if textView.containsInlineAttachment(in: dragRequest.dragRange) {
                return []
            } else {
                return dragRequest.suggestedItems
            }
        }
    }
}

private extension InlineAttachmentTextView {
    func containsInlineAttachment(in textRange: UITextRange) -> Bool {
        let rangeStart = offset(from: beginningOfDocument, to: textRange.start)
        let rangeEnd = offset(from: beginningOfDocument, to: textRange.end)
        guard rangeStart >= 0,
              rangeEnd >= rangeStart else {
            return false
        }

        let range = NSRange(location: rangeStart, length: rangeEnd - rangeStart)
        guard range.length > 0,
              NSMaxRange(range) <= attributedText.length else {
            return false
        }

        var containsInlineAttachment = false
        attributedText.enumerateAttributes(in: range) { attributes, _, stop in
            if attributes[.inlineHostingAttachment] is InlineHostingAttachment ||
                attributes[.attachment] is InlineHostingAttachment {
                containsInlineAttachment = true
                stop.pointee = true
            }
        }

        return containsInlineAttachment
    }
}
#endif


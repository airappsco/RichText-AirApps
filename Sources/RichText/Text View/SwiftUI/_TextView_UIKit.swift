//
//  _TextView_UIKit.swift
//  RichText
//
//  Created by Yanan Li on 2025/10/4.
//

#if canImport(UIKit)
import SwiftUI

struct _TextView_UIKit: UIViewRepresentable {
    enum Constants: String {
        case textUpdateFade = "textUpdateFade"
    }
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
        
        // Tap gesture used specfically to find closest content
        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        
        tap.delegate = context.coordinator
        textView.addGestureRecognizer(tap)
        
        let editMenuInteraction = UIEditMenuInteraction(delegate: context.coordinator)
        textView.addInteraction(editMenuInteraction)
        context.coordinator.editMenuInteraction = editMenuInteraction
        
        return textView
    }
    
    func updateUIView(_ textView: InlineAttachmentTextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.selectionActions = context.environment.textSelectionActions
        
        let configuration = TextViewRenderConfiguration(context: context)
        let newAttributedString = content.attributedString(configuration: configuration)
        
        // Only animate if the text has actually grown
        if let oldText = textView.attributedText, newAttributedString.characters.count > oldText.length {
            let transition = CATransition()
            transition.duration = 0.5
            transition.type = .fade
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            
            // Apply to the layer containing the text
            textView.layer.add(transition, forKey: Constants.textUpdateFade.rawValue)
        }
        
        TextAttributeConverter.mergeRenderConfigurationIntoTextView(
            textView,
            configuration: configuration
        )
        
        // Redraw
        textView.applyAttributedStringPreservingAttachments(newAttributedString)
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
        let proposed = proposal.replacingUnspecifiedDimensions(
            by: CGSize(
                width: UIView.noIntrinsicMetric,
                height: UIView.noIntrinsicMetric
            )
        )
        let size = uiView.sizeThatFits(proposed)
        
        // `UITextView` answers with the width of its lines without their common indent, and with the height for the proposed width.
        // SwiftUI then draws the view at the narrower width, where the text can need more lines, and the last ones are cut off.
        // Keep the proposed width when the text would be higher at the answered one.
        guard let proposedWidth = proposal.width,
              proposedWidth < .greatestFiniteMagnitude,
              size.width > 0,
              size.width < proposedWidth else {
            return size
        }
        let sizeAtAnsweredWidth = uiView.sizeThatFits(
            CGSize(width: size.width, height: proposed.height)
        )
        // Half a point is rounding, not a line.
        return sizeAtAnsweredWidth.height > size.height + 0.5
            ? CGSize(width: proposedWidth, height: size.height)
            : size
    }

    final class Coordinator: NSObject, UITextViewDelegate, UITextDragDelegate, @MainActor UIEditMenuInteractionDelegate, UIGestureRecognizerDelegate {
        weak var textView: InlineAttachmentTextView?
        var parent: _TextView_UIKit
        var editMenuInteraction: UIEditMenuInteraction?
        var selectionActions: [TextSelectionAction] = []
        
        init(_ parent: _TextView_UIKit) {
            self.parent = parent
        }
        
        /// Used to find closest neighbor for selection, this is needed because attachments ( LaTex math, etc.) collapse to `\u{FFFC}` causing selection difficult to find
        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let textView else { return }
            let point = gesture.location(in: textView)

            // Find character index at the tapped point
            guard let position = textView.closestPosition(to: point) else { return }
            var index = textView.offset(from: textView.beginningOfDocument, to: position)

            let attributed = textView.attributedText ?? NSAttributedString()
            guard attributed.length > 0 else { return }

            // closestPosition snaps to the nearest caret. If the tap landed on the
            // trailing half of a glyph, the caret is *after* it, so step back one
            // character to land on the glyph actually under the finger.
            if index > 0 {
                let caretRect = textView.caretRect(for: position)
                if point.x < caretRect.minX {
                    index -= 1
                }
            }

            // Clamp so a tap on the trailing caret (index == length) still maps
            // onto the last character — important when the last glyph is an attachment.
            let clampedIndex = min(index, attributed.length - 1)

            // Check whether we tapped on an attachment
            var attachmentRange: NSRange?
            attributed.enumerateAttribute(.inlineHostingAttachment,
                                          in: NSRange(location: 0, length: attributed.length)) { value, range, stop in
                if value is InlineHostingAttachment,
                   NSLocationInRange(clampedIndex, range) {
                    attachmentRange = range
                    stop.pointee = true
                }
            }

            if let range = attachmentRange {
                textView.selectedRange = range
                textView.becomeFirstResponder()
                presentEditMenu(for: range, in: textView)
            }
        }

        func textView(_ textView: UITextView,
                      editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            makeMenu(for: range, suggestedActions: suggestedActions)
        }

        func editMenuInteraction(_ interaction: UIEditMenuInteraction,
                                 menuFor configuration: UIEditMenuConfiguration,
                                 suggestedActions: [UIMenuElement]) -> UIMenu? {
            makeMenu(for: textView?.selectedRange ?? NSRange(location: 0, length: 0),
                     suggestedActions: suggestedActions)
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
        
        /// Reusable menu for both default selection menu and custom from presentEditMenu(...)
        private func makeMenu(for range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu {
            guard let textView,
                  !selectionActions.isEmpty,
                  range.length > 0,
                  NSMaxRange(range) <= (textView.text as NSString).length else {
                return UIMenu(children: suggestedActions)
            }

            let selectedText = selectedText(in: range, from: textView)
            let customElements: [UIMenuElement] = selectionActions.map { action in
                UIAction(title: action.title, image: action.image) { _ in
                    action.handler(selectedText)
                }
            }
            return UIMenu(children: customElements + suggestedActions)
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
                            .replacingOccurrences(of: "\\[", with: "")
                            .replacingOccurrences(of: "\\]", with: "")
                            .replacingOccurrences(of: "\\(", with: "")
                            .replacingOccurrences(of: "\\)", with: "")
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
        
        /// Present edit menu specifically used for when selecting inline attachment objects that does not present menu by default
        private func presentEditMenu(for range: NSRange, in textView: UITextView) {
            guard let start = textView.position(from: textView.beginningOfDocument, offset: range.location),
                  let end = textView.position(from: start, offset: range.length),
                  let textRange = textView.textRange(from: start, to: end) else { return }
            
            // Haptic feedback confirming the attachment was tapped
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred()
            
            let rect = textView.firstRect(for: textRange)
            let config = UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: rect.midX, y: rect.midY))
            
            editMenuInteraction?.presentEditMenu(with: config)
        }

    }
}

private extension InlineAttachmentTextView {
    
    /// This function checks whether or not the text range contains inline attachments IE Latex Math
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


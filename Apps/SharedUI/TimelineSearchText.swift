import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Native selectable text keeps the system Copy menu and adds a local search action.
struct TimelineSearchText: View {
    let text: String
    let style: Font.TextStyle
    let weight: Font.Weight
    let search: (String) -> Void
    @Environment(\.locale) private var locale

    init(_ text: String, style: Font.TextStyle = .body, weight: Font.Weight = .regular,
         search: @escaping (String) -> Void) {
        self.text = text
        self.style = style
        self.weight = weight
        self.search = search
    }

    static func selection(in text: String, range: NSRange) -> String? {
        guard range.length > 0, let indices = Range(range, in: text) else { return nil }
        let value = text[indices].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var body: some View {
        #if os(macOS)
        let title = MacLocalizedString.resolve("在时光中查找", locale: locale)
        #else
        let title = MobileLocalizedString.resolve("在时光中查找", locale: locale)
        #endif
        SelectionTextView(content: self, actionTitle: title)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAction(named: Text("在时光中查找")) { search(text) }
    }
}

#if os(macOS)
private final class ArchiveTextView: NSTextView {
    var actionTitle = ""
    var search: ((String) -> Void)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        guard let value = TimelineSearchText.selection(in: string, range: selectedRange()) else { return menu }
        let item = NSMenuItem(title: actionTitle, action: #selector(searchSelection(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = value
        menu.insertItem(item, at: 0)
        return menu
    }

    @objc private func searchSelection(_ sender: NSMenuItem) {
        if let value = sender.representedObject as? String { search?(value) }
    }
}

private struct SelectionTextView: NSViewRepresentable {
    let content: TimelineSearchText
    let actionTitle: String

    func makeNSView(context: Context) -> ArchiveTextView {
        let view = ArchiveTextView(frame: .zero)
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ view: ArchiveTextView, context: Context) {
        if view.string != content.text { view.string = content.text }
        view.actionTitle = actionTitle
        view.search = content.search
        let style: NSFont.TextStyle = switch content.style {
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        default: .body
        }
        let size = NSFont.preferredFont(forTextStyle: style).pointSize
        let weight: NSFont.Weight = content.weight == .bold ? .bold : content.weight == .semibold ? .semibold : .regular
        view.font = .systemFont(ofSize: size, weight: weight)
        view.textColor = .labelColor
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ArchiveTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0,
              let container = nsView.textContainer, let layout = nsView.layoutManager else { return nil }
        container.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(layout.usedRect(for: container).height))
    }
}
#else
private struct SelectionTextView: UIViewRepresentable {
    let content: TimelineSearchText
    let actionTitle: String

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var parent: SelectionTextView
        init(_ parent: SelectionTextView) { self.parent = parent }

        func textView(_ textView: UITextView, editMenuForTextInRanges ranges: [NSValue],
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard ranges.count == 1, let range = ranges.first?.rangeValue,
                  let value = TimelineSearchText.selection(in: textView.text, range: range) else { return nil }
            let action = UIAction(title: parent.actionTitle, image: UIImage(systemName: "magnifyingglass")) {
                [search = parent.content.search] _ in search(value)
            }
            return UIMenu(children: [action] + suggestedActions)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.adjustsFontForContentSizeCategory = true
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != content.text { view.text = content.text }
        let style: UIFont.TextStyle = switch content.style {
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        default: .body
        }
        let base = UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
        let weight: UIFont.Weight = content.weight == .bold ? .bold : content.weight == .semibold ? .semibold : .regular
        view.font = UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: base.pointSize, weight: weight), compatibleWith: view.traitCollection)
        view.textColor = .label
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }
}
#endif

// Sources/RichText/Rendering/RichTextLinkOpener.swift
//
// Link clicks and taps in the Apple text views (both TextKit paths, AppKit and UIKit) go through the view's
// open-link action (RichText.openLink, else SwiftUI's openURL): this delegate of the text view opens nothing
// itself. A nil action, as a disabled view has, leaves the links shown as they are but inert, as SwiftUI's
// Text does in a disabled view.

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

@MainActor
final class RichTextLinkOpener: NSObject {
    /// What a click or tap on a link does; nil makes links inert.
    private(set) var open: (@MainActor (URL) -> Void)?

    /// Whether the view takes clicks: false in a disabled view, which has no action for its links. A held
    /// image's placeholder then loads nothing on a click either, as a disabled SwiftUI view takes none.
    var isEnabled: Bool {
        open != nil
    }

    #if canImport(AppKit)
    /// Becomes `textView`'s delegate, with `open` as its action. Called again on every SwiftUI update, so the
    /// action and the enabled state stay current. A disabled view's links keep the text cursor, not the
    /// pointing hand.
    func attach(to textView: NSTextView, open: (@MainActor (URL) -> Void)?) {
        self.open = open
        if textView.delegate !== self {
            textView.delegate = self
        }
        var attributes = textView.linkTextAttributes ?? [:]
        let cursor: NSCursor = open == nil ? .iBeam : .pointingHand
        if attributes[.cursor] as? NSCursor !== cursor {
            attributes[.cursor] = cursor
            textView.linkTextAttributes = attributes
        }
    }
    #elseif canImport(UIKit)
    /// Becomes `textView`'s delegate, with `open` as its action. Called again on every SwiftUI update.
    func attach(to textView: UITextView, open: (@MainActor (URL) -> Void)?) {
        self.open = open
        if textView.delegate !== self {
            textView.delegate = self
        }
    }
    #endif

    /// The URL a link attribute holds: a URL, or a string that parses as one.
    static func url(_ link: Any) -> URL? {
        if let url = link as? URL {
            return url
        }
        if let string = link as? String {
            return URL(string: string)
        }
        return nil
    }
}

#if canImport(AppKit)
extension RichTextLinkOpener: NSTextViewDelegate {
    // A click, and the context menu's Open Link, which NSTextView sends here too. Always handled: the text
    // view never opens a link itself.
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let open, let url = Self.url(link) {
            open(url)
        }
        return true
    }
}
#elseif canImport(UIKit)
extension RichTextLinkOpener: UITextViewDelegate {
    // A tap on a link (iOS 17 and later). Other items, such as an image attachment, keep their default action.
    @available(iOS 17.0, *)
    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem,
                  defaultAction: UIAction) -> UIAction? {
        guard case .link(let url) = textItem.content else {
            return defaultAction
        }
        guard let open else {
            return nil
        }
        return UIAction { _ in open(url) }
    }

    // A long press on a link (iOS 17 and later): Open Link through the same action, and Copy Link. The system's
    // own menu would open the link itself. No preview: the default one for a link loads the page, and a tap on
    // it opens the link, as the iOS 16 path's refused .preview would. A disabled view shows no menu for a link.
    @available(iOS 17.0, *)
    func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem,
                  defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
        guard case .link(let url) = textItem.content else {
            return UITextItem.MenuConfiguration(menu: defaultMenu)
        }
        guard let open else {
            return nil
        }
        return UITextItem.MenuConfiguration(preview: nil, menu: UIMenu(children: [
            UIAction(title: "Open Link", image: UIImage(systemName: "arrow.up.forward.app")) { _ in open(url) },
            UIAction(title: "Copy Link", image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.url = url
            },
        ]))
    }

    // iOS 16, which has neither of the above: a tap opens through the action, and the long-press actions,
    // which would open the link themselves, are not shown.
    @available(iOS, introduced: 10.0, deprecated: 17.0)
    func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange,
                  interaction: UITextItemInteraction) -> Bool {
        if interaction == .invokeDefaultAction {
            open?(URL)
        }
        return false
    }
}
#endif

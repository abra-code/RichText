// Sources/RichText/RichTextURLPolicy.swift
//
// URL allow-lists applied at the RENDER / SERIALIZE / IMAGE-LOAD boundaries. The document model keeps the
// RAW url strings from (untrusted, streamed) Markdown losslessly; policy is enforced only where a url would
// otherwise become something dangerous: a tappable on-screen link, an href/HYPERLINK in copied HTML/RTF, or
// an image load. The threat for links is `javascript:` (script execution from a tapped link or from pasted
// HTML). Images load from the web (governed by RichTextRemoteImages, since a fetch tells the image's host the
// document was shown), from `data:` bytes in the document, and from local `file:` URLs: a local picture is
// shown to the user who can already see it and sends nothing anywhere. On Windows a `file:` URL can also name a file on
// another computer (file://server/share/a.png), and opening it connects to that computer with the user's sign-in: such
// an image counts as one from the web. Only explicit, absolute, allow-listed
// schemes pass; scheme-less/relative strings are rejected here (we never guess a base - a caller that knows
// the document's location resolves them first with RichTextDocument.resolvingImageURLs(against:)).

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// When a document's REMOTE images (http / https) are fetched. Fetching is itself a disclosure: the request
/// tells the image's host that this document was rendered, from which address, and anything the URL carries
/// - so Markdown written by an untrusted party (a model, an agent, a web page) can use an image to send data
/// wherever it likes the moment it is shown. `data:` images carry their bytes inline and local `file:` images
/// send nothing, so both are always shown, unless the host has a rule of its own for local images (the view's
/// `localImages`), for which it uses the same three cases. A remote image already in the process-wide cache is
/// shown in every mode, since showing cached bytes sends nothing (but not a file on another computer, which on Windows
/// counts as remote: see `RichTextURLPolicy.isLocalImage`). A local one that the host's rule answers with `.never` is
/// not: the host refuses the picture itself.
public enum RichTextRemoteImages: String, Sendable, Hashable, CaseIterable {
    /// Fetched as soon as the document renders: the default, and the behavior before this option existed.
    case automatic
    /// A placeholder naming the image's host until the user clicks (taps) it; then that one image is fetched.
    case onClick
    /// Never fetched; the placeholder says so.
    case never
}

public enum RichTextURLPolicy {

    // Hyperlink targets: navigation-only schemes. `javascript:`, `data:`, `file:`, and anything unknown are
    // rejected so they can never be made tappable or written as an href/HYPERLINK. `static let` so the
    // allow-list is one auditable place. (tel is included: harmless dialer intent.)
    public static let allowedLinkSchemes: Set<String> = ["http", "https", "mailto", "tel"]

    // Image sources: remote schemes, `data:` (bytes already inline in the Markdown) and local `file:` images.
    public static let allowedImageSchemes: Set<String> = ["http", "https", "data", "file"]

    /// The URL for a hyperlink target, or nil if its scheme is not allow-listed. A relative/scheme-less
    /// string is rejected (a link must carry an explicit, absolute, allow-listed scheme). Scheme comparison
    /// is case-insensitive (URL schemes are case-insensitive per RFC 3986, and `javaScript:` is a real bypass).
    public static func allowedLink(_ string: String) -> URL? {
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              allowedLinkSchemes.contains(scheme) else {
            return nil
        }
        return url
    }

    /// Whether an image URL may be loaded AND embedded. True only for an allow-listed scheme
    /// (http/https/data/file); false for javascript:, other schemes, and scheme-less/relative URLs.
    public static func allowsImage(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else {
            return false
        }
        return allowedImageSchemes.contains(scheme)
    }

    /// Whether loading an image URL means a fetch from somewhere else (today http / https, and on Windows a `file:` URL
    /// of another computer), which `RichTextRemoteImages` governs: every allowed scheme except `data:`, whose bytes are
    /// already in the document, and a `file:` URL of this computer. Defined by exclusion, so a scheme added to
    /// `allowedImageSchemes` later is held by default.
    public static func isRemoteImage(_ url: URL) -> Bool {
        guard allowsImage(url), let scheme = url.scheme?.lowercased() else {
            return false
        }
        return scheme != "data" && !isLocalImage(url)
    }

    /// Whether an image URL names a file (`file:`) of this computer, which a view's `localImages` governs.
    ///
    /// On Windows a file on another computer is a remote image. A view there asks the host's rule for local images about
    /// it too, and the stricter answer holds. Even asking for such a file's date connects to its computer, so a view
    /// looks for one in the image cache only once the image may load.
    public static func isLocalImage(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "file" else {
            return false
        }
        #if os(Windows)
        return !namesFileOnServer(url)
        #else
        // The host of a file: URL is left out when it is read here: file://server/a.png is this computer's /a.png.
        return true
        #endif
    }

    /// Whether Windows would look for the file of a `file:` URL on another computer: with a host, and with a path that is
    /// one of Windows' network or device paths by itself (file:////server/share/a.png is \\server\share\a.png).
    static func namesFileOnServer(_ url: URL) -> Bool {
        let host = url.host(percentEncoded: true) ?? ""
        if !host.isEmpty, host.lowercased() != "localhost" {
            return true
        }
        // An escaped backslash (%5C) separates as a slash does. \??\ begins a path of the system's own, which can name a
        // server too.
        let start = String(url.path(percentEncoded: false).prefix(4).map { $0 == "\\" ? "/" : $0 })
        return start.hasPrefix("//") || start == "/??/"
    }
}

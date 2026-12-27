// Sources/RichText/Rendering/RichTextImagePlaceholder.swift
//
// What an image's placeholder says before its pixels show, the same on every renderer: the alt text while
// loading or after a failure, and for an image held by RichTextRemoteImages, the alt text over a line naming the
// host a click would contact, or saying that the image is a local file.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Why an image that is not loaded is not being fetched (see RichTextRemoteImages).
public enum RichTextImageHold: Equatable, Sendable {
    /// Not held: loading, failed, or about to load.
    case none
    /// An image under `.onClick`: fetched when the user clicks (taps) its placeholder.
    case awaitingClick
    /// An image under `.never`.
    case off
}

public enum RichTextImagePlaceholder {
    /// The placeholder's text. `action` is the verb of the click that loads a held image ("Click", "Tap").
    public static func label(alt: String, url: URL?, failed: Bool, hold: RichTextImageHold, action: String) -> String {
        let isLocal = url.map(RichTextURLPolicy.isLocalImage) ?? false
        // The host as written, percent escapes kept: a decoded host could show an escaped "/" or line break
        // and pass one domain off as another.
        // A file on another computer can be named without a host (file:////server/share/a.png).
        let named = url?.host(percentEncoded: true) ?? ""
        let isFile = url?.scheme?.lowercased() == "file"
        let host = !named.isEmpty ? named : isFile ? "another computer" : "the web"
        switch hold {
        case .awaitingClick:
            return "\(alt.isEmpty ? "Image" : alt)\n\(action) to load \(isLocal ? "the local file" : "from \(host)")"
        case .off:
            // A file can be refused by the host's own rule while remote images are on.
            let reason = isLocal ? "Not loaded: a local file" : isFile ? "Not loaded: a file on \(host)"
                : "Not loaded from \(host): remote images are off"
            return "\(alt.isEmpty ? "Image" : alt)\n\(reason)"
        case .none:
            if failed {
                return alt.isEmpty ? "image unavailable" : "\(alt) (unavailable)"
            }
            return alt.isEmpty ? "loading image..." : alt
        }
    }
}

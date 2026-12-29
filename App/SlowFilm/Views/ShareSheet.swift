import SwiftUI

/// The phone's share sheet, for one picture file.
enum ShareSheet {
    static let hashtag = "#shotonslowfilm"

    /// The folder that holds the file being shared, emptied first.
    ///
    /// A shared file must outlive the share sheet, because some apps read it late.
    /// So the last file stays until the next share, and no more than 1 is kept.
    static func emptyFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Share", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

/// Adds the hashtag to a post on a social network, and to nothing else.
///
/// A photo sent to a friend, to Mail or to Files should not carry a hashtag.
/// Some networks ignore text that an app supplies. Facebook is one.
private final class Hashtag: NSObject, UIActivityItemSource {
    /// Words found in the share sheet's identifiers for social networks.
    /// "tweetie" is X, "barcelona" is Threads, "musically" is TikTok and "picaboo" is Snapchat.
    private static let networks = [
        "twitter", "tweetie", "facebook", "instagram", "barcelona", "bluesky", "mastodon",
        "tumblr", "pinterest", "tiktok", "musically", "reddit", "linkedin", "snapchat", "picaboo", "weibo", "flickr",
    ]

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any { "" }

    func activityViewController(_ activityViewController: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        // Messenger is private chat, and its identifier has "facebook" in it.
        guard let name = activityType?.rawValue.lowercased(), !name.contains("messenger"),
              Self.networks.contains(where: name.contains) else { return nil }
        return ShareSheet.hashtag
    }
}

extension View {
    /// Shows the share sheet when `file` is set, and clears `file` when the sheet closes.
    func shareSheet(file: Binding<URL?>) -> some View {
        background(ShareAnchor(file: file))
    }
}

/// An unseen view controller for the share sheet to open from.
private struct ShareAnchor: UIViewControllerRepresentable {
    @Binding var file: URL?

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        guard let file else { return }
        // A screen cannot be shown while SwiftUI is still updating this one.
        DispatchQueue.main.async {
            // SwiftUI may update more than once while `file` is set. Only 1 sheet opens.
            guard controller.presentedViewController == nil else { return }
            let sheet = UIActivityViewController(activityItems: [file, Hashtag()], applicationActivities: nil)
            sheet.completionWithItemsHandler = { _, _, _, _ in self.file = nil }
            controller.present(sheet, animated: true)
        }
    }
}

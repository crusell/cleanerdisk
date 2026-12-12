import AppKit

/// The standard About panel with the version and a short credit.
public enum About {
    static let website = URL(string: "https://cleanerapps.dev/disk/")!

    public static func show() {
        let credits = NSMutableAttributedString(
            string: "See what fills your disk, and decide what can go.\nFree and open source, MIT licence.\n",
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor])
        credits.append(NSAttributedString(string: "cleanerapps.dev/disk",
                                          attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .link: website]))
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        credits.addAttribute(.paragraphStyle, value: centred, range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "CleanerDisk",
            .applicationVersion: versionLine,
            .version: "",
            .credits: credits,
        ])
        NSApp.activate()
    }
}

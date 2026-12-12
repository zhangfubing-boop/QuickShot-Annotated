import AppKit

/// Writes images to the general pasteboard in both TIFF and PNG so that
/// WeCom / WeChat / ChatGPT / Pages all pick the format they prefer.
enum ClipboardService {

    @discardableResult
    static func copy(pngData: Data) -> Bool {
        guard let image = NSImage(data: pngData) else { return false }

        let tiff = image.tiffRepresentation ?? Data()
        let item = NSPasteboardItem()
        if !tiff.isEmpty {
            item.setData(tiff, forType: .tiff)
        }
        item.setData(pngData, forType: .png)

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    static func copy(pngFile url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url) else { return false }
        return copy(pngData: data)
    }

    @discardableResult
    static func copyText(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}

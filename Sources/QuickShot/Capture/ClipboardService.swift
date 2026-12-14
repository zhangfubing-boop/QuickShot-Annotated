import AppKit

/// Writes images to the general pasteboard so that WeCom / WeChat / Pages and
/// cross-device clipboard sync tools all find a representation they understand.
///
/// Three representations are published together:
/// - `public.png`: the image itself, what most editors paste.
/// - `public.file-url`: a real PNG on disk. Remote-desktop / clipboard-sync
///   tools (e.g. UU Remote) transfer clipboard content through their file
///   channel; an image-only item arrives there as a 0-byte placeholder, which
///   the receiving side reports as "cannot add empty file".
/// - `public.tiff`: legacy apps that only accept TIFF. Capped in size because
///   an uncompressed Retina TIFF can exceed 100 MB and stall sync tools.
enum ClipboardService {

    /// Above this size the TIFF representation is skipped; PNG stays.
    private static let tiffByteLimit = 24 * 1024 * 1024

    @discardableResult
    static func copy(pngData: Data) -> Bool {
        if !Thread.isMainThread {
            return DispatchQueue.main.sync { copy(pngData: pngData) }
        }

        guard !pngData.isEmpty, NSImage(data: pngData) != nil else {
            Diagnostics.log("clipboard: rejected empty/undecodable PNG (\(pngData.count) bytes)")
            return false
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let item = NSPasteboardItem()
        item.setData(pngData, forType: .png)

        var fileName = "-"
        if let url = try? FileStore.shared.writeClipboardCopy(pngData: pngData) {
            item.setString(url.absoluteString, forType: .fileURL)
            fileName = url.lastPathComponent
        } else {
            Diagnostics.log("clipboard: could not write the companion PNG file")
        }

        var tiffBytes = 0
        if let bitmap = NSBitmapImageRep(data: pngData),
           let tiff = bitmap.representation(
               using: .tiff,
               properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw]
           ), tiff.count <= tiffByteLimit {
            item.setData(tiff, forType: .tiff)
            tiffBytes = tiff.count
        }

        let written = pasteboard.writeObjects([item])

        // Read back: a silent pasteboard failure must surface as "copy failed"
        // instead of showing a success toast with nothing on the clipboard.
        let verified = pasteboard.data(forType: .png)?.count ?? 0
        let ok = written && verified > 0
        Diagnostics.log(
            "clipboard: write=\(written) png=\(pngData.count) tiff=\(tiffBytes) " +
            "file=\(fileName) readBackPNG=\(verified) ok=\(ok)"
        )
        return ok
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

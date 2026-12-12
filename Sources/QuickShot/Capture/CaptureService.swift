import AppKit
import Foundation

enum CaptureMode {
    case region
    case window
    case fullScreen

    var displayName: String {
        switch self {
        case .region: return "区域截图"
        case .window: return "窗口截图"
        case .fullScreen: return "全屏截图"
        }
    }
}

enum CaptureError: LocalizedError {
    case permissionDenied
    case cancelled
    case busy
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied: return "缺少“屏幕录制”权限"
        case .cancelled: return "已取消"
        case .busy: return "上一次截图尚未结束"
        case .failed(let message): return message
        }
    }
}

/// Thin wrapper around /usr/sbin/screencapture.
/// The system tool already implements a solid selection / window-picking UI,
/// so V1 deliberately does not re-implement a selection engine.
final class CaptureService {
    static let shared = CaptureService()

    private let screenshotTool = "/usr/sbin/screencapture"
    private(set) var isCapturing = false

    /// Runs a capture. `completion` is always delivered on the main queue.
    func capture(mode: CaptureMode, completion: @escaping (Result<URL, CaptureError>) -> Void) {
        guard !isCapturing else {
            completion(.failure(.busy))
            return
        }

        // CGPreflightScreenCaptureAccess() is only advisory: TCC attributes
        // Screen Recording to the responsible process, and the preflight result
        // can disagree with what screencapture is actually allowed to do.
        // Decide from the real result instead of blocking on a false negative.
        let preflight = ScreenPermission.isGranted

        do {
            try FileStore.shared.prepareDirectories()
        } catch {
            completion(.failure(.failed("无法创建缓存目录：\(error.localizedDescription)")))
            return
        }

        let target: URL
        do {
            target = try FileStore.shared.makeCaptureTarget()
        } catch {
            completion(.failure(.failed("无法创建临时文件：\(error.localizedDescription)")))
            return
        }

        let args = Self.arguments(for: mode, target: target)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: screenshotTool)
        process.arguments = args
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = Pipe()

        let interactive = (mode == .region || mode == .window)

        isCapturing = true
        Diagnostics.log("capture start: \(mode.displayName) preflight=\(preflight) args=\(args.dropLast().joined(separator: " "))")

        process.terminationHandler = { [weak self] proc in
            let status = proc.terminationStatus
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let errorText = (String(data: errorData, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            DispatchQueue.main.async {
                self?.isCapturing = false
                let fm = FileManager.default
                let exists = fm.fileExists(atPath: target.path)
                let attributes = try? fm.attributesOfItem(atPath: target.path)
                let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
                let decodable = exists && size > 0 && Self.isDecodableImage(target)

                guard decodable else {
                    FileStore.shared.discard(target)
                    Diagnostics.log("capture aborted: status=\(status) interactive=\(interactive) preflight=\(preflight) exists=\(exists) size=\(size) stderr=\(errorText)")

                    // A permission failure is not the same as an Esc cancel.
                    // screencapture reports it on stderr; treat it explicitly.
                    let permissionError = errorText.localizedCaseInsensitiveContains("could not create image")
                        || errorText.localizedCaseInsensitiveContains("not authorized")
                        || errorText.localizedCaseInsensitiveContains("screen recording")
                    if permissionError {
                        Diagnostics.log("permission failure confirmed by screencapture: \(errorText)")
                        completion(.failure(.permissionDenied))
                    } else if interactive {
                        // "no usable file" in interactive mode = Esc / abort.
                        completion(.failure(.cancelled))
                    } else {
                        let reason = errorText.isEmpty
                            ? "截图失败（screencapture 状态码 \(status)，preflight=\(preflight)）"
                            : errorText
                        completion(.failure(.failed(reason)))
                    }
                    return
                }

                do {
                    try FileStore.shared.promoteToStaging(target)
                } catch {
                    FileStore.shared.discard(target)
                    completion(.failure(.failed("无法保存临时截图：\(error.localizedDescription)")))
                    return
                }

                Diagnostics.log("capture ok: \(size) bytes")
                completion(.success(FileStore.shared.stagingURL))
            }
        }

        do {
            try process.run()
        } catch {
            isCapturing = false
            completion(.failure(.failed("无法启动 screencapture：\(error.localizedDescription)")))
        }
    }

    private static func isDecodableImage(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    }

    private static func arguments(for mode: CaptureMode, target: URL) -> [String] {
        switch mode {
        case .region:
            // -i interactive selection, -x silent, PNG output
            return ["-i", "-x", "-t", "png", target.path]
        case .window:
            // -W starts in window-picking mode, -o drops the drop shadow
            return ["-i", "-W", "-o", "-x", "-t", "png", target.path]
        case .fullScreen:
            // -m main display only
            return ["-m", "-x", "-t", "png", target.path]
        }
    }
}

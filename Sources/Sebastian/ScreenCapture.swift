import AppKit
import CoreGraphics
import ScreenCaptureKit

struct ScreenshotResult {
    let path: String
    let pixelWidth: Int
    let pixelHeight: Int
}

enum ScreenCapture {
    /// True if the app currently holds Screen Recording permission.
    static func hasPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Triggers the Screen Recording prompt via ScreenCaptureKit (the modern
    /// API — unlike CGDisplayCreateImage, this reliably registers a menu-bar
    /// app in the list and shows the prompt on macOS 14+).
    static func requestPermission() {
        _ = CGRequestScreenCaptureAccess()
        Task {
            _ = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        }
    }

    /// Captures the main display via ScreenCaptureKit and writes a PNG. Returns
    /// nil immediately WITHOUT prompting when permission isn't granted — this is
    /// what stops the macOS "record your screen" dialog popping up on every
    /// command. Permission is requested only once, explicitly, via
    /// requestPermission(). Async because SCScreenshotManager is async.
    static func captureMainDisplay(completion: @escaping (ScreenshotResult?) -> Void) {
        guard hasPermission() else {
            ClaudeBridge.log("SCREENSHOT: skipped (no permission, not prompting)")
            completion(nil)
            return
        }
        Task {
            let result = await capture()
            completion(result)
        }
    }

    private static func capture() async -> ScreenshotResult? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
                    ?? content.displays.first else {
                ClaudeBridge.log("SCREENSHOT: no display found")
                return nil
            }

            let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
            let config = SCStreamConfiguration()
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            config.width = Int(CGFloat(display.width) * scale)
            config.height = Int(CGFloat(display.height) * scale)
            config.showsCursor = true

            let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)

            let path = NSTemporaryDirectory() + "sebastian_\(UUID().uuidString).png"
            let rep = NSBitmapImageRep(cgImage: cgImage)
            guard let data = rep.representation(using: .png, properties: [:]) else {
                ClaudeBridge.log("SCREENSHOT: PNG encode failed")
                return nil
            }
            try data.write(to: URL(fileURLWithPath: path))
            ClaudeBridge.log("SCREENSHOT: captured \(cgImage.width)x\(cgImage.height)")
            return ScreenshotResult(path: path, pixelWidth: cgImage.width, pixelHeight: cgImage.height)
        } catch {
            ClaudeBridge.log("SCREENSHOT: capture failed — \(error.localizedDescription) (grant Screen Recording)")
            return nil
        }
    }
}

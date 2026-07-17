import AppKit
import CoreGraphics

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

    /// Triggers the macOS "Sebastian wants to record this computer's screen"
    /// prompt and registers the app in the Screen Recording list. Safe to call
    /// at launch; returns immediately with the current grant state.
    @discardableResult
    static func requestPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Captures the main display in-process (so the TCC grant is attributed to
    /// Sebastian itself), writes a PNG to a temp file, and returns its path
    /// plus pixel dimensions. Returns nil if permission is missing or capture
    /// fails — the caller then answers without a screenshot.
    static func captureMainDisplay() -> ScreenshotResult? {
        guard CGPreflightScreenCaptureAccess() else {
            ClaudeBridge.log("SCREENSHOT: no Screen Recording permission")
            CGRequestScreenCaptureAccess()
            return nil
        }

        let displayID = CGMainDisplayID()
        guard let cgImage = CGDisplayCreateImage(displayID) else {
            ClaudeBridge.log("SCREENSHOT: CGDisplayCreateImage returned nil")
            return nil
        }

        let path = NSTemporaryDirectory() + "sebastian_\(UUID().uuidString).png"
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            ClaudeBridge.log("SCREENSHOT: PNG encode failed")
            return nil
        }
        do {
            try data.write(to: URL(fileURLWithPath: path))
        } catch {
            ClaudeBridge.log("SCREENSHOT: write failed \(error.localizedDescription)")
            return nil
        }
        ClaudeBridge.log("SCREENSHOT: captured \(cgImage.width)x\(cgImage.height)")
        return ScreenshotResult(path: path, pixelWidth: cgImage.width, pixelHeight: cgImage.height)
    }
}

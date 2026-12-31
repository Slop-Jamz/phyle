import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var sound: NSSound?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    FlutterMethodChannel(
      name: "app.phyle/mac", binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { [weak self] call, result in
      do {
        switch call.method {
        case "bookmark":
          let url = URL(fileURLWithPath: call.arguments as! String, isDirectory: true)
          result(try Self.bookmark(url))
        case "openBookmark":
          var stale = false
          let url = try URL(
            resolvingBookmarkData: Data(base64Encoded: call.arguments as! String) ?? Data(),
            options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
          // Access lasts until the app quits; the same folder is used again.
          result(url.startAccessingSecurityScopedResource() ? url.path : nil)
        case "playSound":
          self?.sound = NSSound(data: (call.arguments as! FlutterStandardTypedData).data)
          result(self?.sound?.play() ?? false)
        case "reveal":
          NSWorkspace.shared.activateFileViewerSelecting([
            URL(fileURLWithPath: call.arguments as! String)
          ])
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      } catch {
        result(FlutterError(code: call.method, message: error.localizedDescription, details: nil))
      }
    }

    super.awakeFromNib()
  }

  private static func bookmark(_ url: URL) throws -> String {
    try url.bookmarkData(
      options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil
    ).base64EncodedString()
  }
}

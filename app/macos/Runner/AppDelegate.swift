import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    // Channel didaftarkan lebih dulu di MainFlutterWindow.awakeFromNib(),
    // sebelum Flutter engine selesai attach. AppDelegate tidak perlu mendaftar
    // lagi; biarkan super menyelesaikan launch.
    super.applicationDidFinishLaunching(notification)
  }
}

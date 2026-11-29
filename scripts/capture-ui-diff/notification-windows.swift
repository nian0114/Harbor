// Read only Harbor's requested window and on-screen Notification Center windows.
// Pixel capture remains in the desktop runner's existing window-ID compositor.
import AppKit
import CoreGraphics
import Foundation

let main = UInt32(CommandLine.arguments.dropFirst().first ?? "") ?? 0
let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String:Any]] ?? []
let rows: [[String:Any]] = windows.compactMap { row in
    guard let number = row[kCGWindowNumber as String] as? UInt32,
          let pid = row[kCGWindowOwnerPID as String] as? Int32,
          let bounds = row[kCGWindowBounds as String] as? [String:Any],
          let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
    let notification = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.notificationcenterui"
    guard number == main || notification else { return nil }
    return ["number":number,"role":number == main ? "main" : "notification",
            "layer":row[kCGWindowLayer as String] as? Int ?? 0,
            "frame":[frame.minX,frame.minY,frame.width,frame.height]]
}
let data = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
print(String(data:data,encoding:.utf8)!)

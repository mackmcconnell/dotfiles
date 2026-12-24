#!/usr/bin/swift

// Required parameters:
// @raycast.schemaVersion 1
// @raycast.title Connect Sotto Ring
// @raycast.mode silent

// Optional parameters:
// @raycast.icon 💍
// @raycast.packageName Sotto
// @raycast.description Bring the Sotto ring to this Mac

// Sotto has no CLI command or URL for this, so press its menu bar item.
// Needs Raycast in System Settings > Privacy & Security > Accessibility.

import AppKit
import ApplicationServices

let bundleID = "com.aioperator.whisperkeylite"
let useHere = "Use the ring here"
let menuActions = [useHere, "Connect", "Reconnect"]  // exact titles, best first

// The last result, for when Raycast's message has already gone.
let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/connect-sotto-ring.log")

func finish(_ message: String, _ code: Int32 = 0) -> Never {
    print(message)
    try? "\(Date()) [\(code)] \(message)\n".write(to: logURL, atomically: true, encoding: .utf8)
    exit(code)
}

func attr(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
    attr(element, name) as? [AXUIElement] ?? []
}

func labels(_ element: AXUIElement) -> [String] {
    [kAXTitleAttribute, kAXDescriptionAttribute]
        .compactMap { attr(element, $0) as? String }
        .filter { !$0.isEmpty }
}

func tree(_ root: AXUIElement, depth: Int = 0) -> [AXUIElement] {
    guard depth < 15 else { return [root] }
    return [root] + elements(root, kAXChildrenAttribute).flatMap { tree($0, depth: depth + 1) }
}

func find(_ title: String, in items: [AXUIElement]) -> AXUIElement? {
    let enabled = items.filter { attr($0, kAXEnabledAttribute) as? Bool ?? true }
    // Sotto can fold a row's texts into one label, so also accept "Use the ring here" inside a longer one.
    return enabled.first { labels($0).contains(title) }
        ?? (title == useHere ? enabled.first { labels($0).contains { $0.contains(title) } } : nil)
}

guard AXIsProcessTrusted() else {
    finish("Allow Raycast in Privacy & Security > Accessibility", 1)
}

var running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
if running == nil {
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-g", "-b", bundleID]
    try? open.run()
    open.waitUntilExit()
    Thread.sleep(forTimeInterval: 4)
    running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
}
guard let running else { finish("Could not open Sotto", 1) }

let app = AXUIElementCreateApplication(running.processIdentifier)
guard let extras = attr(app, "AXExtrasMenuBar"),
      let icon = elements(extras as! AXUIElement, kAXChildrenAttribute).first
else { finish("Sotto's menu bar icon was not found", 1) }

// An open menu holds the press until it closes, so do not wait long for the answer.
let windowsBefore = elements(app, kAXWindowsAttribute)
AXUIElementSetMessagingTimeout(icon, 0.3)
AXUIElementPerformAction(icon, kAXPressAction as CFString)
AXUIElementSetMessagingTimeout(icon, 0)

// The menu, or a popover if Sotto shows one. Never its other windows: Agents has "Connect" buttons too.
func menuItems() -> [AXUIElement] {
    let popovers = elements(app, kAXWindowsAttribute).filter { w in !windowsBefore.contains { CFEqual($0, w) } }
    return ([icon] + popovers).flatMap { tree($0) }.filter { !CFEqual($0, icon) }
}

func closeMenu() {
    for menu in elements(icon, kAXChildrenAttribute) {
        AXUIElementPerformAction(menu, kAXCancelAction as CFString)
    }
}

var items: [AXUIElement] = []
for _ in 0..<10 {
    Thread.sleep(forTimeInterval: 0.15)
    items = menuItems()
    if let title = menuActions.first(where: { find($0, in: items) != nil }), let item = find(title, in: items) {
        let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
        // A press that closes the menu can time out after it worked.
        guard result == .success || result == .cannotComplete else {
            closeMenu()
            finish("Sotto refused \"\(title)\" (error \(result.rawValue))", 1)
        }
        finish(title == useHere ? "Moving the ring here, wait for the buzz" : "Connecting the ring")
    }
}

closeMenu()
// Nothing to press: say what Sotto says about the ring, e.g. "Maqq Ring, Ring asleep · press or move your ring".
if let row = items.first(where: { attr($0, kAXRoleAttribute) as? String == kAXButtonRole }),
   let status = labels(row).first, !status.hasPrefix("Copy") {
    finish("Nothing to switch: \(status)")
}
let seen = items.flatMap(labels).joined(separator: ", ")
finish("No connect option. Menu shows: \(seen.isEmpty ? "nothing readable" : seen)", 1)

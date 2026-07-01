import Foundation
import ApplicationServices

let args = CommandLine.arguments
let startTime = DispatchTime.now()

// Named AX actions exposed on iMessage bubbles (AXGroup id='Sticker') for
// every reaction type. Used by the tapback command.
let tapbackActionNames: [String: String] = [
    "heart": "Heart",
    "thumbsup": "Thumbs up",
    "thumbsdown": "Thumbs down",
    "haha": "Ha ha!",
    "emphasis": "Exclamation mark",
    "question": "Question mark"
]

var traceId: String? = nil
if let idx = args.firstIndex(of: "--trace-id"), idx + 1 < args.count {
    traceId = args[idx + 1]
}

guard args.count >= 2 else {
    writeError("Usage: ax-helper <command> [args] [--trace-id <id>]")
    writeError("Commands: tapback, tapback-remove, mark-read, navigate, check")
    exit(ExitCode.invalidArguments.rawValue)
}

let command = args[1]

func elapsed() -> Int {
    let end = DispatchTime.now()
    return Int(Double(end.uptimeNanoseconds - startTime.uptimeNanoseconds) / 1_000_000)
}

// Pre-flight: check accessibility permission
guard MessagesApp.checkAccessibility() else {
    writeError("Accessibility permission not granted. Grant in System Settings > Privacy & Security > Accessibility.")
    writeJSON(OutputResult(ok: false, op: command, error: "permission_denied", ms: elapsed(), trace: traceId))
    exit(ExitCode.permissionDenied.rawValue)
}

// Pre-flight: find Messages.app (except for check which reports this)
func requireMessages() -> MessagesApp {
    guard let messages = MessagesApp.find() else {
        writeError("Messages.app is not running.")
        writeJSON(OutputResult(ok: false, op: command, error: "messages_not_running", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }
    return messages
}

func requireMenuBar(_ messages: MessagesApp) -> AXUIElement {
    guard let menuBar = messages.getMenuBar() else {
        writeError("Cannot access Messages.app menu bar.")
        writeJSON(OutputResult(ok: false, op: command, error: "no_menu_bar", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }
    return menuBar
}

func pressMenuItemByName(_ menuBar: AXUIElement, name: String, op: String) {
    guard let identifier = AXHelper.menuItemIds[name] else {
        writeError("Unknown menu item name: \(name)")
        writeJSON(OutputResult(ok: false, op: op, error: "unknown_item", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }
    guard let item = AXHelper.findMenuItem(menuBar, identifier: identifier) else {
        writeError("Menu item not found: \(identifier)")
        writeJSON(OutputResult(ok: false, op: op, error: "menu_item_not_found", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }
    guard item.enabled else {
        writeError("Menu item disabled: \(identifier)")
        writeJSON(OutputResult(ok: false, op: op, error: "menu_item_disabled", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }
    let result = AXHelper.pressMenuItem(item.element)
    guard result == .success else {
        writeError("AXPerformAction failed: \(result.rawValue)")
        writeJSON(OutputResult(ok: false, op: op, error: "ax_press_failed_\(result.rawValue)", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }
}

// Locate the newest message bubble (AXGroup id='Sticker') in Messages.app.
// Prefer the focused window; fall back to iterating all windows if focus is
// not resolvable. Multi-window setups (detached chat windows) can otherwise
// act on the wrong conversation. Shared by `tapback` and `tapback-remove`.
// Traversal primitives live in AXHelper (see #49) so this stays a thin
// composition rather than re-deriving the tree walk per command.
func findLastMessage(in messages: MessagesApp) -> AXUIElement? {
    let appRef = messages.element
    var target: AXUIElement?
    if let focusedAny = AXHelper.attribute(appRef, kAXFocusedWindowAttribute) {
        // AX is permitted to return any CF type here. A non-element would crash
        // the process on force-cast, so compare CFTypeIDs explicitly and fall
        // through to the windows fallback if the type is wrong.
        if CFGetTypeID(focusedAny as CFTypeRef) == AXUIElementGetTypeID() {
            // skipRoot: the focused window itself is an AXWindow, never an
            // AXGroup id='Sticker'. Saves one predicate + two attribute fetches.
            target = AXHelper.findLastStickerGroup(in: focusedAny as! AXUIElement, skipRoot: true)
        } else {
            writeError("kAXFocusedWindowAttribute returned non-AXUIElement type; falling back to window iteration")
        }
    }
    if target == nil {
        let windows = AXHelper.attribute(appRef, kAXWindowsAttribute) as? [AXUIElement] ?? []
        // Stop at the first window that yields a match. Continuing would
        // overwrite `target` with a newer message from a different window,
        // losing the focused-window bias we intend to approximate here.
        for w in windows {
            // skipRoot: each element here is an AXWindow from kAXWindowsAttribute;
            // it cannot match the AXGroup id='Sticker' predicate.
            if let m = AXHelper.findLastStickerGroup(in: w, skipRoot: true) {
                target = m
                break
            }
        }
    }
    return target
}

switch command {
case "tapback":
    guard args.count >= 3 else {
        writeError("Usage: ax-helper tapback <type> [--trace-id <id>]")
        writeError("Types: heart, thumbsup, thumbsdown, haha, emphasis, question")
        exit(ExitCode.invalidArguments.rawValue)
    }
    let tapbackType = args[2]
    // On macOS Tahoe, each message (AXGroup id='Sticker') exposes named AX
    // actions for every reaction. Performing the action applies the tapback
    // directly — no picker UI, no menu bar, no keyboard simulation.
    guard let actionName = tapbackActionNames[tapbackType] else {
        writeError("Invalid tapback type: \(tapbackType). Valid: \(Array(tapbackActionNames.keys).sorted().joined(separator: ", "))")
        writeJSON(OutputResult(ok: false, op: "tapback", error: "invalid_tapback_type", ms: elapsed(), trace: traceId))
        exit(ExitCode.invalidArguments.rawValue)
    }
    let messages = requireMessages()

    // Find the newest message bubble (focused window first, then any window).
    // See findLastMessage(in:) — shared with the tapback-remove command.
    guard let message = findLastMessage(in: messages) else {
        writeError("Could not find a message (AXGroup id='Sticker') in Messages.app window")
        writeJSON(OutputResult(ok: false, op: "tapback", error: "no_message_found", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }

    // Verify the action is exposed on the target message
    var actionsRef: CFArray?
    let actionsErr = AXUIElementCopyActionNames(message, &actionsRef)
    guard actionsErr == .success else {
        writeError("AXUIElementCopyActionNames failed: \(actionsErr.rawValue)")
        writeJSON(OutputResult(ok: false, op: "tapback", error: "ax_copy_actions_failed_\(actionsErr.rawValue)", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }
    let availableActions = (actionsRef as? [String]) ?? []
    guard availableActions.contains(actionName) else {
        writeError("Message does not expose action '\(actionName)'. Available: \(availableActions)")
        writeJSON(OutputResult(ok: false, op: "tapback", error: "action_not_available", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }

    let result = AXUIElementPerformAction(message, actionName as CFString)
    guard result == .success else {
        writeError("AXPerformAction('\(actionName)') on message failed: \(result.rawValue)")
        writeJSON(OutputResult(ok: false, op: "tapback", error: "ax_perform_failed_\(result.rawValue)", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }

    writeJSON(OutputResult(ok: true, op: "tapback", type: tapbackType, ms: elapsed(), trace: traceId))

case "tapback-remove":
    guard args.count >= 3 else {
        writeError("Usage: ax-helper tapback-remove <type> [--trace-id <id>]")
        writeError("Types: heart, thumbsup, thumbsdown, haha, emphasis, question")
        exit(ExitCode.invalidArguments.rawValue)
    }
    let tapbackType = args[2]
    // Validated against the same vocabulary as the positive `tapback` command.
    // On Tahoe a message carries a single user reaction, so the removal path is
    // effectively type-agnostic at the AX layer; the <type> is required for API
    // symmetry with `tapback <type>` and to record intent in the JSON result.
    guard tapbackActionNames[tapbackType] != nil else {
        writeError("Invalid tapback type: \(tapbackType). Valid: \(Array(tapbackActionNames.keys).sorted().joined(separator: ", "))")
        writeJSON(OutputResult(ok: false, op: "tapback-remove", error: "invalid_tapback_type", ms: elapsed(), trace: traceId))
        exit(ExitCode.invalidArguments.rawValue)
    }
    let messages = requireMessages()
    guard let message = findLastMessage(in: messages) else {
        writeError("Could not find a message (AXGroup id='Sticker') in Messages.app window")
        writeJSON(OutputResult(ok: false, op: "tapback-remove", error: "no_message_found", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }

    // Unlike the positive path (named add-reaction actions exposed directly on
    // the bubble), Tahoe only offers removal via the message context menu.
    // Long-press equivalent: fire AXShowMenu on the bubble to present it.
    let showErr = AXUIElementPerformAction(message, kAXShowMenuAction as CFString)
    guard showErr == .success else {
        writeError("AXShowMenu on message failed: \(showErr.rawValue)")
        writeJSON(OutputResult(ok: false, op: "tapback-remove", error: "ax_show_menu_failed_\(showErr.rawValue)", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }

    // The menu is presented asynchronously; give the AX tree a brief moment to
    // populate the menu subtree before searching it. (UI-bound: only meaningful
    // against a live Messages UI.)
    usleep(150_000)

    guard let removeItem = AXHelper.findRemoveMenuItem(in: messages.element) else {
        // No "Remove" item present → the message has no tapback to remove.
        // Structured, idempotent outcome (mirrors the ax_copy_actions error
        // shape) so callers can distinguish "nothing to do" from a hard failure.
        writeError("No 'Remove' menu item found — message has no tapback of type '\(tapbackType)' to remove")
        writeJSON(OutputResult(ok: false, op: "tapback-remove", type: tapbackType, error: "tapback_not_present", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }

    let removeResult = AXHelper.pressMenuItem(removeItem)
    guard removeResult == .success else {
        writeError("AXPress on 'Remove' menu item failed: \(removeResult.rawValue)")
        writeJSON(OutputResult(ok: false, op: "tapback-remove", type: tapbackType, error: "ax_press_failed_\(removeResult.rawValue)", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }

    writeJSON(OutputResult(ok: true, op: "tapback-remove", type: tapbackType, ms: elapsed(), trace: traceId))

case "mark-read":
    let messages = requireMessages()
    let menuBar = requireMenuBar(messages)
    pressMenuItemByName(menuBar, name: "mark-read", op: "mark-read")
    writeJSON(OutputResult(ok: true, op: "mark-read", ms: elapsed(), trace: traceId))

case "navigate":
    guard args.count >= 3 else {
        writeError("Usage: ax-helper navigate <next|prev> [--trace-id <id>]")
        exit(ExitCode.invalidArguments.rawValue)
    }
    let direction = args[2]
    guard direction == "next" || direction == "prev" else {
        writeError("Invalid direction: \(direction). Valid: next, prev")
        exit(ExitCode.invalidArguments.rawValue)
    }
    let messages = requireMessages()
    let menuBar = requireMenuBar(messages)
    let itemName = direction == "next" ? "navigate-next" : "navigate-prev"
    pressMenuItemByName(menuBar, name: itemName, op: "navigate")
    writeJSON(OutputResult(ok: true, op: "navigate", direction: direction, ms: elapsed(), trace: traceId))

case "check":
    let hasPermission = MessagesApp.checkAccessibility()
    let messagesRunning = MessagesApp.find() != nil

    if !hasPermission {
        writeJSON(OutputResult(ok: false, op: "check", error: "permission_denied", ms: elapsed(), trace: traceId))
        exit(ExitCode.permissionDenied.rawValue)
    }
    if !messagesRunning {
        writeJSON(OutputResult(ok: false, op: "check", error: "messages_not_running", ms: elapsed(), trace: traceId))
        exit(ExitCode.operationFailed.rawValue)
    }

    let messages = requireMessages()
    let menuBar = requireMenuBar(messages)
    let items = AXHelper.discoverMenuItems(menuBar)
    writeJSON(OutputResult(ok: true, op: "check", ms: elapsed(), trace: traceId, menuItems: items))

default:
    writeError("Unknown command: \(command)")
    writeError("Commands: tapback, tapback-remove, mark-read, navigate, check")
    exit(ExitCode.invalidArguments.rawValue)
}

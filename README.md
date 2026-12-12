# Permissions

A lightweight macOS Swift package that guides users through granting System Settings **Privacy & Security** permissions by floating a draggable app bar directly over System Settings.

Instead of asking users to hunt through Finder and click `+`, `Permissions` opens the target System Settings pane, floats a translucent drag bar directly below the apps list with an upward animated pointer, tracks System Settings as it moves, hides cleanly the moment the app is dropped so macOS's *Quit & Reopen* prompt stays unobstructed, and auto-detects when access is granted.

## Requirements

- macOS 14.0+
- Swift 5.10+

## Installation

Add `Permissions` to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/kbdevs/permissions.git", from: "0.1.2")
]
```

And add `"Permissions"` to your target dependencies.

## Usage

### One-line floating drag bar

```swift
import Permissions

PermissionAssistant.shared.present(
    .fullDiskAccess,
    check: { hasFullDiskAccess() },
    onGranted: {
        // Permission granted — host app is brought back to front automatically.
    }
)
```

For `.accessibility` and `.screenRecording`, `check` is optional and uses macOS's built-in checks (`AXIsProcessTrusted()` / `CGPreflightScreenCaptureAccess()`):

```swift
PermissionAssistant.shared.present(.accessibility) {
    // Ready to use Accessibility APIs.
}
```

### Supported panes

- `.fullDiskAccess` (`Privacy_AllFiles`)
- `.accessibility` (`Privacy_Accessibility`)
- `.screenRecording` (`Privacy_ScreenCapture`)
- `.inputMonitoring` (`Privacy_ListenEvent`)
- `.appManagement` (`Privacy_AppBundles`)
- `.developerTools` (`Privacy_DevTools`)
- `.automation` (`Privacy_Automation`)
- `.custom(anchor:title:)`

### Optional SwiftUI onboarding row

```swift
PermissionPromptRow(
    pane: .fullDiskAccess,
    subtitle: "Required to read your local library",
    isGranted: isGranted,
    check: { hasFullDiskAccess() },
    onGranted: { isGranted = true }
)
```

Clicking **Allow** transitions the row to a dashed **COMPLETE IN SYSTEM SETTINGS** placeholder while the floating drag bar guides the user over System Settings, then flips to **Done ✓** once granted.

## License

MIT

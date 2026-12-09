//
//  PlatformApp.swift
//  RaterKit
//
//  The few things the package asks of the running app — when it comes back
//  to the foreground, and opening a link — in one place for both platforms.
//

import Foundation

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

@MainActor
enum PlatformApp {
    /// Posted when the app becomes active again.
    static var didBecomeActiveNotification: Notification.Name {
        #if canImport(UIKit)
        UIApplication.didBecomeActiveNotification
        #else
        NSApplication.didBecomeActiveNotification
        #endif
    }

    static func open(_ url: URL) {
        #if canImport(UIKit)
        UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
    }
}

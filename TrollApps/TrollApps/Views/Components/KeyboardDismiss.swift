//
//  KeyboardDismiss.swift
//  TrollApps
//
//  Reliable keyboard dismissal for a root-helper / platform-application process
//  where the system keyboard's built-in collapse accessory can be unresponsive.
//

import UIKit

enum KeyboardDismiss {
    /// Resigns the current first responder from any view hierarchy.
    static func hide() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }
}

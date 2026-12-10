import Foundation

/// Compiled into both the iPhone app and the widget.
/// Leave `useAppGroup` true on the first run. If signing fails because a free
/// Personal Team cannot use App Groups, set `useAppGroup` to false and fill in
/// the Mac URL and pairing token, then build again. The widget then fetches
/// the Mac itself instead of reading a shared cache.
enum FallbackConfig {
    static let useAppGroup = true
    static let appGroupID = "group.com.aiusage.meter"
    static let macBaseURL = ""
    static let pairingToken = ""
}

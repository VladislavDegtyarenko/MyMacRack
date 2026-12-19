import Foundation

let info = try PropertyListSerialization.propertyList(
    from: Data(contentsOf: URL(fileURLWithPath: "Info.plist")), format: nil
) as! [String: Any]
for key in ["SUEnableAutomaticChecks", "SUAllowsAutomaticUpdates", "SUSendProfileInfo"] {
    precondition(info[key] as? Bool == false, key)
}
for key in ["SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed", "SURequireFeedBundleIdentifier"] {
    precondition(info[key] as? Bool == true, key)
}
precondition(info["SUScheduledCheckInterval"] as? Int == 86400)
print("PASS opt-in daily checks, manual installation and signed updates")

import CryptoKit
import Foundation

// Verify both artifacts with the public key embedded in the packaged app.
/** Stop the release before publication if the inputs or signatures are invalid. */
func fail(_ message: String) -> Never {
    print(message)
    exit(1)
}

let paths = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
guard paths.count == 3, let info = try PropertyListSerialization.propertyList(
    from: Data(contentsOf: paths[0]), format: nil
) as? [String: Any], let encoded = info["SUPublicEDKey"] as? String,
      let rawKey = Data(base64Encoded: encoded) else {
    fail("Missing app public key")
}
let key = try Curve25519.Signing.PublicKey(rawRepresentation: rawKey)
let feed = try Data(contentsOf: paths[1])
let archive = try Data(contentsOf: paths[2])
let marker = Data("<!-- sparkle-signatures:".utf8)
guard let trailer = feed.range(of: marker, options: .backwards) else {
    fail("Missing Sparkle feed signature")
}

let lines = String(decoding: feed[trailer.upperBound...], as: UTF8.self).split(separator: "\n")
let signed = feed.prefix(trailer.lowerBound)
guard let signature = lines.first?.split(separator: " ").last,
      let bytes = Data(base64Encoded: String(signature)),
      lines.contains("length: \(signed.count)"),
      key.isValidSignature(bytes, for: signed) else {
    fail("Invalid feed signature")
}

let xml = try XMLDocument(data: signed)
let enclosures = try xml.nodes(forXPath: "/rss/channel/item/enclosure")
guard enclosures.count == 1, let enclosure = enclosures.first as? XMLElement,
      let value = enclosure.attribute(forName: "sparkle:edSignature")?.stringValue,
      let archiveSignature = Data(base64Encoded: value),
      key.isValidSignature(archiveSignature, for: archive) else {
    fail("Invalid archive signature")
}
print("Verified signed feed and archive with the app public key")

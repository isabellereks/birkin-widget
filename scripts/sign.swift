// Signs a release zip with the offline Ed25519 key the updater trusts.
//   swift scripts/sign.swift <key file> <zip>      → writes <zip>.sig
//   swift scripts/sign.swift --new <key file>      → makes a key, prints the public half
import CryptoKit
import Foundation

let args = CommandLine.arguments.dropFirst()
if args.first == "--new", let path = args.dropFirst().first {
    let key = Curve25519.Signing.PrivateKey()
    FileManager.default.createFile(atPath: path, contents: Data(key.rawRepresentation.base64EncodedString().utf8),
                                   attributes: [.posixPermissions: 0o600])
    print(key.publicKey.rawRepresentation.base64EncodedString())
} else if args.count == 2, let keyPath = args.first, let zipPath = args.last {
    let raw = try String(contentsOfFile: keyPath, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64Encoded: raw)!)
    let signature = try key.signature(for: Data(contentsOf: URL(fileURLWithPath: zipPath)))
    try signature.base64EncodedString().write(toFile: zipPath + ".sig", atomically: true, encoding: .utf8)
    print("signed \(zipPath)")
} else {
    print("usage: sign.swift <key> <zip> | --new <key>")
    exit(1)
}

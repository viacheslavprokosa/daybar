import Foundation
import CryptoKit

public struct ReleaseVersion: Comparable, Sendable {
    private let parts: [Int]
    public init?(_ text: String) {
        let version = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let components = version.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count == 3 else { return nil }
        let numbers = components.compactMap { part -> Int? in
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part), value >= 0 else { return nil }
            return value
        }
        guard numbers.count == 3, numbers.map(String.init).joined(separator: ".") == version else { return nil }
        parts = numbers
    }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
}

public struct DaybarUpdate: Equatable, Sendable {
    public let version: String
    public let downloadURL: URL
    public let sha256: String
    public let byteCount: Int
    public let isPreview: Bool
}

public enum UpdateCatalog {
    public static let releasesURL = URL(string: "https://api.github.com/repos/viacheslavprokosa/daybar/releases?per_page=30")!
    private static let assetName = "Daybar-macos-arm64.dmg"
    public static let maximumBytes = 50 * 1024 * 1024
    private struct Asset: Decodable {
        let name: String
        let size: Int
        let digest: String?
        let browser_download_url: URL
    }
    private struct Release: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }
    public static func latest(in data: Data, current: String) throws -> DaybarUpdate? {
        guard let installed = ReleaseVersion(current), let minimum = ReleaseVersion("0.2.0") else { throw DaybarError("Невідома поточна версія.") }
        let releases = try JSONDecoder().decode([Release].self, from: data)
        let candidates = releases.compactMap { release -> (ReleaseVersion, DaybarUpdate)? in
            guard !release.draft, release.tag_name.hasPrefix("v"), let version = ReleaseVersion(release.tag_name),
                  version >= minimum, version > installed else { return nil }
            let name = String(release.tag_name.dropFirst())
            let expected = "https://github.com/viacheslavprokosa/daybar/releases/download/\(release.tag_name)/\(assetName)"
            guard let asset = release.assets.first(where: { $0.name == assetName }),
                  asset.browser_download_url.absoluteString == expected, asset.size > 0, asset.size <= maximumBytes,
                  let digest = asset.digest, digest.hasPrefix("sha256:") else { return nil }
            let hash = String(digest.dropFirst(7)).lowercased()
            guard hash.count == 64, hash.allSatisfy({ "0123456789abcdef".contains($0) }) else { return nil }
            return (version, DaybarUpdate(version:name, downloadURL:asset.browser_download_url, sha256:hash, byteCount:asset.size, isPreview:release.prerelease))
        }
        return candidates.max { $0.0 < $1.0 }?.1
    }
    public static func verify(_ data: Data, update: DaybarUpdate) -> Bool {
        guard data.count == update.byteCount else { return false }
        let digest = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        return digest == update.sha256
    }
    public static func isARM64Executable(_ header: Data) -> Bool {
        header.count >= 8 && Array(header.prefix(8)) == [0xcf,0xfa,0xed,0xfe, 0x0c,0x00,0x00,0x01]
    }
}

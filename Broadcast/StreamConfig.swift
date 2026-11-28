import Foundation

enum StreamConfig {
    static let port: UInt16 = 8080
    /// Ausgabe im TV-Format 16:9. Bei Abstürzen der Extension (Speicherlimit 50 MB)
    /// auf 1280 x 720 reduzieren.
    static let width = 1920
    static let height = 1080
    static let fps = 30
    static let bitrate = 6_000_000
    static let segmentSeconds = 1.0
    static let playlistLength = 6
}

import Foundation
import CoreMedia

enum StreamConfig {
    /// Bonjour-Dienst, unter dem sich die Fernseher-App im WLAN meldet.
    static let serviceType = "_tvspiegeln._tcp"
    /// Ausgabe im TV-Format 16:9. Bei Abstürzen der Extension (Speicherlimit 50 MB)
    /// auf 1280 x 720 reduzieren.
    static let width = 1920
    static let height = 1080
    static let fps = 60
    static let bitrate = 10_000_000
    /// Abstand der Schlüsselbilder (Sekunden). Kleiner = schnellere Erholung nach WLAN-Aussetzern.
    static let keyframeSeconds = 2.0
    /// Ab so vielen noch nicht gesendeten Bytes werden Bilder verworfen (WLAN überlastet).
    static let maxBytesInFlight = 2_000_000
    /// Nach so vielen Sekunden ohne Fernseher wird die Übertragung mit Hinweis beendet.
    static let connectTimeout = 20.0
}

/// Datenformat zwischen iPhone und Fernseher (alle Zahlen Big-Endian):
///   [Typ: 1 Byte][Flags: 1 Byte][Länge: 4 Byte][Zeitstempel µs: 8 Byte][Nutzdaten]
/// Typ 1 = Video-Konfiguration: [Breite: 2][Höhe: 2][SPS + PPS im Annex-B-Format]
/// Typ 2 = Videobild (H.264, Annex-B), Flag 1 = Schlüsselbild
/// Typ 3 = Audio: [Abtastrate: 4][Kanäle: 1][PCM 16 Bit, Little-Endian, verschränkt]
enum Packet {
    static let videoConfig: UInt8 = 1
    static let videoFrame: UInt8 = 2
    static let audio: UInt8 = 3

    static func make(type: UInt8, flags: UInt8 = 0, timestampUs: Int64, payload: Data) -> Data {
        var data = Data(capacity: 14 + payload.count)
        data.append(type)
        data.append(flags)
        data.appendBigEndian(UInt32(payload.count))
        data.appendBigEndian(timestampUs)
        data.append(payload)
        return data
    }
}

extension Data {
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        var big = value.bigEndian
        Swift.withUnsafeBytes(of: &big) { append(contentsOf: $0) }
    }
}

extension CMTime {
    var microseconds: Int64 {
        guard isValid, timescale != 0 else { return 0 }
        return Int64(CMTimeGetSeconds(self) * 1_000_000)
    }
}

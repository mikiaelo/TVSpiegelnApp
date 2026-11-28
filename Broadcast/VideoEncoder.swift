import Foundation
import VideoToolbox

/// Hardware-H.264-Encoder mit möglichst geringer Verzögerung.
/// Liefert fertige Pakete (bei Schlüsselbildern inkl. Konfiguration) im Annex-B-Format.
final class VideoEncoder {
    /// (Paketdaten, istSchlüsselbild)
    var onEncoded: ((Data, Bool) -> Void)?

    private var session: VTCompressionSession?
    private let width: Int
    private let height: Int
    private let lock = NSLock()
    private var forceKeyframe = true
    private var framesInFlight = 0

    init(width: Int, height: Int, bitrate: Int, fps: Int) {
        self.width = width
        self.height = height

        var created: VTCompressionSession?
        let lowLatency = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary
        var status = VTCompressionSessionCreate(allocator: kCFAllocatorDefault,
                                                width: Int32(width), height: Int32(height),
                                                codecType: kCMVideoCodecType_H264,
                                                encoderSpecification: lowLatency,
                                                imageBufferAttributes: nil,
                                                compressedDataAllocator: nil,
                                                outputCallback: nil, refcon: nil,
                                                compressionSessionOut: &created)
        if status != noErr {
            status = VTCompressionSessionCreate(allocator: kCFAllocatorDefault,
                                                width: Int32(width), height: Int32(height),
                                                codecType: kCMVideoCodecType_H264,
                                                encoderSpecification: nil,
                                                imageBufferAttributes: nil,
                                                compressedDataAllocator: nil,
                                                outputCallback: nil, refcon: nil,
                                                compressionSessionOut: &created)
        }
        guard status == noErr, let session = created else { return }

        func set(_ key: CFString, _ value: CFTypeRef) {
            VTSessionSetProperty(session, key: key, value: value)
        }
        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        set(kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: bitrate))
        set(kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: fps))
        set(kVTCompressionPropertyKey_MaxKeyFrameInterval, NSNumber(value: Int(Double(fps) * StreamConfig.keyframeSeconds)))
        set(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, NSNumber(value: StreamConfig.keyframeSeconds))
        VTCompressionSessionPrepareToEncodeFrames(session)
        self.session = session
    }

    func requestKeyframe() {
        lock.lock(); forceKeyframe = true; lock.unlock()
    }

    func encode(_ pixelBuffer: CVPixelBuffer, time: CMTime) {
        guard let session else { return }

        lock.lock()
        if framesInFlight >= 3 { lock.unlock(); return }   // Encoder hinterher -> Bild auslassen
        framesInFlight += 1
        let key = forceKeyframe
        forceKeyframe = false
        lock.unlock()

        let properties: CFDictionary? = key
            ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
            : nil

        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: pixelBuffer,
                                                     presentationTimeStamp: time, duration: .invalid,
                                                     frameProperties: properties, infoFlagsOut: nil) { [weak self] status, _, sampleBuffer in
            self?.handleOutput(status: status, sampleBuffer: sampleBuffer)
        }
        if status != noErr {
            lock.lock()
            framesInFlight -= 1
            if key { forceKeyframe = true }
            lock.unlock()
        }
    }

    func invalidate() {
        guard let session else { return }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        VTCompressionSessionInvalidate(session)
        self.session = nil
    }

    // MARK: - Ausgabe verarbeiten

    private func handleOutput(status: OSStatus, sampleBuffer: CMSampleBuffer?) {
        lock.lock(); framesInFlight -= 1; lock.unlock()

        guard status == noErr, let sampleBuffer, CMSampleBufferDataIsReady(sampleBuffer),
              let block = CMSampleBufferGetDataBuffer(sampleBuffer),
              let format = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }

        let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]]
        let notSync = (attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false
        let isKeyframe = !notSync
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).microseconds
        let startCode: [UInt8] = [0, 0, 0, 1]

        // Parameter-Sets (SPS/PPS) und Längenfeld-Größe auslesen
        var parameterSetCount = 0
        var nalLengthSize: Int32 = 4
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0,
                                                           parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                                                           parameterSetCountOut: &parameterSetCount,
                                                           nalUnitHeaderLengthOut: &nalLengthSize)
        var output = Data()

        if isKeyframe {
            var config = Data()
            config.appendBigEndian(UInt16(width))
            config.appendBigEndian(UInt16(height))
            for index in 0..<parameterSetCount {
                var pointer: UnsafePointer<UInt8>?
                var size = 0
                let st = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: index,
                                                                            parameterSetPointerOut: &pointer,
                                                                            parameterSetSizeOut: &size,
                                                                            parameterSetCountOut: nil,
                                                                            nalUnitHeaderLengthOut: nil)
                if st == noErr, let pointer {
                    config.append(contentsOf: startCode)
                    config.append(pointer, count: size)
                }
            }
            output.append(Packet.make(type: Packet.videoConfig, timestampUs: timestamp, payload: config))
        }

        // AVCC (Längenpräfix) -> Annex-B (Startcodes)
        let length = CMBlockBufferGetDataLength(block)
        guard length > 0 else { return }
        var raw = Data(count: length)
        let copyStatus = raw.withUnsafeMutableBytes { buffer -> OSStatus in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: buffer.baseAddress!)
        }
        guard copyStatus == kCMBlockBufferNoErr else { return }

        let headerSize = Int(nalLengthSize)
        var frame = Data(capacity: length + 32)
        raw.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            var offset = 0
            while offset + headerSize <= length {
                var nalLength = 0
                for i in 0..<headerSize { nalLength = (nalLength << 8) | Int(base[offset + i]) }
                offset += headerSize
                guard nalLength > 0, offset + nalLength <= length else { break }
                frame.append(contentsOf: startCode)
                frame.append(base + offset, count: nalLength)
                offset += nalLength
            }
        }

        output.append(Packet.make(type: Packet.videoFrame, flags: isKeyframe ? 1 : 0,
                                  timestampUs: timestamp, payload: frame))
        onEncoded?(output, isKeyframe)
    }
}

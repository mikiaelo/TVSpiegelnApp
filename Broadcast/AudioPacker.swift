import Foundation
import CoreMedia
import AudioToolbox

/// Wandelt den App-Ton von ReplayKit (egal ob Float/Int, Big/Little-Endian, verschränkt oder nicht)
/// in 16-Bit-PCM (Little-Endian, verschränkt, max. 2 Kanäle) und verpackt ihn für den Fernseher.
enum AudioPacker {
    static func packet(from sampleBuffer: CMSampleBuffer) -> Data? {
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPointer = CMAudioFormatDescriptionGetStreamBasicDescription(format) else { return nil }
        let asbd = asbdPointer.pointee
        guard asbd.mFormatID == kAudioFormatLinearPCM else { return nil }

        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        let inChannels = Int(asbd.mChannelsPerFrame)
        guard frames > 0, inChannels > 0 else { return nil }
        let outChannels = min(inChannels, 2)

        let flags = asbd.mFormatFlags
        let isFloat = flags & kAudioFormatFlagIsFloat != 0
        let isBigEndian = flags & kAudioFormatFlagIsBigEndian != 0
        let isNonInterleaved = flags & kAudioFormatFlagIsNonInterleaved != 0
        let bits = Int(asbd.mBitsPerChannel)
        guard (isFloat && bits == 32) || (!isFloat && (bits == 16 || bits == 32)) else { return nil }
        let bytesPerSample = bits / 8

        // AudioBufferList holen
        var listSize = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: &listSize, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
        guard listSize > 0 else { return nil }
        let rawList = UnsafeMutableRawPointer.allocate(byteCount: listSize,
                                                       alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawList.deallocate() }
        let list = rawList.bindMemory(to: AudioBufferList.self, capacity: 1)
        var blockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: list, bufferListSize: listSize,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &blockBuffer)
        guard status == noErr else { return nil }
        let buffers = UnsafeMutableAudioBufferListPointer(list)

        func sample(_ buffer: AudioBuffer, _ index: Int) -> Int16 {
            guard let base = buffer.mData, (index + 1) * bytesPerSample <= Int(buffer.mDataByteSize) else { return 0 }
            let offset = index * bytesPerSample
            if isFloat {
                var bitsValue = base.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                if isBigEndian { bitsValue = bitsValue.byteSwapped }
                let f = Float(bitPattern: bitsValue)
                guard f.isFinite else { return 0 }
                return Int16(max(-1, min(1, f)) * 32767)
            } else if bits == 16 {
                var v = base.loadUnaligned(fromByteOffset: offset, as: UInt16.self)
                if isBigEndian { v = v.byteSwapped }
                return Int16(bitPattern: v)
            } else {
                var v = base.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                if isBigEndian { v = v.byteSwapped }
                return Int16(truncatingIfNeeded: Int32(bitPattern: v) >> 16)
            }
        }

        var pcm = [Int16](repeating: 0, count: frames * outChannels)
        for frame in 0..<frames {
            for channel in 0..<outChannels {
                let value: Int16
                if isNonInterleaved {
                    value = channel < buffers.count ? sample(buffers[channel], frame) : 0
                } else {
                    value = buffers.count > 0 ? sample(buffers[0], frame * inChannels + channel) : 0
                }
                pcm[frame * outChannels + channel] = Int16(littleEndian: value)
            }
        }

        var payload = Data(capacity: 5 + pcm.count * 2)
        payload.appendBigEndian(UInt32(asbd.mSampleRate))
        payload.append(UInt8(outChannels))
        pcm.withUnsafeBytes { payload.append(contentsOf: $0) }

        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).microseconds
        return Packet.make(type: Packet.audio, timestampUs: timestamp, payload: payload)
    }
}

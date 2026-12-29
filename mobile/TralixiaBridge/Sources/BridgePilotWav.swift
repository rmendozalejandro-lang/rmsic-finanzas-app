import Foundation

/// A bounded in-memory mono PCM recording. No temporary files or audio persistence.
enum BridgePilotWav {
    static func encode(samples: [Int16], sampleRate: Int) -> Data? {
        guard (8000...48000).contains(sampleRate), !samples.isEmpty,
              samples.count <= sampleRate * 20 else { return nil }
        let size = UInt32(samples.count * 2)
        var data = Data()
        func tag(_ s: String) { data.append(Data(s.utf8)) }
        func u16(_ n: UInt16) {
            data.append(UInt8(truncatingIfNeeded: n))
            data.append(UInt8(truncatingIfNeeded: n >> 8))
        }
        func u32(_ n: UInt32) {
            u16(UInt16(truncatingIfNeeded: n))
            u16(UInt16(truncatingIfNeeded: n >> 16))
        }
        tag("RIFF"); u32(36 + size); tag("WAVE"); tag("fmt "); u32(16)
        u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2))
        u16(2); u16(16); tag("data"); u32(size)
        let little = samples.map { $0.littleEndian }
        little.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}

import CZlib
import Foundation

final class Gzip {
    private var stream = z_stream()
    private let isOpen: Bool
    private var scratch: [Bytef]

    init(level: Int32 = Z_BEST_SPEED, bufferSize: Int = 16 * 1024) {
        scratch = [Bytef](repeating: 0, count: bufferSize)
        // Outside the repo: zlib takes 15 bits of window plus 16 to wrap its output as gzip rather than zlib.
        isOpen = deflateInit2_(&stream, level, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY, zlibVersion(), Int32(MemoryLayout<z_stream>.size)) == Z_OK
    }

    deinit {
        if isOpen { deflateEnd(&stream) }
    }

    static func whole(_ data: Data) -> Data {
        Gzip(level: Z_DEFAULT_COMPRESSION, bufferSize: min(max(data.count / 2, 4096), 64 * 1024)).deflated(data, Z_FINISH)
    }

    func flushed(_ data: Data) -> Data {
        deflated(data, Z_FULL_FLUSH)
    }

    func packed(_ parts: [Data]) -> Data {
        guard isOpen, !parts.isEmpty else { return Data() }
        let inputBytes = parts.reduce(0) { $0 + $1.count }
        var output = Data()
        output.reserveCapacity(inputBytes / 2 + parts.count * 12 + 32)
        for part in parts {
            appendDeflated(part, Z_FULL_FLUSH, into: &output)
        }
        return output
    }

    func finished() -> Data {
        deflated(Data(), Z_FINISH)
    }

    private func deflated(_ data: Data, _ flush: Int32) -> Data {
        var output = Data()
        appendDeflated(data, flush, into: &output)
        return output
    }

    private func appendDeflated(_ data: Data, _ flush: Int32, into output: inout Data) {
        guard isOpen else { return }
        data.withUnsafeBytes { bytes in
            stream.next_in = bytes.baseAddress.map { UnsafeMutablePointer(mutating: $0.assumingMemoryBound(to: Bytef.self)) }
            stream.avail_in = uInt(bytes.count)
            repeat {
                scratch.withUnsafeMutableBufferPointer { room in
                    stream.next_out = room.baseAddress
                    stream.avail_out = uInt(room.count)
                    _ = deflate(&stream, flush)
                    let produced = room.count - Int(stream.avail_out)
                    if produced > 0 {
                        output.append(room.baseAddress!, count: produced)
                    }
                }
            } while stream.avail_out == 0
        }
    }
}

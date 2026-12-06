import CZlib
import Foundation
import ShadesCore

enum PhoneCat {
    enum Pose: String, CaseIterable {
        case sit
        case alert
        case work
        case sleep

        init(_ state: KittenStatus.State) {
            switch state {
            case .working: self = .work
            case .needsYou: self = .alert
            case .idle: self = .sleep
            case .notSetUp: self = .sit
            }
        }

        var art: CatPose {
            switch self {
            case .sit: return CatPose(frame: .sit)
            case .alert: return CatPose(frame: .sit, glint: .attention(bright: true))
            case .work: return CatPose(frame: .run1, glint: .thinking(bright: true))
            case .sleep: return CatPose(frame: .sleep1, z: 0)
            }
        }
    }

    static let scale = 6
    private static let own = "shades"
    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let srgbChunk: [UInt8] = [0x00, 0x00, 0x00, 0x01, 0x73, 0x52, 0x47, 0x42, 0x00, 0xAE, 0xCE, 0x1C, 0xE9]
    private static let iendChunk: [UInt8] = [0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]

    static func key(_ pose: Pose, jacket: UInt32?) -> String {
        "\(pose.rawValue)/\(jacket.map { String(Opal.hex($0).dropFirst()) } ?? own)"
    }

    @MainActor
    static func png(at path: String) -> Data? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 5, parts[0].isEmpty, parts[1] == "cat", ["light", "dark"].contains(parts[2]),
              let pose = Pose(rawValue: String(parts[3])), parts[4].hasSuffix(".png")
        else { return nil }
        let name = parts[4].dropLast(4)
        let jacket: UInt32?
        if name == own {
            jacket = nil
        } else {
            guard name.count == 6, name.allSatisfy("0123456789abcdef".contains), let value = UInt32(name, radix: 16) else { return nil }
            jacket = value
        }
        let pixels = CatRenderer.pixels(for: pose.art, theme: parts[2] == "dark" ? .dark : .light, jacket: jacket)
        return encodePNG(pixels: pixels, grid: CatArt.grid, scale: scale)
    }

    private static func encodePNG(pixels: [UInt8], grid: Int, scale: Int) -> Data? {
        let side = grid * scale
        let stride = 1 + side * 4
        var raw = [UInt8](repeating: 0, count: side * stride)
        for gy in 0..<grid {
            let baseOffset = gy * scale * stride
            raw[baseOffset] = 0
            for gx in 0..<grid {
                let src = (gy * grid + gx) * 4
                let a = pixels[src + 3]
                if a == 0 { continue }
                let r: UInt8
                let g: UInt8
                let b: UInt8
                if a == 255 {
                    r = pixels[src]
                    g = pixels[src + 1]
                    b = pixels[src + 2]
                } else {
                    let alpha = Int(a)
                    let half = alpha / 2
                    r = UInt8(min(255, (Int(pixels[src]) * 255 + half) / alpha))
                    g = UInt8(min(255, (Int(pixels[src + 1]) * 255 + half) / alpha))
                    b = UInt8(min(255, (Int(pixels[src + 2]) * 255 + half) / alpha))
                }
                var dst = baseOffset + 1 + gx * scale * 4
                for _ in 0..<scale {
                    raw[dst] = r
                    raw[dst + 1] = g
                    raw[dst + 2] = b
                    raw[dst + 3] = a
                    dst += 4
                }
            }
            for repeatRow in 1..<scale {
                raw[(gy * scale + repeatRow) * stride] = 2
            }
        }

        var compressedLength = compressBound(uLong(raw.count))
        var compressed = [UInt8](repeating: 0, count: Int(compressedLength))
        let status = raw.withUnsafeBufferPointer { source in
            compressed.withUnsafeMutableBufferPointer { dest in
                compress2(dest.baseAddress, &compressedLength, source.baseAddress, uLong(source.count), Z_BEST_SPEED)
            }
        }
        guard status == Z_OK else { return nil }
        let idatCount = Int(compressedLength)

        var output = Data()
        output.reserveCapacity(8 + 25 + srgbChunk.count + 12 + idatCount + iendChunk.count)
        output.append(contentsOf: pngSignature)

        var ihdr: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0, 8, 6, 0, 0, 0]
        writeBigEndian(UInt32(side), to: &ihdr, at: 0)
        writeBigEndian(UInt32(side), to: &ihdr, at: 4)
        appendChunk(type: [0x49, 0x48, 0x44, 0x52], payload: ihdr, count: ihdr.count, to: &output)
        output.append(contentsOf: srgbChunk)
        appendChunk(type: [0x49, 0x44, 0x41, 0x54], payload: compressed, count: idatCount, to: &output)
        output.append(contentsOf: iendChunk)
        return output
    }

    private static func writeBigEndian(_ value: UInt32, to bytes: inout [UInt8], at offset: Int) {
        bytes[offset] = UInt8((value >> 24) & 0xFF)
        bytes[offset + 1] = UInt8((value >> 16) & 0xFF)
        bytes[offset + 2] = UInt8((value >> 8) & 0xFF)
        bytes[offset + 3] = UInt8(value & 0xFF)
    }

    private static func appendChunk(type: [UInt8], payload: [UInt8], count: Int, to output: inout Data) {
        var header = [UInt8](repeating: 0, count: 8)
        writeBigEndian(UInt32(count), to: &header, at: 0)
        header[4] = type[0]
        header[5] = type[1]
        header[6] = type[2]
        header[7] = type[3]
        output.append(contentsOf: header)
        if count > 0 {
            payload.withUnsafeBufferPointer { buffer in
                output.append(buffer.baseAddress!, count: count)
            }
        }
        var crc = crc32(0, nil, 0)
        crc = type.withUnsafeBufferPointer { crc32(crc, $0.baseAddress, uInt($0.count)) }
        if count > 0 {
            crc = payload.withUnsafeBufferPointer { crc32(crc, $0.baseAddress, uInt(count)) }
        }
        var tail = [UInt8](repeating: 0, count: 4)
        writeBigEndian(UInt32(crc & 0xFFFF_FFFF), to: &tail, at: 0)
        output.append(contentsOf: tail)
    }
}

import Foundation

/// One unit of git's pkt-line framing (https://git-scm.com/docs/protocol-common#_pkt_line_format).
enum PktLine: Equatable {
    case data(Data)
    /// 0000
    case flush
    /// 0001 (protocol v2 section delimiter)
    case delimiter
    /// 0002 (protocol v2 response end)
    case responseEnd

    static func encode(_ payload: Data) -> Data {
        var out = Data(String(format: "%04x", payload.count + 4).utf8)
        out.append(payload)
        return out
    }

    static func encode(_ line: String) -> Data {
        encode(Data(line.utf8))
    }

    static let flushPacket = Data("0000".utf8)
    static let delimiterPacket = Data("0001".utf8)

    /// Splits `data` into packets. Throws on malformed framing, and on an `ERR` line from the server.
    static func parse(_ data: Data) throws -> [PktLine] {
        var packets: [PktLine] = []
        var index = data.startIndex
        while index < data.endIndex {
            guard data.distance(from: index, to: data.endIndex) >= 4 else {
                throw GitError.protocolError("truncated pkt-line length")
            }
            let lengthBytes = data[index..<data.index(index, offsetBy: 4)]
            if lengthBytes.elementsEqual("ERR ".utf8) {
                let rest = String(decoding: data[index...], as: UTF8.self)
                throw GitError.remote(rest.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            guard let length = Int(String(decoding: lengthBytes, as: UTF8.self), radix: 16) else {
                throw GitError.protocolError("bad pkt-line length \(String(decoding: lengthBytes, as: UTF8.self))")
            }
            switch length {
            case 0: packets.append(.flush); index = data.index(index, offsetBy: 4)
            case 1: packets.append(.delimiter); index = data.index(index, offsetBy: 4)
            case 2: packets.append(.responseEnd); index = data.index(index, offsetBy: 4)
            case 3: throw GitError.protocolError("bad pkt-line length 3")
            default:
                guard data.distance(from: index, to: data.endIndex) >= length else {
                    throw GitError.protocolError("truncated pkt-line")
                }
                let payload = data[data.index(index, offsetBy: 4)..<data.index(index, offsetBy: length)]
                if payload.starts(with: "ERR ".utf8) {
                    throw GitError.remote(String(decoding: payload.dropFirst(4), as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines))
                }
                packets.append(.data(Data(payload)))
                index = data.index(index, offsetBy: length)
            }
        }
        return packets
    }

    /// The payload as text without the trailing newline, or nil for special packets.
    var text: String? {
        guard case let .data(payload) = self else { return nil }
        var string = String(decoding: payload, as: UTF8.self)
        if string.hasSuffix("\n") { string.removeLast() }
        return string
    }
}

/// Side-band demultiplexing (band 1 = data, 2 = progress, 3 = error).
struct SideBand {
    var data = Data()
    var progress: [String] = []

    init(_ packets: some Sequence<PktLine>) throws {
        for packet in packets {
            guard case let .data(payload) = packet, let band = payload.first else { continue }
            let body = payload.dropFirst()
            switch band {
            case 1: data.append(body)
            case 2:
                let message = String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
                if !message.isEmpty { progress.append(message) }
            case 3: throw GitError.remote(String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            default: throw GitError.protocolError("unknown side-band \(band)")
            }
        }
    }
}

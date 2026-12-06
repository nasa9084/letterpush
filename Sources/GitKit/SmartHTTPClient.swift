import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Object ID as 40 hex characters (SHA-1 repositories only).
typealias ObjectID = String

let zeroObjectID: ObjectID = String(repeating: "0", count: 40)

/// git's smart HTTP protocol over URLSession: fetch with protocol v2 (with a filter), push with receive-pack.
/// https://git-scm.com/docs/http-protocol, https://git-scm.com/docs/protocol-v2
struct SmartHTTPClient {
    /// Repository URL such as https://github.com/owner/repo (".git" optional)
    let remote: URL
    /// Personal access token, sent as HTTP Basic (user x-access-token)
    let token: String?
    var session: URLSession = .shared

    static let agent = "letterpush/0.1"

    struct FetchResult {
        /// Raw packfile bytes
        let pack: Data
        /// Bytes received on the wire (response body)
        let receivedBytes: Int
        let progress: [String]
    }

    struct PushResult {
        let unpackOK: Bool
        /// "ok <ref>" or "ng <ref> <reason>" lines
        let refStatus: [String]
        let progress: [String]
    }

    // MARK: Fetch (upload-pack, protocol v2)

    /// Capabilities advertised for protocol v2 (e.g. "fetch=shallow wait-for-done filter").
    func uploadPackCapabilities() async throws -> [String] {
        let data = try await get(service: "git-upload-pack", protocolV2: true)
        return try PktLine.parse(data).compactMap(\.text)
    }

    struct RefList {
        /// Branch refs and HEAD (name → object ID)
        var refs: [String: ObjectID]
        /// The branch HEAD points to ("main"), if the server says
        var defaultBranch: String?

        /// Branch names (without refs/heads/), sorted
        var branches: [String] {
            refs.keys.filter { $0.hasPrefix("refs/heads/") }.map { String($0.dropFirst("refs/heads/".count)) }.sorted()
        }
    }

    /// Refs under HEAD and refs/heads/, and where HEAD points.
    func listRefs() async throws -> RefList {
        var body = Data()
        body.append(PktLine.encode("command=ls-refs\n"))
        body.append(PktLine.encode("agent=\(Self.agent)\n"))
        body.append(PktLine.delimiterPacket)
        body.append(PktLine.encode("symrefs\n"))
        body.append(PktLine.encode("ref-prefix HEAD\n"))
        body.append(PktLine.encode("ref-prefix refs/heads/\n"))
        body.append(PktLine.flushPacket)
        let data = try await post(service: "git-upload-pack", body: body, protocolV2: true)
        var list = RefList(refs: [:], defaultBranch: nil)
        for line in try PktLine.parse(data).compactMap(\.text) {
            let parts = line.split(separator: " ")
            guard parts.count >= 2 else { continue }
            list.refs[String(parts[1])] = String(parts[0])
            if parts[1] == "HEAD", let target = parts.dropFirst(2).first(where: { $0.hasPrefix("symref-target:refs/heads/") }) {
                list.defaultBranch = String(target.dropFirst("symref-target:refs/heads/".count))
            }
        }
        return list
    }

    /// Fetches the objects reachable from `wants` that are not reachable from `haves`.
    /// `filter` is a partial-clone filter such as "blob:limit=100k" (the server must advertise "filter").
    func fetch(wants: [ObjectID], haves: [ObjectID], filter: String?) async throws -> FetchResult {
        var body = Data()
        body.append(PktLine.encode("command=fetch\n"))
        body.append(PktLine.encode("agent=\(Self.agent)\n"))
        body.append(PktLine.delimiterPacket)
        body.append(PktLine.encode("ofs-delta\n"))
        body.append(PktLine.encode("no-progress\n"))
        if let filter { body.append(PktLine.encode("filter \(filter)\n")) }
        for want in wants { body.append(PktLine.encode("want \(want)\n")) }
        for have in haves { body.append(PktLine.encode("have \(have)\n")) }
        // "done" ends negotiation in one round: the server sends the pack right away
        body.append(PktLine.encode("done\n"))
        body.append(PktLine.flushPacket)

        let data = try await post(service: "git-upload-pack", body: body, protocolV2: true)
        // Response sections: [acknowledgments] [shallow-info] [wanted-refs] [packfile-uris] packfile
        let sectionNames: Set<String> = ["acknowledgments", "shallow-info", "wanted-refs", "packfile-uris", "packfile"]
        var section: String?
        var packPackets: [PktLine] = []
        for packet in try PktLine.parse(data) {
            if section != "packfile", let text = packet.text, sectionNames.contains(text) {
                section = text
                continue
            }
            if section == "packfile" { packPackets.append(packet) }
        }
        guard section == "packfile" else {
            throw GitError.protocolError("no packfile section in fetch response")
        }
        let sideBand = try SideBand(packPackets)
        return FetchResult(pack: sideBand.data, receivedBytes: data.count, progress: sideBand.progress)
    }

    // MARK: Push (receive-pack)

    /// Refs as the receive-pack service sees them (name → object ID), and its capabilities.
    func receivePackRefs() async throws -> (refs: [String: ObjectID], capabilities: [String]) {
        let data = try await get(service: "git-receive-pack", protocolV2: false)
        var refs: [String: ObjectID] = [:]
        var capabilities: [String] = []
        for packet in try PktLine.parse(data) {
            guard case let .data(payload) = packet else { continue }
            var line = payload
            if line.last == UInt8(ascii: "\n") { line.removeLast() }
            if line.starts(with: "# service=".utf8) { continue }
            if let nul = line.firstIndex(of: 0) {
                capabilities = String(decoding: line[line.index(after: nul)...], as: UTF8.self).split(separator: " ").map(String.init)
                line = line[..<nul]
            }
            let parts = String(decoding: line, as: UTF8.self).split(separator: " ", maxSplits: 1)
            guard parts.count == 2, parts[1] != "capabilities^{}" else { continue }
            refs[String(parts[1])] = String(parts[0])
        }
        return (refs, capabilities)
    }

    /// Updates `ref` from `old` (zeroObjectID to create it) to `new`, sending `pack` (the objects the server lacks).
    func push(ref: String, old: ObjectID, new: ObjectID, pack: Data) async throws -> PushResult {
        var body = Data()
        body.append(PktLine.encode("\(old) \(new) \(ref)\u{0} report-status side-band-64k agent=\(Self.agent)\n"))
        body.append(PktLine.flushPacket)
        body.append(pack)
        let data = try await post(service: "git-receive-pack", body: body, protocolV2: false)
        let sideBand = try SideBand(try PktLine.parse(data))
        let report = try PktLine.parse(sideBand.data).compactMap(\.text)
        guard let unpack = report.first, unpack.hasPrefix("unpack ") else {
            throw GitError.protocolError("no report-status in push response")
        }
        return PushResult(unpackOK: unpack == "unpack ok", refStatus: Array(report.dropFirst()), progress: sideBand.progress)
    }

    // MARK: HTTP

    private var base: URL {
        remote.pathExtension == "git" ? remote : remote.appendingPathExtension("git")
    }

    private func get(service: String, protocolV2: Bool) async throws -> Data {
        var components = URLComponents(url: base.appendingPathComponent("info/refs"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "service", value: service)]
        var request = URLRequest(url: components.url!)
        prepare(&request, protocolV2: protocolV2)
        return try await send(request)
    }

    private func post(service: String, body: Data, protocolV2: Bool) async throws -> Data {
        var request = URLRequest(url: base.appendingPathComponent(service))
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/x-\(service)-request", forHTTPHeaderField: "Content-Type")
        request.setValue("application/x-\(service)-result", forHTTPHeaderField: "Accept")
        prepare(&request, protocolV2: protocolV2)
        return try await send(request)
    }

    private func prepare(_ request: inout URLRequest, protocolV2: Bool) {
        request.setValue(Self.agent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 120
        if protocolV2 { request.setValue("version=2", forHTTPHeaderField: "Git-Protocol") }
        if let token, !token.isEmpty {
            let credentials = Data("x-access-token:\(token)".utf8).base64EncodedString()
            request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        }
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw GitError.http(status: status, body: String(decoding: data.prefix(500), as: UTF8.self))
        }
        return data
    }
}

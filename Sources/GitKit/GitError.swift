import Clibgit2
import Foundation

enum GitError: LocalizedError {
    /// A libgit2 call failed
    case libgit2(function: String, code: Int32, message: String)
    /// The server answered something we could not read
    case protocolError(String)
    /// The server reported an error (ERR line, side-band 3, or a rejected ref)
    case remote(String)
    case http(status: Int, body: String)
    case notFound(String)

    var errorDescription: String? {
        switch self {
        case let .libgit2(function, code, message): "\(function) failed (\(code)): \(message)"
        case let .protocolError(message): "Protocol error: \(message)"
        case let .remote(message): "Remote: \(message)"
        case let .http(status, body): "HTTP \(status): \(body.prefix(200))"
        case let .notFound(what): "Not found: \(what)"
        }
    }
}

/// Throws `GitError.libgit2` when a libgit2 call returns a negative code.
@discardableResult
func check(_ code: Int32, _ function: String = #function) throws -> Int32 {
    guard code < 0 else { return code }
    let message = git_error_last().map { String(cString: $0.pointee.message) } ?? "unknown error"
    throw GitError.libgit2(function: function, code: code, message: message)
}

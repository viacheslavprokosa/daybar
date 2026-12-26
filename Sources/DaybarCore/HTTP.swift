import Foundation
import Network

public struct HTTPRequest: Sendable { public let method: String; public let target: String; public let headers: [String:String] }
public struct HTTPResponse: Sendable {
    public let status: Int
    public let body: Data
    public let contentType: String
    public init(status: Int = 200, text: String, contentType: String = "text/plain; charset=utf-8") { self.status = status; self.body = Data(text.utf8); self.contentType = contentType }
    public init(status: Int = 200, json: Data) { self.status = status; self.body = json; self.contentType = "application/json; charset=utf-8" }
    public static func error(_ status: Int, _ message: String) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: ["error":message])) ?? Data("{}".utf8)
        return HTTPResponse(status: status, json: data)
    }
}
private final class HTTPConnection {
    let connection: NWConnection
    let queue: DispatchQueue
    let handler: @Sendable (HTTPRequest) async -> HTTPResponse
    var buffer = Data()
    init(_ connection: NWConnection, queue: DispatchQueue, handler: @escaping @Sendable (HTTPRequest) async -> HTTPResponse) {
        self.connection = connection; self.queue = queue; self.handler = handler
    }
    func start() {
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now()+15) { [connection] in connection.cancel() }
        read()
    }
    func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [self] data, _, complete, error in
            if let data { buffer.append(data) }
            guard error == nil, buffer.count <= 16384 else { send(.error(400,"Invalid request")); return }
            if let marker = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let header = String(data: buffer[..<marker.lowerBound], encoding: .utf8) ?? ""
                let lines = header.components(separatedBy: "\r\n")
                let request = lines.first?.split(separator: " ").map(String.init) ?? []
                guard request.count == 3, request[1].hasPrefix("/") else { send(.error(400,"Bad request")); return }
                var headers: [String:String] = [:]
                for line in lines.dropFirst() {
                    let pieces = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                    if pieces.count == 2 { headers[pieces[0].lowercased()] = pieces[1].trimmingCharacters(in: .whitespaces) }
                }
                let req = HTTPRequest(method: request[0], target: request[1], headers: headers)
                Task { [self] in self.send(await self.handler(req)) }
            } else if complete { connection.cancel() } else { read() }
        }
    }
    func send(_ response: HTTPResponse) {
        let phrases = [200:"OK",400:"Bad Request",401:"Unauthorized",404:"Not Found",500:"Internal Server Error"]
        let header = "HTTP/1.1 \(response.status) \(phrases[response.status] ?? "Error")\r\nContent-Type: \(response.contentType)\r\nContent-Length: \(response.body.count)\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'\r\nConnection: close\r\n\r\n"
        var data = Data(header.utf8); data.append(response.body)
        connection.send(content: data, completion: .contentProcessed { [connection] _ in connection.cancel() })
    }
}

// NWListener state callbacks can arrive concurrently with cancellation. Take the
// continuation exactly once, under a lock, and resume it outside the lock.
private final class ListenerStartup: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UInt16, Error>?
    init(_ continuation: CheckedContinuation<UInt16, Error>) { self.continuation = continuation }
    @discardableResult
    func finish(_ result: Result<UInt16, Error>) -> Bool {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        guard let pending else { return false }
        pending.resume(with: result)
        return true
    }
}

/// A tiny GET-only loopback transport used by the read API.
public final class LoopbackHTTPServer {
    private let queue = DispatchQueue(label: "com.daybar.loopback")
    private var listener: NWListener?
    public init() {}
    public func start(port: UInt16 = 0, handler: @escaping @Sendable (HTTPRequest) async -> HTTPResponse) async throws -> UInt16 {
        let target = port == 0 ? NWEndpoint.Port.any : NWEndpoint.Port(rawValue: port)!
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(IPv4Address("127.0.0.1")!), port: target)
        // requiredLocalEndpoint already specifies both address and port; supplying `on:` again causes EINVAL.
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [queue] connection in HTTPConnection(connection, queue: queue, handler: handler).start() }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            let startup = ListenerStartup(continuation)
            listener.stateUpdateHandler = { state in
                let result: Result<UInt16, Error>
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue { result = .success(port) }
                    else { result = .failure(DaybarError("Loopback port unavailable")) }
                case let .failed(error): result = .failure(error)
                case .cancelled: result = .failure(DaybarError("Loopback listener cancelled"))
                default: return
                }
                if startup.finish(result) { listener.stateUpdateHandler = nil }
            }
            queue.asyncAfter(deadline: .now()+5) {
                if startup.finish(.failure(DaybarError("Loopback listener startup timed out"))) {
                    listener.stateUpdateHandler = nil
                    listener.cancel()
                }
            }
            listener.start(queue: queue)
        }
    }
    public func stop() { listener?.cancel(); listener = nil }
    deinit { stop() }
}
public final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
public func secureSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 15; config.timeoutIntervalForResource = 30
    return URLSession(configuration: config, delegate: NoRedirectDelegate(), delegateQueue: nil)
}
public func validBearer(_ header: String?, token: String) -> Bool {
    guard !token.isEmpty, let header, header.hasPrefix("Bearer ") else { return false }
    return constantTimeEqual(String(header.dropFirst(7)),token)
}

@MainActor public final class ReadAPI {
    private let store: Storage
    private let secrets: SecretStore
    private var server: LoopbackHTTPServer?
    private var token = ""
    public private(set) var status = "Вимкнено"
    public init(store: Storage, secrets: SecretStore) { self.store = store; self.secrets = secrets }
    public func getToken() throws -> String {
        if let existing = try secrets.get("apiToken") { token = existing; return existing }
        return try rotateToken()
    }
    public func rotateToken() throws -> String {
        let value = try randomToken(); try secrets.set("apiToken",value); token = value; return value
    }
    public func configure(enabled: Bool) async throws {
        if !enabled { stop(); return }
        guard server == nil else { return }
        _ = try getToken()
        let listener = LoopbackHTTPServer(); server = listener
        do {
            let port = try await listener.start(port: 17379) { [weak self] request in
                guard let self else { return .error(500,"Unavailable") }
                return await self.respond(request)
            }
            status = "http://127.0.0.1:\(port)/events/today"
        } catch { server = nil; status = "Не вдалося запустити API"; throw error }
    }
    private func respond(_ request: HTTPRequest) -> HTTPResponse {
        guard ["127.0.0.1:17379","localhost:17379"].contains(request.headers["host"] ?? "") else { return .error(400,"Invalid host") }
        guard validBearer(request.headers["authorization"], token: token) else { return .error(401,"Unauthorized") }
        guard request.method == "GET", request.target == "/events/today" else { return .error(404,"Not found") }
        struct Response: Codable { let date: String; let timeZone: String; let events: [PlannerEvent] }
        do {
            let now = Date(), events = try store.list(dayRange(now))
            return HTTPResponse(json: try Codec.encode(Response(date: localDayString(now), timeZone: TimeZone.current.identifier, events: events)))
        } catch { return .error(500,"Internal error") }
    }
    public func stop() { server?.stop(); server = nil; token = ""; status = "Вимкнено" }
}

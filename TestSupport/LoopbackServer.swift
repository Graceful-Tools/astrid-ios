//  LoopbackServer.swift
//  A server on this machine for a test's core. The core's requests are Rust's, which a `URLProtocol`
//  stub never sees.

import Foundation
import Network

final class LoopbackServer: @unchecked Sendable {
    private let listener: NWListener
    /// The JSON for a request line ("GET /api/v1/lists/web HTTP/1.1"); nil answers 503.
    private let answer: @Sendable (String) -> String?
    private let queue = DispatchQueue(label: "LoopbackServer")

    var address: String { "http://127.0.0.1:\(listener.port?.rawValue ?? 0)" }

    /// A server that gives every request the same JSON.
    static func start(answer: String) async throws -> LoopbackServer {
        try await start { _ in answer }
    }

    static func start(answering answer: @escaping @Sendable (String) -> String?) async throws -> LoopbackServer {
        let server = try LoopbackServer(answer: answer)
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            server.listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    server.listener.stateUpdateHandler = nil
                    ready.resume()
                case .failed(let error):
                    server.listener.stateUpdateHandler = nil
                    ready.resume(throwing: error)
                default: break
                }
            }
            server.listener.start(queue: server.queue)
        }
        return server
    }

    private init(answer: @escaping @Sendable (String) -> String?) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        self.answer = answer
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.reply(on: connection)
        }
    }

    func stop() { listener.cancel() }

    private func reply(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [answer] data, _, _, _ in
            let request = String(decoding: data ?? Data(), as: UTF8.self)
            let json = answer(request.components(separatedBy: "\r\n").first ?? "")
            let body = Data((json ?? "{}").utf8)
            let head = "HTTP/1.1 \(json == nil ? "503 Service Unavailable" : "200 OK")\r\n"
                + "Content-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

import Foundation

/// `URLProtocol` que intercepta todas las peticiones de una sesión creada con
/// `StubURLProtocol.makeSession()`: registra cada petición (con su cuerpo, leído de
/// `httpBodyStream`) y responde con lo que devuelva `handler`. Nunca sale a la red.
final class StubURLProtocol: URLProtocol {

    struct Response {
        var statusCode: Int = 200
        var data: Data? = Data()
        var error: Error? = nil

        static func json(_ string: String, status: Int = 200) -> Response {
            Response(statusCode: status, data: Data(string.utf8))
        }

        static func failure(_ error: Error = URLError(.notConnectedToInternet)) -> Response {
            Response(data: nil, error: error)
        }
    }

    struct RecordedRequest {
        let request: URLRequest
        let body: Data?

        var url: URL { request.url! }
        var method: String? { request.httpMethod }

        func jsonBody() throws -> [String: Any] {
            let body = try XCTUnwrapBody(body)
            return try JSONSerialization.jsonObject(with: body) as? [String: Any] ?? [:]
        }
    }

    private static let lock = NSLock()
    private static var _handler: (URLRequest) -> Response = { _ in Response() }
    private static var _recorded: [RecordedRequest] = []
    private static var _onRequest: ((RecordedRequest) -> Void)?

    /// Respuesta para cada petición. Por defecto, 200 con cuerpo vacío.
    static var handler: (URLRequest) -> Response {
        get { lock.withLock { _handler } }
        set { lock.withLock { _handler = newValue } }
    }

    /// Se llama (en el hilo de carga de URLSession) justo después de registrar cada petición.
    static var onRequest: ((RecordedRequest) -> Void)? {
        get { lock.withLock { _onRequest } }
        set { lock.withLock { _onRequest = newValue } }
    }

    static var recordedRequests: [RecordedRequest] {
        lock.withLock { _recorded }
    }

    static func reset() {
        lock.withLock {
            _handler = { _ in Response() }
            _recorded = []
            _onRequest = nil
        }
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    // MARK: - URLProtocol

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let recorded = RecordedRequest(request: request, body: Self.readBody(of: request))
        let response = Self.lock.withLock { () -> Response in
            Self._recorded.append(recorded)
            return Self._handler(request)
        }
        Self.onRequest?(recorded)

        if let error = response.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let httpResponse = HTTPURLResponse(url: request.url!, statusCode: response.statusCode,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        if let data = response.data {
            client?.urlProtocol(self, didLoad: data)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func readBody(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

private struct MissingBodyError: Error {}

private func XCTUnwrapBody(_ body: Data?) throws -> Data {
    guard let body = body else { throw MissingBodyError() }
    return body
}

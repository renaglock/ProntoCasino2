import Foundation

@MainActor
final class APIClient {
    var baseURL: URL
    var credentials: Credentials?
    private var refreshTask: Task<Void, Error>?
    private let session: URLSession
    private let streamSession: URLSession
    let decoder: JSONDecoder = {
        let value = JSONDecoder()
        value.keyDecodingStrategy = .convertFromSnakeCase
        return value
    }()

    init(baseURL: URL) {
        self.baseURL = baseURL
        self.credentials = Keychain.load(server: baseURL.absoluteString)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        session = URLSession(configuration: config)
        let streamConfig = URLSessionConfiguration.ephemeral
        streamConfig.timeoutIntervalForRequest = 45
        streamConfig.timeoutIntervalForResource = 3600
        streamSession = URLSession(configuration: streamConfig)
    }

    func makeRequest(_ path: String, method: String = "GET", body: [String: Any]? = nil, key: String? = nil) throws -> URLRequest {
        guard baseURL.scheme == "https", let url = URL(string: baseURL.absoluteString + "/api/v1" + path) else {
            throw APIError(status: 0, message: "Configura una dirección HTTPS válida.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = credentials?.accessToken { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let key { request.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    func reportPDF(_ path: String, retry: Bool = true) async throws -> Data {
        var request = try makeRequest(path)
        request.setValue("application/pdf", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 && retry {
            try await renew()
            return try await reportPDF(path, retry: false)
        }
        guard status == 200, response.mimeType == "application/pdf" else {
            throw APIError(status: status, message: "No se pudo descargar el informe.")
        }
        return data
    }

    func request<T: Decodable>(_ path: String, method: String = "GET", body: [String: Any]? = nil, key: String? = nil, retry: Bool = true) async throws -> T {
        let request = try makeRequest(path, method: method, body: body, key: key)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 && retry && credentials != nil && !path.hasPrefix("/auth/") {
            try await renew()
            return try await self.request(path, method: method, body: body, key: key, retry: false)
        }
        guard (200..<300).contains(status) else {
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let detail = object?["detail"] as? String
            throw APIError(status: status, message: detail ?? "No se pudo completar la solicitud (\(status)).")
        }
        return try decoder.decode(T.self, from: data)
    }

    func renew() async throws {
        if let refreshTask { return try await refreshTask.value }
        let task = Task { @MainActor in
            guard let old = credentials else { throw APIError(status: 401, message: "Inicia sesión nuevamente.") }
            let fresh: Credentials = try await request("/auth/refresh", method: "POST", body: ["refresh_token":old.refreshToken], retry: false)
            try Keychain.save(fresh, server: baseURL.absoluteString)
            credentials = fresh
        }
        refreshTask = task
        defer { refreshTask = nil }
        try await task.value
    }

    func events(after: Int, retry: Bool = true) async throws -> URLSession.AsyncBytes {
        var request = try makeRequest("/events")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(String(after), forHTTPHeaderField: "Last-Event-ID")
        let (bytes, response) = try await streamSession.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 && retry { try await renew(); return try await events(after: after, retry: false) }
        guard status == 200 else { throw APIError(status: status, message: "No se pudo conectar a las actualizaciones.") }
        return bytes
    }

    func clearSession() {
        credentials = nil
        Keychain.delete(server: baseURL.absoluteString)
    }
}

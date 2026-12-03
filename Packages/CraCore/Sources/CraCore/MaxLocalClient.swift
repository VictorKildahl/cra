import Foundation

public enum MaxLocalClientError: Error, Equatable, Sendable {
    case invalidEndpoint(MaxEndpointValidationError)
    case redirectBlocked
    case contextOverflow
    case unauthorized
    case notFound
    case httpError(status: Int, message: String)
    case networkError(String)
    case timedOut
    case emptyResponse
    case invalidResponse

    public var userMessage: String {
        switch self {
        case .invalidEndpoint(let err):
            return err.message
        case .redirectBlocked:
            return "Redirects are blocked so local model traffic never leaves this Mac."
        case .contextOverflow:
            return "The prompt exceeded the local model's context window."
        case .unauthorized:
            return "Authentication failed (HTTP 401/403). Check your optional API key."
        case .notFound:
            return "Endpoint or model was not found (HTTP 404). Check Base URL and model name."
        case .httpError(let status, let message):
            return message.isEmpty ? "Local endpoint returned HTTP \(status)." : "HTTP \(status): \(message)"
        case .networkError(let detail):
            return detail.isEmpty ? "Could not reach the local endpoint." : detail
        case .timedOut:
            return "Timed out waiting for the local endpoint."
        case .emptyResponse:
            return "The local endpoint returned an empty response."
        case .invalidResponse:
            return "Could not parse the local endpoint's response."
        }
    }
}

private final class MaxNoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = MaxNoRedirectDelegate()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Pure Foundation HTTP/SSE client for local OpenAI-compatible and Anthropic-compatible endpoints.
public enum MaxLocalClient {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: MaxNoRedirectDelegate.shared, delegateQueue: nil)
    }()

    public static func buildRequest(endpoint: ValidatedMaxEndpoint, apiKey: String, system: String,
                                    turns: [MaxLocalChatTurn] = [], prompt: String, maxTokens: Int,
                                    stream: Bool, timeout: TimeInterval = 60) throws -> URLRequest {
        guard let host = endpoint.completionURL.host, MaxLocalEndpoint.isLoopbackHost(host) else {
            throw MaxLocalClientError.invalidEndpoint(.nonLoopbackHost)
        }
        var request = URLRequest(url: endpoint.completionURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(stream ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyObject: [String: Any]
        switch endpoint.format {
        case .openAICompatible:
            if !trimmedKey.isEmpty {
                request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            var messages: [[String: String]] = []
            if !system.isEmpty {
                messages.append(["role": "system", "content": system])
            }
            for turn in turns {
                messages.append(["role": "user", "content": turn.user])
                messages.append(["role": "assistant", "content": turn.assistant])
            }
            messages.append(["role": "user", "content": prompt])
            bodyObject = [
                "model": endpoint.model,
                "messages": messages,
                "temperature": 0,
                "max_tokens": max(1, maxTokens),
                "stream": stream,
            ]
        case .anthropicCompatible:
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if !trimmedKey.isEmpty {
                request.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
            }
            var messages: [[String: String]] = []
            for turn in turns {
                messages.append(["role": "user", "content": turn.user])
                messages.append(["role": "assistant", "content": turn.assistant])
            }
            messages.append(["role": "user", "content": prompt])
            var payload: [String: Any] = [
                "model": endpoint.model,
                "messages": messages,
                "temperature": 0,
                "max_tokens": max(1, maxTokens),
                "stream": stream,
            ]
            if !system.isEmpty {
                payload["system"] = system
            }
            bodyObject = payload
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: bodyObject)
        return request
    }

    public static func complete(endpoint: ValidatedMaxEndpoint, apiKey: String, system: String,
                                turns: [MaxLocalChatTurn] = [], prompt: String, maxTokens: Int,
                                timeout: TimeInterval = 60) async throws -> String {
        let request = try buildRequest(endpoint: endpoint, apiKey: apiKey, system: system, turns: turns,
                                       prompt: prompt, maxTokens: maxTokens, stream: false, timeout: timeout)
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            throw mapURLError(error)
        } catch {
            throw MaxLocalClientError.networkError(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw MaxLocalClientError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw classifyHTTPError(status: http.statusCode, data: data)
        }
        return try parseNonStreamingResponse(data: data, format: endpoint.format)
    }

    public static func stream(endpoint: ValidatedMaxEndpoint, apiKey: String, system: String,
                              turns: [MaxLocalChatTurn] = [], prompt: String, maxTokens: Int,
                              timeout: TimeInterval = 90,
                              onPartial: @Sendable @escaping (String) async -> Void) async throws -> String {
        let request = try buildRequest(endpoint: endpoint, apiKey: apiKey, system: system, turns: turns,
                                       prompt: prompt, maxTokens: maxTokens, stream: true, timeout: timeout)
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            throw mapURLError(error)
        } catch {
            throw MaxLocalClientError.networkError(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw MaxLocalClientError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            var errorData = Data()
            do {
                for try await byte in bytes {
                    errorData.append(byte)
                    if errorData.count >= 16_384 { break }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {}
            throw classifyHTTPError(status: http.statusCode, data: errorData)
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if contentType.contains("application/json") && !contentType.contains("event-stream") {
            var jsonData = Data()
            do {
                for try await byte in bytes {
                    try Task.checkCancellation()
                    jsonData.append(byte)
                    if jsonData.count > 2_000_000 { throw MaxLocalClientError.invalidResponse }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let e as MaxLocalClientError {
                throw e
            } catch let error as URLError {
                throw mapURLError(error)
            }
            let text = try parseNonStreamingResponse(data: jsonData, format: endpoint.format)
            await onPartial(text)
            return text
        }

        var accumulator = SSEAccumulator(format: endpoint.format)
        var rawFallback = Data()
        var sawSSELine = false
        do {
            for try await byte in bytes {
                try Task.checkCancellation()
                if rawFallback.count < 2_000_000 {
                    rawFallback.append(byte)
                }
                if let delta = try accumulator.append(byte: byte) {
                    sawSSELine = true
                    if !delta.isEmpty {
                        await onPartial(accumulator.text)
                    }
                }
            }
            if let delta = try accumulator.finish() {
                sawSSELine = true
                if !delta.isEmpty {
                    await onPartial(accumulator.text)
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let e as MaxLocalClientError {
            throw e
        } catch let error as URLError {
            throw mapURLError(error)
        } catch {
            throw MaxLocalClientError.networkError(error.localizedDescription)
        }

        if !accumulator.text.isEmpty {
            return accumulator.text
        }
        // Fallback when a local proxy omits Content-Type: application/json on a non-SSE reply.
        if !sawSSELine, !rawFallback.isEmpty,
           let parsed = try? parseNonStreamingResponse(data: rawFallback, format: endpoint.format) {
            await onPartial(parsed)
            return parsed
        }
        throw MaxLocalClientError.emptyResponse
    }

    public static func testConnection(endpoint: ValidatedMaxEndpoint, apiKey: String, timeout: TimeInterval = 15) async -> Result<Int, MaxLocalClientError> {
        let start = ProcessInfo.processInfo.systemUptime
        do {
            _ = try await complete(endpoint: endpoint, apiKey: apiKey, system: "", prompt: "Reply with OK.",
                                   maxTokens: 8, timeout: timeout)
            let elapsedMs = max(1, Int(((ProcessInfo.processInfo.systemUptime - start) * 1000).rounded()))
            return .success(elapsedMs)
        } catch let error as MaxLocalClientError {
            return .failure(error)
        } catch is CancellationError {
            return .failure(.timedOut)
        } catch {
            return .failure(.networkError(error.localizedDescription))
        }
    }

    public static func parseNonStreamingResponse(data: Data, format: MaxEndpointFormat) throws -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MaxLocalClientError.invalidResponse
        }
        let text: String?
        switch format {
        case .openAICompatible:
            let choices = root["choices"] as? [[String: Any]]
            let message = choices?.first?["message"] as? [String: Any]
            if let str = message?["content"] as? String {
                text = str
            } else if let blocks = message?["content"] as? [[String: Any]] {
                let parts = blocks.compactMap { block -> String? in
                    guard (block["type"] as? String) != "thinking" else { return nil }
                    return block["text"] as? String
                }
                text = parts.joined()
            } else {
                text = nil
            }
        case .anthropicCompatible:
            if let blocks = root["content"] as? [[String: Any]] {
                let parts = blocks.compactMap { block -> String? in
                    guard (block["type"] as? String) == "text" else { return nil }
                    return block["text"] as? String
                }
                text = parts.joined()
            } else if let str = root["content"] as? String {
                text = str
            } else {
                text = nil
            }
        }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MaxLocalClientError.emptyResponse
        }
        return text
    }

    static func classifyHTTPError(status: Int, data: Data) -> MaxLocalClientError {
        if (300..<400).contains(status) {
            return .redirectBlocked
        }
        let message = extractErrorMessage(from: data)
        let lower = message.lowercased()
        if [400, 413, 422].contains(status),
           lower.contains("context") || lower.contains("token") || lower.contains("too long")
            || lower.contains("exceed") || lower.contains("maximum") {
            return .contextOverflow
        }
        if status == 401 || status == 403 {
            return .unauthorized
        }
        if status == 404 {
            return .notFound
        }
        return .httpError(status: status, message: message)
    }

    static func extractErrorMessage(from data: Data) -> String {
        guard !data.isEmpty else { return "" }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
                return clippedMessage(msg)
            }
            if let msg = json["message"] as? String {
                return clippedMessage(msg)
            }
            if let err = json["error"] as? String {
                return clippedMessage(err)
            }
        }
        return clippedMessage(String(decoding: data.prefix(512), as: UTF8.self))
    }

    private static func clippedMessage(_ raw: String) -> String {
        let single = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return single.count <= 200 ? single : String(single.prefix(200)) + "…"
    }

    private static func mapURLError(_ error: URLError) -> MaxLocalClientError {
        if error.code == .timedOut { return .timedOut }
        if error.code == .cancelled { return .timedOut }
        if error.code == .cannotConnectToHost || error.code == .cannotFindHost {
            return .networkError("Could not connect to the local server. Make sure it is running.")
        }
        return .networkError(error.localizedDescription)
    }

    /// Incremental SSE line decoder for OpenAI-compatible and Anthropic-compatible streams.
    public struct SSEAccumulator: Sendable {
        public let format: MaxEndpointFormat
        private var lineBuffer = Data()
        private var currentEvent = ""
        public private(set) var text = ""

        public init(format: MaxEndpointFormat) {
            self.format = format
        }

        public mutating func append(data: Data) throws -> String? {
            var latestDelta: String?
            for byte in data {
                if let delta = try append(byte: byte) {
                    latestDelta = (latestDelta ?? "") + delta
                }
            }
            return latestDelta
        }

        public mutating func append(byte: UInt8) throws -> String? {
            if byte == 0x0A {
                let rawLine = String(decoding: lineBuffer, as: UTF8.self)
                lineBuffer.removeAll(keepingCapacity: true)
                let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
                return try processLine(line)
            }
            lineBuffer.append(byte)
            return nil
        }

        public mutating func finish() throws -> String? {
            guard !lineBuffer.isEmpty else { return nil }
            let rawLine = String(decoding: lineBuffer, as: UTF8.self)
            lineBuffer.removeAll()
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            return try processLine(line)
        }

        private mutating func processLine(_ line: String) throws -> String? {
            if line.isEmpty {
                currentEvent = ""
                return nil
            }
            if line.hasPrefix(":") { return nil }
            if line.hasPrefix("event:") {
                currentEvent = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                return nil
            }
            guard line.hasPrefix("data:") else { return nil }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { return "" }
            guard let data = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            if currentEvent == "error" || (json["type"] as? String) == "error" || json["error"] != nil {
                throw MaxLocalClient.classifyHTTPError(status: 400, data: data)
            }
            switch format {
            case .openAICompatible:
                guard let choices = json["choices"] as? [[String: Any]], let first = choices.first else {
                    return ""
                }
                if let delta = first["delta"] as? [String: Any], let chunk = delta["content"] as? String {
                    text += chunk
                    return chunk
                }
                if text.isEmpty, let msg = first["message"] as? [String: Any], let content = msg["content"] as? String {
                    text += content
                    return content
                }
                return ""
            case .anthropicCompatible:
                let type = (json["type"] as? String) ?? currentEvent
                if type == "content_block_delta",
                   let delta = json["delta"] as? [String: Any],
                   (delta["type"] as? String) == "text_delta",
                   let chunk = delta["text"] as? String {
                    text += chunk
                    return chunk
                }
                if type == "content_block_start",
                   let block = json["content_block"] as? [String: Any],
                   (block["type"] as? String) == "text",
                   let chunk = block["text"] as? String, !chunk.isEmpty {
                    text += chunk
                    return chunk
                }
                return ""
            }
        }
    }
}

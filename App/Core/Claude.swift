import Foundation

/// The owner's own Anthropic key, tidied. A paste often brings more than the key (quotes, "KEY=", a line break).
enum ClaudeKey {
    static func clean(_ pasted: String) -> String? {
        let joined = pasted.components(separatedBy: .whitespacesAndNewlines).joined()
        guard let r = joined.range(of: "sk-ant-[A-Za-z0-9_-]+", options: .regularExpression) else { return nil }
        let key = String(joined[r])
        return key.count >= 20 ? key : nil
    }

    /// What kind of credential it is, without showing any of it.
    static func kind(_ key: String) -> String {
        if key.hasPrefix("sk-ant-api") { return "Anthropic API key" }
        if key.hasPrefix("sk-ant-oat") { return "Claude subscription token (will not work here)" }
        if key.hasPrefix("sk-ant-admin") { return "Admin key (will not work here)" }
        if key.hasPrefix("sk-ant-") { return "Anthropic key" }
        return "not an Anthropic key"
    }
}

struct ClaudeModel: Equatable, Identifiable {
    var id: String
    var name: String
    var note: String
    /// US dollars per million tokens.
    var input: Double
    var output: Double
    var cacheRead: Double
    /// Its thinking can be shown as short titles while it works.
    var titles = false
    /// What prompts over 100,000 tokens cost, where that differs.
    var longFactor = 1.0

    static let all = [
        ClaudeModel(id: "claude-opus-5-6", name: "Opus 5.6", note: "The most careful reading", input: 4, output: 20, cacheRead: 0.2, titles: true),
        ClaudeModel(id: "claude-sonnet-5-6", name: "Sonnet 5.6", note: "Half the cost of Opus", input: 2, output: 10, cacheRead: 0.1, titles: true),
        ClaudeModel(id: "claude-haiku-5-5", name: "Haiku 5.5", note: "Cheapest and quickest, can miss more", input: 0.1, output: 0.5, cacheRead: 0.01, longFactor: 5),
        ClaudeModel(id: "claude-fable-5-2", name: "Fable 5.2", note: "The most capable, twice the cost of Opus", input: 8, output: 40, cacheRead: 0.2),
        ClaudeModel(id: "claude-opus-5-5", name: "Opus 5.5", note: "The one before Opus 5.6", input: 4, output: 20, cacheRead: 0.2),
        ClaudeModel(id: "claude-sonnet-5-5", name: "Sonnet 5.5", note: "The one before Sonnet 5.6", input: 2, output: 10, cacheRead: 0.1),
    ]
    static let `default` = "claude-opus-5-6"

    static func named(_ id: String) -> ClaudeModel { all.first { $0.id == id } ?? all[0] }

    /// A rough cost in US dollars (cache writes at 1.25 times the input price).
    static func cost(model: String, input: Int, output: Int, cacheRead: Int, cacheWrite: Int) -> Double {
        // A fallback model may have answered: price by the nearest known model.
        let m = all.first(where: { $0.id == model }) ?? all.first(where: { model.hasPrefix($0.id) }) ?? all[0]
        let long = input + cacheRead + cacheWrite > 100_000 ? m.longFactor : 1
        let a = Double(input) * m.input
        let b = Double(output) * m.output
        let c = Double(cacheRead) * m.cacheRead
        let d = Double(cacheWrite) * m.input * 1.25
        return (a + b + c + d) * long / 1_000_000
    }
}

struct ClaudeConfig {
    var key: String
    var workspace = ""
    var model = ClaudeModel.default
    var base = "https://api.anthropic.com"
}

enum ClaudeError: Error, LocalizedError, Equatable {
    case noKey
    case http(Int, String)
    case refused
    case cutOff
    case misfit
    case badResponse(String)
    case network(String)

    /// No use trying the same request again.
    var final: Bool {
        switch self {
        case .noKey, .refused, .badResponse: return true
        case let .http(code, _): return code < 500 && code != 429 && code != 408 && code != 409
        case .cutOff, .misfit, .network: return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .noKey:
            return "Add your Claude API key in Me first."
        case let .http(code, message):
            let m = message.lowercased()
            if code == 401 || m.contains("invalid x-api-key") || m.contains("invalid bearer") || m.contains("authentication") {
                return "Anthropic did not accept the key. Check it in Me, or create a new one at platform.claude.com."
            }
            if m.contains("credit balance") { return "Your Anthropic account is out of credit. Add credit in the Claude Console under Billing." }
            if m.contains("usage limits") || m.contains("spend limit") || m.contains("spend_limit") {
                return "Your Anthropic account has reached its spending limit. Raise it in the Claude Console, then continue here."
            }
            if m.contains("not scoped to a workspace") {
                return "This key is not tied to one workspace. Enter the workspace ID in Me (Claude Console, Workspaces; it starts with wrkspc_)."
            }
            if code == 429 { return "Anthropic is limiting how fast this key may read. Continue in a minute; what is read so far is kept." }
            if code == 529 || code >= 500 { return "Anthropic's servers are busy. Continue in a moment; what is read so far is kept." }
            if code == 413 { return "That was too much to send at once." }
            return "Claude API error \(code): \(message)"
        case .refused:
            return "Claude declined to work on this text."
        case .cutOff:
            return "The answer was cut off before it finished. Try again."
        case .misfit:
            return "The answer did not come out in the right form. Try again."
        case let .badResponse(m):
            return "Unexpected answer from Claude: \(m)"
        case let .network(m):
            return "No connection: \(m)"
        }
    }
}

struct ToolCall {
    var id: String
    var name: String
    var input: [String: Any]
}

struct ClaudeReply {
    var text = ""
    var stop = ""
    var model = ""
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite = 0
    /// The answer's blocks as they came, to be handed back unchanged when the talk goes on.
    var blocks: [[String: Any]] = []
    var calls: [ToolCall] = []
    /// Paid for but useless (thrown away and asked again).
    var wasted = 0.0

    var cost: Double {
        wasted + ClaudeModel.cost(model: model, input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite)
    }
}

/// Something to show while an answer is on its way.
enum StreamEvent: Equatable {
    /// What Claude is working on now, as a short line.
    case title(String)
    /// A piece of the answer itself.
    case text(String)
    /// The servers asked for a break of so many seconds.
    case waiting(Double)
}

/// What one request asks for.
struct ClaudeAsk {
    var system: String
    var messages: [[String: Any]]
    var effort: String = "medium"
    /// Ordered JSON schema for a structured answer, or nil for free text.
    var schema: JNode?
    var tools: [[String: Any]] = []
    var maxTokens = 32000
    /// Keep the conversation so far in the prompt cache (for talks that go back and forth).
    var cache = false
}

/// Raw HTTP to the Messages API (there is no official Swift SDK), always streamed: long answers would time out
/// otherwise, and the screen can show what is going on.
struct ClaudeClient {
    var config: ClaudeConfig
    var session: URLSession = .shared
    /// Seconds to wait before a retry; the tests set it to nothing.
    var pause: (Int) -> Double = { attempt in min(60, Double(3 << min(attempt, 5))) }
    /// How often a busy server or a lost connection is tried again.
    var patience = 7

    static let apiVersion = "2026-10-21"
    static let fallbackBeta = "server-side-fallback-2026-07-01"
    static let titlesBeta = "thinking-display-titles-2026-12-01"
    /// The stop reason (rare) of an answer that does not fit its JSON schema.
    static let misfitStop = "schema_enforcement_failed"
    private static let schemaMark = "__ENFORCEMENT_SCHEMA__"

    /// How the key travels. The documented way is the Authorization header; x-api-key still works for older kinds
    /// of key. A key refused one way is tried the other way once, and the way that worked is remembered.
    static var useKeyHeader = false

    /// The parts of a request that are dropped one at a time when the API says it cannot take them.
    struct Shape: Equatable {
        var fallbacks: Bool
        var titles: Bool
        var format: Bool

        func next(after message: String) -> Shape? {
            let m = message.lowercased()
            var s = self
            if fallbacks, m.contains("fallback") { s.fallbacks = false; return s }
            if titles, m.contains("display") || m.contains("thinking") { s.titles = false; return s }
            if format, m.contains("output_config") || m.contains("format") || m.contains("schema") || m.contains("structured") || m.contains("grammar") {
                s.format = false
                return s
            }
            return nil
        }
    }

    var firstShape: Shape {
        // Server-side fallbacks do not exist for Haiku.
        Shape(fallbacks: !config.model.contains("haiku"), titles: ClaudeModel.named(config.model).titles, format: true)
    }

    func body(_ ask: ClaudeAsk, shape: Shape) -> Data? {
        var output: [String: Any] = ["effort": ask.effort]
        if shape.format, ask.schema != nil {
            output["format"] = ["type": "json_schema", "schema": Self.schemaMark] as [String: Any]
        }
        var body: [String: Any] = [
            "model": config.model,
            "max_tokens": ask.maxTokens,
            "system": [["type": "text", "text": ask.system] as [String: Any]],
            "output_config": output,
            "messages": ask.messages,
            "stream": true,
        ]
        if shape.titles { body["thinking"] = ["type": "adaptive", "display": "titles"] }
        if !ask.tools.isEmpty { body["tools"] = ask.tools }
        if ask.cache { body["cache_control"] = ["type": "ephemeral"] }
        if shape.fallbacks { body["fallbacks"] = "default" }
        // Sorted keys: the same request is the same bytes every time (prompt caching compares bytes).
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        guard shape.format, let schema = ask.schema, let mark = "\"\(Self.schemaMark)\"".data(using: .utf8),
              let at = data.range(of: mark), let put = schema.json.data(using: .utf8) else { return data }
        var out = data
        out.replaceSubrange(at, with: put)
        return out
    }

    func request(path: String, method: String, shape: Shape?, timeout: TimeInterval) -> URLRequest {
        var req = URLRequest(url: URL(string: config.base + path)!, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        if Self.useKeyHeader {
            req.setValue(config.key, forHTTPHeaderField: "x-api-key")
        } else {
            req.setValue("Bearer " + config.key, forHTTPHeaderField: "Authorization")
        }
        if !config.workspace.trimmed.isEmpty { req.setValue(config.workspace.trimmed, forHTTPHeaderField: "anthropic-workspace-id") }
        var betas: [String] = []
        if shape?.fallbacks == true { betas.append(Self.fallbackBeta) }
        if shape?.titles == true { betas.append(Self.titlesBeta) }
        if !betas.isEmpty { req.setValue(betas.joined(separator: ","), forHTTPHeaderField: "anthropic-beta") }
        return req
    }

    static func message(of json: [String: Any], code: Int) -> String {
        let e = J.dict(json["error"])
        let m = J.str(e["message"])
        let detail = J.str(J.dict(e["details"])["error_code"])
        let both = [m, detail].filter { !$0.isEmpty }.joined(separator: " ")
        return both.isEmpty ? "HTTP \(code)" : both
    }

    /// An error that waiting will not cure, although its number says "too many requests".
    static func isSpendStop(_ message: String) -> Bool {
        let m = message.lowercased()
        return m.contains("enforced_spend_limit") || m.contains("spend limit") || m.contains("usage limits") || m.contains("credit balance")
    }

    private func wait(_ seconds: Double, _ onEvent: (StreamEvent) -> Void) async throws {
        try Task.checkCancellation()
        guard seconds > 0 else { return }
        if seconds >= 2 { onEvent(.waiting(seconds)) }
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// One answer. `onEvent` is called off the main thread.
    func stream(_ ask: ClaudeAsk, onEvent: @escaping (StreamEvent) -> Void = { _ in }) async throws -> ClaudeReply {
        guard !config.key.isEmpty else { throw ClaudeError.noKey }
        var shape = firstShape
        var busy = 0, flips = 0, drops = 0, misfits = 0
        var wasted = 0.0
        while true {
            try Task.checkCancellation()
            var req = request(path: "/v1/messages", method: "POST", shape: shape, timeout: 180)
            req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            guard let data = body(ask, shape: shape) else { throw ClaudeError.badResponse("could not build the request") }
            req.httpBody = data
            var acc = StreamReader(model: config.model, titles: shape.titles)
            do {
                let (bytes, resp) = try await session.bytes(for: req)
                let http = resp as? HTTPURLResponse
                let code = http?.statusCode ?? 0
                if code != 200 {
                    var raw = Data()
                    for try await b in bytes { raw.append(b) }
                    let json = ((try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]) ?? [:]
                    let message = Self.message(of: json, code: code)
                    let after = (http?.value(forHTTPHeaderField: "retry-after")).flatMap { Double($0) }
                    if code == 401 || code == 403, flips == 0 {
                        flips += 1
                        Self.useKeyHeader.toggle()
                        continue
                    }
                    if code == 400, drops < 4, let next = shape.next(after: message) {
                        drops += 1
                        shape = next
                        continue
                    }
                    if [408, 409, 429, 500, 502, 503, 504, 529].contains(code), busy < patience, !Self.isSpendStop(message) {
                        let seconds = pause(busy) == 0 ? 0 : min(max(after ?? 0, pause(busy)), 120)
                        busy += 1
                        try await wait(seconds, onEvent)
                        continue
                    }
                    if flips > 0, code == 401 || code == 403 { Self.useKeyHeader.toggle() }
                    throw ClaudeError.http(code, message)
                }
                for try await line in bytes.lines {
                    if let ev = acc.take(line: line) { onEvent(ev) }
                    if acc.finished { break }
                }
            } catch let e as URLError {
                if e.code == .cancelled { throw CancellationError() }
                // The phone changed networks, or the app was away: once more, from the start of this request.
                if busy < patience {
                    let seconds = pause(busy)
                    busy += 1
                    wasted += acc.reply.cost
                    try await wait(seconds, onEvent)
                    continue
                }
                throw ClaudeError.network(e.localizedDescription)
            }
            if let err = acc.error {
                wasted += acc.reply.cost
                if busy < patience, err.type != "invalid_request_error" {
                    let seconds = pause(busy)
                    busy += 1
                    try await wait(seconds, onEvent)
                    continue
                }
                throw ClaudeError.http(err.type.contains("overloaded") ? 529 : 500, err.message)
            }
            var reply = acc.finish()
            if reply.stop == "refusal" { throw ClaudeError.refused }
            let structured = ask.schema != nil
            let cut = ["max_tokens", "model_context_window_exceeded", ""].contains(reply.stop)
            let bad = reply.stop == Self.misfitStop || (structured && !cut && reply.calls.isEmpty && J.object(in: reply.text) == nil)
            if bad || reply.stop.isEmpty {
                // Not in its form, or the stream ended early: useless, though paid for. Asked once more.
                misfits += 1
                wasted += reply.cost
                if misfits > 1 { throw reply.stop.isEmpty ? ClaudeError.cutOff : ClaudeError.misfit }
                continue
            }
            if cut && (structured || reply.text.trimmed.isEmpty) { throw ClaudeError.cutOff }
            if reply.text.trimmed.isEmpty && reply.calls.isEmpty { throw ClaudeError.badResponse("empty answer (\(reply.stop))") }
            reply.wasted = wasted
            return reply
        }
    }

    /// Asks Anthropic whether the key is accepted (free: it only lists models).
    func check() async -> Result<String, ClaudeError> {
        guard !config.key.isEmpty else { return .failure(.noKey) }
        func once() async throws -> (Int, [String: Any]) {
            let (data, resp) = try await session.data(for: request(path: "/v1/models?limit=1", method: "GET", shape: nil, timeout: 30))
            let json = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
            return ((resp as? HTTPURLResponse)?.statusCode ?? 0, json)
        }
        do {
            var (code, json) = try await once()
            if code == 401 || code == 403 {
                Self.useKeyHeader.toggle()
                (code, json) = try await once()
                if code == 401 || code == 403 { Self.useKeyHeader.toggle() }
            }
            if code == 200 { return .success("Anthropic accepted the key.") }
            return .failure(.http(code, Self.message(of: json, code: code)))
        } catch {
            return .failure(.network(error.localizedDescription))
        }
    }
}

/// Reads the server-sent events of one streamed answer, line by line.
struct StreamReader {
    struct StreamError { var type: String; var message: String }

    private var blocks: [Int: [String: Any]] = [:]
    private var texts: [Int: String] = [:]
    private var inputs: [Int: String] = [:]
    private var order: [Int] = []
    private let titles: Bool
    var reply: ClaudeReply
    var error: StreamError?
    var finished = false

    init(model: String, titles: Bool = false) {
        reply = ClaudeReply(model: model)
        self.titles = titles
    }

    /// The whole reply, once the stream is over.
    func finish() -> ClaudeReply {
        var r = reply
        var written: [String] = []
        for i in order {
            guard var b = blocks[i] else { continue }
            switch J.str(b["type"]) {
            case "text":
                b["text"] = texts[i] ?? ""
                if (texts[i] ?? "").isEmpty { continue }
                written.append(texts[i] ?? "")
            case "thinking":
                b["thinking"] = texts[i] ?? ""
            case "tool_use":
                let input = J.whole(inputs[i] ?? "") ?? [:]
                b["input"] = input
                r.calls.append(ToolCall(id: J.str(b["id"]), name: J.str(b["name"]), input: input))
            default:
                break
            }
            r.blocks.append(b)
        }
        // A structured answer is whole in its last block: one before it can hold a start that was given up.
        if let last = written.last, written.count > 1, J.whole(last) != nil {
            r.text = last
        } else {
            r.text = written.joined()
        }
        return r
    }

    mutating func take(line: String) -> StreamEvent? {
        guard line.hasPrefix("data:"), let d = line.dropFirst(5).data(using: .utf8),
              let ev = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        return apply(ev)
    }

    private mutating func count(_ usage: [String: Any]) {
        // Each event carries the running totals so far.
        reply.input = max(reply.input, J.int(usage["input_tokens"]) ?? 0)
        reply.output = max(reply.output, J.int(usage["output_tokens"]) ?? 0)
        reply.cacheRead = max(reply.cacheRead, J.int(usage["cache_read_input_tokens"]) ?? 0)
        reply.cacheWrite = max(reply.cacheWrite, J.int(usage["cache_creation_input_tokens"]) ?? 0)
    }

    mutating func apply(_ ev: [String: Any]) -> StreamEvent? {
        switch J.str(ev["type"]) {
        case "message_start":
            let m = J.dict(ev["message"])
            let model = J.str(m["model"])
            if !model.isEmpty { reply.model = model }
            count(J.dict(m["usage"]))
        case "content_block_start":
            let i = J.int(ev["index"]) ?? order.count
            let b = J.dict(ev["content_block"])
            if blocks[i] == nil { order.append(i) }
            blocks[i] = b
            texts[i] = (b["text"] as? String) ?? (b["thinking"] as? String) ?? ""
            inputs[i] = ""
        case "content_block_delta":
            let i = J.int(ev["index"]) ?? 0
            let d = J.dict(ev["delta"])
            switch J.str(d["type"]) {
            case "text_delta":
                let s = d["text"] as? String ?? ""
                texts[i, default: ""] += s
                return s.isEmpty ? nil : .text(s)
            case "thinking_delta":
                let s = d["thinking"] as? String ?? ""
                texts[i, default: ""] += s
                return titles && !s.trimmed.isEmpty ? .title(s.trimmed) : nil
            case "signature_delta":
                blocks[i]?["signature"] = d["signature"]
            case "input_json_delta":
                inputs[i, default: ""] += d["partial_json"] as? String ?? ""
            default:
                break
            }
        case "message_delta":
            let stop = J.str(J.dict(ev["delta"])["stop_reason"])
            if !stop.isEmpty { reply.stop = stop }
            count(J.dict(ev["usage"]))
        case "message_stop":
            finished = true
        case "error":
            let e = J.dict(ev["error"])
            error = StreamError(type: J.str(e["type"]), message: J.str(e["message"]))
            finished = true
        default:
            break
        }
        return nil
    }
}

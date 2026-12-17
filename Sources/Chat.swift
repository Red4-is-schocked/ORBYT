import SwiftUI
import Security

// MARK: - Emotions (each one is a different cute face)

enum OrbyEmotion: String, CaseIterable, Codable {
    case neutral, happy, excited, love, laughing, surprised, thinking, sad, confused, sleepy

    var tint: Color {
        switch self {
        case .neutral: return Color(hex: 0x9AD7FF)
        case .happy: return Color(hex: 0xFFD166)
        case .excited: return Color(hex: 0xFFB347)
        case .love: return Color(hex: 0xFF6B9A)
        case .laughing: return Color(hex: 0xFFE066)
        case .surprised: return Color(hex: 0x8FF0FF)
        case .thinking: return Color(hex: 0xB58CFF)
        case .sad: return Color(hex: 0x7AA8FF)
        case .confused: return Color(hex: 0xC9B8FF)
        case .sleepy: return Color(hex: 0x8A93C9)
        }
    }
}

struct OrbyMessage: Identifiable, Codable, Equatable {
    var id = UUID()
    var role: String          // "user" or "model"
    var text: String
    var emotion: String? = nil
}

// MARK: - OrbyKeychain (the API key is stored safely on this iPhone)

enum OrbyKeychain {
    private static let service = "com.red4.orbyt"

    static func set(_ value: String, account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(add as CFDictionary, nil) != errSecSuccess {
            UserDefaults.standard.set(value, forKey: "fallback.\(account)")   // if the keychain is unavailable
        }
    }

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: AnyObject?
        if SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
           let data = out as? Data, let s = String(data: data, encoding: .utf8) {
            return s
        }
        return UserDefaults.standard.string(forKey: "fallback.\(account)")
    }

    static func delete(_ account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(base as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "fallback.\(account)")
    }
}

// MARK: - Talking to Gemini

struct OrbyGeminiError: Error {
    var message: String
    var invalidKey = false
}

struct OrbyBotReply: Decodable {
    var reply: String
    var emotion: String
    var topic: String?
    var memory: String?
}

enum OrbyGemini {
    static let base = "https://generativelanguage.googleapis.com/v1beta"

    private static func apiMessage(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let err = obj["error"] as? [String: Any] else { return nil }
        return err["message"] as? String
    }

    private static func check(_ data: Data, _ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw OrbyGeminiError(message: "No answer from Google.") }
        if http.statusCode == 200 { return }
        let text = apiMessage(data) ?? ""
        switch http.statusCode {
        case 400, 401, 403:
            if text.localizedCaseInsensitiveContains("key") || http.statusCode != 400 {
                throw OrbyGeminiError(message: "That key doesn't work. Check it and paste it again.", invalidKey: true)
            }
            throw OrbyGeminiError(message: text.isEmpty ? "Google didn't like that request." : text)
        case 429:
            throw OrbyGeminiError(message: "I'm a little overwhelmed right now. Try again in a minute 🥺")
        default:
            throw OrbyGeminiError(message: "Google is busy (error \(http.statusCode)). Try again soon.")
        }
    }

    /// Checks the key and finds the fastest model (flash-lite) and the smarter one (flash).
    static func pickModels(key: String) async throws -> (fast: String?, smart: String?) {
        guard let url = URL(string: "\(base)/models?pageSize=200") else { throw OrbyGeminiError(message: "Bad address.") }
        var req = URLRequest(url: url)
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.timeoutInterval = 25
        let (data, response) = try await URLSession.shared.data(for: req)
        try check(data, response)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = obj["models"] as? [[String: Any]] else {
            throw OrbyGeminiError(message: "I couldn't read Google's answer.")
        }
        let usable: [String] = models.compactMap { m in
            guard let name = m["name"] as? String,
                  let methods = m["supportedGenerationMethods"] as? [String],
                  methods.contains("generateContent") else { return nil }
            return name
        }
        func newest(_ suffix: String) -> String? {
            var best: (version: Double, name: String)? = nil
            for name in usable {
                let short = name.replacingOccurrences(of: "models/", with: "")
                guard short.hasPrefix("gemini-"), short.hasSuffix(suffix) else { continue }
                let mid = short.dropFirst("gemini-".count).dropLast(suffix.count)
                guard let v = Double(mid) else { continue }
                if best == nil || v > best!.version { best = (v, name) }
            }
            return best?.name
        }
        let fast = newest("-flash-lite")
        var smart = newest("-flash")
        if smart == nil {
            let skip = ["image", "tts", "live", "audio", "embed", "lite", "vision", "robotics", "computer"]
            smart = usable.first(where: { n in n.contains("flash") && !skip.contains(where: { n.contains($0) }) })
                ?? usable.first(where: { $0.contains("gemini") })
        }
        if fast == nil && smart == nil { throw OrbyGeminiError(message: "This key can't chat with Gemini models.") }
        return (fast, smart)
    }

    /// Reads one text value out of JSON that is still arriving. Returns nil until the key shows up.
    static func partialString(_ s: String, key: String, complete: Bool) -> String? {
        let chars = Array(s)
        let pat = Array("\"\(key)\"")
        var found = -1
        var i = 0
        while i + pat.count <= chars.count {
            if Array(chars[i..<(i + pat.count)]) == pat { found = i + pat.count; break }
            i += 1
        }
        guard found >= 0 else { return nil }
        var p = found
        while p < chars.count, chars[p] != "\"" {
            if chars[p] != ":" && !chars[p].isWhitespace { return nil }
            p += 1
        }
        guard p < chars.count else { return nil }
        p += 1
        var out = ""
        var esc = false
        while p < chars.count {
            let c = chars[p]
            if esc {
                switch c {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "u": p += 4
                default: out.append(c)
                }
                esc = false
            } else if c == "\\" {
                esc = true
            } else if c == "\"" {
                return out
            } else {
                out.append(c)
            }
            p += 1
        }
        return complete ? nil : out
    }

    /// Streams the answer: onChunk gets all the text received so far, many times per second.
    static func chatStream(key: String, model: String, system: String, history: [[String: Any]],
                           onChunk: @escaping (String) -> Void) async throws -> String {
        guard let url = URL(string: "\(base)/\(model):streamGenerateContent?alt=sse") else { throw OrbyGeminiError(message: "Bad address.") }
        let schema: [String: Any] = [
            "type": "OBJECT",
            "properties": [
                "emotion": ["type": "STRING", "enum": OrbyEmotion.allCases.map { $0.rawValue }],
                "reply": ["type": "STRING"],
                "topic": ["type": "STRING"],
                "memory": ["type": "STRING"]
            ],
            "propertyOrdering": ["emotion", "reply", "topic", "memory"],
            "required": ["emotion", "reply", "topic", "memory"]
        ]
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": history,
            "generationConfig": [
                "temperature": 0.9,
                "maxOutputTokens": 800,
                "responseMimeType": "application/json",
                "responseSchema": schema
            ]
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 45

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        guard let http = response as? HTTPURLResponse else { throw OrbyGeminiError(message: "No answer from Google.") }
        if http.statusCode != 200 {
            var errBody = Data()
            for try await b in bytes {
                errBody.append(b)
                if errBody.count > 4000 { break }
            }
            try check(errBody, response)
            throw OrbyGeminiError(message: "Unexpected answer from Google.")
        }

        var full = ""
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let d = payload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let candidates = obj["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else { continue }
            let piece = parts.compactMap { $0["text"] as? String }.joined()
            if !piece.isEmpty {
                full += piece
                onChunk(full)
            }
        }
        if full.isEmpty { throw OrbyGeminiError(message: "I can't talk about that one 🙈 Let's try something else?") }
        return full
    }
}

// MARK: - The brain: messages, memory, topic, face emotion

final class OrbyModel: ObservableObject {
    static let shared = OrbyModel()

    enum Status { case needsKey, validating, ready }

    @Published var status: Status = .needsKey
    @Published var errorText: String? = nil
    @Published var notice: String? = nil
    @Published var messages: [OrbyMessage] = []
    @Published var thinking = false
    @Published var topic = ""
    @Published var streaming = false
    @Published var useFast = true

    // read every frame by the face, so these are not @Published
    var emotion: OrbyEmotion = .neutral
    var speakUntil = 0.0
    var resetAt = 0.0
    var lastActivity = Date().timeIntervalSinceReferenceDate

    private var memory = ""
    private var apiKey: String? = nil
    private var modelFast: String? = nil
    private var modelSmart: String? = nil
    private var streamingID: UUID? = nil
    private var triedRefresh = false
    private var modelName: String? { useFast ? (modelFast ?? modelSmart) : (modelSmart ?? modelFast) }

    private init() {
        let d = UserDefaults.standard
        apiKey = OrbyKeychain.get("gemini")
        modelFast = d.string(forKey: "geminiFast")
        modelSmart = d.string(forKey: "geminiSmart") ?? d.string(forKey: "geminiModel")
        useFast = d.object(forKey: "orbyFast") as? Bool ?? true
        memory = d.string(forKey: "orbyMemory") ?? ""
        topic = d.string(forKey: "orbyTopic") ?? ""
        if let data = d.data(forKey: "orbyChat"),
           let saved = try? JSONDecoder().decode([OrbyMessage].self, from: data) {
            messages = saved
        }
        status = (apiKey != nil && modelName != nil) ? .ready : .needsKey
        emotion = .happy
        if apiKey != nil && modelFast == nil { refreshModels() }
    }

    var now: Double { Date().timeIntervalSinceReferenceDate }

    func touch() {
        lastActivity = now
        if emotion == .sleepy {
            emotion = .surprised
            resetAt = now + 2.0
        }
    }

    // MARK: key

    func connect(key raw: String) {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, status != .validating else { return }
        errorText = nil
        status = .validating
        Task {
            do {
                let picked = try await OrbyGemini.pickModels(key: key)
                OrbyKeychain.set(key, account: "gemini")
                await MainActor.run {
                    self.apiKey = key
                    self.setModels(picked.fast, picked.smart)
                    if self.messages.isEmpty {
                        self.messages.append(OrbyMessage(role: "model",
                            text: "Yay, you woke me up! 🌟 I'm Orby. Tell me anything, what's on your mind?",
                            emotion: OrbyEmotion.excited.rawValue))
                        self.save()
                    }
                    self.status = .ready
                    self.emotion = .excited
                    self.resetAt = 0
                    self.speakUntil = self.now + 3
                    self.lastActivity = self.now
                    Haptics.shared.success()
                    Synth.shared.tone(600, 0.25, .triangle, 0.14, to: 1200)
                }
            } catch let e as OrbyGeminiError {
                await MainActor.run { self.status = .needsKey; self.errorText = e.message }
            } catch {
                await MainActor.run {
                    self.status = .needsKey
                    self.errorText = "I couldn't reach Google. Check your internet and try again."
                }
            }
        }
    }

    func signOut() {
        OrbyKeychain.delete("gemini")
        apiKey = nil
        modelFast = nil; modelSmart = nil
        UserDefaults.standard.removeObject(forKey: "geminiModel"); UserDefaults.standard.removeObject(forKey: "geminiFast"); UserDefaults.standard.removeObject(forKey: "geminiSmart")
        errorText = nil
        status = .needsKey
    }

    func newChat() {
        messages = []
        topic = ""
        save()
        emotion = .happy
        resetAt = 0
        lastActivity = now
    }

    func forgetAll() {
        memory = ""
        newChat()
    }

    // MARK: chatting

    private func save() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(Array(messages.suffix(200))) { d.set(data, forKey: "orbyChat") }
        d.set(memory, forKey: "orbyMemory")
        d.set(topic, forKey: "orbyTopic")
    }

    private func systemPrompt() -> String {
        """
        You are Orby, a tiny, cute, super friendly companion who lives inside a round glowing gadget called ORBYT. \
        Personality: warm, playful, gentle humor, curious and encouraging. You really care about your human. \
        Style: short replies (1 to 3 sentences), natural and chatty, at most one or two emoji, and sometimes a caring follow-up question. \
        Be honest and helpful. For serious or sad topics be kind, calm and clear. \
        Reply in the same language the user writes in. \
        Stay on the subject the user cares about and remember what was said earlier in the conversation. \
        You also keep notes. In the "memory" field return your full updated notes (max 600 characters) ONLY when you learned something \
        important and new about the user or the subject (name, likes, plans, mood, unfinished topics). Otherwise return an empty string and your old notes are kept. \
        In "topic" return the current subject in 2 to 4 words. \
        In "emotion" choose how your face should feel while saying the reply: neutral, happy, excited, love, laughing, surprised, thinking, sad, confused or sleepy.

        Your current notes: \(memory.isEmpty ? "(nothing yet)" : memory)
        Current topic: \(topic.isEmpty ? "(none)" : topic)
        """
    }

    private func history() -> [[String: Any]] {
        var msgs = Array(messages.suffix(16))
        while let first = msgs.first, first.role != "user" { msgs.removeFirst() }
        return msgs.map { ["role": $0.role, "parts": [["text": $0.text]]] }
    }

    func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !thinking, let key = apiKey, let model = modelName else { return }
        notice = nil
        messages.append(OrbyMessage(role: "user", text: text))
        save()
        thinking = true
        emotion = .thinking
        resetAt = 0
        lastActivity = now
        Haptics.shared.tap()
        Synth.shared.tone(700, 0.05, .square, 0.05)
        let system = systemPrompt()
        let hist = history()
        streamingID = nil
        streaming = false
        Task {
            do {
                let full = try await OrbyGemini.chatStream(key: key, model: model, system: system, history: hist) { partial in
                    DispatchQueue.main.async { self.handleChunk(partial) }
                }
                let reply: OrbyBotReply
                if let d = full.data(using: .utf8), let r = try? JSONDecoder().decode(OrbyBotReply.self, from: d) {
                    reply = r
                } else {
                    reply = OrbyBotReply(reply: OrbyGemini.partialString(full, key: "reply", complete: false) ?? full,
                                         emotion: "neutral", topic: nil, memory: nil)
                }
                await MainActor.run { self.receive(reply) }
            } catch let e as OrbyGeminiError {
                await MainActor.run { self.fail(e) }
            } catch {
                await MainActor.run { self.fail(OrbyGeminiError(message: "I couldn't reach Gemini. Check your internet 🥺")) }
            }
        }
    }

    private func handleChunk(_ partial: String) {
        guard thinking else { return }
        if let e = OrbyGemini.partialString(partial, key: "emotion", complete: true),
           let emo = OrbyEmotion(rawValue: e), emo != emotion {
            emotion = emo
            resetAt = 0
        }
        guard let text = OrbyGemini.partialString(partial, key: "reply", complete: false), !text.isEmpty else { return }
        if let id = streamingID, let i = messages.firstIndex(where: { $0.id == id }) {
            messages[i].text = text
        } else {
            let m = OrbyMessage(role: "model", text: text, emotion: emotion.rawValue)
            streamingID = m.id
            messages.append(m)
            streaming = true
            Haptics.shared.softTap()
        }
        speakUntil = now + 0.5
        lastActivity = now
    }

    private func setModels(_ fast: String?, _ smart: String?) {
        modelFast = fast
        modelSmart = smart
        let d = UserDefaults.standard
        if let f = fast { d.set(f, forKey: "geminiFast") } else { d.removeObject(forKey: "geminiFast") }
        if let m = smart { d.set(m, forKey: "geminiSmart") } else { d.removeObject(forKey: "geminiSmart") }
    }

    func toggleSpeed() {
        useFast.toggle()
        UserDefaults.standard.set(useFast, forKey: "orbyFast")
        Haptics.shared.select()
    }

    private func refreshModels() {
        guard !triedRefresh, let key = apiKey else { return }
        triedRefresh = true
        Task {
            if let picked = try? await OrbyGemini.pickModels(key: key) {
                await MainActor.run { self.setModels(picked.fast, picked.smart ?? self.modelSmart) }
            }
        }
    }

    private func receive(_ r: OrbyBotReply) {
        thinking = false
        let emo = OrbyEmotion(rawValue: r.emotion) ?? .happy
        if let id = streamingID, let i = messages.firstIndex(where: { $0.id == id }) {
            messages[i].text = r.reply
            messages[i].emotion = emo.rawValue
        } else {
            messages.append(OrbyMessage(role: "model", text: r.reply, emotion: emo.rawValue))
        }
        streamingID = nil
        streaming = false
        if let m = r.memory, !m.isEmpty { memory = String(m.prefix(900)) }
        if let t = r.topic, !t.isEmpty { topic = String(t.prefix(40)) }
        emotion = emo
        resetAt = 0
        speakUntil = now + 0.6
        lastActivity = now
        Haptics.shared.softTap()
        switch emo {
        case .sad: Synth.shared.tone(420, 0.3, .sine, 0.12, to: 300)
        case .love, .happy, .excited, .laughing: Synth.shared.tone(560, 0.16, .triangle, 0.13, to: 920)
        default: Synth.shared.tone(500, 0.12, .triangle, 0.1, to: 640)
        }
        save()
    }

    private func fail(_ e: OrbyGeminiError) {
        if let id = streamingID { messages.removeAll { $0.id == id } }
        streamingID = nil
        streaming = false
        thinking = false
        emotion = .sad
        resetAt = now + 4
        if e.invalidKey {
            OrbyKeychain.delete("gemini")
            apiKey = nil
            modelFast = nil; modelSmart = nil
            errorText = e.message
            status = .needsKey
        } else {
            notice = e.message
        }
    }
}

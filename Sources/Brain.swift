import Foundation

struct ChatTurn {
    let fromUser: Bool
    let text: String
}

struct BrainReply {
    var speech: String
    var emotion: String
    var action: String
    var light: String
    var remember: String
}

enum BrainError: LocalizedError {
    case noKey
    case http(Int, String)
    case empty
    case network(String)

    /// Frase curta para o robô falar.
    var spoken: String {
        switch self {
        case .noKey: return "Ainda não tenho uma chave de inteligência artificial."
        case .http(let code, _):
            switch code {
            case 400: return "A inteligência artificial recusou o pedido. Confira o nome do modelo nos ajustes."
            case 401, 403: return "A chave da inteligência artificial parece inválida."
            case 404: return "Não achei esse modelo de inteligência artificial. Confira o nome nos ajustes."
            case 429: return "Atingi o limite de uso da inteligência artificial. Tente daqui a pouco."
            default: return "A inteligência artificial deu um erro \(code)."
            }
        case .empty: return "Fiquei sem palavras. Pode repetir?"
        case .network: return "Estou sem internet, eu acho."
        }
    }

    var errorDescription: String? {
        switch self {
        case .http(let code, let msg): return "Erro \(code): \(msg)"
        case .network(let msg): return "Rede: \(msg)"
        default: return spoken
        }
    }
}

/// Fala com a IA escolhida (Google Gemini ou OpenAI) usando a sua própria chave.
final class Brain {
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 45
        return URLSession(configuration: c)
    }()

    func ask(provider: AIProvider, key: String, model: String, system: String,
             history: [ChatTurn], user: String, image: Data?,
             completion: @escaping (Result<BrainReply, Error>) -> Void) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else {
            completion(.failure(BrainError.noKey))
            return
        }
        let done: (Result<String, Error>) -> Void = { result in
            switch result {
            case .success(let text): completion(.success(Brain.interpret(text)))
            case .failure(let e): completion(.failure(e))
            }
        }
        switch provider {
        case .openai:
            let full = openAIRequest(key: k, body: openAIBody(model: model, system: system, history: history, user: user, image: image, minimal: false))
            let minimal = openAIRequest(key: k, body: openAIBody(model: model, system: system, history: history, user: user, image: image, minimal: true))
            send(full, retry: minimal, parse: Brain.parseOpenAI, completion: done)
        case .gemini:
            let full = geminiRequest(key: k, model: model, body: geminiBody(system: system, history: history, user: user, image: image, minimal: false))
            let minimal = geminiRequest(key: k, model: model, body: geminiBody(system: system, history: history, user: user, image: image, minimal: true))
            send(full, retry: minimal, parse: Brain.parseGemini, completion: done)
        }
    }

    // MARK: OpenAI (Responses API)

    private func openAIBody(model: String, system: String, history: [ChatTurn], user: String, image: Data?, minimal: Bool) -> [String: Any] {
        var input: [[String: Any]] = history.map { turn in
            ["role": turn.fromUser ? "user" : "assistant", "content": turn.text]
        }
        var content: [[String: Any]] = [["type": "input_text", "text": user]]
        if let img = image {
            content.append(["type": "input_image", "image_url": "data:image/jpeg;base64," + img.base64EncodedString()])
        }
        input.append(["role": "user", "content": content])
        var body: [String: Any] = [
            "model": model,
            "instructions": system,
            "input": input,
            "max_output_tokens": 1500
        ]
        if !minimal {
            body["reasoning"] = ["effort": "low"]
            body["text"] = ["format": ["type": "json_object"]]
        }
        return body
    }

    private func openAIRequest(key: String, body: [String: Any]) -> URLRequest {
        var r = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        r.httpMethod = "POST"
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return r
    }

    static func parseOpenAI(_ json: [String: Any]) -> String {
        var out = ""
        for item in json["output"] as? [[String: Any]] ?? [] where (item["type"] as? String) == "message" {
            for c in item["content"] as? [[String: Any]] ?? [] {
                if let t = c["text"] as? String { out += t }
            }
        }
        if out.isEmpty, let t = json["output_text"] as? String { out = t }
        return out
    }

    // MARK: Google Gemini

    private func geminiBody(system: String, history: [ChatTurn], user: String, image: Data?, minimal: Bool) -> [String: Any] {
        var contents: [[String: Any]] = history.map { turn in
            ["role": turn.fromUser ? "user" : "model", "parts": [["text": turn.text]]]
        }
        var parts: [[String: Any]] = [["text": user]]
        if let img = image {
            parts.append(["inlineData": ["mimeType": "image/jpeg", "data": img.base64EncodedString()]])
        }
        contents.append(["role": "user", "parts": parts])
        var body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": contents
        ]
        if !minimal {
            let config: [String: Any] = [
                "responseMimeType": "application/json",
                "temperature": 0.9,
                "maxOutputTokens": 1500
            ]
            body["generationConfig"] = config
        }
        return body
    }

    private func geminiRequest(key: String, model: String, body: [String: Any]) -> URLRequest {
        let m = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        var r = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(m):generateContent")!)
        r.httpMethod = "POST"
        r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return r
    }

    static func parseGemini(_ json: [String: Any]) -> String {
        guard let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else { return "" }
        var out = ""
        for p in parts {
            if (p["thought"] as? Bool) == true { continue }
            if let t = p["text"] as? String { out += t }
        }
        return out
    }

    // MARK: Envio

    private func send(_ req: URLRequest, retry: URLRequest?, parse: @escaping ([String: Any]) -> String,
                      completion: @escaping (Result<String, Error>) -> Void) {
        session.dataTask(with: req) { data, response, error in
            if let error = error {
                DispatchQueue.main.async { completion(.failure(BrainError.network(error.localizedDescription))) }
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: data ?? Data())) as? [String: Any] ?? [:]
            if code == 400, let retry = retry {
                // Alguns modelos não aceitam as opções extras: tenta de novo no modo simples.
                self.send(retry, retry: nil, parse: parse, completion: completion)
                return
            }
            guard (200..<300).contains(code) else {
                let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "sem detalhes"
                DispatchQueue.main.async { completion(.failure(BrainError.http(code, message))) }
                return
            }
            let text = parse(json)
            DispatchQueue.main.async {
                completion(text.isEmpty ? .failure(BrainError.empty) : .success(text))
            }
        }.resume()
    }

    // MARK: Interpretação da resposta

    static func interpret(_ raw: String) -> BrainReply {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let a = s.firstIndex(of: "{"), let b = s.lastIndex(of: "}"), a < b {
            let sub = String(s[a...b])
            if let d = (try? JSONSerialization.jsonObject(with: Data(sub.utf8))) as? [String: Any] {
                let fala = (d["fala"] as? String) ?? (d["resposta"] as? String) ?? (d["speech"] as? String) ?? ""
                let emocao = (d["emocao"] as? String) ?? (d["emoção"] as? String) ?? "neutro"
                let acao = (d["acao"] as? String) ?? (d["ação"] as? String) ?? "nenhuma"
                let luz = (d["luz"] as? String) ?? "manter"
                let lembrar = (d["lembrar"] as? String) ?? ""
                if !fala.isEmpty {
                    return BrainReply(speech: clean(fala), emotion: emocao.lowercased(), action: acao.lowercased(),
                                      light: luz.lowercased(), remember: lembrar)
                }
            }
        }
        return BrainReply(speech: clean(s), emotion: "neutro", action: "nenhuma", light: "manter", remember: "")
    }

    static func clean(_ s: String) -> String {
        var t = s
        for mark in ["**", "*", "#", "`", "_"] {
            t = t.replacingOccurrences(of: mark, with: "")
        }
        let scalars = t.unicodeScalars.filter { !$0.properties.isEmojiPresentation }
        t = String(String.UnicodeScalarView(scalars))
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

import Foundation

struct ChatTurn {
    let fromUser: Bool
    let text: String
}

struct BrainReply {
    var speech: String
    var emotion: String = "neutro"
    var action: String = "nenhuma"
    var light: String = "manter"
    var remember: String = ""
    var timerSeconds: Int = 0
    var reminderText: String = ""
    var reminderWhen: String = ""
    var home: String = ""
    var game: String = ""
    var searched = false
    // 3.0
    var eventTitle = ""
    var eventStart = ""
    var eventEnd = ""
    var listName = ""
    var listAdd: [String] = []
    var listRemove: [String] = []
    var listClear = false
    var alarmWhen = ""
    var modeCommand = ""
    // 3.1: comandos para aparelhos do Smart Life
    var devices: [(id: String, props: [String: Any])] = []
}

/// Guarda se a resposta veio de uma pesquisa no Google.
final class SearchInfo {
    var grounded = false
    var queries: [String] = []
}

enum BrainError: LocalizedError {
    case noKey
    case http(Int, String)
    case empty
    case network(String)
    /// 4.0: todos os modelos grátis já gastaram a cota de hoje.
    case quota
    /// 4.0: o Google disse que a chave não vale.
    case badKey

    /// Frase curta para o robô falar.
    var spoken: String {
        switch self {
        case .noKey: return "Ainda não tenho uma chave de inteligência artificial."
        case .http(let code, _):
            switch code {
            case 429: return "Usei toda a minha cota grátis por agora. Daqui a pouco eu volto."
            case 401, 403: return "A minha chave do Google parece errada. Confira nos ajustes."
            default: return "Deu um probleminha. Pode falar de novo?"
            }
        case .empty: return "Fiquei sem palavras. Pode repetir?"
        case .network: return "Estou sem internet, eu acho."
        case .quota: return "Acabou a minha cota grátis de inteligência de hoje. Ela volta às \(Quota.resetHour)."
        case .badKey: return "A minha chave do Google parece errada. Confira nos ajustes."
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
    /// Motivo da última vez que a pesquisa/opções extras foram recusadas (para diagnóstico).
    static var lastFallbackReason = ""
    /// 4.0: qual modelo respondeu por último e quanto demorou (para o relatório).
    static var lastModel = ""
    static var lastSeconds: TimeInterval = 0

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 45
        return URLSession(configuration: c)
    }()

    func ask(provider: AIProvider, key: String, model: String, system: String,
             history: [ChatTurn], user: String, image: Data?, search: Bool = false,
             completion: @escaping (Result<BrainReply, Error>) -> Void) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else {
            completion(.failure(BrainError.noKey))
            return
        }
        let info = SearchInfo()
        let done: (Result<String, Error>) -> Void = { result in
            switch result {
            case .success(let text):
                var reply = Brain.interpret(text)
                reply.searched = info.grounded
                completion(.success(reply))
            case .failure(let e):
                completion(.failure(e))
            }
        }
        switch provider {
        case .openai:
            let full = openAIRequest(key: k, body: openAIBody(model: model, system: system, history: history, user: user, image: image, minimal: false))
            let minimal = openAIRequest(key: k, body: openAIBody(model: model, system: system, history: history, user: user, image: image, minimal: true))
            send(full, retry: minimal, model: nil, parse: Brain.parseOpenAI) { result, _ in
                if case .failure(let e) = result { Diag.log("Cérebro OpenAI \(model): \(e.localizedDescription)") }
                done(result)
            }
        case .gemini:
            // 4.0: se um modelo estourar a cota ou falhar, passa sozinho para o próximo.
            let models = Quota.shared.chain(first: model)
            guard !models.isEmpty else {
                Diag.log("Cérebro: todos os modelos estão pausados (\(Quota.shared.pausedSummary))")
                completion(.failure(BrainError.quota))
                return
            }
            askGemini(models: models, index: 0, key: k, system: system, history: history, user: user,
                      image: image, search: search, info: info, lastError: nil, done: done)
        }
    }

    private func askGemini(models: [String], index: Int, key: String, system: String, history: [ChatTurn],
                           user: String, image: Data?, search: Bool, info: SearchInfo, lastError: Error?,
                           done: @escaping (Result<String, Error>) -> Void) {
        guard index < models.count else {
            if let b = lastError as? BrainError, case .http(let code, _) = b, code != 429 {
                done(.failure(b))
            } else if let b = lastError as? BrainError, case .network = b {
                done(.failure(b))
            } else {
                done(.failure(BrainError.quota))
            }
            return
        }
        let model = models[index]
        let full = geminiRequest(key: key, model: model, body: geminiBody(model: model, system: system, history: history, user: user, image: image, minimal: false, search: search))
        let minimal = geminiRequest(key: key, model: model, body: geminiBody(model: model, system: system, history: history, user: user, image: image, minimal: true, search: false))
        let started = Date()
        send(full, retry: minimal, model: model, parse: { json in
            info.grounded = Brain.wasGrounded(json)
            return Brain.parseGemini(json)
        }) { [weak self] result, verdict in
            guard let self = self else { return }
            switch result {
            case .success:
                Quota.shared.used(model)
                Brain.lastModel = model
                Brain.lastSeconds = Date().timeIntervalSince(started)
                done(result)
            case .failure(let e):
                Diag.log("Cérebro \(model): \(e.localizedDescription)")
                if verdict == .tryNext {
                    self.askGemini(models: models, index: index + 1, key: key, system: system, history: history,
                                   user: user, image: image, search: search, info: info, lastError: e, done: done)
                } else if verdict == .badKey {
                    done(.failure(BrainError.badKey))
                } else {
                    done(.failure(e))
                }
            }
        }
    }

    /// A resposta usou a pesquisa do Google?
    static func wasGrounded(_ json: [String: Any]) -> Bool {
        guard let cands = json["candidates"] as? [[String: Any]], let first = cands.first,
              let meta = first["groundingMetadata"] as? [String: Any] else { return false }
        let queries = meta["webSearchQueries"] as? [Any] ?? []
        let chunks = meta["groundingChunks"] as? [Any] ?? []
        return !queries.isEmpty || !chunks.isEmpty || meta["searchEntryPoint"] != nil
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

    private func geminiBody(model: String = "", system: String, history: [ChatTurn], user: String, image: Data?, minimal: Bool, search: Bool) -> [String: Any] {
        // 4.0: junta falas seguidas do mesmo lado e começa sempre pela pessoa (os modelos novos recusam o resto).
        var merged: [(user: Bool, text: String)] = []
        for turn in history {
            let t = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            if merged.isEmpty && !turn.fromUser { continue }
            if let last = merged.last, last.user == turn.fromUser {
                merged[merged.count - 1].text += "\n" + t
            } else {
                merged.append((user: turn.fromUser, text: t))
            }
        }
        var userText = user
        if let last = merged.last, last.user {
            userText = last.text + "\n" + user
            merged.removeLast()
        }
        var contents: [[String: Any]] = merged.map { turn in
            ["role": turn.user ? "user" : "model", "parts": [["text": turn.text]]]
        }
        var parts: [[String: Any]] = [["text": userText]]
        if let img = image {
            parts.append(["inlineData": ["mimeType": "image/jpeg", "data": img.base64EncodedString()]])
        }
        contents.append(["role": "user", "parts": parts])
        var body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": contents
        ]
        if !minimal {
            // Com pesquisa, não força o modo JSON (alguns modelos não aceitam os dois juntos);
            // o robô extrai o JSON do texto de qualquer jeito.
            // 4.0: modelos Gemini 3 ignoram "temperature"; no 3.8 Flash, pensar pouco deixa a resposta bem mais rápida.
            var config: [String: Any] = ["maxOutputTokens": 4000]
            if model.contains("3.8-flash") && !model.contains("lite") {
                config["thinkingConfig"] = ["thinkingLevel": "low"]
            }
            if !search { config["responseMimeType"] = "application/json" }
            body["generationConfig"] = config
        }
        if search {
            let tool: [String: Any] = ["google_search": [String: Any]()]
            body["tools"] = [tool]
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

    /// Faz o pedido. `model` (só no Gemini) liga o controle de cota: em erro, diz se vale tentar outro modelo.
    private func send(_ req: URLRequest, retry: URLRequest?, model: String?, parse: @escaping ([String: Any]) -> String,
                      completion: @escaping (Result<String, Error>, Quota.Verdict) -> Void) {
        session.dataTask(with: req) { data, response, error in
            if let error = error {
                let ns = error as NSError
                // Demorou demais: vale tentar o modelo seguinte (mais rápido). Sem internet: não adianta.
                let verdict: Quota.Verdict = (ns.code == NSURLErrorTimedOut && model != nil) ? .tryNext : .giveUp
                if verdict == .tryNext, let m = model {
                    Quota.shared.block(m, until: Date().addingTimeInterval(120), reason: "demorou demais")
                }
                DispatchQueue.main.async { completion(.failure(BrainError.network(error.localizedDescription)), verdict) }
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let raw = String(data: data ?? Data(), encoding: .utf8) ?? ""
            let json = (try? JSONSerialization.jsonObject(with: data ?? Data())) as? [String: Any] ?? [:]
            if (code == 400 || code == 403 || code == 429), let retry = retry {
                // Alguns modelos/contas não aceitam as opções extras (ex.: pesquisa): tenta no modo simples.
                let msg = ((json["error"] as? [String: Any])?["message"] as? String) ?? "erro \(code)"
                Brain.lastFallbackReason = "Erro \(code): \(msg)"
                self.send(retry, retry: nil, model: model, parse: parse, completion: completion)
                return
            }
            guard (200..<300).contains(code) else {
                let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "sem detalhes"
                var verdict: Quota.Verdict = .giveUp
                if let m = model {
                    verdict = Quota.shared.handle(model: m, code: code, body: raw)
                } else if code == 401 {
                    verdict = .badKey
                }
                DispatchQueue.main.async { completion(.failure(BrainError.http(code, message)), verdict) }
                return
            }
            let text = parse(json)
            DispatchQueue.main.async {
                // Resposta vazia (às vezes por filtro do modelo): o próximo modelo pode responder.
                completion(text.isEmpty ? .failure(BrainError.empty) : .success(text), text.isEmpty && model != nil ? .tryNext : .giveUp)
            }
        }.resume()
    }

    // MARK: Transcrição (reserva quando o Ditado do iPhone está desligado)

    func transcribe(key: String, model: String, wav: Data, english: Bool, completion: @escaping (String) -> Void) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else {
            completion("")
            return
        }
        let lang = english ? "em inglês ou em português" : "em português do Brasil"
        let prompt = "Transcreva exatamente o que a pessoa falou neste áudio (\(lang)). Responda somente com as palavras faladas, sem aspas, sem explicações. Se não houver fala, responda apenas: -"
        let parts: [[String: Any]] = [
            ["text": prompt],
            ["inlineData": ["mimeType": "audio/wav", "data": wav.base64EncodedString()]]
        ]
        let body: [String: Any] = [
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": ["temperature": 0, "maxOutputTokens": 400]
        ]
        transcribeTry(models: Quota.shared.chain(first: model), index: 0, key: k, body: body, completion: completion)
    }

    private func transcribeTry(models: [String], index: Int, key: String, body: [String: Any], completion: @escaping (String) -> Void) {
        guard index < models.count else {
            DispatchQueue.main.async { completion("") }
            return
        }
        let model = models[index]
        let req = geminiRequest(key: key, model: model, body: body)
        session.dataTask(with: req) { [weak self] data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            var text = ""
            if code == 200, let json = (try? JSONSerialization.jsonObject(with: data ?? Data())) as? [String: Any] {
                Quota.shared.used(model)
                text = Brain.parseGemini(json).trimmingCharacters(in: .whitespacesAndNewlines)
                text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
                if text == "-" || text.count < 2 { text = "" }
            } else if error == nil {
                let raw = String(data: data ?? Data(), encoding: .utf8) ?? ""
                Diag.log("Transcrição \(model): erro \(code) \(raw.prefix(160))")
                if Quota.shared.handle(model: model, code: code, body: raw) == .tryNext {
                    self?.transcribeTry(models: models, index: index + 1, key: key, body: body, completion: completion)
                    return
                }
            } else if let e = error {
                Diag.log("Transcrição \(model): \(e.localizedDescription)")
            }
            let result = text
            DispatchQueue.main.async { completion(result) }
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
                let lembrar = (d["memoria"] as? String) ?? (d["memória"] as? String) ?? (d["lembrar"] as? String) ?? ""
                if !fala.isEmpty {
                    var r = BrainReply(speech: clean(fala), emotion: emocao.lowercased(), action: acao.lowercased(),
                                       light: luz.lowercased(), remember: lembrar)
                    r.timerSeconds = number(d["timer_segundos"])
                    r.reminderText = (d["lembrete_texto"] as? String) ?? ""
                    r.reminderWhen = (d["lembrete_quando"] as? String) ?? ""
                    r.home = (d["casa"] as? String) ?? ""
                    r.game = ((d["jogo"] as? String) ?? "").lowercased()
                    r.eventTitle = text(d["evento_titulo"])
                    r.eventStart = text(d["evento_inicio"])
                    r.eventEnd = text(d["evento_fim"])
                    r.listName = text(d["lista"])
                    r.listAdd = strings(d["lista_adicionar"])
                    r.listRemove = strings(d["lista_remover"])
                    r.listClear = flag(d["lista_limpar"])
                    r.alarmWhen = text(d["alarme_quando"])
                    r.modeCommand = text(d["modo"]).lowercased()
                    for item in (d["dispositivos"] as? [Any]) ?? [] {
                        guard let c = item as? [String: Any] else { continue }
                        let id = text(c["id"] ?? c["dispositivo"] ?? c["aparelho"])
                        let props = (c["propriedades"] as? [String: Any]) ?? (c["props"] as? [String: Any]) ?? [:]
                        if !id.isEmpty && !props.isEmpty { r.devices.append((id: id, props: props)) }
                    }
                    return r
                }
            }
        }
        return BrainReply(speech: clean(s))
    }

    static func text(_ v: Any?) -> String {
        if let s = v as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    /// Aceita ["leite", "pão"] ou "leite, pão".
    static func strings(_ v: Any?) -> [String] {
        if let a = v as? [Any] {
            return a.map { text($0) }.filter { !$0.isEmpty }
        }
        let s = text(v)
        guard !s.isEmpty else { return [] }
        return s.components(separatedBy: CharacterSet(charactersIn: ",;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func flag(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        let s = text(v).lowercased()
        return s == "true" || s == "sim" || s == "1"
    }

    static func number(_ v: Any?) -> Int {
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d) }
        if let s = v as? String { return Int(s.trimmingCharacters(in: .whitespaces)) ?? 0 }
        return 0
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

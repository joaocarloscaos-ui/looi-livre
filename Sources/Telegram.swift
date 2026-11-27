import Foundation

/// Envia avisos do modo vigia para o seu Telegram (pelo seu próprio bot, criado no @BotFather).
enum Telegram {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 40
        return URLSession(configuration: c)
    }()

    private static func url(_ token: String, _ method: String) -> URL? {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        return URL(string: "https://api.telegram.org/bot\(t)/\(method)")
    }

    private static func result(_ data: Data?, _ response: URLResponse?, _ error: Error?) -> (Bool, String) {
        if let e = error { return (false, "Sem conexão: \(e.localizedDescription)") }
        let json = (try? JSONSerialization.jsonObject(with: data ?? Data())) as? [String: Any] ?? [:]
        if (json["ok"] as? Bool) == true { return (true, "Enviado!") }
        let desc = (json["description"] as? String) ?? "erro \((response as? HTTPURLResponse)?.statusCode ?? 0)"
        return (false, desc)
    }

    static func sendMessage(token: String, chat: String, text: String, done: ((Bool, String) -> Void)? = nil) {
        guard let u = url(token, "sendMessage") else {
            done?(false, "Falta o token do bot")
            return
        }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["chat_id": chat, "text": text])
        session.dataTask(with: r) { data, response, error in
            let res = result(data, response, error)
            DispatchQueue.main.async { done?(res.0, res.1) }
        }.resume()
    }

    static func sendPhoto(token: String, chat: String, jpeg: Data, caption: String, done: ((Bool, String) -> Void)? = nil) {
        guard let u = url(token, "sendPhoto") else {
            done?(false, "Falta o token do bot")
            return
        }
        let boundary = "LooiLivre\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("chat_id", chat)
        field("caption", caption)
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"photo\"; filename=\"looi.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8))
        body.append(jpeg)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        r.httpBody = body
        session.dataTask(with: r) { data, response, error in
            let res = result(data, response, error)
            DispatchQueue.main.async { done?(res.0, res.1) }
        }.resume()
    }

    /// Descobre o número do seu chat: mande qualquer mensagem para o seu bot antes.
    static func findChat(token: String, done: @escaping (String?, String) -> Void) {
        guard let u = url(token, "getUpdates") else {
            done(nil, "Cole o token do bot primeiro.")
            return
        }
        session.dataTask(with: u) { data, response, error in
            var chat: String?
            var msg = "Não achei nenhuma mensagem. Abra o seu bot no Telegram, toque em Iniciar (ou mande \"oi\") e tente de novo."
            if let e = error {
                msg = "Sem conexão: \(e.localizedDescription)"
            } else if let json = (try? JSONSerialization.jsonObject(with: data ?? Data())) as? [String: Any] {
                if (json["ok"] as? Bool) != true {
                    msg = (json["description"] as? String) ?? "Token inválido."
                } else {
                    let updates = json["result"] as? [[String: Any]] ?? []
                    for upd in updates.reversed() {
                        let m = (upd["message"] as? [String: Any]) ?? (upd["edited_message"] as? [String: Any])
                        if let c = m?["chat"] as? [String: Any], let id = c["id"] {
                            chat = "\(id)"
                            let name = (c["first_name"] as? String) ?? (c["title"] as? String) ?? ""
                            msg = "Achei o chat de \(name.isEmpty ? "você" : name)!"
                            break
                        }
                    }
                }
            }
            let foundChat = chat
            let message = msg
            DispatchQueue.main.async { done(foundChat, message) }
        }.resume()
    }
}

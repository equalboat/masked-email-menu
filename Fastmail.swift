import Foundation

/// JMAP capability URI for Fastmail Masked Email.
let maskedEmailCapability = "https://www.fastmail.com/dev/maskedemail"

private let coreCapability = "urn:ietf:params:jmap:core"
private let defaultSessionURL = URL(string: "https://api.fastmail.com/jmap/session")!

/// A human-readable error surfaced to the menu bar UI.
struct FastmailError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

/// Minimal JMAP client for creating Fastmail Masked Email addresses.
struct FastmailClient: Sendable {
    var token: String
    var sessionURL: URL = defaultSessionURL

    /// No cache: cached requests can carry the Authorization header to disk.
    private static let urlSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    /// Creates a mask and returns its email address.
    func create(forDomain: String, description: String) async throws -> String {
        let session = try await loadSession()
        return try await createAddress(
            apiURL: session.apiURL,
            accountID: session.accountID,
            forDomain: forDomain,
            description: description
        )
    }

    // MARK: - Session

    private func loadSession() async throws -> (apiURL: URL, accountID: String) {
        var request = URLRequest(url: sessionURL, timeoutInterval: 30)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, http) = try await perform(request)

        switch http.statusCode {
        case 200:
            break
        case 401, 403:
            throw FastmailError(
                "Fastmail rejected the API token. Use “Set API Token…” to paste a token with Masked Email access."
            )
        default:
            throw FastmailError("Fastmail returned HTTP \(http.statusCode) while checking the session.")
        }

        struct SessionResponse: Decodable {
            let apiUrl: String
            let primaryAccounts: [String: String]?
        }

        let session: SessionResponse
        do {
            session = try JSONDecoder().decode(SessionResponse.self, from: data)
        } catch {
            throw FastmailError("Fastmail sent an unexpected session response.")
        }

        guard let apiURL = URL(string: session.apiUrl) else {
            throw FastmailError("Fastmail sent an invalid API URL.")
        }
        guard let accountID = session.primaryAccounts?[maskedEmailCapability], !accountID.isEmpty else {
            throw FastmailError(
                "This account doesn’t have Masked Email access. Check that the API token includes the Masked Email scope."
            )
        }
        return (apiURL, accountID)
    }

    // MARK: - Create

    private func createAddress(
        apiURL: URL,
        accountID: String,
        forDomain: String,
        description: String
    ) async throws -> String {
        var mask: [String: Any] = ["state": "enabled"]
        if !forDomain.isEmpty {
            mask["forDomain"] = forDomain
        }
        if !description.isEmpty {
            mask["description"] = description
        }

        let arguments: [String: Any] = [
            "accountId": accountID,
            "create": ["new": mask],
        ]
        let body: [String: Any] = [
            "using": [coreCapability, maskedEmailCapability],
            "methodCalls": [["MaskedEmail/set", arguments, "0"]],
        ]

        var request = URLRequest(url: apiURL, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            throw FastmailError("Could not encode the Masked Email request.")
        }

        let (data, http) = try await perform(request)

        if http.statusCode == 401 || http.statusCode == 403 {
            throw FastmailError(
                "Fastmail rejected the API token. Use “Set API Token…” to paste a token with Masked Email access."
            )
        }
        guard http.statusCode == 200 else {
            throw FastmailError("Fastmail returned HTTP \(http.statusCode) while creating the address.")
        }

        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let responses = root["methodResponses"] as? [[Any]],
            let first = responses.first,
            first.count >= 2,
            let name = first[0] as? String,
            let args = first[1] as? [String: Any]
        else {
            throw FastmailError("Fastmail sent an unexpected response.")
        }

        if name == "error" {
            throw FastmailError("Fastmail couldn’t create the address: \(serverReason(args))")
        }

        guard name == "MaskedEmail/set" else {
            throw FastmailError("Fastmail sent an unexpected response (\(name)).")
        }

        if let notCreated = args["notCreated"] as? [String: [String: Any]],
           let failure = notCreated["new"] {
            throw FastmailError("Fastmail couldn’t create the address: \(serverReason(failure))")
        }

        guard
            let created = args["created"] as? [String: [String: Any]],
            let newMask = created["new"],
            let email = newMask["email"] as? String,
            !email.isEmpty
        else {
            throw FastmailError("Fastmail didn’t return the new address.")
        }

        return email
    }

    /// The server's description, falling back to its error type.
    private func serverReason(_ args: [String: Any]) -> String {
        if let description = args["description"] as? String, !description.isEmpty {
            return description
        }
        if let type = args["type"] as? String, !type.isEmpty {
            return type
        }
        return "unknown error"
    }

    // MARK: - Transport

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.urlSession.data(for: request)
        } catch let error as URLError {
            throw FastmailError("Network error: \(error.localizedDescription)")
        } catch {
            throw FastmailError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw FastmailError("Fastmail sent an unexpected HTTP response.")
        }
        return (data, http)
    }
}

/// Turns whatever the user typed into a Fastmail `forDomain` and `description`.
func maskedEmailLabel(_ input: String) -> (forDomain: String, description: String) {
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return ("", "") }

    func stripWWW(_ host: String) -> String {
        host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    let hasScheme = text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://")
    if hasScheme {
        if let url = URL(string: text),
           let scheme = url.scheme?.lowercased(),
           let host = url.host(), !host.isEmpty {
            return ("\(scheme)://\(host)", stripWWW(host))
        }
        return ("", text)
    }

    let looksLikeDomain = !text.contains(where: \.isWhitespace) && text.contains(".")
    if looksLikeDomain, let url = URL(string: "https://" + text), let host = url.host(), host.contains(".") {
        return ("https://" + host, stripWWW(host))
    }

    return ("", text)
}

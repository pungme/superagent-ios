import Foundation

extension Connection {
    /// Same request-by-ID API used by #773. The existing card owns authentication and answers.
    func secureCard(id: String) async throws -> SecureAsk {
        struct Card: Decodable { var ask: SecureAsk }
        let card = try await rpc("approval.card", .object(["id": .string(id)]), as: Card.self)
        guard card.ask.id == id else { throw RpcError(code: "gone", message: "This request is no longer waiting.") }
        return card.ask
    }
}

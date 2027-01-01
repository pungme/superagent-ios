import Foundation
import Observation

/// Phone work package D. Project panels: files, board, contacts, browser and simulator (rows 14, 15, 16, 20, 24).
/// The Mac's side is desktop `main/companion/panels-rpc.ts`.

/// What this package keeps while the app runs. An extension cannot hold properties of its own, so
/// they go here and `Connection.panelsState` holds the one copy.
@MainActor
@Observable
final class PanelsState {
    /// The conversation a simulator is being picked for. A menu cannot hold a sheet, so PanelsLayer shows it.
    var pickingSim: SimPick?
    /// The conversation that asked for a simulator: it comes on screen when it is there, even if one was put away before.
    var simWanted: String?
    #if DEBUG
    @ObservationIgnored var harness = PanelsHarness()
    #endif
}

struct SimPick: Identifiable, Hashable { let id: String }

extension Connection {
    /// How much of this package the Mac answers (`machine.packages.panels`). 0 from a Mac from before:
    /// show nothing of it and ask nothing.
    var panelsLevel: Int { info?.packages?.panels ?? 0 }

    /// `panels.*`, through one door, so the harness's stand-in Mac answers them too.
    private func panels<T: Decodable>(_ method: String, _ params: [String: JSONValue], as type: T.Type = JSONValue.self) async throws -> T {
        #if DEBUG
        if machine.id == "harness" {
            return try JSONDecoder().decode(T.self, from: try await harnessPanels(method, params))
        }
        #endif
        return try await rpc(method, .object(params), as: T.self)
    }

    // MARK: Files

    private func at(_ ref: FileRef) -> [String: JSONValue] {
        var p: [String: JSONValue] = ["workspaceId": .string(ref.workspaceId), "path": .string(ref.path)]
        if let c = ref.chatId { p["chatId"] = .string(c) }
        return p
    }
    func openFile(_ ref: FileRef) async throws -> WireEditableFile {
        try await panels("panels.fileOpen", at(ref), as: WireEditableFile.self)
    }
    /// `rev`: the version that was opened. Another one on the Mac by now, and nothing is written.
    func writeFile(_ ref: FileRef, rev: String, text: String) async throws -> WireFileSaved {
        var p = at(ref)
        p["rev"] = .string(rev)
        p["text"] = .string(text)
        return try await panels("panels.fileWrite", p, as: WireFileSaved.self)
    }

    // MARK: Contacts

    func contacts(workspaceId: String) async throws -> WireContacts {
        try await panels("panels.contacts", ["workspaceId": .string(workspaceId)], as: WireContacts.self)
    }
    func saveContact(workspaceId: String, id: String?, change: ContactChange, note: String, key: String) async throws -> WireContactSaved {
        var p: [String: JSONValue] = ["workspaceId": .string(workspaceId), "set": change.set, "key": .string(key)]
        if let id { p["id"] = .string(id); p["was"] = change.was }
        if !note.isEmpty { p["note"] = .string(note) }
        return try await panels("panels.contactSave", p, as: WireContactSaved.self)
    }
    func removeContact(id: String) async throws {
        _ = try await panels("panels.contactRemove", ["id": .string(id)])
    }

    // MARK: Board

    func setTags(card id: String, _ tags: [String]) async throws -> WireCard {
        try await rpc("board.update", .object(["id": .string(id), "tags": .array(tags.map { .string($0) })]), as: WireCard.self)
    }
    func removeCard(id: String) async throws {
        _ = try await panels("panels.cardRemove", ["id": .string(id)])
    }
    func cardPicture(card: String, path: String) async throws -> Data {
        struct R: Decodable { var data: String }
        let r = try await panels("panels.cardImage", ["id": .string(card), "path": .string(path)], as: R.self)
        guard let d = Data(base64Encoded: r.data) else { throw RpcError(code: "bad-params", message: "That picture could not be read.") }
        return d
    }
    func addCardPicture(card: String, jpeg: Data) async throws -> WireCard {
        try await panels("panels.cardImageAdd", ["id": .string(card), "name": .string("photo.jpg"), "data": .string(jpeg.base64EncodedString())], as: WireCard.self)
    }
    func removeCardPicture(card: String, path: String) async throws -> WireCard {
        try await panels("panels.cardImageRemove", ["id": .string(card), "path": .string(path)], as: WireCard.self)
    }

    // MARK: Simulator

    func simDevices(chatId: String) async throws -> WireSimDevices {
        try await panels("panels.simDevices", ["chatId": .string(chatId)], as: WireSimDevices.self)
    }
    func startSim(chatId: String, udid: String) async throws {
        _ = try await panels("panels.simStart", ["chatId": .string(chatId), "udid": .string(udid)])
    }
}

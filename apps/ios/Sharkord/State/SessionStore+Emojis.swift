import Foundation

// the server's custom emoji, added, renamed and deleted from the app
extension SessionStore {
    // images from the photo library or files app, at most 20 per request on the server
    func addEmojis(_ uploads: [(fileURL: URL, name: String)]) async throws {
        guard let client, let address, let token else {
            return
        }

        struct NewEmoji: Encodable {
            let fileId: String
            let name: String
        }

        var pending: [NewEmoji] = []

        for upload in uploads {
            let file = try await UploadAPI.upload(fileAt: upload.fileURL, name: upload.fileURL.lastPathComponent, to: address, token: token)

            pending.append(NewEmoji(fileId: file.id, name: upload.name))
        }

        for start in stride(from: 0, to: pending.count, by: 20) {
            let batch = Array(pending[start..<min(start + 20, pending.count)])

            try await client.mutation("emojis.add", input: batch)
        }
    }

    func renameEmoji(_ emojiId: Int, to name: String) async throws {
        guard let client else {
            return
        }

        struct RenameInput: Encodable {
            let emojiId: Int
            let name: String
        }

        try await client.mutation("emojis.update", input: RenameInput(emojiId: emojiId, name: name))
    }

    func deleteEmoji(_ emojiId: Int) async throws {
        guard let client else {
            return
        }

        try await client.mutation("emojis.delete", input: ["emojiId": emojiId])
    }
}

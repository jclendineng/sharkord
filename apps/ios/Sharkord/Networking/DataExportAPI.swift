import Foundation

// the signed in person's own account, messages and uploads as the json /export answers with,
// the same file the web's Download Your Data saves
enum DataExportAPI {
    static func download(from address: ServerAddress, token: String) async throws -> Data {
        var request = URLRequest(url: address.url(path: "export"))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = http.statusCode == 429
                ? String(localized: "Too many downloads. Please try again in a few minutes.")
                : String(localized: "Could not download your data. Please try again in a few minutes.")

            throw AuthAPI.RequestError(message: message)
        }

        return data
    }
}

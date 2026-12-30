import Foundation

/// Keeps the file from IMDb up to date and answers questions about it.
actor IMDbStore {
    private let file: URL
    private var data: Data?
    private var working = false

    init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        file = folder.appendingPathComponent("imdb.bin")
    }

    func find(_ id: String) -> (rating: Double, votes: Int)? {
        if data == nil { data = try? Data(contentsOf: file, options: .mappedIfSafe) }
        return data.flatMap { IMDbData.find(id, in: $0) }
    }

    /// True when new scores have arrived. The file is about 8 MB, so it is fetched on Wi-Fi only, at most every third day.
    func update() async throws -> Bool {
        let read = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        if working || Date().timeIntervalSince(read ?? .distantPast) < 3 * 24 * 3600 { return false }
        guard let url = URL(string: IMDbData.address) else { return false }
        working = true
        defer { working = false }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        request.allowsExpensiveNetworkAccess = false
        request.allowsConstrainedNetworkAccess = false
        let (place, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: place) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw EngineError("IMDb did not send its scores") }
        let target = file
        try await Task.detached(priority: .utility) {
            let raw = try Data(contentsOf: place)
            let text: Data
            if let start = IMDbData.gzipStart(raw) { text = try (raw.subdata(in: start..<(raw.count - 8)) as NSData).decompressed(using: .zlib) as Data } else { text = raw }
            let packed = IMDbData.pack(text)
            // A cut or changed file must not replace a good one.
            guard packed.count > 100_000 else { throw EngineError("The scores from IMDb could not be read") }
            try packed.write(to: target, options: .atomic)
            var place = target, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? place.setResourceValues(values)
        }.value
        data = nil
        return true
    }
}

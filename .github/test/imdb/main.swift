import Foundation
// Fetches the real file with the app's own code and looks up two titles.
func show(_ s: String) { print(s); fflush(stdout) }
let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let store = IMDbStore(), start = Date()
do {
    show("updated \(try await store.update()) in \(Date().timeIntervalSince(start)) s")
    show("size \((try? Data(contentsOf: folder.appendingPathComponent("imdb.bin")).count) ?? -1)")
    for id in ["tt0063350", "tt0052520", "tt10872600"] { let t = Date(); let r = await store.find(id); show("\(id) \(String(describing: r)) \(Date().timeIntervalSince(t)) s") }
} catch { show("FAILED \(error)"); exit(1) }

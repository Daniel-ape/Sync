// Logic tests for App/Core. Runs as a plain program, no simulator needed.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

var ok = 0, bad = 0
func check(_ name: String, _ pass: Bool, _ info: @autoclosure () -> String = "") {
    if pass { ok += 1 } else { bad += 1; print("FEL  \(name) \(info())") }
}
final class Server {
    let lock = NSLock()
    var calls: [String] = []
    var bodies: [String] = []
    var answer: (String) -> (Int, String)
    init(_ answer: @escaping (String) -> (Int, String)) { self.answer = answer }
    var http: HTTP {
        HTTP { r in
            let line = "\(r.httpMethod ?? "") \(r.url!.absoluteString)"
            // Some calls run side by side.
            let (status, text) = self.lock.withLock {
                self.calls.append(line)
                self.bodies.append(r.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? "")
                return self.answer(line)
            }
            return (Data(text.utf8), status)
        }
    }
}
func title(_ kind: Kind = .series) -> Title {
    var t = Title(id: "tt1", kind: kind, name: "Show")
    t.year = "2008–2013"
    if kind == .series { t.episodes = [(0, 1), (1, 1), (1, 2), (2, 1)].map { Episode(season: $0.0, number: $0.1, name: "E", aired: Date(timeIntervalSince1970: 0)) } + [Episode(season: 2, number: 2, name: "Future", aired: Date.distantFuture)] }
    return t
}
func magnet(_ name: String = "Show.S01") -> Source { Source(provider: "p", url: "magnet:?xt=urn:btih:" + String(repeating: "a", count: 40), name: name, kind: "magnet") }
let s1e2 = Target(title: title(), episode: title().episodes[2])
let movie = Target(title: title(.movie))

func fails(_ work: () async throws -> Any) async -> Error? { do { _ = try await work(); return nil } catch { return error } }

// Catalog
let meta = Server { $0.contains("/meta/") ? (200, #"{"meta":{"id":"tt1","name":"Show","releaseInfo":"2008–2013","moviedb_id":1396,"imdbRating":"9.5","genres":["Crime"],"director":"D. One","writer":["W"],"trailers":[{"source":"yt"},{"source":"yt"},{"source":"b"}],"videos":[{"season":1,"number":1,"name":"Pilot","firstAired":"2008-01-21T05:00:00.000Z"},{"season":1,"episode":2,"title":"Two"}]}}"#) : (200, #"{"metas":[{"imdb_id":"tt9","name":"A","year":2014},{"id":"kitsu:1","name":"x"},{"id":"tt9","name":"dup"}]}"#) }
let full = try await Catalog(http: meta.http).details("tt1", .series)
check("catalog details", full.tmdb == "1396" && full.firstYear == 2008 && full.trailers == ["yt", "b"] && full.directors == ["D. One"] && full.writers == ["W"] && full.episodes.map(\.name) == ["Pilot", "Two"] && full.episodes[0].aired != nil)
let found = try await Catalog(http: meta.http).list(.movie, .popular, genre: "Sci-Fi", skip: 50)
check("catalog list", found.map(\.id) == ["tt9"] && found[0].year == "2014")
check("catalog address", meta.calls.last == "GET https://v3-cinemeta.strem.io/catalog/movie/top/genre=Sci-Fi&skip=50.json", meta.calls.last!)
_ = try await Catalog(http: meta.http).search("Åsa & co?", .movie)
check("catalog search address", meta.calls.last!.hasSuffix("search=%C3%85sa%20%26%20co%3F.json"), meta.calls.last!)

let ranked = Server { c in (200, c.contains("skip=50") ? #"{"metas":[{"id":"tt3","name":"C","imdbRating":"9.1"},{"id":"tt1","name":"A","imdbRating":"7.0"}]}"# : c.contains("skip") ? #"{"metas":[]}"# : #"{"metas":[{"id":"tt1","name":"A","imdbRating":"7.0"},{"id":"tt2","name":"B"}]}"#) }
let bestRated = try await Catalog(http: ranked.http).list(.movie, .rated)
check("best rated really is ordered", bestRated.map(\.id) == ["tt3", "tt1"], "\(bestRated.map(\.id))")

// Release names
let r = Release("Movie.2020.2160p.WEB-DL.DV.HDR10.DDP5.1.Atmos.x265")
check("release tags", r.height == 2160 && r.hdr && r.dolbyVision && r.hevc && !r.cam && r.tags.contains("Atmos") && r.tags.contains("WEB"), "\(r)")
check("cam", Release("Movie 2024 HDCAM 1080p").cam && Release("Movie.2024.TS.x264").cam && !Release("Its.Camp.Lights.1080p").cam)
check("quality labels", Release("Film").label == "Unknown" && Release("Film 2160p").label == "4K" && Release("Film HDCAM 1080p").label == "CAM" && Release("Film 720p").label == "720p")
check("readable names", magnet("Show.S01E02.1080p.WEB-DL.DDP5.1.x264.mkv").readableName == "Show S01E02 1080p WEB-DL DDP5.1 x264", magnet("Show.S01E02.1080p.WEB-DL.DDP5.1.x264.mkv").readableName)
check("readable names keep spaces", magnet("Mr. Robot (2015).mkv").readableName == "Mr. Robot (2015)")
check("quality from source", Release("Film", quality: "4K").height == 2160)

// Files
let pack = [("Show/Show.S01E01.mkv", 9.0), ("Show/Show.S01E02.mkv", 5), ("Show/Show.S01E12.mkv", 8), ("Show/sample.S01E02.mkv", 99), ("Show/a.txt", 100)].enumerated().map { TorrentFile(id: "\($0.offset)", path: $0.element.0, size: $0.element.1) }
check("episode in pack", FilePicker.pick(pack, season: 1, episode: 2)?.id == "1")
check("missing episode is refused", FilePicker.pick(pack, season: 1, episode: 3) == nil)
check("largest for movies", FilePicker.pick(pack, season: nil, episode: nil)?.id == "0")
check("episode names", FilePicker.isEpisode("show 1x02", 1, 2) && FilePicker.isEpisode("Show S01E01E02", 1, 2) && FilePicker.isEpisode("s1 e2", 1, 2) && !FilePicker.isEpisode("S11E02", 1, 2) && !FilePicker.isEpisode("S01E20", 1, 2))
check("magnet hash", Magnet.hash("magnet:?xt=urn:btih:" + String(repeating: "A", count: 40) + "&dn=x") == String(repeating: "a", count: 40) && Magnet.hash("magnet:?xt=urn:btih:" + String(repeating: "A", count: 32)) == String(repeating: "0", count: 40))

// Order
var ready = magnet("Show 1080p"); ready.cached = [.torBox]
var p = Preferences(); 
let cam = magnet("Show 2160p HDCAM"), big = magnet("Show 2160p")
check("ready first, cam hidden", Ranking.order([big, cam, ready], p).map(\.name) == ["Show 1080p", "Show 2160p"])
p.onlyCached = true
check("only ready", Ranking.order([big, ready], p).map(\.name) == ["Show 1080p"])
p = Preferences(); p.maxHeight = 1080
check("quality limit", Ranking.order([big, magnet("Show 720p")], p).first?.name == "Show 720p")

p = Preferences(); p.sortBy = "small"
var tiny = magnet("Show 480p"); tiny.size = 1; var huge = magnet("Show 4k HDR x265"); huge.size = 9
check("smallest first", Ranking.order([huge, tiny], p).first?.size == 1)
p.sortBy = "seeders"; tiny.seeders = 2; huge.seeders = 50
check("most seeders first, ready still on top", Ranking.order([tiny, huge, ready], p).map(\.name) == ["Show 1080p", "Show 4k HDR x265", "Show 480p"])
p = Preferences(); p.hideHDR = true; p.minHeight = 720
check("hide HDR and low quality", Ranking.order([huge, tiny, ready], p).map(\.name) == ["Show 1080p"])
let oldSettings = try JSONDecoder().decode(Preferences.self, from: Data(#"{"maxHeight":1080,"hideCam":false,"subtitleLanguage":"fin"}"#.utf8))
check("older settings survive", oldSettings.maxHeight == 1080 && !oldSettings.hideCam && oldSettings.subtitleLanguage == "fin" && oldSettings.skip == 10 && !oldSettings.autoPlay)
huge.size = 7_500_000_000
check("bitrate", Int(huge.bitrate(minutes: 100)!.rounded()) == 10 && huge.bitrate(minutes: nil) == nil)
check("track language", Language.matches("Track 2 - [Swedish]", "swe") && !Language.matches("Track 1 - [English]", "swe"))

// Debrid
func client(_ s: Service, _ server: Server) -> Debrid { Debrid(service: s, key: "KEY", http: server.http, pause: { _ in }) }
var polls = 0
let rd = Server { c in
    if c.contains("addMagnet") { return (201, #"{"id":"T1"}"#) }
    if c.contains("selectFiles") { return (204, "") }
    if c.contains("info/T1") { polls += 1; return (200, polls < 3 ? #"{"status":"waiting_files_selection","files":[{"id":1,"path":"/Show.S01E01.mkv","bytes":9},{"id":2,"path":"/Show.S01E02.mkv","bytes":5}]}"# : #"{"status":"downloaded","links":["https://rd/x"]}"#) }
    return (200, #"{"download":"https://cdn/e2.mkv","filename":"e2.mkv"}"#)
}
let one = try await client(.realDebrid, rd).stream(magnet(), s1e2)
check("real-debrid plays the right file", one == Stream(url: "https://cdn/e2.mkv", name: "e2.mkv") && rd.bodies.contains("files=2") && !rd.calls.contains { $0.hasPrefix("DELETE") }, "\(rd.calls) \(rd.bodies)")
let slow = Server { c in c.contains("addMagnet") ? (201, #"{"id":"T1"}"#) : c.contains("info") ? (200, #"{"status":"downloading","files":[{"id":1,"path":"a.mkv","bytes":1}]}"#) : (204, "") }
let e1 = await fails { try await client(.realDebrid, slow).stream(magnet(), movie) }
check("real-debrid cleans up when not ready", e1 is NotCached && slow.calls.last == "DELETE https://api.real-debrid.com/rest/1.0/torrents/delete/T1", "\(slow.calls)")
let e2 = await fails { try await client(.realDebrid, Server { _ in (401, "{}") }).account() }
check("bad key", (e2 as? EngineError)?.message.contains("did not accept") == true)

let ad = Server { c in
    if c.contains("status") { return (200, #"{"status":"success","data":{"magnets":[{"id":5}]}}"#) }
    if c.contains("upload") { return (200, #"{"status":"success","data":{"magnets":[{"id":7,"ready":true}]}}"#) }
    if c.contains("files") { return (200, #"{"status":"success","data":{"magnets":[{"id":"7","files":[{"n":"Season 1","e":[{"n":"Show.S01E01.mkv","s":9,"l":"L1"},{"n":"Show.S01E02.mkv","s":5,"l":"L2"}]}]}]}}"#) }
    return (200, #"{"status":"success","data":{"link":"https://cdn/ad.mkv","filename":"ad.mkv"}}"#)
}
let two = try await client(.allDebrid, ad).stream(magnet(), s1e2)
check("alldebrid nested folders", two.url == "https://cdn/ad.mkv" && ad.bodies.last == "link=L2" && ad.bodies[1].hasPrefix("magnets[]=magnet%3A"), "\(ad.bodies)")
for (id, removes) in [(5, false), (7, true)] {
    let s = Server { c in c.contains("status") ? (200, #"{"status":"success","data":{"magnets":[{"id":5}]}}"#) : (200, #"{"status":"success","data":{"magnets":[{"id":\#(id),"ready":false}]}}"#) }
    _ = await fails { try await client(.allDebrid, s).stream(magnet(), movie) }
    check("alldebrid never removes older downloads (\(id))", s.calls.contains { $0.contains("delete") } == removes)
}
let tb = Server { c in
    if c.contains("createtorrent") { return (200, #"{"success":true,"data":{"torrent_id":3}}"#) }
    if c.contains("mylist") { return (200, #"{"success":true,"data":{"files":[{"id":0,"name":"p/Show.S01E02.mkv","size":5},{"id":1,"name":"p/Show.S01E01.mkv","size":9}]}}"#) }
    if c.contains("checkcached") { return (200, #"{"success":true,"data":{"AAAA":{"name":"x"}}}"#) }
    return (200, #"{"success":true,"data":"https://cdn/tb.mkv"}"#)
}
let three = try await client(.torBox, tb).stream(magnet(), s1e2)
check("torbox", three.url == "https://cdn/tb.mkv" && tb.calls.last!.hasSuffix("token=KEY&torrent_id=3&file_id=0") && tb.bodies[0].contains("name=\"add_only_if_cached\"\r\n\r\ntrue"), "\(tb.calls)")
let hits = try await client(.torBox, tb).cached(["aaaa", "bbbb"])
check("torbox cache", hits == ["aaaa"])
let e3 = await fails { try await client(.torBox, Server { _ in (404, #"{"success":false,"error":"DOWNLOAD_NOT_CACHED"}"#) }).stream(magnet(), movie) }
check("torbox not ready", e3 is NotCached)
let missing = (404, #"{"success":false,"error":"ITEM_NOT_FOUND","detail":"Nothing here."}"#)
let emptyBox = client(.torBox, Server { _ in missing })
let noItems = try await emptyBox.cloud(), noHits = try await emptyBox.cached(["aaaa"])
check("torbox empty account is not an error", noItems.isEmpty && noHits.isEmpty)
var lists = 0, links = 0
let late = Server { c in
    if c.contains("createtorrent") { return (200, #"{"success":true,"data":{"torrent_id":3}}"#) }
    if c.contains("mylist") { lists += 1; return lists < 3 ? missing : (200, #"{"success":true,"data":{"files":[{"id":4,"name":"a.mkv","size":5}]}}"#) }
    links += 1; return links < 3 ? (404, "") : (200, #"{"success":true,"data":"https://cdn/late.mkv"}"#)
}
let lateStream = try await client(.torBox, late).stream(magnet(), movie)
check("torbox waits for a new file", lateStream.url == "https://cdn/late.mkv" && lists == 3 && links == 3)
let gone = await fails { try await emptyBox.torBoxLink("1", "0") }
check("torbox missing file is explained", gone is NotFound && gone?.localizedDescription.contains("find the file") == true)
let pm = Server { c in c.contains("cache/check") ? (200, #"{"status":"success","response":[false,true]}"#) : (200, #"{"status":"success","content":[{"path":"a/Show.S01E01.mkv","size":9,"link":"u1"},{"path":"a/Show.S01E02.mkv","size":5,"link":"https://cdn/pm.mkv"}]}"#) }
let four = try await client(.premiumize, pm).stream(magnet(), s1e2)
let pmHits = try await client(.premiumize, pm).cached(["x", "y"])
check("premiumize", four.url == "https://cdn/pm.mkv" && pmHits == ["y"] && pm.bodies.last == "items[]=x&items[]=y")

// Cloud
let rdCloud = Server { c in
    if c.contains("info/") { return (200, #"{"files":[{"id":1,"path":"/x/b.mkv","bytes":2,"selected":1},{"id":2,"path":"/x/n.txt","selected":0},{"id":3,"path":"/x/a.mkv","bytes":1,"selected":1}],"links":["Lb","La"]}"#) }
    if c.contains("unrestrict") { return (200, #"{"download":"https://cdn/a.mkv","filename":"a.mkv"}"#) }
    return (200, #"[{"id":"T","filename":"Pack","bytes":3,"status":"downloaded"},{"id":"U","filename":"Slow","status":"downloading"}]"#)
}
check("cloud dates", CloudItem.when(JSON(1_700_000_000 as NSNumber))?.timeIntervalSince1970 == 1_700_000_000 && CloudItem.when(JSON("2026-12-21T10:00:00.000Z")) != nil && CloudItem.when(JSON(nil)) == nil)
let rdc = client(.realDebrid, rdCloud)
let items = try await rdc.cloud(), rdFiles = try await rdc.files(items[0])
check("real-debrid cloud", items.map(\.ready) == [true, false] && rdFiles.map(\.name) == ["a.mkv", "b.mkv"] && rdFiles[0].id == "La", "\(rdFiles)")
let opened = try await rdc.stream(rdFiles[0], in: items[0])
check("real-debrid cloud play", opened.url == "https://cdn/a.mkv" && rdCloud.bodies.last == "link=La")
let tbItem = CloudItem(id: "3", name: "p", size: nil, ready: true, link: nil)
let tbFiles = try await client(.torBox, tb).files(tbItem)
let tbOpen = try await client(.torBox, tb).stream(tbFiles[1], in: tbItem)
check("torbox cloud", tbFiles.map(\.id) == ["1", "0"] && tbOpen.url == "https://cdn/tb.mkv")
let adFiles = try await client(.allDebrid, ad).files(CloudItem(id: "7", name: "p", size: nil, ready: true, link: nil))
check("alldebrid cloud", adFiles.map(\.id) == ["L1", "L2"])
let pmCloud = Server { c in c.contains("id=") ? (200, #"{"status":"success","content":[{"id":"9","type":"file","name":"e.mkv","link":"https://cdn/e"}]}"#) : (200, #"{"status":"success","content":[{"id":"1","type":"folder","name":"Show"},{"id":"2","type":"file","name":"m.mp4","link":"https://cdn/m"},{"id":"3","type":"file","name":"n.txt","link":"x"}]}"#) }
let pmItems = try await client(.premiumize, pmCloud).cloud()
let inFolder = try await client(.premiumize, pmCloud).files(pmItems[0]), single = try await client(.premiumize, pmCloud).files(pmItems[1])
check("premiumize cloud", pmItems.count == 2 && inFolder.first?.id == "https://cdn/e" && single.first?.id == "https://cdn/m")

// Add-ons
let add = Server { c in c.contains("manifest") ? (200, #"{"name":"Test","resources":["catalog",{"name":"stream","types":["movie"]}]}"#) : (200, #"{"streams":[{"name":"Test\n4k","title":"Show.S01E02.2160p.mkv\n👤 12 💾 1.5 GB","infoHash":"ABC","sources":["tracker:udp://t:1","dht:x"]},{"url":"https://h/v.mp4","name":"Direct","behaviorHints":{"proxyHeaders":{"request":{"Referer":"r"}}}},{"externalUrl":"x"}]}"#) }
let addon = try await AddonClient(http: add.http).load("stremio://host.test/conf/manifest.json")
check("addon", addon.base == "https://host.test/conf" && addon.streams && !addon.subtitles)
let list = try await AddonClient(http: add.http).sources(addon, s1e2)
check("addon address", add.calls.last == "GET https://host.test/conf/stream/series/tt1:1:2.json", add.calls.last!)
check("addon sources", list.count == 2 && list[0].kind == "magnet" && list[0].seeders == 12 && list[0].size == 1.5 * 1_073_741_824 && list[0].quality == "4K" && list[0].url.contains("&tr=udp%3A%2F%2Ft%3A1") && list[1].kind == "direct" && list[1].headers == ["Referer": "r"], "\(list)")

// Library
var lib = Library()
let show = title()
check("up next starts at S1E1", lib.upNext(show)?.id == "1:1")
_ = lib.report(s1e2, position: 600, duration: 3000, full: show)
check("resume", lib.resumePoint(s1e2) == 600 && lib.upNext(show)?.id == "1:2" && lib.continueWatching.count == 1)
let done = lib.report(s1e2, position: 2900, duration: 3000, full: show)
check("next episode lined up", done && lib.isWatched(s1e2) && lib.progress["tt1"]?.target.episode?.id == "2:1")
check("reported once", !lib.report(s1e2, position: 2950, duration: 3000, full: show))
lib.markWatched(Target(title: show, episode: show.episodes[3]), full: show)
check("future episodes are not lined up", lib.progress.isEmpty)
var history = Library(); history.watched = ["tt1", "tt1:1:1", "tt11"]; _ = history.toggleList(show); history.forget("tt1")
check("forget one title only", history.watched == ["tt11"] && history.isListed(show))
var binge = Library(); let next2 = title()
_ = binge.report(Target(title: next2, episode: next2.episodes[1]), position: 600, duration: 3000, full: next2)
binge.markSeason(1, of: next2, watched: true)
check("season watched moves on", binge.isSeasonWatched(1, of: next2) && binge.progress["tt1"]?.target.episode?.id == "2:1" && !binge.isSeasonWatched(2, of: next2))
binge.markSeason(2, of: next2, watched: true)
check("unaired episodes are left alone", binge.isSeasonWatched(2, of: next2) && !binge.watched.contains("tt1:2:2"))
binge.markSeason(1, of: next2, watched: false)
check("season unwatched", !binge.isSeasonWatched(1, of: next2))
check("counts seen episodes", binge.seen(2, of: next2) == (1, 1) && binge.seen(nil, of: next2) == (1, 3))
check("episode before", next2.episode(before: next2.episodes[3])?.id == "1:2" && next2.episode(before: next2.episodes[1]) == nil)
let saved = Backup(people: [.init(profile: .first, library: binge, preferences: Preferences())], addons: [], packages: ["https://x"])
let loadedBackup = try JSONDecoder().decode(Backup.self, from: JSONEncoder().encode(saved))
let oldProfile = try JSONDecoder().decode(Profile.self, from: Data(#"{"id":"main","name":"Jag","color":2}"#.utf8))
check("older profiles still load", oldProfile.name == "Jag" && oldProfile.avatar == nil)
check("backup round trip", loadedBackup == saved)
let addedToList = lib.toggleList(show); let removedAgain = !lib.toggleList(show)
check("list", addedToList && removedAgain && lib.watchlist.isEmpty)
let copy = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(lib))
check("saves", copy == lib)

// Trakt
var login = TraktLogin(clientID: "c", clientSecret: "s"); login.access = "a"; login.expires = .distantFuture
let tr = Server { c in
    if c.contains("watched/movies") { return (200, #"[{"movie":{"ids":{"imdb":"tt5"}}}]"#) }
    if c.contains("watched/shows") { return (200, #"[{"show":{"ids":{"imdb":"tt1"}},"seasons":[{"number":1,"episodes":[{"number":2}]}]}]"#) }
    if c.contains("device/token") { return (400, "") }
    return (201, "{}")
}
let seen = try await Trakt(login: login, http: tr.http).watched()
check("trakt watched", seen == ["tt5", "tt1:1:2"])
try await Trakt(login: login, http: tr.http).scrobble(.stop, s1e2, percent: 95)
let sent = JSON(data: Data(tr.bodies.last!.utf8))
check("trakt scrobble", tr.calls.last!.hasSuffix("/scrobble/stop") && sent["episode"]["number"].int == 2 && sent["show"]["ids"]["imdb"].string == "tt1")
try await Trakt(login: login, http: tr.http).setWatched(s1e2, true)
check("trakt history", JSON(data: Data(tr.bodies.last!.utf8))["shows"][0]["seasons"][0]["episodes"][0]["number"].int == 2)
let shows = TraktCatalog.standard[0], picks = TraktCatalog.standard[3]
let trend = try await Trakt(login: login, http: Server { _ in (200, #"[{"watchers":5,"show":{"title":"S","year":2020,"ids":{"imdb":"tt7","tmdb":70}}},{"show":{"title":"none","ids":{}}}]"#) }.http).titles(shows)
check("trakt trending", trend.map(\.id) == ["tt7"] && trend[0].tmdb == "70" && trend[0].kind == .series)
let plain = try await Trakt(login: login, http: Server { _ in (200, #"[{"title":"F","year":2021,"ids":{"imdb":"tt8"}}]"#) }.http).titles(picks)
let mixed = try await Trakt(login: login, http: Server { _ in (200, #"[{"type":"movie","movie":{"title":"F","ids":{"imdb":"tt8"}}},{"type":"show","show":{"title":"S","ids":{"imdb":"tt9"}}}]"#) }.http).titles(TraktCatalog(path: "lists/1/items/movie,show", name: "x"))
let past = try await Trakt(login: login, http: tr.http).titles(picks, page: 2)
check("trakt catalogs of every shape", plain.map(\.kind) == [.movie] && mixed.map(\.kind) == [.movie, .series] && past.isEmpty)
let own = try await Trakt(login: login, http: Server { c in c.contains("likes") ? (200, #"[{"type":"list","list":{"name":"Gillad","ids":{"trakt":5}}},{"list":{"name":"Dubbel","ids":{"trakt":4}}}]"#) : (200, #"[{"name":"Min","ids":{"trakt":4}}]"#) }.http).lists()
check("trakt lists", own.map(\.name) == ["Min", "Gillad"] && own[0].path == "lists/4/items/movie,show")
let long = Server { c in
    if c.contains("shows") { return (200, "[]") }
    let page = c.contains("page=1&") ? 1 : c.contains("page=2&") ? 2 : 3
    return (200, page == 3 ? "[]" : #"[{"movie":{"ids":{"imdb":"tt\#(page)"}}}]"#)
}
let everything = try await Trakt(login: login, http: long.http).watched()
check("trakt reads every page", everything == ["tt1", "tt2"])

// Similar titles, lists and searches
func card(_ id: String, _ runtime: String? = "90 min", _ rating: String? = "7.0") -> Title { var t = Title(id: id, kind: .movie, name: id); t.poster = "p"; t.runtime = runtime; t.rating = rating; return t }
func genre(_ id: String, _ g: [String], _ year: String = "2000") -> Title { var t = card(id); t.genres = g; t.year = year; return t }
check("similar by genre", Similar.pick(genre("a", ["Drama", "Crime"]), from: [genre("b", ["Drama"]), genre("a", ["Drama"]), genre("c", ["Crime", "Drama"]), genre("d", ["Comedy"]), genre("b", ["Drama"])]).map(\.id) == ["c", "b"])
check("recent searches", RecentSearches.add("matrix", to: ["mat", "alien", "Matrix"]) == ["matrix", "alien"] && RecentSearches.add("j", to: (1...8).map(String.init)).count == 8)
check("list order", ListOrder.sort([genre("b", [], "1999"), genre("a", [], "2020–")], "year").map(\.id) == ["a", "b"] && ListOrder.sort([card("x", nil, "5"), card("y", nil, "8")], "rating").map(\.id) == ["y", "x"])

check("web codes in names", Catalog.plain("Judith O&apos;Dea &amp; Co") == "Judith O'Dea & Co" && Catalog.plain("Tom & Jerry") == "Tom & Jerry")

// Home rows
check("home starts with the standard rows", Preferences().home == HomeEntry.standard && Set(HomeEntry.standard.map(\.id)).count == HomeEntry.standard.count)
var mineHome = Preferences(); mineHome.hiddenRows = ["Action"]
check("rows hidden earlier stay hidden", !mineHome.home.contains { $0.name == "Action" } && mineHome.home.count == HomeEntry.standard.count - 1)
mineHome.home = [.trakt(shows), .catalog("Mina skräckisar", .movie, .popular, "Horror")]
let again = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(mineHome))
check("own rows are saved in order", again.home.map(\.name) == ["Series everyone is watching", "Mina skräckisar"] && oldSettings.homeRows == nil)
let swedish = try JSONDecoder().decode(Preferences.self, from: Data(#"{"hiddenRows":["Populära filmer"],"homeRows":[{"name":"Serier alla tittar på nu","origin":"trakt","path":"shows/trending"},{"name":"Skräck: filmer","origin":"catalog","path":"top|Horror"},{"name":"Fredagsmys","origin":"library","path":"watchlist"}]}"#.utf8))
check("rows saved in Swedish get English names", swedish.home.map(\.name) == ["Series everyone is watching", "Horror: movies", "Fredagsmys"] && swedish.hiddenRows == ["Popular movies"], "\(swedish.home.map(\.name))")
check("list links", HomeEntry.link("https://trakt.tv/users/anna/lists/bra-filmer?sort=rank")?.path == "users/anna/lists/bra-filmer/items/movie,show"
      && HomeEntry.link("https://trakt.tv/users/anna/lists/bra-filmer")?.name == "Bra filmer" && HomeEntry.link("https://www.themoviedb.org/list/123-mys")?.path == "list/123"
      && HomeEntry.link("https://www.themoviedb.org/list/123")?.name == "List from TMDB" && HomeEntry.link("https://trakt.tv/movies") == nil && HomeEntry.link("hej") == nil)
let tm = Server { c in
    if c.contains("/movie/11/external_ids") { return (200, #"{"imdb_id":"tt11"}"#) }
    if c.contains("/tv/12/external_ids") { return (200, #"{"imdb_id":"tt12"}"#) }
    if c.contains("external_ids") { return (404, "{}") }
    return (200, #"{"page":1,"total_pages":2,"results":[{"id":11,"title":"F","release_date":"2024-05-01","poster_path":"/p.jpg","vote_average":7.26},{"id":12,"media_type":"tv","name":"S"},{"id":13,"title":"Utan nummer"}]}"#)
}
let tmTitles = try await TMDB(key: "K", http: tm.http).titles("discover/movie?with_genres=27", .movie)
check("tmdb row", tmTitles.map(\.id) == ["tt11", "tt12"] && tmTitles.map(\.kind) == [.movie, .series] && tmTitles[0].year == "2024" && tmTitles[0].poster == "https://image.tmdb.org/t/p/w342/p.jpg" && tm.calls[0].hasSuffix("discover/movie?with_genres=27&page=1&api_key=K"), "\(tm.calls)")
let tmEnd = try await TMDB(key: "K", http: tm.http).titles("movie/popular", .movie, page: 3)
let tmBad = await fails { try await TMDB(key: "K", http: Server { _ in (401, "{}") }.http).check() }
check("tmdb end and bad key", tmEnd.isEmpty && (tmBad as? EngineError)?.message.contains("did not accept") == true)
let stremio = Server { _ in (200, #"{"name":"T","catalogs":[{"type":"movie","id":"top","name":"Topp","extra":[{"name":"skip"}]},{"type":"movie","id":"s","extra":[{"name":"search","isRequired":true}]},{"type":"tv","id":"x"}]}"#) }
let stremioRows = try await AddonClient(http: stremio.http).catalogs("https://a.b/manifest.json")
check("add-on catalogs", stremioRows.map(\.name) == ["Topp: movies"] && stremioRows[0].path == "https://a.b/catalog/movie/top")
let waiting = try await Trakt(login: login, http: tr.http).poll(DeviceCode(code: "x", userCode: "y", page: "", interval: 5, expires: Date()))
check("trakt waits for approval", waiting == nil)
check("sizes", AddonClient.size("1,5 GB") == 1.5 * 1_073_741_824 && AddonClient.size("700 MiB") == 700 * 1_048_576 && AddonClient.size("1080p") == nil)
let twice = Server { _ in (200, #"{"meta":{"id":"tt1","name":"S","videos":[{"season":1,"number":1,"name":"A"},{"season":1,"number":1,"name":"A"}]}}"#) }
check("same episode once", try await Catalog(http: twice.http).details("tt1", .series).episodes.count == 1)
let mdb = Server { $0.contains("bad") ? (403, "{}") : (200, #"{"ratings":[{"source":"trakt","value":82},{"source":"letterboxd","value":4.2},{"source":"tomatoes","value":"83"},{"source":"metacritic","value":null},{"source":"imdb","value":8.7},{"source":"popcorn","value":0},{"source":"other","value":5}]}"#) }
let scores = try await MDBList(key: "k", http: mdb.http).ratings("tt1", .series)
check("ratings", scores.map { "\($0.source) \($0.value)" } == ["IMDb 8.7", "Rotten Tomatoes 83%", "Letterboxd 4.2", "Trakt 8.2"] && mdb.calls[0].contains("/imdb/show/tt1?apikey=k"))
check("ratings bad key", await fails { try await MDBList(key: "bad", http: mdb.http).check() } != nil)
let bigFile = Release("Some.Film.2024.2160p.UHD.BluRay.REMUX.DV.HDR10.HEVC.TrueHD.7.1.Atmos-GROUP.mkv"), small = Release("Some.Film.2024.1080p.WEB-DL.mkv")
check("file details", bigFile.more == ["7.1"] && bigFile.group == "GROUP" && small.group == nil && Release("Spider-Man").group == nil)
check("languages", Release.languages("The.French.Dispatch.2021.SWEDISH.1080p 🇫🇮") == ["Finnish", "Swedish"] && Release.languages("The French Dispatch 2021 1080p").isEmpty)
let table = IMDbData.pack(Data("tconst\taverageRating\tnumVotes\ntt0000001\t5.7\t2100\ntt10000000\t10.0\t1300000\ntt0063350\t7.8\t145200\r\ntt0000009\t5.0\t3\ntt9999999\t8\t30".utf8))
let oldFilm = IMDbData.find("tt0063350", in: table), newFilm = IMDbData.find("tt10000000", in: table)
check("imdb file", table.count == 36 && oldFilm?.rating == 7.8 && oldFilm?.votes == 145_200 && newFilm?.rating == 10 && IMDbData.find("tt9999999", in: table)?.rating == 8 && IMDbData.find("tt0000001", in: table)?.votes == 2100)
check("imdb missing", IMDbData.find("tt0000009", in: table) == nil && IMDbData.find("kitsu:1", in: table) == nil && IMDbData.find("tt1", in: Data()) == nil)
check("votes", [940, 145_200, 999_600, 1_300_000].map(IMDbData.short) == ["940", "145K", "1.0M", "1.3M"])
check("gzip header", IMDbData.gzipStart(Data([0x1f, 0x8b, 8, 8, 0, 0, 0, 0, 0, 0, 97, 0] + [UInt8](repeating: 1, count: 20))) == 12 && IMDbData.gzipStart(Data("tconst".utf8)) == nil)
let nightFilm = Title(id: "tt0063350", kind: .movie, name: "A")
check("lying picture", nightFilm.wide?.contains("/background/medium/tt0063350/") == true && Title(id: "kitsu:1", kind: .series, name: "B").wide == nil)
check("poster style in old settings", (try? JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)))?.posterStyle == "standing")
func light(_ hex: UInt32) -> Double {
    func part(_ shift: UInt32) -> Double {
        let v: Double = Double((hex >> shift) & 0xFF) / 255
        return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
    let r: Double = 0.2126 * part(16), g: Double = 0.7152 * part(8), b: Double = 0.0722 * part(0)
    return r + g + b
}
func contrast(_ a: UInt32, _ b: UInt32) -> Double {
    let x: Double = light(a), y: Double = light(b)
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
}
for p in Palette.all {
    var weak: [String] = []
    func need(_ name: String, _ a: UInt32, _ b: UInt32, _ least: Double) {
        let c: Double = contrast(a, b)
        if c < least { weak.append(name + " " + String(format: "%.2f", c)) }
    }
    need("dim", p.dim, p.panel, 4.5)
    need("chosen", p.dim, p.raised, 3)
    need("accent", p.accent, p.panel, 3)
    need("button", p.on, p.fill, 3.5)
    need("button end", p.on, p.fillEnd, 3.5)
    need("box", 0xFFFFFF, p.box, 4.4)
    need("control", p.control, p.panel, 2)
    check("theme " + p.id + " " + weak.joined(separator: ", "), weak.isEmpty)
}
let gray = Palette.named("oled")
let grays: [UInt32] = [gray.ink, gray.panel, gray.raised, gray.line, gray.dim, gray.accent, gray.fill, gray.fillEnd, gray.on, gray.box, gray.control]
check("oled is gray", grays.allSatisfy { (c: UInt32) -> Bool in c == (c & 0xFF) * 0x010101 })
check("theme in old settings", (try? JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)))?.theme == "sync" && Palette.named("gone").id == "sync")
// Watching a series again
var rerun = Title(id: "tt77", kind: .series, name: "Show")
rerun.episodes = (1...3).map { Episode(season: 1, number: $0, name: "E\($0)") }
var shelfLib = Library()
for e in rerun.episodes { shelfLib.markWatched(Target(title: rerun, episode: e), full: rerun) }
check("all seen", shelfLib.watched.count == 3 && shelfLib.progress.isEmpty)
let secondRound = shelfLib.watchAgain(rerun)
check("again starts at one", secondRound?.episode?.number == 1 && shelfLib.upNext(rerun)?.number == 1 && shelfLib.watched.count == 3)
_ = shelfLib.report(secondRound!, position: 580, duration: 600, full: rerun)
check("again goes on", shelfLib.upNext(rerun)?.number == 2 && shelfLib.again?["tt77"]?.count == 1)
shelfLib.progress["tt77"] = nil
check("again remembers its place", shelfLib.upNext(rerun)?.number == 2)
for e in rerun.episodes.dropFirst() { shelfLib.markWatched(Target(title: rerun, episode: e), full: rerun) }
check("again ends", shelfLib.again?["tt77"] == nil && shelfLib.progress["tt77"] == nil && shelfLib.watched.count == 3)
let movieAgain = Target(title: Title(id: "tt78", kind: .movie, name: "M"))
_ = shelfLib.report(movieAgain, position: 300, duration: 6000, full: movieAgain.title)
shelfLib.rewind(movieAgain)
check("from the beginning", shelfLib.resumePoint(movieAgain) == nil && shelfLib.progress["tt78"] != nil)
check("old library", (try? JSONDecoder().decode(Library.self, from: Data(#"{"watchlist":[],"watched":["tt1"],"progress":{}}"#.utf8)))?.watched == ["tt1"])
// Chapters
let named = [("Recap", 0.0, 40.0), ("Opening Credits", 40, 130), ("Chapter 3", 130, 1300), ("End Credits", 1300, 1400)].map { Chapter(name: $0.0, start: $0.1, end: $0.2) }
let cut = Chapter.parts(named, duration: 1400)
check("chapters", cut.count == 3 && cut[0].part == .recap && cut[1].part == .intro && cut[2].part == .credits)
let scenes = [("The Opening of the Tomb", 100.0, 900.0), ("Operation", 0, 60), ("Red", 1000, 1100), ("Credits", 10, 40)].map { Chapter(name: $0.0, start: $0.1, end: $0.2) }
check("scenes are not intros", Chapter.parts(scenes, duration: 1400).isEmpty)
check("next episode", !NextUp.shows(1300, 1400, nil) && NextUp.shows(1361, 1400, nil) && NextUp.shows(1300, 1400, 1300) && NextUp.leaves(1300, 1400, 1300) == 1315 && NextUp.leaves(1395, 1400, nil) == 1398 && !NextUp.shows(290, 300, nil))
// Kids
func kidTest(_ genres: [String]) -> Bool { var t = Title(id: "tt5", kind: .movie, name: "K"); t.genres = genres; return KidsRule.allows(t) }
check("kids", kidTest(["Animation", "Family"]) && !kidTest(["Animation", "Comedy"]) && !kidTest(["Family", "Comedy", "Horror"]) && !kidTest(["Drama", "Family"]) && !kidTest([]))
check("old profile", (try? JSONDecoder().decode(Profile.self, from: Data(#"{"id":"a","name":"A","color":1}"#.utf8)))?.isKids == false)
// People
let peopleServer = Server { url in
    if url.contains("/credits") { return (200, #"{"cast":[{"id":1,"name":"Ann","character":"Eve","profile_path":"/a.jpg"},{"id":2,"name":"Bo","character":""}],"crew":[{"id":3,"name":"Cy","job":"Director"},{"id":4,"name":"Di","job":"Editor"},{"id":1,"name":"Ann","job":"Director"}]}"#) }
    if url.contains("/external_ids") { return (200, url.contains("/11/") ? #"{"imdb_id":"tt11"}"# : #"{"imdb_id":"tt12"}"#) }
    return (200, #"{"name":"Ann","known_for_department":"Acting","birthday":"1970-01-01","biography":"","combined_credits":{"cast":[{"id":11,"media_type":"movie","title":"Small","vote_count":5},{"id":12,"media_type":"movie","title":"Big","vote_count":900},{"id":13,"media_type":"tv","name":"Talk","genre_ids":[10767],"vote_count":999},{"id":14,"media_type":"tv","name":"Me","character":"Self","vote_count":999},{"id":12,"media_type":"movie","title":"Big","vote_count":900}],"crew":[]}}"#)
}
var filmWithPeople = Title(id: "tt10", kind: .movie, name: "F")
filmWithPeople.tmdb = "10"
let faces = try await TMDB(key: "k", http: peopleServer.http).people(filmWithPeople)
check("people", faces.map(\.name) == ["Cy", "Ann", "Bo"] && faces[1].role == "Director" && faces[2].role == nil)
let annPage = try await TMDB(key: "k", http: peopleServer.http).page(faces[1])
check("person", annPage.titles.map(\.name) == ["Big", "Small"] && annPage.about == nil && annPage.facts.count == 1)

print("\(ok) klarade, \(bad) fel")
exit(bad == 0 ? 0 : 1)

// Walls — wallpapers from wherever you drop a pin (geotagged Wikimedia Commons photos, free licenses),
// plus a Search tab over Wallhaven (SFW only). Download only the one you pick and set it.
// Downloads live in ~/Pictures/Walls with a library.json holding credit, license and location for each.
import SwiftUI
import AppKit
import MapKit
import CoreLocation
import ImageIO

// MARK: - Model

struct Wall: Identifiable, Hashable {
  let id: String            // wikimedia file title
  let title: String
  let thumb: URL
  let preview: URL
  let page: URL
  let author: String
  let license: String
  let size: String          // "4032×2688"
  let lat: Double?, lon: Double?
  var source = "Wikimedia"
  var full: URL? = nil      // direct download URL when the source gives one (Wallhaven)
  var coord: CLLocationCoordinate2D? { lat.flatMap { la in lon.map { CLLocationCoordinate2D(latitude: la, longitude: $0) } } }
}

struct Saved: Codable, Identifiable, Hashable {
  var id: String { file }
  let file: String
  let title: String
  let author: String
  let license: String
  let page: URL
  var source: String? = "Wikimedia"     // older entries stored other source names; kept for compatibility
  let added: Date
  var lat: Double? = nil, lon: Double? = nil
}

// MARK: - Networking

let ua = "Walls/0.3 (personal wallpaper browser)"
func fetchJSON(_ url: URL) async throws -> Any {
  var req = URLRequest(url: url); req.setValue(ua, forHTTPHeaderField: "User-Agent")
  let (d, _) = try await URLSession.shared.data(for: req)
  return try JSONSerialization.jsonObject(with: d)
}
func stripHTML(_ s: String) -> String {
  s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
   .replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Pixel width of the largest attached screen — downloads are sized to this, not the giant original.
@MainActor func screenPixelWidth() -> Int {
  Int(NSScreen.screens.map { $0.frame.width * $0.backingScaleFactor }.max() ?? 3024)
}

func distanceText(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> String {
  let m = CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
  if Locale.current.measurementSystem == .us { let mi = m / 1609.34; return mi < 10 ? String(format: "%.1f mi away", mi) : "\(Int(mi)) mi away" }
  let km = m / 1000; return km < 10 ? String(format: "%.1f km away", km) : "\(Int(km)) km away"
}

enum API {
  static let commons = "https://commons.wikimedia.org/w/api.php"
  static let perPage = 40

  /// Geotagged photos within `km` of a point, wide enough for a desktop, landscape-ish only.
  static func near(_ c: CLLocationCoordinate2D, km: Int, q: String, page: Int) async throws -> [Wall] {
    try await commons(term: "nearcoord:\(km)km,\(c.latitude),\(c.longitude) filew:>2400" + (q.isEmpty ? "" : " " + q), page: page)
  }
  /// Keyword search over all of Commons (big, desktop-shaped photos only).
  static func keyword(_ q: String, page: Int) async throws -> [Wall] {
    try await commons(term: q + " filew:>2400", page: page)
  }

  /// One page of Commons file search. Retries when Commons says its search is too busy, and reports real errors.
  static func commons(term: String, page: Int) async throws -> [Wall] {
    var u = URLComponents(string: commons)!
    u.queryItems = [
      .init(name: "action", value: "query"), .init(name: "format", value: "json"),
      .init(name: "generator", value: "search"), .init(name: "gsrnamespace", value: "6"),
      .init(name: "gsrsearch", value: term), .init(name: "gsrlimit", value: "\(perPage)"),
      .init(name: "gsroffset", value: "\(page * perPage)"),
      .init(name: "prop", value: "imageinfo|coordinates"), .init(name: "colimit", value: "max"),
      .init(name: "iiprop", value: "url|size|extmetadata"), .init(name: "iiurlwidth", value: "500"),
      .init(name: "iiextmetadatafilter", value: "LicenseShortName|Artist|ObjectName"),
    ]
    var j: [String: Any]?
    for attempt in 1...4 {
      j = try await fetchJSON(u.url!) as? [String: Any]
      guard let err = j?["error"] as? [String: Any] else { break }
      if (err["code"] as? String) == "cirrussearch-too-busy-error" && attempt < 4 {
        try await Task.sleep(nanoseconds: UInt64(attempt) * 1_500_000_000); continue
      }
      let busy = (err["code"] as? String) == "cirrussearch-too-busy-error"
      throw NSError(domain: "Wikimedia", code: 1, userInfo: [NSLocalizedDescriptionKey:
        busy ? "Wikimedia's search is busy right now. Try again in a minute." : "Wikimedia: \(err["info"] as? String ?? "error")"])
    }
    let pages = ((j?["query"] as? [String: Any])?["pages"] as? [String: [String: Any]] ?? [:]).values
      .sorted { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }
    return pages.compactMap { p in
      guard let title = p["title"] as? String, let ii = (p["imageinfo"] as? [[String: Any]])?.first,
            let w = ii["width"] as? Int, let h = ii["height"] as? Int, h > 0,
            Double(w) / Double(h) >= 1.3, Double(w) / Double(h) <= 2.6,
            let t = (ii["thumburl"] as? String).flatMap(URL.init(string:)),
            let pg = (ii["descriptionurl"] as? String).flatMap(URL.init(string:)) else { return nil }
      let m = ii["extmetadata"] as? [String: [String: Any]] ?? [:]
      let name = stripHTML(m["ObjectName"]?["value"] as? String ?? "")
      let clean = title.replacingOccurrences(of: "File:", with: "")
        .replacingOccurrences(of: #"\.[A-Za-z]+$"#, with: "", options: .regularExpression)
      let prev = URL(string: t.absoluteString.replacingOccurrences(of: "/500px-", with: "/1280px-")) ?? t
      let co = (p["coordinates"] as? [[String: Any]])?.first
      return Wall(id: title, title: name.isEmpty ? clean : name, thumb: t, preview: prev, page: pg,
                  author: stripHTML(m["Artist"]?["value"] as? String ?? "Unknown"),
                  license: m["LicenseShortName"]?["value"] as? String ?? "see source", size: "\(w)×\(h)",
                  lat: co?["lat"] as? Double, lon: co?["lon"] as? Double)
    }
  }

  /// Wallhaven: any wallpaper by keyword. SFW only (purity=100), general + anime, desktop-shaped, ≥1440p.
  enum Sort: String, CaseIterable {
    case relevance = "Best match", hot = "🔥 Hot", date_added = "✨ New", toplist = "🏆 Top", random = "🎲 Random", weird = "👽 Weird"
    var key: String { self == .weird ? "random" : String(describing: self) }
  }
  /// "Weird" mixes odd corners of Wallhaven, one tag per page.
  static let weirdTags = ["surreal", "abandoned", "vaporwave", "isometric", "optical illusion", "macro", "liminal",
                          "brutalism", "retro futurism", "long exposure"]
  static func wallhaven(_ q: String, sort: Sort, page: Int, seed: String) async throws -> [Wall] {
    var u = URLComponents(string: "https://wallhaven.cc/api/v1/search")!
    let s: Sort = (q.isEmpty && sort == .relevance) ? .hot : sort
    var q = q
    var wpage = page
    if s == .weird { q = weirdTags[((Int(seed) ?? 0) + page) % weirdTags.count]; wpage = page / weirdTags.count }
    u.queryItems = [.init(name: "q", value: q), .init(name: "categories", value: "100"), .init(name: "purity", value: "100"),
                    .init(name: "atleast", value: "2560x1440"), .init(name: "ratios", value: "16x10,16x9,21x9"),
                    .init(name: "sorting", value: s.key), .init(name: "page", value: "\(wpage + 1)")]
    if s == .toplist { u.queryItems!.append(.init(name: "topRange", value: "1y")) }
    if s == .random || s == .weird { u.queryItems!.append(.init(name: "seed", value: seed)) }
    let j = try await fetchJSON(u.url!) as? [String: Any]
    if let e = j?["error"] as? String { throw NSError(domain: "Wallhaven", code: 1, userInfo: [NSLocalizedDescriptionKey: "Wallhaven: \(e)"]) }
    return (j?["data"] as? [[String: Any]] ?? []).compactMap { d in
      guard let id = d["id"] as? String, let path = (d["path"] as? String).flatMap(URL.init(string:)),
            let th = ((d["thumbs"] as? [String: String])?["large"]).flatMap(URL.init(string:)),
            let page = (d["url"] as? String).flatMap(URL.init(string:)) else { return nil }
      let tags = (d["category"] as? String ?? "").capitalized
      return Wall(id: "wallhaven:" + id, title: tags.isEmpty ? "Wallhaven \(id)" : "\(tags) wallpaper \(id)", thumb: th, preview: path,
                  page: page, author: "Wallhaven upload", license: "Rights unknown (personal use)",
                  size: (d["resolution"] as? String ?? "").replacingOccurrences(of: "x", with: "×"),
                  lat: nil, lon: nil, source: "Wallhaven", full: path)
    }
  }

  /// Screen-sized copy (or the original, if that's already smaller).
  static func downloadURL(_ w: Wall, width: Int) async throws -> URL {
    if let f = w.full { return f }
    var c = URLComponents(string: commons)!
    c.queryItems = [.init(name: "action", value: "query"), .init(name: "format", value: "json"),
                    .init(name: "titles", value: w.id), .init(name: "prop", value: "imageinfo"),
                    .init(name: "iiprop", value: "url|size"), .init(name: "iiurlwidth", value: "\(width)")]
    let j = try await fetchJSON(c.url!) as? [String: Any]
    let p = ((j?["query"] as? [String: Any])?["pages"] as? [String: [String: Any]])?.values.first
    let ii = (p?["imageinfo"] as? [[String: Any]])?.first ?? [:]
    let orig = (ii["width"] as? Int ?? 0) <= width
    guard let s = (orig ? ii["url"] : ii["thumburl"]) as? String, let u = URL(string: s) else { throw URLError(.badURL) }
    return u
  }
}

// MARK: - The pin: your location, a typed place, or wherever you click on the map

@MainActor final class Locator: NSObject, ObservableObject, CLLocationManagerDelegate {
  @Published var coord: CLLocationCoordinate2D?
  @Published var place = ""
  @Published var status = "Finding your location…"
  @Published var moved = 0                  // bumps every time the pin moves
  @Published var recenter = 0               // bumps when the map should fly to the pin (not for map clicks)
  private let mgr = CLLocationManager()
  private var wanted = false                // only touch Location Services after the user asks for it

  override init() {
    super.init(); mgr.delegate = self; mgr.desiredAccuracy = kCLLocationAccuracyKilometer
    // the last pin is remembered, so opening the app never needs your location
    let d = UserDefaults.standard
    if d.object(forKey: "pinLat") != nil {
      coord = CLLocationCoordinate2D(latitude: d.double(forKey: "pinLat"), longitude: d.double(forKey: "pinLon"))
      place = d.string(forKey: "pinPlace") ?? ""; status = ""
    }
  }
  func start() {
    wanted = true
    switch mgr.authorizationStatus {
    case .notDetermined: mgr.requestWhenInUseAuthorization()
    case .denied, .restricted: status = "Location is off for Walls. Type a place or drop a pin on the map."
    default: mgr.requestLocation()
    }
  }
  func use(_ c: CLLocationCoordinate2D, fly: Bool = true) {
    coord = c; status = ""; place = "…"; moved += 1; if fly { recenter += 1 }
    let n = moved
    UserDefaults.standard.set(c.latitude, forKey: "pinLat"); UserDefaults.standard.set(c.longitude, forKey: "pinLon")
    Task {
      let name = await Self.name(for: c)
      if n == moved { place = name ?? String(format: "%.3f, %.3f", c.latitude, c.longitude); UserDefaults.standard.set(place, forKey: "pinPlace") }
    }
  }
  func lookup(_ text: String) async {
    guard let p = try? await CLGeocoder().geocodeAddressString(text).first, let c = p.location?.coordinate else {
      status = "Couldn't find “\(text)”"; return
    }
    use(c)
  }
  static func name(for c: CLLocationCoordinate2D) async -> String? {
    guard let p = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude)).first else { return nil }
    let parts = [p.locality ?? p.name ?? p.ocean ?? p.inlandWater, p.administrativeArea ?? p.country].compactMap { $0 }
    return parts.isEmpty ? nil : parts.joined(separator: ", ")
  }

  nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
    guard let c = locs.last?.coordinate else { return }
    Task { @MainActor in self.use(c) }
  }
  nonisolated func locationManager(_ m: CLLocationManager, didFailWithError e: Error) {
    Task { @MainActor in if self.coord == nil { self.status = "Couldn't get your location. Type a place or drop a pin on the map." } }
  }
  nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
    Task { @MainActor in if self.wanted && m.authorizationStatus != .notDetermined { self.start() } }
  }
}

// MARK: - Library (downloads + wallpaper setting)

@MainActor final class Library: ObservableObject {
  static let shared = Library()
  static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Walls")
  @Published var items: [Saved] = []
  @Published var current: String? = nil       // file name of the wallpaper we last set
  private var index: URL { Self.dir.appendingPathComponent("library.json") }

  init() {
    try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
    if let d = try? Data(contentsOf: index), let s = try? JSONDecoder().decode([Saved].self, from: d) {
      items = s.filter { FileManager.default.fileExists(atPath: Self.dir.appendingPathComponent($0.file).path) }
    }
    current = NSScreen.main.flatMap { NSWorkspace.shared.desktopImageURL(for: $0)?.lastPathComponent }
  }
  func save() { try? JSONEncoder().encode(items).write(to: index) }
  func url(_ s: Saved) -> URL { Self.dir.appendingPathComponent(s.file) }
  func has(_ w: Wall) -> Saved? { items.first { $0.page == w.page } }

  func download(_ w: Wall) async throws -> Saved {
    if let s = has(w) { return s }
    let src = try await API.downloadURL(w, width: screenPixelWidth())
    var req = URLRequest(url: src); req.setValue(w.source == "Official site" ? Sites.ua : ua, forHTTPHeaderField: "User-Agent")
    let (tmp, resp) = try await URLSession.shared.download(for: req)
    guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
    let base = w.title.components(separatedBy: CharacterSet.alphanumerics.union(.init(charactersIn: " -")).inverted)
      .joined().trimmingCharacters(in: .whitespaces).prefix(60)
    let ext = src.pathExtension.isEmpty ? "jpg" : src.pathExtension.lowercased()
    var name = "\(base.isEmpty ? "Wallpaper" : String(base)).\(ext)", n = 2
    while FileManager.default.fileExists(atPath: Self.dir.appendingPathComponent(name).path) { name = "\(base) \(n).\(ext)"; n += 1 }
    try FileManager.default.moveItem(at: tmp, to: Self.dir.appendingPathComponent(name))
    let s = Saved(file: name, title: w.title, author: w.author, license: w.license, page: w.page, source: w.source,
                  added: Date(), lat: w.lat, lon: w.lon)
    items.insert(s, at: 0); save(); return s
  }

  func setWallpaper(_ file: URL) throws {
    let opts: [NSWorkspace.DesktopImageOptionKey: Any] = [
      .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true]
    for screen in NSScreen.screens { try NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: opts) }
    current = file.lastPathComponent
  }
  func setWallpaper(_ s: Saved, badge: Bool) async throws {
    if badge, let la = s.lat, let lo = s.lon {
      try setWallpaper(try await mapBadged(s, CLLocationCoordinate2D(latitude: la, longitude: lo)))
    } else { try setWallpaper(url(s)) }
  }

  /// A copy of the wallpaper with a small map in the bottom-right corner showing where it was taken.
  func mapBadged(_ s: Saved, _ c: CLLocationCoordinate2D) async throws -> URL {
    let out = Self.dir.appendingPathComponent("Map badges", isDirectory: true)
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let file = out.appendingPathComponent((s.file as NSString).deletingPathExtension + " · map.jpg")
    if FileManager.default.fileExists(atPath: file.path) { return file }

    guard let src = NSImage(contentsOf: url(s)), let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let W = CGFloat(cg.width), H = CGFloat(cg.height)
    let mw = (W * 0.17).rounded(), mh = (mw * 0.62).rounded(), cap = (mh * 0.2).rounded()

    let o = MKMapSnapshotter.Options()
    o.region = MKCoordinateRegion(center: c, latitudinalMeters: 90_000, longitudinalMeters: 145_000)
    o.size = NSSize(width: mw / 2, height: mh / 2)       // points; @2x below
    o.appearance = NSAppearance(named: .darkAqua)
    let snap = try await MKMapSnapshotter(options: o).start()
    let place = await Locator.name(for: c) ?? ""

    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: cg.width, pixelsHigh: cg.height, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0), let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
      throw CocoaError(.fileWriteUnknown)
    }
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
    ctx.cgContext.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
    // panel above the Dock, inset from the right edge
    let panel = CGRect(x: W - mw - W * 0.025, y: H * 0.1, width: mw, height: mh + cap)
    let clip = NSBezierPath(roundedRect: panel, xRadius: mw * 0.05, yRadius: mw * 0.05)
    NSColor(white: 0, alpha: 0.55).setFill(); clip.fill()
    NSGraphicsContext.saveGraphicsState(); clip.addClip()
    let mapRect = CGRect(x: panel.minX, y: panel.minY + cap, width: mw, height: mh)
    snap.image.draw(in: mapRect)
    NSGraphicsContext.restoreGraphicsState()
    // pin
    let p = snap.point(for: c), k = mw / snap.image.size.width
    let pin = CGPoint(x: mapRect.minX + p.x * k, y: mapRect.minY + (snap.image.size.height - p.y) * k), r = mw * 0.022
    let dot = NSBezierPath(ovalIn: CGRect(x: pin.x - r, y: pin.y - r, width: r * 2, height: r * 2))
    NSColor.systemRed.setFill(); dot.fill(); NSColor.white.setStroke(); dot.lineWidth = r * 0.35; dot.stroke()
    // caption
    let style = NSMutableParagraphStyle(); style.alignment = .center; style.lineBreakMode = .byTruncatingTail
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: cap * 0.5, weight: .semibold),
                                                .foregroundColor: NSColor.white, .paragraphStyle: style]
    (place as NSString).draw(in: CGRect(x: panel.minX + cap * 0.3, y: panel.minY + cap * 0.18, width: mw - cap * 0.6, height: cap * 0.7),
                             withAttributes: attrs)
    NSGraphicsContext.restoreGraphicsState()
    guard let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { throw CocoaError(.fileWriteUnknown) }
    try jpg.write(to: file)
    return file
  }

  func remove(_ s: Saved) {
    try? FileManager.default.trashItem(at: url(s), resultingItemURL: nil)   // to Trash, not gone
    let badge = Self.dir.appendingPathComponent("Map badges/" + (s.file as NSString).deletingPathExtension + " · map.jpg")
    try? FileManager.default.trashItem(at: badge, resultingItemURL: nil)
    items.removeAll { $0 == s }; save()
  }
  var diskUsage: String {
    let bytes = items.reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: url($1).path)[.size] as? Int) ?? 0) }
    return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
  }
}

// MARK: - Search state (photos around the pin)

@MainActor final class Browser: ObservableObject {
  @Published var walls: [Wall] = []
  @Published var loading = false
  @Published var error: String?
  @Published var query = ""
  @Published var km = 25
  var here: CLLocationCoordinate2D?
  private var page = 0, done = false, token = 0

  func reload() {
    walls = []; page = 0; done = false; error = nil; token += 1
    loading = false        // a superseded request never clears this itself (its token is stale)
    Task { await more() }
  }
  func more() async {
    guard !loading, !done, let c = here else { return }
    loading = true; let t = token
    defer { if t == token { loading = false } }
    do {
      let got = try await API.near(c, km: km, q: query.trimmingCharacters(in: .whitespaces), page: page)
      guard t == token else { return }
      let seen = Set(walls.map(\.id))
      walls += got.filter { !seen.contains($0.id) }
      page += 1
      if got.isEmpty && page > 3 { done = true }            // pages can be empty after the landscape filter
      if walls.count < 12 && !done && page < 6 { loading = false; await more() }
    } catch { if t == token { self.error = error.localizedDescription } }
  }
}

// MARK: - Official websites: find the site (Wikidata "official website"), follow its wallpaper links, keep big images

enum Sites {
  static let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Walls/0.3 (personal wallpaper browser)"

  static func html(_ u: URL) async -> (String, URL)? {
    var r = URLRequest(url: u, timeoutInterval: 15); r.setValue(ua, forHTTPHeaderField: "User-Agent")
    guard let (d, resp) = try? await URLSession.shared.data(for: r), let h = resp as? HTTPURLResponse, h.statusCode == 200,
          (h.value(forHTTPHeaderField: "Content-Type") ?? "text/html").contains("html") else { return nil }
    return (String(decoding: d, as: UTF8.self), h.url ?? u)
  }

  /// The official website of whatever the words name (a team, band, game, company, show…), if Wikidata knows one.
  static func official(_ q: String) async -> URL? {
    var c = URLComponents(string: "https://www.wikidata.org/w/api.php")!
    c.queryItems = [.init(name: "action", value: "wbsearchentities"), .init(name: "format", value: "json"),
                    .init(name: "language", value: "en"), .init(name: "limit", value: "5"), .init(name: "search", value: q)]
    guard let j = try? await fetchJSON(c.url!) as? [String: Any],
          let ids = (j["search"] as? [[String: Any]])?.compactMap({ $0["id"] as? String }), !ids.isEmpty else { return nil }
    c.queryItems = [.init(name: "action", value: "wbgetentities"), .init(name: "format", value: "json"),
                    .init(name: "props", value: "claims"), .init(name: "ids", value: ids.joined(separator: "|"))]
    guard let e = (try? await fetchJSON(c.url!) as? [String: Any])?["entities"] as? [String: [String: Any]] else { return nil }
    for id in ids {
      let cl = ((e[id]?["claims"] as? [String: Any])?["P856"] as? [[String: Any]])?.first
      if let v = ((cl?["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] as? String,
         let u = URL(string: v.replacingOccurrences(of: "http://", with: "https://")) { return u }
    }
    return nil
  }

  static func attr(_ t: String, _ pattern: String) -> [String] {
    guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
    return re.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { m in
      Range(m.range(at: 1), in: t).map { String(t[$0]).replacingOccurrences(of: "&amp;", with: "&") }
    }
  }
  static func sameSite(_ a: URL, _ b: URL) -> Bool {
    func root(_ u: URL) -> String { (u.host ?? "").split(separator: ".").suffix(2).joined(separator: ".") }
    return root(a) == root(b)
  }
  static func wallpaperLinks(_ t: String, base: URL) -> [URL] {
    var out: [URL] = []
    for h in attr(t, #"href\s*=\s*["']([^"'#]+)["']"#) where h.lowercased().contains("wallpaper") {
      if let u = URL(string: h, relativeTo: base)?.absoluteURL, sameSite(u, base), !out.contains(u),
         !u.path.lowercased().contains("mobile"), !u.path.lowercased().contains("phone") { out.append(u) }
    }
    return out
  }

  /// Pages on the site that hold wallpapers: the start page if it's one, its wallpaper links, and one more hop.
  static func pages(from start: URL, direct: Bool) async -> [(String, URL)] {
    var found: [(String, URL)] = [], seen = Set<String>()
    func add(_ p: (String, URL)) { if seen.insert(p.1.absoluteString).inserted { found.append(p) } }
    guard let home = await html(start) else { return [] }
    if direct || home.1.path.lowercased().contains("wallpaper") { add(home) }
    var next = wallpaperLinks(home.0, base: home.1)
    if !direct {
      for g in ["/wallpapers", "/fans/wallpapers", "/wallpaper", "/media/wallpapers", "/downloads/wallpapers"] {
        if let u = URL(string: g, relativeTo: home.1)?.absoluteURL, !next.contains(u) { next.append(u) }
      }
    }
    for u in next.prefix(8) where found.count < 6 {
      guard let p = await html(u), p.1.path.lowercased().contains("wallpaper") || direct else { continue }
      add(p)
      let deeper = wallpaperLinks(p.0, base: p.1).sorted { a, _ in a.path.lowercased().contains("desktop") }
      for d in deeper.prefix(4) where found.count < 6 && !seen.contains(d.absoluteString) {
        if let q = await html(d) { add(q) }
      }
    }
    return found
  }

  /// Every image a page offers: <img src>, srcset, links to image files, og:image. Grouped by file name so the
  /// different sizes of one picture count once; the biggest becomes the download, a small one the thumbnail.
  struct Group { var full: [URL] = []; var small: [(URL, Double)] = []; var src: URL? }
  static func images(_ t: String, base: URL) -> [String: Group] {
    var g: [String: Group] = [:], order: [String] = []
    func key(_ u: URL) -> String { (u.lastPathComponent as NSString).deletingPathExtension.lowercased() }
    func looksImage(_ u: URL) -> Bool {
      let p = u.path.lowercased()
      return ["jpg", "jpeg", "png", "webp"].contains(u.pathExtension.lowercased()) || p.contains("/image/") || p.contains("/images/") || p.contains("/upload")
    }
    func put(_ s: String, _ f: (inout Group, URL) -> Void) {
      guard let u = URL(string: s.trimmingCharacters(in: .whitespaces), relativeTo: base)?.absoluteURL, looksImage(u),
            !u.path.lowercased().contains("logo"), !u.path.lowercased().contains("icon"), key(u).count > 3 else { return }
      let k = key(u); if g[k] == nil { order.append(k) }
      f(&g[k, default: Group()], u)
    }
    for h in attr(t, #"href\s*=\s*["']([^"']+)["']"#) { put(h) { $0.full.append($1) } }
    for c in attr(t, #"property=["']og:image["'][^>]*content=["']([^"']+)["']"#) { put(c) { $0.full.append($1) } }
    for set in attr(t, #"srcset\s*=\s*["']([^"']+)["']"#) {
      for part in set.split(separator: ",") {
        let bits = part.split(separator: " ")
        guard let first = bits.first else { continue }
        let d = bits.count > 1 ? Double(bits[1].filter { $0.isNumber || $0 == "." }) ?? 1 : 1
        put(String(first)) { $0.small.append(($1, d)) }
      }
    }
    for src in attr(t, #"<img[^>]+src\s*=\s*["']([^"']+)["']"#) { put(src) { if $0.src == nil { $0.src = $1 } } }
    return g
  }

  /// Pixel size from the first bytes of an image, without downloading all of it.
  static func size(_ u: URL) async -> CGSize? {
    var r = URLRequest(url: u, timeoutInterval: 12); r.setValue(ua, forHTTPHeaderField: "User-Agent")
    guard let (bytes, resp) = try? await URLSession.shared.bytes(for: r),
          ((resp as? HTTPURLResponse)?.statusCode ?? 0) / 100 == 2 else { return nil }
    var d = Data(); d.reserveCapacity(131072)
    do { for try await b in bytes { d.append(b); if d.count >= 131072 { break } } } catch {}
    guard let src = CGImageSourceCreateWithData(d as CFData, nil),
          let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
    return CGSize(width: w, height: h)
  }

  /// Big, desktop-shaped wallpapers from a site. `start` is a page link the user pasted, or a site found by name.
  static func wallpapers(start: URL, direct: Bool) async -> [Wall] {
    let ps = await pages(from: start, direct: direct)
    var groups: [(Group, URL)] = []
    for (t, u) in ps { for (_, g) in images(t, base: u) { groups.append((g, u)) } }
    var seen = Set<String>()
    groups = groups.filter { g, _ in
      guard let f = g.full.first ?? g.small.max(by: { $0.1 < $1.1 })?.0 ?? g.src else { return false }
      return seen.insert(f.absoluteString).inserted
    }
    let site = (start.host ?? "site").replacingOccurrences(of: "www.", with: "")
    return await withTaskGroup(of: (Int, Wall?).self) { tg in
      var out: [(Int, Wall)] = [], i = 0
      for (n, (g, page)) in groups.prefix(90).enumerated() {
        if i >= 8 { if let r = await tg.next(), let w = r.1 { out.append((r.0, w)) } } else { i += 1 }
        tg.addTask {
          // try the likeliest full-size copy first: linked files, then the widest srcset entry, then the plain src
          let tries = g.full + g.small.sorted { $0.1 > $1.1 }.map(\.0) + [g.src].compactMap { $0 }
          for f in tries.prefix(3) {
            guard let sz = await size(f) else { continue }
            let a = sz.width / max(sz.height, 1)
            guard sz.width >= 1900, a >= 1.3, a <= 2.6 else { return (n, nil) }
            let thumb = g.small.filter { $0.0 != f }.min(by: { $0.1 < $1.1 })?.0 ?? g.src ?? f
            return (n, Wall(id: "site:" + f.absoluteString, title: "\(site) wallpaper", thumb: thumb, preview: thumb,
                            page: page, author: site, license: "Official site wallpaper (personal use)",
                            size: "\(Int(sz.width))×\(Int(sz.height))", lat: nil, lon: nil, source: "Official site", full: f))
          }
          return (n, nil)
        }
      }
      for await r in tg { if let w = r.1 { out.append((r.0, w)) } }
      return out.sorted { $0.0 < $1.0 }.map(\.1)
    }
  }
}

// MARK: - Search state (Wallhaven)

@MainActor final class Finder: ObservableObject {
  @Published var walls: [Wall] = []
  @Published var loading = false
  @Published var error: String?
  @Published var query = ""
  @Published var sort: API.Sort = .hot
  @Published var onWiki = false            // Wallhaven ran out; now paging Wikimedia keyword results
  @Published var site: String?             // the official site being checked, e.g. buccaneers.com
  @Published var siteLoading = false
  @Published var ready = true              // show results only once the first batch from every source is in
  private var page = 0, wikiPage = 0, done = false, token = 0, seed = String(Int.random(in: 100000...999999))

  /// Official wallpapers lead the list if they arrive before it is shown; later, they join the end so nothing jumps.
  private func addOfficial(_ w: [Wall]) {
    let seen = Set(walls.map(\.id)), new = w.filter { !seen.contains($0.id) }
    if ready && !walls.isEmpty { walls += new } else { walls = new + walls }
    siteLoading = false; ready = true
  }

  func reload() {
    walls = []; page = 0; wikiPage = 0; onWiki = false; done = false; error = nil; token += 1; loading = false
    site = nil; siteLoading = false; ready = true
    if sort == .random || sort == .weird { seed = String(Int.random(in: 100000...999999)) }
    let q = query.trimmingCharacters(in: .whitespaces), t = token
    // a pasted page link: just pull the wallpapers off that page (and its wallpaper links)
    var link = q.hasPrefix("http") ? URL(string: q) : nil
    if link == nil, q.hasPrefix("www."), !q.contains(" ") { link = URL(string: "https://" + q) }
    if let u = link {
      done = true; site = u.host?.replacingOccurrences(of: "www.", with: ""); siteLoading = true
      Task { let w = await Sites.wallpapers(start: u, direct: true); if t == token { addOfficial(w) } }
      return
    }
    if !q.isEmpty {
      siteLoading = true; ready = false
      Task { try? await Task.sleep(nanoseconds: 6_000_000_000); if t == token { ready = true } }   // don't wait forever on a slow site
      Task {
        guard let u = await Sites.official(q), t == token else { if t == token { siteLoading = false; ready = true }; return }
        site = u.host?.replacingOccurrences(of: "www.", with: "")
        let w = await Sites.wallpapers(start: u, direct: false)
        if t == token { addOfficial(w) }
      }
    }
    Task { await more() }
  }
  func more() async {
    guard !loading, !done else { return }
    loading = true; let t = token
    defer { if t == token { loading = false } }
    let q = query.trimmingCharacters(in: .whitespaces)
    do {
      if !onWiki && sort == .weird && q.isEmpty {
        // three odd tags at once, shuffled together, so a screenful is a mix
        async let a = API.wallhaven(q, sort: sort, page: page, seed: seed)
        async let b = API.wallhaven(q, sort: sort, page: page + 1, seed: seed)
        async let c = API.wallhaven(q, sort: sort, page: page + 2, seed: seed)
        let got = ((try? await a) ?? []) + ((try? await b) ?? []) + ((try? await c) ?? [])
        guard t == token else { return }
        let seen = Set(walls.map(\.id)); walls += got.filter { !seen.contains($0.id) }.shuffled()
        page += 3
        if walls.count < 24 && page < 30 { loading = false; await more() }
        return
      }
      if !onWiki {
        let got = try await API.wallhaven(q, sort: sort, page: page, seed: seed)
        guard t == token else { return }
        let seen = Set(walls.map(\.id)); walls += got.filter { !seen.contains($0.id) }
        page += 1
        if sort == .weird && q.isEmpty {
          // each page is a different odd tag; keep going until there's a screenful
          if walls.count < 24 && page < 10 { loading = false; await more() }
          return
        }
        if got.isEmpty || got.count < 24 {
          if q.isEmpty { done = true } else { onWiki = true }   // keyword searches continue into Wikimedia
        }
        if walls.count < 12 && onWiki { loading = false; await more() }
      } else {
        let got = try await API.keyword(q, page: wikiPage)
        guard t == token else { return }
        let seen = Set(walls.map(\.id)); walls += got.filter { !seen.contains($0.id) }
        wikiPage += 1
        if got.isEmpty && wikiPage > 3 { done = true }
        if walls.filter({ $0.source == "Wikimedia" }).count < 12 && !done && wikiPage < 6 { loading = false; await more() }
      }
    } catch { if t == token { self.error = error.localizedDescription } }
  }
}

// MARK: - Views

enum Pane: Hashable { case explore, photos, map, search, library }

struct ContentView: View {
  @Environment(\.openWindow) var openWindowAction
  @ObservedObject var lib = Library.shared
  @StateObject var br = Browser()
  @StateObject var loc = Locator()
  @StateObject var finder = Finder()
  @State var pane: Pane = .explore         // open on Explore; location is only looked up once you visit Photos or Map
  @State var picked: Wall?

  var body: some View {
    NavigationSplitView {
      List(selection: $pane) {
        Section("Any wallpaper") {
          Label("Explore", systemImage: "square.grid.2x2").tag(Pane.explore)
          Label("Search", systemImage: "magnifyingglass").tag(Pane.search)
        }
        Section("Around a pin") {
          Label("Photos", systemImage: "photo.on.rectangle").tag(Pane.photos)
          Label("Map", systemImage: "map").tag(Pane.map)
        }
        Section("Mine") { Label("Downloaded (\(lib.items.count))", systemImage: "folder").tag(Pane.library) }
      }
      .navigationSplitViewColumnWidth(180)
    } detail: {
      switch pane {
      case .photos: PhotosView(br: br, lib: lib, loc: loc, picked: $picked)
      case .map: MapPane(br: br, loc: loc, picked: $picked, pane: $pane)
      case .search: SearchView(finder: finder, lib: lib, picked: $picked)
      case .explore: ExploreView { topic in
        finder.query = topic; finder.sort = .relevance; finder.reload(); pane = .search
      }
      case .library: LibraryView(lib: lib)
      }
    }
    .onChange(of: loc.moved) { _, _ in br.here = loc.coord; br.reload() }
    .onChange(of: pane) { _, p in
      guard p == .photos || p == .map else { return }
      if loc.coord == nil { loc.start() } else if br.here == nil { br.here = loc.coord; br.reload() }   // saved pin
    }
    .onAppear { finder.reload() }
    .onChange(of: picked) { _, w in
      guard let w else { return }
      WallStore.shared.walls[w.id] = w; WallStore.shared.here = loc.coord
      openWindowAction(value: ViewerItem(wallID: w.id)); picked = nil
    }
  }
}

struct Thumb: View {
  let url: URL
  var body: some View {
    AsyncImage(url: url, transaction: .init(animation: .easeIn(duration: 0.15))) { ph in
      switch ph {
      case .success(let img): img.resizable().scaledToFill()
      case .failure: Image(systemName: "photo").foregroundStyle(.tertiary)
      default: Rectangle().fill(.quaternary)
      }
    }
    .frame(minWidth: 0, maxWidth: .infinity).aspectRatio(16 / 10, contentMode: .fit)
    .clipShape(RoundedRectangle(cornerRadius: 8))
  }
}

/// Where the pin is, how far to search, and ways to move it.
struct PinBar: View {
  @ObservedObject var br: Browser
  @ObservedObject var loc: Locator
  @State var typed = ""
  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "mappin.circle.fill").foregroundStyle(.red)
      Text(loc.coord == nil ? loc.status : loc.place).font(.headline).lineLimit(1)
      if br.loading { ProgressView().controlSize(.small) }
      Spacer()
      ForEach([10, 25, 50, 100, 250], id: \.self) { k in
        Button("\(k) km") { br.km = k; br.reload() }.buttonStyle(.bordered).controlSize(.small)
          .tint(br.km == k ? .accentColor : nil)
      }
      TextField("Go to a place…", text: $typed).textFieldStyle(.roundedBorder).frame(width: 170)
        .onSubmit { let t = typed; Task { await loc.lookup(t) } }
      Button { typed = ""; loc.start() } label: { Image(systemName: "location") }.help("Back to my location")
    }
  }
}

struct PhotosView: View {
  @Environment(\.openWindow) var openWindowAction
  func openViewer(_ w: Wall) { WallStore.shared.walls[w.id] = w; openWindowAction(value: ViewerItem(wallID: w.id)) }
  @ObservedObject var br: Browser
  @ObservedObject var lib: Library
  @ObservedObject var loc: Locator
  @Binding var picked: Wall?
  let cols = [GridItem(.adaptive(minimum: 220), spacing: 12)]

  var body: some View {
    ScrollView {
      PinBar(br: br, loc: loc).padding(.horizontal, 12).padding(.top, 10)
      LazyVGrid(columns: cols, spacing: 12) {
        ForEach(br.walls) { w in
          ClickTwice(single: { picked = w }, double: { openViewer(w) }) {
            Thumb(url: w.thumb)
              .overlay(alignment: .topTrailing) {
                if lib.has(w) != nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .green).padding(6) }
              }
              .overlay(alignment: .bottomLeading) {
                if let c = w.coord, let h = loc.coord {
                  Text(distanceText(h, c).replacingOccurrences(of: " away", with: "")).font(.caption2.bold())
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.black.opacity(0.55), in: Capsule()).foregroundStyle(.white).padding(6)
                }
              }
          }
          .help(w.title + " — click to view")
          .onAppear { if w.id == br.walls.last?.id { Task { await br.more() } } }
        }
      }
      .padding(12)
      if br.loading && br.walls.isEmpty { ProgressView().padding() }
      if let e = br.error { Text(e).foregroundStyle(.secondary).padding() }
      if !br.loading && br.walls.isEmpty && br.error == nil && loc.coord != nil {
        Text("No photos here yet. Try a bigger distance, or move the pin on the Map.").foregroundStyle(.secondary).padding(40)
      }
    }
    .navigationTitle("Photos")
    .searchable(text: $br.query, prompt: "optional keywords: beach, bridge, sunset…")
    .onSubmit(of: .search) { br.reload() }
  }
}

struct MapThumb: View {
  let url: URL
  var body: some View {
    AsyncImage(url: url) { ph in
      if let img = ph.image { img.resizable().scaledToFill() } else { Color.gray.opacity(0.4) }
    }
    .frame(width: 34, height: 34)
    .clipShape(RoundedRectangle(cornerRadius: 6))
    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white, lineWidth: 2))
    .shadow(radius: 2)
  }
}

struct SearchView: View {
  @Environment(\.openWindow) var openWindowAction
  func openViewer(_ w: Wall) { WallStore.shared.walls[w.id] = w; openWindowAction(value: ViewerItem(wallID: w.id)) }

  func grid(_ ws: [Wall]) -> some View {
    LazyVGrid(columns: cols, spacing: 12) {
      ForEach(ws) { w in
        ClickTwice(single: { picked = w }, double: { openViewer(w) }) {
          Thumb(url: w.thumb).overlay(alignment: .topTrailing) {
            if lib.has(w) != nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .green).padding(6) }
          }
          .overlay(alignment: .bottomLeading) {
            Text(w.size + " · " + (w.source == "Official site" ? w.author : w.source))
              .font(.caption2.bold()).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 3)
              .background(.black.opacity(0.55), in: Capsule()).foregroundStyle(.white).padding(6)
          }
        }
        .help(w.title + " — click to view")
        .onAppear { if w.id == finder.walls.last?.id { Task { await finder.more() } } }
      }
    }
    .padding(12)
  }
  @ObservedObject var finder: Finder
  @ObservedObject var lib: Library
  @Binding var picked: Wall?
  let cols = [GridItem(.adaptive(minimum: 220), spacing: 12)]

  var body: some View {
    ScrollView {
      HStack(spacing: 6) {
        let typed = !finder.query.trimmingCharacters(in: .whitespaces).isEmpty
        ForEach(API.Sort.allCases.filter { typed ? $0 != .weird : $0 != .relevance }, id: \.self) { s in
          Button(s.rawValue) { finder.sort = s; finder.reload() }.buttonStyle(.bordered).controlSize(.small)
            .tint(finder.sort == s ? .accentColor : nil)
        }

        Spacer()
        if typed { Text("Official sites · Wallhaven · Wikimedia").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
      }
      .padding(.horizontal, 12).padding(.top, 10)
      if finder.ready { grid(finder.walls) }
      if !finder.ready || finder.loading || finder.siteLoading {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text(finder.siteLoading && finder.site != nil ? "Searching, including \(finder.site!)…" : "Searching…").foregroundStyle(.secondary)
        }
        .padding(30)
      }
      if let e = finder.error { Text(e).foregroundStyle(.secondary).padding() }
      if finder.ready && !finder.loading && !finder.siteLoading && finder.walls.isEmpty && finder.error == nil {
        Text("Nothing found").foregroundStyle(.secondary).padding(40)
      }
    }
    .navigationTitle("Search")
    .searchable(text: $finder.query, prompt: "anything — a team, band, game, place, or paste a page link")
    .onSubmit(of: .search) { if [.toplist, .random, .weird, .hot].contains(finder.sort) { finder.sort = .relevance }; finder.reload() }
    .onChange(of: finder.query) { _, q in      // clearing the box goes back to browsing what's hot
      if q.isEmpty { if finder.sort == .relevance { finder.sort = .hot }; finder.reload() }
    }
  }
}

// MARK: - Explore: every topic worth browsing, grouped, each with a cover picture

struct Topic: Codable, Hashable { let label: String; let query: String; let count: Int; let cover: String?; let source: String }
struct Genre: Codable, Hashable { let name: String; let icon: String; let topics: [Topic] }
enum Genres {
  static func load() -> [Genre] {
    // an updated list in Application Support wins over the one built into the app
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Walls/genres.json")
    let u = FileManager.default.fileExists(atPath: support.path) ? support : Bundle.main.url(forResource: "genres", withExtension: "json")
    guard let u, let d = try? Data(contentsOf: u) else { return [] }
    return (try? JSONDecoder().decode([Genre].self, from: d)) ?? []
  }
}

struct ExploreView: View {
  let open: (String) -> Void
  @State var filter = ""
  @State var only: String?            // one group, or all
  @State var all: [Genre] = Genres.load()
  @State var open_: Set<String> = []     // groups expanded with "Show all"
  @State var width: CGFloat = 900
  var perRow: Int { max(1, Int((width - 24 + 10) / (170 + 10))) }   // matches the adaptive grid
  let cols = [GridItem(.adaptive(minimum: 170), spacing: 10)]

  var groups: [Genre] {
    let f = filter.trimmingCharacters(in: .whitespaces).lowercased()
    return all.filter { only == nil || $0.name == only }.compactMap { g in
      let ts = f.isEmpty ? g.topics : g.topics.filter { $0.label.lowercased().contains(f) || g.name.lowercased().contains(f) }
      return ts.isEmpty ? nil : Genre(name: g.name, icon: g.icon, topics: ts)
    }
  }

  var body: some View {
    ScrollView {
      // group chips: jump to one kind of thing, or see everything (they wrap onto more lines)
      Flow(spacing: 6) {
          Button("All") { only = nil }.buttonStyle(.bordered).tint(only == nil ? .accentColor : nil)
          ForEach(all, id: \.name) { g in
            Button { only = only == g.name ? nil : g.name } label: { Label(g.name, systemImage: g.icon) }
              .buttonStyle(.bordered).tint(only == g.name ? .accentColor : nil)
          }
      }
      .controlSize(.small).padding(.horizontal, 12).padding(.top, 10)

      LazyVStack(alignment: .leading, spacing: 18, pinnedViews: []) {
        ForEach(groups, id: \.name) { g in
          let full = only != nil || !filter.isEmpty || open_.contains(g.name)
          let shown = full ? g.topics : Array(g.topics.prefix(perRow * 2))
          VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
              Label("\(g.name)", systemImage: g.icon).font(.title3.bold())
              Spacer()
              if g.topics.count > perRow * 2 && only == nil && filter.isEmpty {
                Button(full ? "Show less" : "Show all \(g.topics.count)") {
                  withAnimation(.easeOut(duration: 0.15)) { if full { open_.remove(g.name) } else { open_.insert(g.name) } }
                }
                .buttonStyle(.link)
              }
            }
            LazyVGrid(columns: cols, spacing: 10) {
              ForEach(shown, id: \.label) { t in TopicTile(topic: t) { open(t.query) } }
            }
          }
          .padding(.bottom, 6)
        }
        if groups.isEmpty {
          VStack(spacing: 10) {
            Text(all.isEmpty ? "Topics are still being put together. Use Search in the meantime." : "No topic called “\(filter)”.").foregroundStyle(.secondary)
            if !filter.isEmpty { Button("Search everything for “\(filter)”") { open(filter) } }
          }
          .frame(maxWidth: .infinity).padding(40)
        }
      }
      .padding(12)
      .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w } })
    }
    .task {                              // pick up new covers while the topic list is still being filled in
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 8_000_000_000)
        let fresh = Genres.load(); if fresh != all { all = fresh }
      }
    }
    .navigationTitle("Explore")
    .navigationSubtitle("\(all.reduce(0) { $0 + $1.topics.count }) topics")
    .searchable(text: $filter, prompt: "filter topics…")
    .onSubmit(of: .search) { if groups.isEmpty, !filter.isEmpty { open(filter) } }
    .toolbar {
      Button {
        if let t = all.filter({ only == nil || $0.name == only }).flatMap(\.topics).randomElement() { open(t.query) }
      } label: { Label("Surprise me", systemImage: "dice") }.help("Open a random topic")
    }
  }
}

/// Lays children out left to right, wrapping onto new lines.
struct Flow: Layout {
  var spacing: CGFloat = 6
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let w = proposal.width ?? .infinity; var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
    for v in subviews {
      let s = v.sizeThatFits(.unspecified)
      if x > 0 && x + s.width > w { y += row + spacing; x = 0; row = 0 }
      x += s.width + spacing; row = max(row, s.height); widest = max(widest, x - spacing)
    }
    return CGSize(width: proposal.width ?? widest, height: y + row)
  }
  func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var x = b.minX, y = b.minY, row: CGFloat = 0
    for v in subviews {
      let s = v.sizeThatFits(.unspecified)
      if x > b.minX && x + s.width > b.maxX { y += row + spacing; x = b.minX; row = 0 }
      v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
      x += s.width + spacing; row = max(row, s.height)
    }
  }
}

struct TopicTile: View {
  let topic: Topic
  let action: () -> Void
  @State var hover = false
  var body: some View {
    Button(action: action) {
      ZStack(alignment: .bottomLeading) {
        Color.gray.opacity(0.2)
        if let c = topic.cover.flatMap(URL.init(string:)) {
          AsyncImage(url: c) { $0.image?.resizable().scaledToFill() }
        }
        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
        VStack(alignment: .leading, spacing: 1) {
          Text(topic.label).font(.callout.bold()).lineLimit(1)
          if topic.count > 0 { Text(topic.count >= 1000 ? "\(topic.count / 1000)k+" : "\(topic.count)").font(.caption2).opacity(0.8) }
          else if topic.count == 0 { Text("photos").font(.caption2).opacity(0.8) }
        }
        .foregroundStyle(.white).padding(8)
      }
      .aspectRatio(16 / 10, contentMode: .fit)
      .clipShape(RoundedRectangle(cornerRadius: 8))
      .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(hover ? 0.8 : 0), lineWidth: 2))
      .scaleEffect(hover ? 1.02 : 1).animation(.easeOut(duration: 0.12), value: hover)
    }
    .buttonStyle(.plain).onHover { hover = $0 }
  }
}

/// World map: click anywhere to move the pin. The circle is the search area; thumbnails are the photos found.
struct MapPane: View {
  @ObservedObject var br: Browser
  @ObservedObject var loc: Locator
  @Binding var picked: Wall?
  @Binding var pane: Pane
  @State var cam: MapCameraPosition = .automatic

  var body: some View {
    MapReader { proxy in
      Map(position: $cam) {
        if let c = loc.coord {
          MapCircle(center: c, radius: CLLocationDistance(br.km * 1000))
            .foregroundStyle(.red.opacity(0.08)).stroke(.red.opacity(0.6), lineWidth: 1.5)
          Marker(loc.place, systemImage: "photo.on.rectangle", coordinate: c).tint(.red)
        }
        ForEach(br.walls.filter { $0.coord != nil }) { w in
          Annotation("", coordinate: w.coord!) {
            Button { picked = w } label: { MapThumb(url: w.thumb) }.buttonStyle(.plain).help(w.title)
          }
        }
      }
      .mapStyle(.standard(elevation: .realistic))
      .mapControls { MapZoomStepper(); MapCompass(); MapScaleView() }
      .onTapGesture { pt in if let c = proxy.convert(pt, from: .local) { loc.use(c, fly: false) } }
    }
    .safeAreaInset(edge: .top) {
      VStack(alignment: .leading, spacing: 6) {
        PinBar(br: br, loc: loc)
        HStack {
          Text("Click anywhere on the map to move the pin.").font(.caption).foregroundStyle(.secondary)
          Spacer()
          Text("\(br.walls.count) photos").font(.caption).foregroundStyle(.secondary)
          Button("Show as grid") { pane = .photos }.controlSize(.small)
        }
      }
      .padding(10).background(.regularMaterial)
    }
    .navigationTitle("Map")
    .onAppear { fly(world: loc.coord == nil) }
    .onChange(of: loc.recenter) { _, _ in fly(world: false) }
  }

  func fly(world: Bool) {
    if world || loc.coord == nil {
      cam = .region(MKCoordinateRegion(center: .init(latitude: 25, longitude: 0), span: .init(latitudeDelta: 140, longitudeDelta: 300)))
    } else {
      let d = Double(br.km) * 1000 * 3.2
      withAnimation { cam = .region(MKCoordinateRegion(center: loc.coord!, latitudinalMeters: d, longitudinalMeters: d)) }
    }
  }
}

struct LibraryView: View {
  @Environment(\.openWindow) var openWindowAction
  @ObservedObject var lib: Library
  @AppStorage("mapBadge") var badge = false
  let cols = [GridItem(.adaptive(minimum: 220), spacing: 12)]

  var body: some View {
    ScrollView {
      if lib.items.isEmpty {
        Text("Nothing downloaded yet. Pick one in Photos.").foregroundStyle(.secondary).padding(40)
      }
      LazyVGrid(columns: cols, spacing: 12) {
        ForEach(lib.items) { s in
          VStack(alignment: .leading, spacing: 4) {
            Thumb(url: lib.url(s))
              .overlay(RoundedRectangle(cornerRadius: 8).stroke(lib.current?.hasPrefix((s.file as NSString).deletingPathExtension) == true
                                                                 ? Color.accentColor : .clear, lineWidth: 3))
              .onTapGesture { openWindowAction(value: ViewerItem(file: s.file)) }
              .help("Click to view")
            Text(s.title).font(.caption.bold()).lineLimit(1)
            Text("\(s.author) · \(s.license)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
          }
          .contextMenu {
            Button("Set as Wallpaper") { Task { try? await lib.setWallpaper(s, badge: false) } }
            if s.lat != nil { Button("Set with Map Badge") { Task { try? await lib.setWallpaper(s, badge: true) } } }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([lib.url(s)]) }
            Button("Open Source Page") { NSWorkspace.shared.open(s.page) }
            Divider()
            Button("Move to Trash", role: .destructive) { lib.remove(s) }
          }
        }
      }
      .padding(12)
    }
    .navigationTitle("Downloaded")
    .navigationSubtitle("\(lib.items.count) wallpapers · \(lib.diskUsage) · click to view, right-click for more")
  }
}

// MARK: - Big viewer window (resizable, full screen, zoom)

/// What a viewer window shows: a search result (by id) or a downloaded file.
struct ViewerItem: Codable, Hashable { var wallID: String? = nil; var file: String? = nil }
@MainActor final class WallStore {
  static let shared = WallStore(); var walls: [String: Wall] = [:]
  var here: CLLocationCoordinate2D?          // the pin, for "x mi from the pin"
}

/// Single click and double click on the same view, without the double click also firing the single one.
struct ClickTwice<Content: View>: View {
  let single: () -> Void, double: () -> Void
  @ViewBuilder let content: () -> Content
  var body: some View {
    content().contentShape(Rectangle())
      .gesture(TapGesture(count: 2).onEnded(double).exclusively(before: TapGesture(count: 1).onEnded(single)))
  }
}

struct ViewerView: View {
  let item: ViewerItem
  @ObservedObject var lib = Library.shared
  @AppStorage("mapBadge") var badge = false
  @State var hires: URL?
  @State var zoom: CGFloat = 1
  @State var pinch: CGFloat = 1
  @State var busy = false
  @State var status: String?
  @State var info = false
  @State var place: String?

  var wall: Wall? { item.wallID.flatMap { WallStore.shared.walls[$0] } }
  var saved: Saved? { item.file.flatMap { f in lib.items.first { $0.file == f } } ?? wall.flatMap { lib.has($0) } }
  var title: String { wall?.title ?? saved?.title ?? "Preview" }

  var coord: CLLocationCoordinate2D? {
    wall?.coord ?? saved.flatMap { s in s.lat.flatMap { la in s.lon.map { CLLocationCoordinate2D(latitude: la, longitude: $0) } } }
  }

  var body: some View {
    HStack(spacing: 0) {
      viewer
      if info { infoPanel.transition(.move(edge: .trailing)) }
    }
    .navigationTitle(title)
    .frame(minWidth: 500, minHeight: 320)
    .task {
      if let w = wall, saved == nil { hires = try? await API.downloadURL(w, width: 2560) }
    }
    .task(id: info) { if info, place == nil, let c = coord { place = await Locator.name(for: c) ?? "Unknown place" } }
  }

  var infoPanel: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        Text(title).font(.headline).lineLimit(4)
        if let c = coord {
          Map(initialPosition: .region(MKCoordinateRegion(center: c, latitudinalMeters: 60_000, longitudinalMeters: 60_000))) {
            Marker("", coordinate: c).tint(.red)
            if let h = WallStore.shared.here { Marker("Pin", systemImage: "mappin", coordinate: h).tint(.blue) }
          }
          .frame(height: 150).clipShape(RoundedRectangle(cornerRadius: 8))
          Label(place ?? "…", systemImage: "mappin.and.ellipse").font(.callout).lineLimit(2)
          if let h = WallStore.shared.here { Text(distanceText(h, c) + " from the pin").font(.caption).foregroundStyle(.secondary) }
          Toggle("Add map badge when setting", isOn: $badge).font(.caption).toggleStyle(.checkbox)
        }
        Divider()
        if let a = wall?.author ?? saved?.author { Label(a, systemImage: "person").font(.caption) }
        if let l = wall?.license ?? saved?.license { Label(l, systemImage: "checkmark.seal").font(.caption) }
        if let z = wall?.size { Label(z, systemImage: "aspectratio").font(.caption) }
        if let src = wall?.source ?? saved?.source { Label(src, systemImage: "globe").font(.caption) }
        if let p = wall?.page ?? saved?.page { Link("Open source page", destination: p).font(.caption) }
      }
      .padding(14)
    }
    .frame(width: 260)
    .background(.background)
  }

  var viewer: some View {
    GeometryReader { geo in
      let z = max(1, zoom * pinch)
      ScrollView(z > 1 ? [.horizontal, .vertical] : [], showsIndicators: z > 1) {
        picture
          .frame(width: geo.size.width * z, height: geo.size.height * z)
      }
      .frame(width: geo.size.width, height: geo.size.height)
      .background(Color.black)
      .gesture(MagnifyGesture().onChanged { pinch = $0.magnification }.onEnded { _ in zoom = min(6, max(1, zoom * pinch)); pinch = 1 })
      .onTapGesture(count: 2) { withAnimation(.easeOut(duration: 0.2)) { zoom = zoom > 1 ? 1 : 2.5 } }
    }
    .overlay(alignment: .bottom) { controls }
  }

  @ViewBuilder var picture: some View {
    if let s = saved, let img = NSImage(contentsOf: lib.url(s)) {
      Image(nsImage: img).resizable().scaledToFit()
    } else if let w = wall {
      AsyncImage(url: hires ?? w.preview) { ph in
        if let i = ph.image { i.resizable().scaledToFit() }
        else { AsyncImage(url: w.preview) { $0.image?.resizable().scaledToFit() }.overlay { ProgressView() } }
      }
    } else {
      Text("This preview is no longer available.").foregroundStyle(.secondary)
    }
  }

  var controls: some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.headline).lineLimit(1)
        Text([wall?.author ?? saved?.author, wall?.license ?? saved?.license, wall?.size].compactMap { $0 }.joined(separator: " · "))
          .font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer()
      if let s = status { Text(s).font(.caption).foregroundStyle(.secondary) }
      if busy { ProgressView().controlSize(.small) }
      Text(zoom > 1 ? "\(Int(zoom * 100))%" : "Fit").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      Button { withAnimation { zoom = 1 } } label: { Image(systemName: "arrow.down.right.and.arrow.up.left") }.help("Fit to window")
      Button { withAnimation(.easeOut(duration: 0.2)) { info.toggle() } } label: { Image(systemName: info ? "info.circle.fill" : "info.circle") }
        .help("Info: where it was taken, credit, license").keyboardShortcut("i", modifiers: .command)
      if saved == nil { Button("Download") { go(set: false) }.disabled(busy || wall == nil) }
      Button("Set as Wallpaper") { go(set: true) }.keyboardShortcut(.defaultAction).disabled(busy)
    }
    .padding(12)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    .padding(14)
  }

  func go(set: Bool) {
    busy = true; status = saved == nil ? "Downloading…" : nil
    Task {
      do {
        let s: Saved
        if let have = saved { s = have } else if let w = wall { s = try await lib.download(w) } else { busy = false; return }
        if set { try await lib.setWallpaper(s, badge: badge && s.lat != nil); status = "Wallpaper set ✓" } else { status = "Saved to Pictures/Walls ✓" }
      } catch { status = "Failed: \(error.localizedDescription)" }
      busy = false
    }
  }
}

@main struct WallsApp: App {
  init() { URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 256 << 20) }
  /// Preview windows open at about 65% of the screen width, in a 16:10 shape, never taller than 70% of the screen.
  static var viewerSize: CGSize {
    let v = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
    let w = min(v.width * 0.65, v.height * 0.7 * 1.6)
    return CGSize(width: w.rounded(), height: (w / 1.6).rounded())
  }
  var body: some Scene {
    WindowGroup("Walls") { ContentView().frame(minWidth: 960, minHeight: 600) }
      .windowToolbarStyle(.unified)
      .defaultSize(width: 1180, height: 780)
    WindowGroup("Preview", for: ViewerItem.self) { $item in
      if let item { ViewerView(item: item) }
    }
    .defaultSize(Self.viewerSize)
    .defaultWindowPlacement { _, context in            // same comfortable size every time, centred
      let v = context.defaultDisplay.visibleRect.size
      let w = min(v.width * 0.65, v.height * 0.7 * 1.6)
      return WindowPlacement(.center, size: CGSize(width: w.rounded(), height: (w / 1.6).rounded()))
    }
    .restorationBehavior(.disabled)                      // don't reopen at whatever size the last preview had
  }
}

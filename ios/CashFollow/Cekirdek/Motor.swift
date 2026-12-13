import Foundation
import JavaScriptCore
import Security

// Aracın kullanıcıya gösterilecek hatası (doğrulama) ya da iç hata
struct AracHatasi: LocalizedError {
    let message: String
    let user: Bool
    var errorDescription: String? { user ? AracHatasi.cevir(message) : message }

    // Araçların (mcp/tools.js) İngilizce doğrulama hatalarından tekrar işlemlerinde formların karşılaşabildikleri,
    // uygulamanın dilinde (web'deki metinleri); diğerleri olduğu gibi
    static func cevir(_ m: String) -> String {
        func sayi(_ r: Regex<(Substring, Substring)>) -> String? { m.firstMatch(of: r).map { String($0.1) } }
        if let n = sayi(#/^It happened more than (\d+) times before/#) {
            return L("Bu tarihten önce {0} kezden çok tekrarlamış; bölünemez. Bütün tekrarlarını değiştirin.", n)
        }
        if let n = sayi(#/^At most (\d+) skipped times/#) { return L("En fazla {0} tekrar atlanabilir.", n) }
        if let n = sayi(#/^That is more than (\d+) times; pick an earlier end/#) { return L("Tekrar 2–{0} kez arası olmalı.", n) }
        if m.hasPrefix("Nothing is left on or before") { return L("Bu aya kadar hiç tekrar yok; istemiyorsan sil.") }
        if m.hasPrefix("It doesn't repeat on or after") { return L("Bu tarihten sonra tekrar yok.") }
        return m
    }
}

// Kayıtlı verinin (web'deki localStorage cashflow.v1 biçimi) bellekteki kopyası; JavaScript native.load / save ile okur
// ve yazar, Depo diske yazar.
final class VeriKutusu {
    var json: String
    var onSave: ((String) -> Void)?
    init(json: String = "") { self.json = json }
}

// Web'in hesap modüllerini ve asistan araçlarını (mcp/tools.js) çalıştıran JavaScriptCore bağlamı. Hesap kuralları
// (kesim / son ödeme, taksit, bakiye, borç) burada yeniden yazılmaz: ekranlar araçları çağırır. Ana iş parçacığında.
@MainActor
final class Motor {
    // Yükleme sırası: her modül kendinden öncekileri genel nesneden alır (ios/js/kopru.js)
    private static let scripts = ["dil", "para", "tekrar", "taksit", "varlik", "borc", "kategori", "eposta", "icgoru", "nakit", "tablo", "kopru"]

    let box: VeriKutusu
    private let context: JSContext
    private let kopru: JSValue
    private var lastException: String?

    init() throws {
        guard let context = JSContext() else { throw AracHatasi(message: "JavaScriptCore açılamadı", user: false) }
        let box = VeriKutusu()
        self.box = box
        self.context = context
        context.name = "CashFollow"

        let native = JSValue(newObjectIn: context)!
        let load: @convention(block) () -> String = { box.json }
        let save: @convention(block) (String) -> Void = { json in
            box.json = json
            box.onSave?(json)
        }
        let random: @convention(block) (Int) -> [Int] = { n in
            var bytes = [UInt8](repeating: 0, count: max(n, 0))
            if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
                bytes = bytes.map { _ in UInt8.random(in: 0...255) }
            }
            return bytes.map(Int.init)
        }
        let log: @convention(block) (String, String) -> Void = { level, msg in
            #if DEBUG
            print("js \(level): \(msg)")
            #endif
        }
        native.setObject(unsafeBitCast(load, to: AnyObject.self), forKeyedSubscript: "load" as NSString)
        native.setObject(unsafeBitCast(save, to: AnyObject.self), forKeyedSubscript: "save" as NSString)
        native.setObject(unsafeBitCast(random, to: AnyObject.self), forKeyedSubscript: "random" as NSString)
        native.setObject(unsafeBitCast(log, to: AnyObject.self), forKeyedSubscript: "log" as NSString)
        context.setObject(native, forKeyedSubscript: "native" as NSString)

        var failure: String?
        context.exceptionHandler = { _, value in
            failure = value?.toString() ?? "JavaScript hatası"
        }
        for name in Self.scripts {
            guard let url = Bundle.main.url(forResource: name, withExtension: "js", subdirectory: "js"),
                  let src = try? String(contentsOf: url, encoding: .utf8) else {
                throw AracHatasi(message: "\(name).js uygulama paketinde yok (Xcode → Web modülleri adımı)", user: false)
            }
            context.evaluateScript(src, withSourceURL: url)
            if let failure { throw AracHatasi(message: "\(name).js: \(failure)", user: false) }
        }
        // Paylaşılan modüllerin metinleri (içgörüler, kategoriler, tekrar…) uygulamanın dilinde (dil.js)
        if Dil.turkceDegil {
            context.objectForKeyedSubscript("Dil")?.invokeMethod("setLang", withArguments: [Dil.kod, Dil.sozlukJSON, Dil.yedekJSON])
        }
        guard let kopru = context.objectForKeyedSubscript("Kopru"), kopru.isObject else {
            throw AracHatasi(message: "Kopru yüklenemedi", user: false)
        }
        guard let url = Bundle.main.url(forResource: "tools", withExtension: "js", subdirectory: "js"),
              let tools = try? String(contentsOf: url, encoding: .utf8) else {
            throw AracHatasi(message: "tools.js uygulama paketinde yok", user: false)
        }
        kopru.invokeMethod("loadTools", withArguments: [tools])
        if let failure { throw AracHatasi(message: "tools.js: \(failure)", user: false) }
        self.kopru = kopru

        context.exceptionHandler = { [weak self] _, value in
            self?.lastException = value?.toString() ?? "JavaScript hatası"
        }
    }

    // ── Araçlar (mcp/tools.js) ──────────────────────────────────────────────────

    // Aracı çalıştırır, cevabı JSON olarak döndürür. Araçlar ağ beklemez (kurlar önceden verilir): sonuç JavaScriptCore
    // çağrıdan dönerken bekleyen işleri (Promise) bitirince gelir.
    @discardableResult
    func runJSON(_ tool: String, _ args: [String: Any] = [:]) throws -> Data {
        let argsData = try JSONSerialization.data(withJSONObject: args)
        var out: String?
        var error: AracHatasi?
        let done: @convention(block) (JSValue, JSValue) -> Void = { value, err in
            if err.isObject {
                error = AracHatasi(message: err.forProperty("message")?.toString() ?? "Hata",
                                   user: err.forProperty("user")?.toBool() ?? false)
            } else {
                out = value.toString()
            }
        }
        lastException = nil
        kopru.invokeMethod("run", withArguments: [tool, String(decoding: argsData, as: UTF8.self), "", JSValue(object: unsafeBitCast(done, to: AnyObject.self), in: context)!])
        if out == nil && error == nil { context.evaluateScript("void 0") }   // bekleyen işler bitsin
        if let error { throw error }
        if let lastException { throw AracHatasi(message: lastException, user: false) }
        guard let out else { throw AracHatasi(message: "\(tool) sonuç vermedi", user: false) }
        return Data(out.utf8)
    }

    func run<T: Decodable>(_ tool: String, _ args: [String: Any] = [:], as type: T.Type = T.self) throws -> T {
        let data = try runJSON(tool, args)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AracHatasi(message: "\(tool) cevabı okunamadı: \(error)", user: false)
        }
    }

    // ── Kurlar, fiyatlar, sabitler ─────────────────────────────────────────────

    // Hesabın ana para birimi (ülkesinden; para.js): veri, kurlar ve araçlar onunla
    func setHome(_ code: String) { kopru.invokeMethod("setHome", withArguments: [code]) }
    // Hesabın ülkesi: ana para birimi ondan (döner), özellikler de (Pay in 4, kartın faizi, fon / hisse…; para.js features)
    @discardableResult
    func setCountry(_ code: String) -> String { kopru.invokeMethod("setCountry", withArguments: [code])?.toString() ?? "TRY" }
    // Nakit sayılanlar (Nakit grafiği); nil varsayılan (ana para birimi ve para piyasası fonları)
    func setCashDef(_ list: [String]?) {
        let json = list.flatMap { try? JSONSerialization.data(withJSONObject: $0) }.map { String(decoding: $0, as: UTF8.self) }
        kopru.invokeMethod("setCashDef", withArguments: [json.map { $0 as Any } ?? NSNull()])
    }
    func homeOf(country: String) -> String {
        kopru.forProperty("sync")?.invokeMethod("homeOf", withArguments: [country])?.toString() ?? "TRY"
    }

    func setRates(_ json: String?) { kopru.invokeMethod("setRates", withArguments: [json.map { $0 as Any } ?? NSNull()]) }
    func setPrices(_ json: String?) { kopru.invokeMethod("setPrices", withArguments: [json.map { $0 as Any } ?? NSNull()]) }

    // Banka e-postaları: işlenmemişler (JSON) ve sunucuda işlendi yapılanlar; araç geri bıraktıklarını inboxReleased verir
    // latest: gelen son e-posta (Senkron.inboxLatest; list_inbox → lastEmail)
    func setInbox(rows: String, granted: [Int] = [], latest: String = "") {
        let g = String(decoding: (try? JSONSerialization.data(withJSONObject: granted)) ?? Data("[]".utf8), as: UTF8.self)
        kopru.invokeMethod("setInbox", withArguments: [rows, g, latest])
    }
    // Banka mesajı (SMS; Mesajlar.swift): kuralların gördüğü tür ("otp", "spend", "other", "unsure") ve mesajın
    // kuyruğa alınıp alınmayacağı (ipucu: telefondaki modelin okuduğu; eposta.js sms)
    func smsKind(_ metin: String) -> String {
        kopru.invokeMethod("smsKind", withArguments: [metin])?.toString() ?? "other"
    }
    func smsSkip(_ metin: String, ipucu: Mesajlar.Ipucu?) -> Bool {
        let h = ipucu.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
        return kopru.invokeMethod("smsSkip", withArguments: [metin, h])?.toBool() ?? true
    }
    func inboxReleased() -> [Int] {
        guard let json = kopru.invokeMethod("inboxReleased", withArguments: [])?.toString(),
              let ids = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [Int] else { return [] }
        return ids
    }

    // Ülkenin hazır düzenli gelir / giderleri (para.js presets; kopru.js presets), bugüne göre ilk tarihleriyle
    struct Sablon: Decodable, Identifiable, Hashable {
        let id: String; let side: String; let desc: String; let hint: String; let date: String
        let `repeat`: Int; let every: Int?; let label: String
        let category: String?     // giderin harcama kategorisi (kategori.js)
        // "12 ayda bir", "Ayda bir · 10 kez"
        var tekrar: String {
            guard self.repeat > 1 else { return label }
            return label + " · " + L("{0} kez", self.repeat)
        }
    }
    func presets(side: String) -> [Sablon] {
        guard let json = kopru.invokeMethod("presets", withArguments: [side])?.toString() else { return [] }
        return (try? JSONDecoder().decode([Sablon].self, from: Data(json.utf8))) ?? []
    }
    // İlk açılışın "Ayını kur" kalemleri (para.js planItems): maaş, ülkenin giderleri ve gelirleri (yoksa temel giderler)
    func planItems() -> [Sablon] {
        guard let json = kopru.invokeMethod("planItems", withArguments: [])?.toString() else { return [] }
        return (try? JSONDecoder().decode([Sablon].self, from: Data(json.utf8))) ?? []
    }

    func marketCodes() -> [String] {
        kopru.invokeMethod("marketCodes", withArguments: [])?.toArray()?.compactMap { $0 as? String } ?? []
    }

    func constants() -> Sabitler? {
        guard let json = kopru.invokeMethod("constants", withArguments: [])?.toString() else { return nil }
        return try? JSONDecoder().decode(Sabitler.self, from: Data(json.utf8))
    }

    // Kişi / kart adı ve kimliği → renk sırası (Tema.seri)
    func colors() -> Renkler {
        guard let json = kopru.invokeMethod("colors", withArguments: [])?.toString(),
              let r = try? JSONDecoder().decode(Renkler.self, from: Data(json.utf8)) else { return Renkler(people: [:], cards: [:]) }
        return r
    }

    var defaultState: String { kopru.invokeMethod("defaultState", withArguments: [])?.toString() ?? "" }

    // ── Grafikler (nakit.js) ───────────────────────────────────────────────────

    private func call(_ fn: String, _ args: [Any]) throws -> Data {
        lastException = nil
        let out = kopru.invokeMethod(fn, withArguments: args)
        if let lastException { throw AracHatasi(message: "\(fn): \(lastException)", user: false) }
        guard let text = out?.toString() else { throw AracHatasi(message: "\(fn) sonuç vermedi", user: false) }
        return Data(text.utf8)
    }

    // Nakit grafiği: start "today" ya da ayın günü, shift dönem kaydırır
    func cash(start: String, shift: Int) throws -> NakitSerisi {
        try JSONDecoder().decode(NakitSerisi.self, from: call("cash", [start, shift]))
    }

    struct VarlikPlani: Decodable { let span: Int?; let codes: [String] }
    func assetPlan(range: String) throws -> VarlikPlani {
        try JSONDecoder().decode(VarlikPlani.self, from: call("assetPlan", [range]))
    }

    // series: kod → [["YYYY-MM-DD", kapanış], …] (/api/gecmis)
    func asset(range: String, seriesJSON: String) throws -> VarlikSerisi? {
        try JSONDecoder().decode(VarlikSerisi?.self, from: call("asset", [range, seriesJSON]))
    }

    // ── Kayıt kolaylıkları, kutlama, ay kapanışı, kesim günleri (icgoru.js; kopru.js) ──

    // Kullanıcının bu işyerine daha önce verdiği kategori (add_purchase kendiliğinden koyar); yoksa nil
    func rememberedCategory(_ desc: String) -> String? {
        (try? JSONDecoder().decode(String?.self, from: call("rememberedCategory", [desc]))) ?? nil
    }

    // Harcama formunun işyeri önerileri: q yazılan metin (boşsa en son kullanılanlar)
    func merchants(_ q: String = "", limit: Int = 6) -> [Isyeri] {
        (try? JSONDecoder().decode([Isyeri].self, from: call("merchants", [q, limit]))) ?? []
    }

    // Tek satırla kayıt: "buzdolabı 36000 bonus 6 taksit" (taksit.js parseLine); tek satır değilse nil
    func parseLine(_ text: String, decimal: String) -> TekSatir? {
        try? JSONDecoder().decode(TekSatir?.self, from: call("parseLine", [text, decimal]))
    }

    // Son ödemesi from–to (YYYY-MM-DD) arasında olan taksitli harcamalar
    func finishing(from: String, to: String) -> [BitenTaksit] {
        (try? JSONDecoder().decode([BitenTaksit].self, from: call("finishing", [from, to]))) ?? []
    }

    // Ay kapanışı: month "YYYY-MM"; boşsa geçen ay
    func monthSummary(_ month: String = "") -> AyOzeti? {
        try? JSONDecoder().decode(AyOzeti.self, from: call("monthSummary", [month]))
    }

    // Kartların bugünden sonraki ilk hesap kesimleri
    func cutoffs() -> [KesimGunu] {
        (try? JSONDecoder().decode([KesimGunu].self, from: call("cutoffs", []))) ?? []
    }

    // ── Eşitleme (tablo.js; Senkron.swift) ─────────────────────────────────────

    private func sync(_ fn: String, _ args: [Any]) throws -> JSValue {
        lastException = nil
        guard let s = kopru.forProperty("sync"), let v = s.invokeMethod(fn, withArguments: args) else {
            throw AracHatasi(message: "sync.\(fn)", user: false)
        }
        if let lastException { throw AracHatasi(message: "sync.\(fn): \(lastException)", user: false) }
        return v
    }

    var tables: [String] { kopru.forProperty("sync")?.forProperty("TABLES")?.toArray()?.compactMap { $0 as? String } ?? [] }
    var schema: Int { Int(kopru.forProperty("sync")?.forProperty("SCHEMA")?.toInt32() ?? 0) }

    func isBlank(_ state: String) -> Bool { (try? sync("isBlank", [state]).toBool()) ?? true }
    func stale(state: String, base: String) throws -> Bool { try sync("stale", [state, base]).toBool() }
    func rekey(base: String) throws -> String { try sync("rekey", [base]).toString() }
    func changes(state: String, base: String) throws -> String { try sync("changes", [state, base]).toString() }
    func fromRows(state: String, rows: String) throws -> String { try sync("fromRows", [state, rows]).toString() }
    func merge(state: String, base: String, rows: String) throws -> String { try sync("merge", [state, base, rows]).toString() }
    func combine(account: String, local: String) throws -> String { try sync("combine", [account, local]).toString() }
    func premium(row: String?, now: Date = Date()) -> Bool {
        (try? sync("premium", [row.map { $0 as Any } ?? NSNull(), now.timeIntervalSince1970 * 1000]).toBool()) ?? false
    }
}

struct Sabitler: Decodable {
    struct Ulke: Decodable, Identifiable, Hashable { let code: String; let name: String; let currency: String; var id: String { code } }
    struct Kategori: Decodable, Identifiable, Hashable {
        let id: String; let name: String; let hint: String
        var count: Int? = nil   // BNPL sağlayıcısında: ödeme sayısı (Pay in 4: 4; Hollanda'nın in3'ü: 3)
        var days: Int? = nil    // ödemeler arası gün (14; ayda bir 30)
    }
    struct Varlik: Decodable, Identifiable, Hashable {
        let code: String; let name: String; let short: String; let symbol: String; let digits: Int
        var id: String { code }
    }
    let categories: [Kategori]
    let assets: [Varlik]          // formlarda: ana para birimi, sık kullanılan yabancılar, altın
    let currencies: [Varlik]
    let countries: [Ulke]
    let home: String
    // Ülkeye göre özellikler (para.js features; kopru.js constants)
    let country: String?
    let installments: String?     // "primary": taksit seçenekleri hep açık; "secondary": form peşin başlar, "Taksitli"
    let markets: Bool             // fon ve hisse (yalnızca Türkiye)
    let apr: Bool?                // kartın yıllık faizi, döner kredi (ABD, Kanada, Birleşik Krallık, Avustralya…)
    let bnpl: Bool?               // şimdi al sonra öde, Pay in 4
    let bankEmails: Bool?         // banka e-postaları (yalnızca Türkiye)
    let excelImport: Bool?        // Excel içe aktarma, web'de (yalnızca Türkiye)
    let bnplProviders: [Kategori]?    // ülkede sunulan sağlayıcılar (id, name; sonda Diğer)
    let bnplAll: [Kategori]?          // bütün sağlayıcılar: kayıtlı harcamanın sağlayıcısı başka ülkeninse adı
    let bonus: Bool?              // bonus ödemesi, ボーナス払い (Japonya)
    let bonusMonths: [Int]?       // varsayılan bonus ayları [yaz, kış]
    let cashDefault: [String]     // nakit tanımının varsayılanı
    let inboxBanks: [String]?     // banka e-postaları: desteklenen bankalar
    let smsWords: [String]?       // banka mesajları: otomasyonun "Mesaj şunu içerir" sözcükleri (eposta.js smsWords; ilki asıl)
}

struct Renkler: Decodable {
    let people: [String: Int]
    let cards: [String: Int]
}

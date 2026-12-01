import SwiftUI

// Tutar ve tarih biçimleri: Türkçede web'deki gibi (tr_TR), diğer dillerde uygulamanın dili ve telefonun bölgesiyle
// (en_US: $1,234.56, Nov 20; de_DE: 1.234,56 $, 20. Nov.; ja_JP: 11月20日). Arapçada Körfez bankaları gibi Batı rakamları
// ve Miladi takvim (ar_SA'nın varsayılanı Hicri takvim ve ٠١٢ rakamlarıdır): 1,234.50 د.إ.‏, 20 نوفمبر
enum Bicim {
    static let locale: Locale = {
        guard Dil.turkceDegil else { return Locale(identifier: "tr_TR") }
        let bolge = Locale.current.region?.identifier
        if Dil.arapca { return Locale(identifier: "ar_\(bolge ?? "AE")@numbers=latn;calendar=gregorian") }
        return Locale(identifier: bolge.map { "\(Dil.kod)_\($0)" } ?? Dil.kod)
    }()

    // Hesabın ana para birimi (ülkesinden; Model.applyCountry ayarlar). tl() ana para biriminde yazar.
    static var home = "TRY"
    static var homeSymbol = "₺"
    static var homeShort = "TL"
    static var homeDigits = 2   // kuruş hanesi: yen 0, Kuveyt dinarı 3 (para.js digits)

    static func tl(_ v: Double, fraction: Bool = true) -> String {
        v.formatted(.currency(code: home).locale(locale).precision(.fractionLength(fraction ? homeDigits : 0)))
    }

    // Varlığın kendi biriminde: "100 $", "12,500 gr", fon / hissede adet
    static func amount(_ v: Double, asset: String) -> String {
        if asset == home { return tl(v) }
        if asset == "GAU" { return v.formatted(.number.locale(locale).precision(.fractionLength(0...3))) + (Dil.arapca ? " غ" : Dil.turkceDegil ? " g" : " gr") }
        if asset.count == 3, asset.allSatisfy(\.isUppercase) { return v.formatted(.currency(code: asset).locale(locale)) }
        return L("{0} adet", v.formatted(.number.locale(locale).precision(.fractionLength(0...4))))
    }

    // Kart adı: kartsız ödemeler araçlardan "Nakit" diye gelir (veri değeri; karşılaştırmalar bununla), gösterirken çevrilir
    static func kartAdi(_ s: String) -> String { s == "Nakit" ? L("Nakit") : s }

    // Ülke ve para birimi adı: İngilizcede telefonun dilinde (Apple'ın adları), Türkçede para.js'teki ad
    static func ulkeAdi(_ code: String, _ tr: String) -> String {
        Dil.turkceDegil ? (Locale.current.localizedString(forRegionCode: code) ?? tr) : tr
    }
    static func paraAdi(_ code: String, _ tr: String) -> String {
        if code == "GAU" { return L("Gram altın") }
        return Dil.turkceDegil ? (Locale.current.localizedString(forCurrencyCode: code).map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? tr) : tr
    }

    // Tam sayı yüzde: Türkçede "%45", İngilizcede "45%"
    static func yuzde(_ n: Int) -> String { Dil.turkceDegil ? "\(n)%" : "%\(n)" }
    // Ondalıklı oran (APR): "24.99%", "%24,99"
    static func oran(_ v: Double) -> String {
        let s = v.formatted(.number.locale(locale).grouping(.never).precision(.fractionLength(0...2)))
        return Dil.turkceDegil ? "\(s)%" : "%\(s)"
    }

    static func percent(_ v: Double) -> String {
        isaret(v >= 0 ? "+" : "", (v / 100).formatted(.percent.locale(locale).precision(.fractionLength(0...2))))
    }

    // Tutarın başına "+" / "−": sağdan solada ICU'nun eksi işaretindeki gibi yön işaretleriyle (RLM LRM işaret), yoksa
    // işaret sayının sağına düşer ("55,268+")
    static func isaret(_ sign: String, _ s: String) -> String {
        guard Dil.arapca, !sign.isEmpty else { return sign + s }
        return "\u{200F}\u{200E}" + sign + (s.hasPrefix("\u{200F}") ? String(s.dropFirst()) : s)
    }

    // Gün anahtarlarıyla aynı saat dilimindeki takvim; grafikler eksen ve ay gruplarını bununla kurar
    static let takvim: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = Yapilandirma.timeZone
        c.locale = locale
        return c
    }()
    static var tarih: Date.FormatStyle { Date.FormatStyle(locale: locale, calendar: takvim, timeZone: Yapilandirma.timeZone) }

    // "YYYY-MM-DD" (Türkiye günü) ↔ Date
    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = Yapilandirma.timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func date(_ key: String) -> Date? { dayFormat.date(from: key) }
    static func key(_ date: Date) -> String { dayFormat.string(from: date) }
    // "2026-01" + (-1) → "2025-12"
    static func ayEkle(_ ym: String, _ n: Int) -> String {
        let p = ym.split(separator: "-").compactMap { Int($0) }
        guard p.count >= 2 else { return ym }
        let i = p[0] * 12 + p[1] - 1 + n
        return String(format: "%04d-%02d", i / 12, i % 12 + 1)
    }

    // "20 Kasım", başka yılsa "20 Kasım 2027"
    static func day(_ key: String?) -> String {
        guard let key, let d = date(key) else { return "—" }
        let buYil = key.prefix(4) == Bicim.key(Date()).prefix(4)
        return bicimci(buYil ? "dMMMM" : "dMMMMyyyy", tr: buYil ? "d MMMM" : "d MMMM yyyy").string(from: d)
    }

    // "2026-11" → "Kasım 2026"
    static func month(_ ym: String?) -> String {
        guard let ym, let d = date(ym + "-01") else { return "—" }
        return bicimci("yMMMM", tr: "LLLL yyyy").string(from: d)
    }

    // Tarih biçimcileri bir kez kurulur: her satırda yeni DateFormatter (ve şablondan biçim) listeleri yavaşlatıyordu
    private static var bicimciler: [String: DateFormatter] = [:]
    private static let bicimciKilidi = NSLock()
    private static func bicimci(_ sablon: String, tr: String) -> DateFormatter {
        bicimciKilidi.lock()
        defer { bicimciKilidi.unlock() }
        if let f = bicimciler[sablon] { return f }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = Yapilandirma.timeZone
        f.dateFormat = Dil.turkceDegil ? DateFormatter.dateFormat(fromTemplate: sablon, options: 0, locale: locale) : tr
        bicimciler[sablon] = f
        return f
    }

    // Bugünden kaç gün sonra: "bugün", "yarın", "5 gün sonra", "3 gün geçti"
    static func relative(_ key: String) -> String {
        guard let d = date(key), let today = date(Bicim.key(Date())) else { return "" }
        let n = Calendar(identifier: .gregorian).dateComponents([.day], from: today, to: d).day ?? 0
        switch n {
        case 0: return L("bugün")
        case 1: return L("yarın")
        case 2...: return L("{0} gün sonra", n)
        default: return L("{0} gün geçti", -n)
        }
    }

    // Ayın günü iyelik ekiyle (web: dayWithSuffix): 1'i, 6'sı, 15'i, 20'si, 30'u; diğer dillerde sayı (ek cümlede:
    // "Am {0}. des Monats", "毎月{0}日")
    static func gunEki(_ n: Int) -> String {
        if Dil.turkceDegil && Dil.kod != "en" { return "\(n)" }
        if Dil.turkceDegil {   // 1st, 2nd, 3rd, 4th, 11th, 21st
            let ek = (11...13).contains(n % 100) ? "th" : ["th", "st", "nd", "rd", "th", "th", "th", "th", "th", "th"][n % 10]
            return "\(n)\(ek)"
        }
        let last = n % 10
        let ek = last > 0 ? ["i", "si", "ü", "ü", "i", "sı", "si", "i", "u"][last - 1] : (n == 20 ? "si" : "u")
        return "\(n)'\(ek)"
    }

    // Kullanıcının yazdığı tutar: "1.234,56", "1234.56", "1234"; ondalık ayırıcısı nokta olan bölgede (ABD) "1,234.56"
    static func parse(_ s: String) -> Double? {
        // Para işaretleri, boşluklar (Fransızcanın binlik boşluğu da) ve İsviçre'nin binlik kesmesi atılır
        // (Arapçada yön işaretleri de: RLM / LRM); Doğu Arap rakamları Batı rakamına çevrilir
        let t = String(String.UnicodeScalarView(batiRakami(s.replacingOccurrences(of: homeSymbol, with: "")).unicodeScalars.filter {
            !$0.properties.isWhitespace && $0.properties.generalCategory != .currencySymbol && $0.properties.generalCategory != .format
                && $0 != "'" && $0 != "’"
        }))
        guard !t.isEmpty else { return nil }
        let normalized: String
        if locale.decimalSeparator == "." {
            normalized = t.replacingOccurrences(of: ",", with: "")
        } else {
            normalized = t.contains(",") ? t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") : t
        }
        return Double(normalized)
    }

    // Arapça klavyeden gelen Doğu Arap rakamları (٠١٢… / ۰۱۲…) ve ayırıcılar (٫ ondalık, ٬ binlik) → 0-9, ".", ","
    static func batiRakami(_ s: String) -> String {
        String(s.unicodeScalars.map { u -> Character in
            switch u.value {
            case 0x0660...0x0669: return Character(String(u.value - 0x0660))
            case 0x06F0...0x06F9: return Character(String(u.value - 0x06F0))
            case 0x066B: return "."
            case 0x066C: return ","
            default: return Character(u)
            }
        })
    }
}

// Web'in renkleri (styles.css)
// Eski adlar: web'in renkleri (Tema). Vurgu web'deki gibi siyah / beyaz; renk yalnızca veride.
enum Renk {
    static var vurgu: Color { Tema.metin }
    static var gider: Color { Tema.tehlike }
    static var gelir: Color { Tema.iyi }
    static var uyari: Color { Tema.uyari }
    // Kişi ve kart renkleri (--s1…--s8; kayıttaki color)
    static let seri = (0..<8).map { Tema.seri($0) }

    static func hex(_ v: Int) -> Color {
        Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

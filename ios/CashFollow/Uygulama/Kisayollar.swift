import AppIntents
import SwiftUI

// Kısayollar (App Intents): Siri, Spotlight, Kısayollar uygulaması ve eylem düğmesi; banka SMS'i ya da Cüzdan işlemiyle
// tetiklenen otomasyonlar da bunları çağırır (TUTUNDURMA.md → Verilen kararlar).
//   Harcama ekle           → Siri sorar: ne kadar, ne alındı, hangi kartla; uygulamayı açmadan ekler ve söyler (uygulama
//                            kilidi açıksa uygulama açılır, form verilenlerle dolu gelir)
//   Bu ay ne ödeyeceğim?   → uygulamayı açmadan söyler: bu ay ödenecek, ödenen ve kalan (get_overview; Özet'in tepesiyle aynı)
//   Banka mesajından harcama ekle → banka SMS'i otomasyonu metni verir, uygulamayı açmadan okunur ve eklenir (aşağıda)
//   Cüzdan ödemesini ekle      → Cüzdan otomasyonu Apple Pay ödemesinin tutarını, işyerini ve kartını verir (aşağıda)
// Başlık ve parametre adları Türkçe yazılır; çevirileri <dil>.lproj/Localizable.strings, Siri cümleleri AppShortcuts.strings
// (uygulamanın kendi sözlüğü burada kullanılamaz: sistem bu metinleri derleme zamanında okur). Söylenen cevap ise
// uygulamanın sözlüğünden çevrilir (dil/<kod>.json).

// "Harcama ekle" kısayolundan gelen taslak: AnaEkran formu bununla açar (Yonlendirici.harcama)
struct KisayolHarcamasi: Identifiable, Equatable {
    let id = UUID()
    var tutar: Double?
    var ad: String?
    var taksit: Int?
}

// Siri'yle konuşarak: verilmeyen bilgi sorulur (needsValueError: Siri sorar, cevapla eylem yeniden çalışır). Kart
// cümlede söylenebilir ("Bonus", "bonusla", "nakit", son 4 hane; KartSecenegi.bul eşler), söylenmediyse Siri listeden
// seçtirir. Tek seçenek (yalnızca nakit) varsa sorulmaz. Taksit sorulmaz (peşin), Kısayollar'da elle
// verilebilir. Soruların sabit hâli (requestValueDialog) Siri'nin her durumda sesli söylediği metindir.
struct HarcamaEkleKisayolu: AppIntent, ForegroundContinuableIntent {
    static var title: LocalizedStringResource = "Harcama ekle"
    static var description = IntentDescription("Tutarı, ne alındığını ve kartı sorar; harcamayı uygulamayı açmadan ekler.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Tutar", requestValueDialog: "Ne kadar?") var tutar: Double?
    @Parameter(title: "Ne alındı?", requestValueDialog: "Ne aldın?") var ad: String?
    @Parameter(title: "Kart", requestValueDialog: "Hangi kartla?") var kart: String?
    @Parameter(title: "Taksit sayısı") var taksit: Int?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Uygulama kilidi (Face ID) açıksa kartlar ve tutarlar Siri'de görünmez: uygulama açılır, form dolu gelir
        if UserDefaults.standard.bool(forKey: "kilit.acik") {
            let taslak = KisayolHarcamasi(tutar: tutar, ad: ad, taksit: taksit)
            Analitik.olay("shortcut_run", ["intent": "add_purchase", "filled": tutar != nil || ad != nil, "mode": "form"])
            throw needsToContinueInForegroundError { Yonlendirici.shared.harcama = taslak }
        }
        guard let tutar, tutar > 0 else { throw $tutar.needsValueError(IntentDialog(stringLiteral: L("Ne kadar?"))) }
        guard let ad = ad?.trimmingCharacters(in: .whitespacesAndNewlines), !ad.isEmpty else {
            throw $ad.needsValueError(IntentDialog(stringLiteral: L("Ne aldın?")))
        }
        let model = await KartSecenegi.model()
        let secenekler = KartSecenegi.hepsi(model)
        let secilen: KartSecenegi
        if secenekler.count == 1 {
            secilen = secenekler[0]
        } else {
            // Kart cümlede söylendiyse ("… Yapı Kredi'yle") eşlenir. Söylenmediyse, bulunamadıysa ya da birden çok kart
            // uyduysa Siri listeden seçtirir (requestDisambiguation: dokunarak ya da adını söyleyerek). Serbest cevapla
            // yeniden sormak (needsValueError) Siri'de döngüye giriyordu; seçilemezse uygulama açılır, form dolu gelir.
            let soylenen = kart?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let bulunan = soylenen.isEmpty ? [] : KartSecenegi.bul(soylenen, secenekler)
            if bulunan.count == 1 {
                secilen = bulunan[0]
            } else {
                let adaylar = bulunan.isEmpty ? secenekler : bulunan
                Analitik.olay("siri_card_asked", ["reason": soylenen.isEmpty ? "none" : bulunan.isEmpty ? "no_match" : "many",
                                                  "options": adaylar.count])
                let secim: String? = try await $kart.requestDisambiguation(among: adaylar.map(\.ad),
                                                                          dialog: IntentDialog(stringLiteral: L("Hangi kartla?")))
                guard let k = adaylar.first(where: { $0.ad == secim }) ?? secim.flatMap({ KartSecenegi.bul($0, adaylar).first }) else {
                    let taslak = KisayolHarcamasi(tutar: tutar, ad: ad, taksit: taksit)
                    throw needsToContinueInForegroundError { Yonlendirici.shared.harcama = taslak }
                }
                secilen = k
            }
        }
        let a: [String: Any] = ["description": ad, "amount": tutar, "card": secilen.id, "installments": max(taksit ?? 1, 1)]
        let h = try await model.kisayolHarcamasi(a).purchase
        Analitik.olay("shortcut_run", ["intent": "add_purchase", "filled": true, "mode": "voice", "installments": h.installments])
        let metin = h.installments > 1
            ? L("Eklendi: {0}, {1}, {2} taksit ({3}).", h.description, Bicim.tl(h.total), "\(h.installments)", h.card)
            : L("Eklendi: {0}, {1} ({2}).", h.description, Bicim.tl(h.total), h.card)
        return .result(dialog: IntentDialog(stringLiteral: metin))
    }
}

// Siri'nin sorduğu kart: hesabın kartları ve nakit
struct KartSecenegi {
    let id: String        // kart kimliği ya da "nakit" (add_purchase card)
    let ad: String
    let son4: String?

    // Uygulama arka planda başlatıldıysa ekranın Model'i biraz sonra kurulur (Mesajlar.geldi gibi); gelmezse bir tane kurulur
    @MainActor
    static func model() async -> Model {
        for _ in 0..<20 where Model.etkin == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        return Model.etkin ?? Model()
    }

    @MainActor
    static func hepsi(_ model: Model) -> [KartSecenegi] {
        let kartlar = (try? model.read("list_cards") as KartListesi)?.cards ?? []
        return kartlar.map { KartSecenegi(id: $0.id, ad: $0.name, son4: $0.last4) } + [KartSecenegi(id: "nakit", ad: L("Nakit"), son4: nil)]
    }

    // Küçük harf, aksansız; Türkçe ı → i, apostrof atılır ("Bonus'la" → "bonusla")
    static func sade(_ x: String) -> String {
        x.replacingOccurrences(of: "ı", with: "i").replacingOccurrences(of: "I", with: "i")
            .replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
    }

    // Karşılaştırılan kelimeler; söylenişe yakın yazım (Siri Türkçede "Maximum"u "maksimum", "World"ü "vörld" yazabilir)
    private static func kelimeler(_ x: String) -> [String] {
        sade(x).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map {
            String($0).replacingOccurrences(of: "x", with: "ks").replacingOccurrences(of: "w", with: "v")
                .replacingOccurrences(of: "q", with: "k").replacingOccurrences(of: "ph", with: "f")
        }
    }

    // Söylenenle eşleşen kartlar: son 4 hane; adın tamamı; adın kelimeleri (ek almış: "bonusla", ya da Siri'nin
    // yazımı bir iki harf farklı: "vorld" → World); "birinci", "ikinci"… (sorudaki sırayla)
    static func bul(_ soz: String, _ secenekler: [KartSecenegi]) -> [KartSecenegi] {
        let rakam = soz.filter(\.isNumber)
        if rakam.count >= 4 {
            let r = secenekler.filter { $0.son4 == String(rakam.suffix(4)) }
            if !r.isEmpty { return r }
        }
        let s = kelimeler(soz)
        if s.isEmpty { return [] }
        let tam = secenekler.filter { kelimeler($0.ad) == s }
        if tam.count == 1 { return tam }
        func uyar(_ w: String, _ n: String) -> Bool {
            if w == n { return true }
            if n.count >= 3 && w.hasPrefix(n) { return true }                 // ek almış: bonusla, nakitle
            if w.count >= 3 && n.hasPrefix(w) { return true }                 // kısaltılmış: "plat" → platinum
            return n.count >= 4 && mesafe(w, n) <= max(1, n.count / 3)        // yazım farkı (aksis → axess)
        }
        // Puan: kartın adının söylenen kelimelerinde geçen payı ("bonusla": Bonus 1, Bonus Platinum 0,5 → Bonus)
        let puanlar = secenekler.map { k -> Double in
            let ad = kelimeler(k.ad)
            return ad.isEmpty ? 0 : Double(ad.filter { n in s.contains { uyar($0, n) } }.count) / Double(ad.count)
        }
        if let en = puanlar.max(), en > 0 {
            return zip(secenekler, puanlar).filter { $0.1 == en }.map(\.0)
        }
        let sira = [["birinci", "ilk", "first", "1"], ["ikinci", "second", "2"], ["ucuncu", "third", "3"],
                    ["dorduncu", "fourth", "4"], ["besinci", "fifth", "5"]]
        for (i, sozler) in sira.enumerated() where i < secenekler.count && s.contains(where: sozler.contains) {
            return [secenekler[i]]
        }
        return []
    }

    // Levenshtein
    private static func mesafe(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var onceki = Array(0...b.count)
        for i in 1...a.count {
            var simdi = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                simdi[j] = min(onceki[j] + 1, simdi[j - 1] + 1, onceki[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            onceki = simdi
        }
        return onceki[b.count]
    }
}

struct BuAyKisayolu: AppIntent {
    static var title: LocalizedStringResource = "Bu ay ne ödeyeceğim?"
    static var description = IntentDescription("Bu ay ödenecek tutarı, ödeneni ve kalanı söyler.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication   // telefon kilitliyken söylenmez

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let metin = Self.metin()
        Analitik.olay("shortcut_run", ["intent": "due_this_month"])
        return .result(value: metin, dialog: IntentDialog(stringLiteral: metin))
    }

    // Uygulama kilidi (Face ID) açıksa tutar söylenmez. Uygulama arka planda başlatıldıysa ekranın Model'i henüz yoktur:
    // yalnızca okumak için bir tane kurulur.
    @MainActor
    static func metin() -> String {
        if UserDefaults.standard.bool(forKey: "kilit.acik") { return L("Uygulama kilitli: tutarı görmek için CashFollow'u aç.") }
        let model = Model.etkin ?? Model()
        guard let o = try? model.read("get_overview") as Ozet else { return L("Okunamadı") }
        if o.dueThisMonth < 0.004 { return L("Bu ay ödemen yok.") }
        if let p = o.progress, p.paid > 0.004 {
            return L("Bu ay {0} ödenecek: {1} ödendi, kalan {2}.", Bicim.tl(o.dueThisMonth), Bicim.tl(p.paid), Bicim.tl(p.left))
        }
        return L("Bu ay {0} ödenecek.", Bicim.tl(o.dueThisMonth))
    }
}

struct CashFollowKisayollari: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        // iOS, bir uygulamanın kısayolunu yalnızca cümlede uygulamanın adı geçerse çalıştırır ("Hey Siri, harcama ekle"
        // CashFollow'a gitmez; onun için kullanıcı Kısayollar'da kendi kısayolunu kurar: Ayarlar → Siri). Türkçede ad
        // ekle söylenir ("CashFollow'a", "CashFollow'da"): o biçimler de ayrı cümle.
        AppShortcut(intent: BuAyKisayolu(),
                    phrases: ["\(.applicationName) bu ay ne ödeyeceğim", "\(.applicationName) ile bu ayın ödemesi",
                              "\(.applicationName)'da bu ay ne ödeyeceğim", "\(.applicationName)'a bu ay ne kadar ödeyeceğim"],
                    shortTitle: "Bu ay ne ödeyeceğim?", systemImageName: "calendar")
        AppShortcut(intent: HarcamaEkleKisayolu(),
                    phrases: ["\(.applicationName) ile harcama ekle", "\(.applicationName) harcama ekle",
                              "\(.applicationName)'a harcama ekle", "\(.applicationName)'da harcama ekle",
                              "\(.applicationName)'a harcama yaz"],
                    shortTitle: "Harcama ekle", systemImageName: "plus.circle")
    }
}

// Kısayollar eylemi: "Banka mesajından harcama ekle". Kullanıcı Kısayollar'da bir kez otomasyon kurar (Mesaj → "TL"
// içerirse → Hemen Çalıştır → bu eylem, giriş: Kısayol Girdisi); içinde TL geçen her mesajın metni buraya verilir
// (Mesajlar.swift), harcama olmayanlar elenir. Uygulama öne gelmez. Kurulum adımları: Ayarlar → Banka mesajları
// (MesajAyarlari). iOS bir uygulamanın otomasyonu kendisinin kurmasına izin vermez (tetikleyici paylaşılamaz da): bu
// yüzden kurulum elle; tek sabit sözle ("TL") bütün bankaları yakalar, kullanıcıdan banka adı istenmez.
// Eylemin adı, açıklaması ve parametresi sistemin gösterdiği metinlerdir: çevirileri <dil>.lproj/Localizable.strings'te
// (InfoPlist.strings gibi; uygulamanın kendi sözlüğü dil/<kod>.json buraya ulaşmaz).
struct BankaMesajiEkle: AppIntent {
    static let title: LocalizedStringResource = "Banka mesajından harcama ekle"
    static let description = IntentDescription("Bankanın harcama mesajını okur ve CashFollow'a harcama olarak ekler. Mesaj telefonda okunur.")
    static let openAppWhenRun = false

    // Girdi bir önceki adımın (otomasyonda: gelen mesajın) çıktısına bağlanabilir; Kısayollar bunu kendiliğinden
    // yapmayabilir, o zaman kullanıcı alanı "Kısayol Girdisi"ne elle bağlar (kurulum adımlarında yazılı)
    @Parameter(title: "Mesaj", inputConnectionBehavior: .connectToPreviousIntentResult)
    var mesaj: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let sonuc = await Mesajlar.geldi(mesaj)
        return .result(value: sonuc.metin)
    }
}

// Kısayollar eylemi: "Cüzdan ödemesini ekle". Kullanıcı Kısayollar'da bir kez otomasyon kurar (Cüzdan → kartlar →
// Hemen Çalıştır → bu eylem; Tutar, İşyeri ve Kart alanlarına Kısayol Girdisi'nin aynı adlı bilgileri); Cüzdan'daki bir
// kartla Apple Pay ödemesi yapılınca alanlar buraya verilir (Cuzdan.swift). Uygulama öne gelmez. Kurulum adımları:
// Ayarlar → Apple Pay harcamaları (CuzdanAyarlari). Hazır kısayol paylaşılmışsa (Yapilandirma.cuzdanKisayolu) alanları
// o bağlar, otomasyonda yalnızca kısayol seçilir. Tutar metin olarak alınır ("₺450,00", "$45.00"): Cüzdan para birimiyle
// yazar, sayı ve para birimi telefonda okunur (eposta.js wallet).
// Eylemin başlığında ve açıklamasında (her dilde) "Apple" / "Siri" geçemez: App Store yüklemeyi ITMS-90626 ile işaretler.
struct ApplePayHarcamasiEkle: AppIntent {
    static let title: LocalizedStringResource = "Cüzdan ödemesini ekle"
    static let description = IntentDescription("Cüzdan otomasyonunun verdiği ödemeyi CashFollow'a harcama olarak ekler. Kartın hangisi olduğu bir kez sorulur.")
    static let openAppWhenRun = false

    // Alanlar kendiliğinden bağlanmaz: Kısayol Girdisi işlemin tamamıdır, kullanıcı her alana onun bir bilgisini seçer
    @Parameter(title: "Tutar")
    var tutar: String
    @Parameter(title: "İşyeri")
    var isyeri: String?
    @Parameter(title: "Kart")
    var kart: String?

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let sonuc = await Cuzdan.geldi(tutar: tutar, isyeri: isyeri, kart: kart)
        return .result(value: sonuc.metin)
    }
}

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
// cümlede adıyla ya da son 4 hanesiyle söylenebilir (KartSorgusu); tek seçenek (yalnızca nakit) varsa sorulmaz.
// Taksit sorulmaz (peşin), Kısayollar'da elle verilebilir. Telefon kilitliyken önce kilit açılır.
struct HarcamaEkleKisayolu: AppIntent, ForegroundContinuableIntent {
    static var title: LocalizedStringResource = "Harcama ekle"
    static var description = IntentDescription("Tutarı, ne alındığını ve kartı sorar; harcamayı uygulamayı açmadan ekler.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Tutar") var tutar: Double?
    @Parameter(title: "Ne alındı?") var ad: String?
    @Parameter(title: "Kart") var kart: KartSecenegi?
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
        guard let secilen = kart ?? KartSecenegi.tekSecenek(model) else {
            throw $kart.needsValueError(IntentDialog(stringLiteral: L("Hangi kartla?")))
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
struct KartSecenegi: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Kart"
    static var defaultQuery = KartSorgusu()
    let id: String        // kart kimliği ya da "nakit" (add_purchase card)
    let ad: String
    let son4: String?
    var displayRepresentation: DisplayRepresentation {
        if let son4 { return DisplayRepresentation(title: "\(ad)", subtitle: "•••• \(son4)") }
        return DisplayRepresentation(title: "\(ad)")
    }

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

    @MainActor
    static func tekSecenek(_ model: Model) -> KartSecenegi? {
        let h = hepsi(model)
        return h.count == 1 ? h[0] : nil
    }
}

struct KartSorgusu: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [KartSecenegi] {
        KartSecenegi.hepsi(await KartSecenegi.model()).filter { identifiers.contains($0.id) }
    }

    @MainActor
    func suggestedEntities() async throws -> [KartSecenegi] {
        KartSecenegi.hepsi(await KartSecenegi.model())
    }

    // Söylenen ad ("Bonus", "bonus kartı") ya da son 4 hane
    @MainActor
    func entities(matching string: String) async throws -> [KartSecenegi] {
        let sade = { (x: String) in x.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }
        let s = sade(string.trimmingCharacters(in: .whitespacesAndNewlines))
        let rakam = s.filter(\.isNumber)
        return KartSecenegi.hepsi(await KartSecenegi.model()).filter { k in
            let ad = sade(k.ad)
            return s.contains(ad) || ad.contains(s) || (rakam.count == 4 && k.son4 == rakam)
        }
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

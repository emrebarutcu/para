import AppIntents
import SwiftUI

// Kısayollar (App Intents): Siri, Spotlight, Kısayollar uygulaması ve eylem düğmesi; banka SMS'i ya da Cüzdan işlemiyle
// tetiklenen otomasyonlar da bunları çağırır (TUTUNDURMA.md → Verilen kararlar).
//   Harcama ekle           → Siri sorar: ne kadar, ne alındı, hangi kartla, kaç taksit, hangi kategori, kimin (formdaki
//                            gibi; gerekenler); uygulamayı açmadan ekler ve söyler (uygulama kilidi açıksa uygulama
//                            açılır, form verilenlerle dolu gelir)
//   Gelir ekle             → Siri sorar: ne kadar, ne geldi, her ay mı, kimin; aynı biçimde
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
    var kategori: String? = nil   // kategori kimliği
    var kisi: String? = nil       // kişi kimliği
    var tarih: Date? = nil
    var herAy = false
}

// "Gelir ekle" kısayolundan gelen taslak: AnaEkran gelir formunu bununla açar (Yonlendirici.gelir)
struct KisayolGeliri: Identifiable, Equatable {
    let id = UUID()
    var tutar: Double?
    var ad: String?
    var herAy: Bool?
    var kisi: String? = nil
    var tarih: Date? = nil
}

// Siri'yle konuşarak harcama: uygulamanın harcama formu gibi. Verilmeyen bilgi sorulur (needsValueError: Siri sorar,
// cevapla eylem yeniden çalışır; listeden seçilenler requestDisambiguation: dokunarak ya da adını söyleyerek):
//   ne kadar → ne alındı → hangi kartla (tek seçenekse sorulmaz; cümlede söylenebilir: "Bonus", "bonusla", son 4 hane)
//   → kaç taksit (kredi kartında, taksidin öne çıktığı ülkede; peşin 1) → hangi kategori (bu işyerine daha önce
//   kategori verilmediyse; verildiyse o) → kimin (birden çok kişi varsa).
// "Her ay" söylenirse ("Netflix her ay", "aylık kira") ya da ülkenin hazır kalemiyse (Kira, Elektrik…) her ay tekrarlar
// (hazır kalemin tekrarı ve kategorisiyle). Tarih (yoksa bugün), kişi, kategori, her ay Kısayollar'da da verilebilir.
// Soruların sabit hâli (requestValueDialog) Siri'nin her durumda sesli söylediği metindir.
struct HarcamaEkleKisayolu: AppIntent, ForegroundContinuableIntent {
    static var title: LocalizedStringResource = "Harcama ekle"
    static var description = IntentDescription("Tutarı, ne alındığını, kartı, taksidi, kategoriyi ve kişiyi sorar; harcamayı uygulamayı açmadan ekler.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Tutar", requestValueDialog: "Ne kadar?") var tutar: Double?
    @Parameter(title: "Ne alındı?", requestValueDialog: "Ne aldın?") var ad: String?
    @Parameter(title: "Kart", requestValueDialog: "Hangi kartla?") var kart: String?
    @Parameter(title: "Taksit sayısı", requestValueDialog: "Kaç taksit?") var taksit: Int?
    @Parameter(title: "Kategori", requestValueDialog: "Hangi kategori?") var kategori: String?
    @Parameter(title: "Kişi", requestValueDialog: "Kimin?") var kisi: String?
    @Parameter(title: "Tarih") var tarih: Date?
    @Parameter(title: "Her ay tekrarlansın") var herAy: Bool?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Uygulama kilidi (Face ID) açıksa kartlar ve tutarlar Siri'de görünmez: uygulama açılır, form dolu gelir
        if UserDefaults.standard.bool(forKey: "kilit.acik") {
            let soz = ad.map(SiriSorulari.herAySozu)   // "Netflix her ay" → Netflix, her ay
            let taslak = KisayolHarcamasi(tutar: tutar, ad: soz?.0, taksit: taksit, tarih: tarih, herAy: herAy ?? soz?.1 ?? false)
            Analitik.olay("shortcut_run", ["intent": "add_purchase", "filled": tutar != nil || ad != nil, "mode": "form"])
            throw needsToContinueInForegroundError { Yonlendirici.shared.harcama = taslak }
        }
        guard let tutar, tutar > 0 else { throw $tutar.needsValueError(IntentDialog(stringLiteral: L("Ne kadar?"))) }
        guard let soylenen = ad?.trimmingCharacters(in: .whitespacesAndNewlines), !soylenen.isEmpty else {
            throw $ad.needsValueError(IntentDialog(stringLiteral: L("Ne aldın?")))
        }
        let model = await KartSecenegi.model()
        let (isim, sozdenHerAy) = SiriSorulari.herAySozu(soylenen)
        let sablon = SiriSorulari.hazirKalem(model.motor?.presets(side: "out") ?? [], isim)
        let tekrar = herAy ?? (sozdenHerAy || sablon != nil)

        // Kart
        let secenekler = KartSecenegi.hepsi(model)
        let secilen: KartSecenegi
        if secenekler.count == 1 {
            secilen = secenekler[0]
        } else {
            // Kart cümlede söylendiyse ("… Yapı Kredi'yle") eşlenir. Söylenmediyse, bulunamadıysa ya da birden çok kart
            // uyduysa Siri listeden seçtirir (requestDisambiguation: dokunarak ya da adını söyleyerek). Serbest cevapla
            // yeniden sormak (needsValueError) Siri'de döngüye giriyordu; seçilemezse uygulama açılır, form dolu gelir.
            let kartSozu = kart?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let bulunan = kartSozu.isEmpty ? [] : KartSecenegi.bul(kartSozu, secenekler)
            if bulunan.count == 1 {
                secilen = bulunan[0]
            } else {
                let adaylar = bulunan.isEmpty ? secenekler : bulunan
                Analitik.olay("siri_card_asked", ["reason": kartSozu.isEmpty ? "none" : bulunan.isEmpty ? "no_match" : "many",
                                                  "options": adaylar.count])
                let secim: String? = try await $kart.requestDisambiguation(among: adaylar.map(\.ad),
                                                                          dialog: IntentDialog(stringLiteral: L("Hangi kartla?")))
                guard let k = adaylar.first(where: { $0.ad == secim }) ?? secim.flatMap({ KartSecenegi.bul($0, adaylar).first }) else {
                    let taslak = KisayolHarcamasi(tutar: tutar, ad: isim, taksit: taksit, tarih: tarih, herAy: tekrar)
                    throw needsToContinueInForegroundError { Yonlendirici.shared.harcama = taslak }
                }
                secilen = k
            }
        }

        // Taksit: kredi kartında, taksidin öne çıktığı ülkede sorulur (formdaki gibi); tekrarlayan harcama taksitlenmez
        var adet = max(taksit ?? 1, 1)
        if !tekrar, taksit == nil, secilen.id != "nakit", model.installmentsPrimary {
            let secim: Int? = try await $taksit.requestDisambiguation(among: SiriSorulari.taksitler,
                                                                     dialog: IntentDialog(stringLiteral: L("Kaç taksit? Peşin için 1.")))
            adet = max(secim ?? 1, 1)
        }
        if tekrar { adet = 1 }

        // Kategori: verildiyse o; hazır kalemin kategorisi; bu işyerine daha önce verilen (araç kendisi koyar); yoksa sorulur
        let kategoriler = model.constants?.categories ?? []
        var kategoriId = kategori.flatMap { SiriSorulari.esle($0, kategoriler.map { (id: $0.id, ad: $0.name) }) } ?? sablon?.category
        if kategoriId == nil, model.motor?.rememberedCategory(isim) == nil, !kategoriler.isEmpty {
            let secim: String? = try await $kategori.requestDisambiguation(among: kategoriler.map(\.name),
                                                                          dialog: IntentDialog(stringLiteral: L("Hangi kategori?")))
            kategoriId = secim.flatMap { SiriSorulari.esle($0, kategoriler.map { (id: $0.id, ad: $0.name) }) }
        }

        // Kişi: birden çok kişi varsa
        let kisiId = try await SiriSorulari.kisi(model, soylenen: kisi, parametre: $kisi)

        var a: [String: Any] = ["description": isim, "amount": tutar, "card": secilen.id, "installments": adet,
                                "date": Bicim.key(tarih ?? Date())]
        if let kisiId { a["person"] = kisiId }
        if let kategoriId { a["category"] = kategoriId }
        if tekrar {
            a["repeat"] = sablon?.repeat ?? 0
            if let n = sablon?.every, n != 1 { a["repeat_every"] = n }
        }
        let h = try await model.kisayolHarcamasi(a).purchase
        Analitik.olay("shortcut_run", ["intent": "add_purchase", "filled": true, "mode": "voice", "installments": h.installments,
                                       "repeat": tekrar, "category_asked": kategori == nil && kategoriId != nil && sablon?.category == nil])
        var parcalar = [h.description, Bicim.tl(h.total)]
        if h.installments > 1 { parcalar.append(L("{0} taksit", h.installments)) }
        parcalar.append(Bicim.kartAdi(h.card))
        if let c = h.categoryName { parcalar.append(c) }
        if let r = h.`repeat`?.label { parcalar.append(r) }
        if kisiId != nil { parcalar.append(h.person) }
        return .result(dialog: IntentDialog(stringLiteral: L("Eklendi: {0}.", parcalar.joined(separator: ", "))))
    }
}

// Siri'yle konuşarak gelir: uygulamanın gelir formu gibi. ne kadar → ne geldi → her ay tekrarlansın mı (söylendiyse
// "maaş her ay" ya da ülkenin hazır geliriyse sorulmaz) → kimin (birden çok kişi varsa). Para birimi (yoksa ana para
// birimi; "USD", "dolar", "euro", "altın") ve tarih (yoksa bugün) Kısayollar'da verilebilir. Kilitliyse gelir formu dolu açılır.
struct GelirEkleKisayolu: AppIntent, ForegroundContinuableIntent {
    static var title: LocalizedStringResource = "Gelir ekle"
    static var description = IntentDescription("Tutarı, neyin geldiğini, her ay tekrarlanıp tekrarlanmadığını ve kişiyi sorar; geliri uygulamayı açmadan ekler.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Tutar", requestValueDialog: "Ne kadar?") var tutar: Double?
    @Parameter(title: "Ne geldi?", requestValueDialog: "Ne geldi?") var ad: String?
    @Parameter(title: "Her ay tekrarlansın", requestValueDialog: "Her ay tekrarlansın mı?") var herAy: Bool?
    @Parameter(title: "Kişi", requestValueDialog: "Kimin?") var kisi: String?
    @Parameter(title: "Para birimi") var paraBirimi: String?
    @Parameter(title: "Tarih") var tarih: Date?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if UserDefaults.standard.bool(forKey: "kilit.acik") {
            let soz = ad.map(SiriSorulari.herAySozu)
            let taslak = KisayolGeliri(tutar: tutar, ad: soz?.0, herAy: herAy ?? (soz?.1 == true ? true : nil), tarih: tarih)
            Analitik.olay("shortcut_run", ["intent": "add_income", "filled": tutar != nil || ad != nil, "mode": "form"])
            throw needsToContinueInForegroundError { Yonlendirici.shared.gelir = taslak }
        }
        guard let tutar, tutar > 0 else { throw $tutar.needsValueError(IntentDialog(stringLiteral: L("Ne kadar?"))) }
        guard let soylenen = ad?.trimmingCharacters(in: .whitespacesAndNewlines), !soylenen.isEmpty else {
            throw $ad.needsValueError(IntentDialog(stringLiteral: L("Ne geldi?")))
        }
        let model = await KartSecenegi.model()
        let (isim, sozdenHerAy) = SiriSorulari.herAySozu(soylenen)
        let sablon = SiriSorulari.hazirKalem(model.motor?.presets(side: "in") ?? [], isim)
        guard let tekrar = herAy ?? (sozdenHerAy || sablon != nil ? true : nil) else {
            throw $herAy.needsValueError(IntentDialog(stringLiteral: L("Her ay tekrarlansın mı?")))
        }
        let home = model.constants?.home ?? Bicim.home
        let varliklar = (model.constants?.assets ?? []) + (model.constants?.currencies ?? [])
        let asset = paraBirimi.flatMap { p in
            SiriSorulari.esle(p, varliklar.flatMap { v in [(id: v.code, ad: v.code), (id: v.code, ad: v.name), (id: v.code, ad: v.short)] }
                + [(id: "GAU", ad: L("Gram altın")), (id: "GAU", ad: "altın"), (id: "USD", ad: "dolar"), (id: "EUR", ad: "euro"), (id: "EUR", ad: "avro")])
        } ?? home
        let kisiId = try await SiriSorulari.kisi(model, soylenen: kisi, parametre: $kisi)

        var a: [String: Any] = ["asset": asset, "direction": "in", "amount": tutar, "description": isim, "date": Bicim.key(tarih ?? Date())]
        if let kisiId { a["person"] = kisiId }
        if tekrar {
            a["repeat"] = sablon?.repeat ?? 0
            if let n = sablon?.every, n != 1 { a["repeat_every"] = n }
        }
        let e = try await model.kisayolGeliri(a).entry
        Analitik.olay("shortcut_run", ["intent": "add_income", "filled": true, "mode": "voice", "repeat": tekrar, "asset": asset == home ? "home" : asset])
        var parcalar = [e.description, Bicim.amount(e.amount, asset: e.asset)]
        if let r = e.`repeat`?.label { parcalar.append(r) }
        if kisiId != nil { parcalar.append(e.person) }
        return .result(dialog: IntentDialog(stringLiteral: L("Eklendi: {0}.", parcalar.joined(separator: ", "))))
    }
}

// Harcama ve gelir kısayollarının ortak soruları
enum SiriSorulari {
    // Taksit sorusunun seçenekleri (1 peşin)
    static let taksitler = [1, 2, 3, 4, 6, 9, 12]

    // Sözden tekrar: "her ay", "her ayın", "aylık", "monthly", "every month" (söz bunlardan temizlenir; yalnızca onlarsa kalır)
    static func herAySozu(_ ad: String) -> (String, Bool) {
        var w = ad.split(whereSeparator: \.isWhitespace).map(String.init)
        var bulundu = false
        var i = 0
        func sade(_ k: Int) -> String { k < w.count ? KartSecenegi.sade(w[k]).trimmingCharacters(in: .punctuationCharacters) : "" }
        while i < w.count {
            let a = sade(i), b = sade(i + 1)
            if (a == "her" && b.hasPrefix("ay") && b.count <= 4) || (a == "every" && b == "month") {
                w.removeSubrange(i...(i + 1)); bulundu = true; continue
            }
            if a == "aylik" || a == "monthly" { w.remove(at: i); bulundu = true; continue }
            i += 1
        }
        let kalan = w.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return (kalan.isEmpty ? ad : kalan, bulundu)
    }

    // Ülkenin hazır kalemi (para.js presets): adı ya da parantezdeki yerel adı söylenene eşit ("kira" → Kira (Warmmiete))
    static func hazirKalem(_ kalemler: [Motor.Sablon], _ ad: String) -> Motor.Sablon? {
        let s = KartSecenegi.sade(ad)
        return kalemler.first { p in
            let parcalar = p.desc.split(whereSeparator: { "()".contains($0) })
                .map { KartSecenegi.sade($0.trimmingCharacters(in: .whitespaces)) }
            return KartSecenegi.sade(p.desc) == s || parcalar.contains(s)
        }
    }

    // Söylenen / yazılanı listedeki bir kimliğe eşler: kimlik ya da ad (büyük-küçük harf, aksan farkı yok); ad eki
    // ("markete") için baştan eşleşen tek ad
    static func esle(_ soz: String, _ liste: [(id: String, ad: String)]) -> String? {
        let s = KartSecenegi.sade(soz.trimmingCharacters(in: .whitespacesAndNewlines))
        if s.isEmpty { return nil }
        if let x = liste.first(where: { KartSecenegi.sade($0.id) == s || KartSecenegi.sade($0.ad) == s }) { return x.id }
        let bas = Set(liste.filter { let a = KartSecenegi.sade($0.ad); return a.count >= 3 && (s.hasPrefix(a) || a.hasPrefix(s)) }.map(\.id))
        return bas.count == 1 ? bas.first : nil
    }

    // Kimin: tek kişi varsa sorulmaz (nil: aracın varsayılanı, ilk kişi); söylendiyse eşlenir, yoksa listeden seçtirilir
    @MainActor
    static func kisi(_ model: Model, soylenen: String?, parametre: IntentParameter<String?>) async throws -> String? {
        let kisiler = (try? model.read("list_people") as KisiListesi)?.people ?? []
        guard kisiler.count > 1 else { return nil }
        let liste = kisiler.map { (id: $0.id, ad: $0.name) }
        if let s = soylenen, let id = esle(s, liste) { return id }
        let secim: String? = try await parametre.requestDisambiguation(among: kisiler.map(\.name),
                                                                       dialog: IntentDialog(stringLiteral: L("Kimin?")))
        return secim.flatMap { esle($0, liste) } ?? kisiler.first?.id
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
        AppShortcut(intent: GelirEkleKisayolu(),
                    phrases: ["\(.applicationName) ile gelir ekle", "\(.applicationName) gelir ekle",
                              "\(.applicationName)'a gelir ekle", "\(.applicationName)'da gelir ekle",
                              "\(.applicationName)'a gelir yaz", "\(.applicationName)'a maaş ekle"],
                    shortTitle: "Gelir ekle", systemImageName: "arrow.down.circle")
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

import Foundation
import SwiftUI
import UIKit

// Örnek veriyle açılış (CI'da ekran görüntüleri: .github/workflows/ekran.yml). "-ornek" ile girişsiz, örnek veriyle açılır;
// "-sekme N" açılış sekmesi (0 Özet … 4 Varlıklar), "-galeri N" yalnızca grafikler (1: Nakit ve kategoriler,
// 2: aylık ödemeler ve Varlığın seyri, 3: harcama formu ve "Alabilir miyim?", 4: kredi formu, 5: döviz formu, 6: Ayarlar,
// 7: CashFollow Premium ödeme ekranı, 8: yapay zekâ asistanı, 9: Özet'te yeri gelince görünen kartlar — biten taksit,
// ay kapanışı, 10: banka mesajları, 11: bildirimler, 12: etiketler, 13: etiket raporu, 14: etiketli harcamanın formu,
// 15: eski harcamaları etiketleme, 16: Apple Pay harcamaları, 17: gelir formu, 18: boş harcama formu, 19: şimdi al sonra öde'li harcama,
// 20: fon / hisse formu, 21: borç verdim formu, 22: Düzenli listesi, 23: tekrarlayan gelirin düzenleme formu,
// 24: dolu altın satışı (kurla karşılığı), 25: tekrarlayan gelirde "Bu tarihten itibaren", 26: taksitle geri ödenecek borç,
// 27: dolu fon alışı, 28: tekrarlayan harcamada (kira) "Bu tarihten itibaren",
// 30–33: widget'lar (WidgetGalerisi; 33 mağaza görüntüsü); "-bos" ile verisiz). Örnek veride Premium açıktır, "-ucretsiz" ile ücretsiz sürüm
// (kilitler) görünür. Turda "tanitimN" (0…7; 7: "Ayını kendin kur", 6: kendiliğinden ekleme, 5: asistan) ilk açılış akışının N. ekranı (KarsilamaEkrani, cevaplar dolu; "-bos" ile);
// "tanitimNbos" o adımın cevabı boş (kart adı yazılmamış, kesim günü seçilmemiş); "tanitim4ay" "Planın hazır" kurulmuş bir ayla
// (örnek maaş ve giderler kaydedilir: turda ondan sonraki ekranlarda da görünür).
// Gerçek kullanımda hiçbiri yoktur. Gerçek ilk açılış akışını simülatörde denemek: yeni kurulumda "-karsilama".
enum Ornek {
    private static func deger(_ ad: String) -> Int? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: ad), i + 1 < a.count else { return nil }
        return Int(a[i + 1])
    }
    static var sekme: Int { deger("-sekme") ?? 0 }
    static var galeri: Int? { deger("-galeri") }
    // Örnek modunda Premium (App Store'a sorulmaz): açık, "-ucretsiz" ile kapalı; gerçek kullanımda nil
    static let premium: Bool? = CommandLine.arguments.contains("-ucretsiz") ? false : CommandLine.arguments.contains("-ornek") ? true : nil
    // "-tur galeri1,sekme0,…": ekran görüntüsü turu — tek açılışta ekranlar sırayla gösterilir (TurEkrani)
    static var tur: [String]? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "-tur"), i + 1 < a.count else { return nil }
        return a[i + 1].split(separator: ",").map(String.init)
    }

    // "-vitrin": mağaza görüntüleri — turun her adımı üstte tek cümlelik bir başlık, altında o ekranın görüntüsü bir
    // telefonun içinde (Vitrin). İki geçişte çekilir (ekran.yml "vitrin"): önce ekranların kendisi (bayraksız tur), iş
    // akışı görüntüleri Documents/vitrin/<adım>.png olarak uygulamaya koyar, sonra -vitrin turu başlıklı hâlini çizer.
    // Ekran canlı küçültülmez: küçültülen gezinme çubuğu sistemin kenar boşluklarını kaybediyor (büyük başlık kenara
    // yapışıyor); görüntüsü uygulamanın birebir kendisidir. Başlığı olmayan adım olduğu gibi çekilir. Başlıktaki "|"
    // satırın bölüneceği yerdir: her dilin çevirisi kendi yerini verir (son satırda tek sözcük kalmasın; Japoncada sözcük
    // arası boşluk yok). Bir satır 22 harfi geçmezse yazı küçülmez.
    static let vitrin = CommandLine.arguments.contains("-vitrin")
    static func vitrinBasligi(_ adim: String) -> String? {
        let b: String
        switch adim {
        case "sekme0": b = L("Bu ay ne|ödeyeceğini bil")
        case "galeri3": b = L("Almadan önce sor:|alabilir miyim?")
        case "sekme1": b = L("Önümüzdeki 12 ay|tek bakışta")
        case "sekme3": b = L("Kartlar, limitler,|borçlar tek yerde")
        case "sekme2": b = L("Her taksit|ne zaman bitiyor")
        case "sekme4": b = L("Neyin var,|nasıl değişiyor")
        case "otomatik": b = L("Apple Pay ile öde,|kendiliğinden eklensin")
        case "galeri33": b = L("Ne ödeyeceğin|ana ekranında")
        default: return nil
        }
        return b.replacingOccurrences(of: "|", with: "\n")
    }
    // "otomatik" adımı: Harcamalar'ın üstünde Apple Pay'den eklenen harcamanın bildirimi (örnek verinin kartıyla,
    // EpostaBildirim.bildir'in metniyle)
    static var bildirimMetni: String {
        let kart = ulke == "TR" ? "Bonus" : ulke == "US" ? "Chase Sapphire" : ulke == "NL" ? "ICS Visa World Card"
            : ulke == "DE" ? "DKB Visa" : "Visa Platinum"
        let tutar = ulke == "TR" ? 245 : olcek == 1 ? 6.45 : (6.45 * olcek).rounded()
        return [L("Kahve"), Bicim.tl(tutar), kart].joined(separator: " · ")
    }
    static func vitrinGoruntusu(_ adim: String) -> UIImage? {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return UIImage(contentsOfFile: docs.appendingPathComponent("vitrin/\(adim).png").path)
    }
    // Adımın odağı: öne çıkarılan kart, ilk geçişte kaydedilen yeriyle (VitrinOdagi)
    static func vitrinOdagi(_ adim: String) -> VitrinOdagi.Kesit? { VitrinOdagi.oku(adim) }

    // "-ulke US": örnek veri o ülkede (Türkiye dışında İngilizce adlar, tutarlar dolar ölçeğinde: veriUS)
    static var ulke: String {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "-ulke"), i + 1 < a.count else { return "TR" }
        return a[i + 1]
    }

    static func hazirlaIfRequested() {
        guard CommandLine.arguments.contains("-ornek") else { return }
        Auth.store(nil)
        Depo.offlineChosen = true
        Depo.offlineCountry = ulke
        Depo.cashDef = nil
        // "-bos": hiç verisi olmayan yeni kullanıcı (Başlarken kartı)
        let bos: [String: Any] = ["people": [["id": "ben", "name": ulke != "TR" ? "Me" : "Ben", "color": 0]], "cards": [], "installments": [], "entries": [], "debts": []]
        if let data = try? JSONSerialization.data(withJSONObject: CommandLine.arguments.contains("-bos") ? bos : ulke != "TR" ? veriUS() : veri()) {
            Depo.write(Depo.stateFile(nil), String(decoding: data, as: UTF8.self))
        }
        // "-mesaj": telefona gelmiş banka mesajları (SMS; Mesajlar.swift) ve Apple Pay işlemleri (Cuzdan.swift) kuyrukta:
        // mesajlardan biri kartı sorulacak, biri emin olunamayan; Apple Pay'de biri eşlenmiş kartla (eklenir), biri Cüzdan'daki
        // kartı sorulacak. Harcamalar'da "Bankadan gelenler" kartı, Ayarlar → Apple Pay harcamaları'nda eşlenen kartlar
        // bunlarla görünür (bankaların yazışına benzetilmiş örnekler).
        let mesaj = CommandLine.arguments.contains("-mesaj")
        let tr = ulke == "TR"
        Cuzdan.eslesmeler = !mesaj ? [:] : tr ? ["Garanti BBVA Bonus": "bonus", "Enpara Banka Kartı": "nakit"]
            : ["Chase Sapphire Preferred": "chase", "Debit Card": "nakit"]
        let gun = Bicim.key(Date())
        let islem = { (tutar: String, isyeri: String, kart: String) in Mesajlar.Islem(amount: tutar, merchant: isyeri, card: kart, cardId: nil, date: gun) }
        Mesajlar.ornek(!mesaj ? [] : tr ? [
            "5678 ile biten kartinizla \(tarih(-1)) tarihinde MIGROS dan 1.250,00 TL tutarinda harcama yapilmistir.",
            "X Bank ***5678: \(tarih(-2)) STARBUCKS 185,00 TL. Bilgi icin 4440000",
        ] : [
            "Chase: You made a $64.20 transaction with TRADER JOE'S on card ending in 4821.",
            "Bank alert: card ***4821 $18.75 BLUE BOTTLE COFFEE",
        ], islemler: !mesaj ? [] : tr ? [islem("₺245,00", "Kahve Dünyası", "Garanti BBVA Bonus"), islem("₺89,90", "Simit Sarayı", "Yapı Kredi World")]
            : [islem("$42.10", "Shell", "Chase Sapphire Preferred"), islem("$12.40", "Sweetgreen", "Apple Card")])
    }

    // "17.10.2026": bugünden n gün sonrası (örnek banka mesajlarının tarihi)
    private static func tarih(_ n: Int) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd.MM.yyyy"
        return f.string(from: Calendar.current.date(byAdding: .day, value: n, to: Date()) ?? Date())
    }

    // Bugünden n gün önce / sonra
    // Ayın verilen günündeki, bugünden önceki son tarih (kartın son ekstresinin son ödeme günü) ve ondan n gün önce
    private static func sonEkstre(_ gun: Int) -> Date {
        let cal = Calendar.current
        var c = cal.dateComponents([.year, .month], from: Date())
        c.day = gun
        let bu = cal.date(from: c) ?? Date()
        return bu < cal.startOfDay(for: Date()) ? bu : cal.date(byAdding: .month, value: -1, to: bu) ?? bu
    }
    private static func gunOnce(_ d: Date, _ n: Int) -> String {
        Bicim.key(Calendar.current.date(byAdding: .day, value: -n, to: d) ?? d)
    }

    private static func gun(_ n: Int) -> String {
        Bicim.key(Calendar(identifier: .gregorian).date(byAdding: .day, value: n, to: Date()) ?? Date())
    }

    private static func veri() -> [String: Any] {
        let harcama: (String, String, String?, Double, Int, Int, String) -> [String: Any] = { id, desc, card, total, count, gunOnce, cat in
            var p: [String: Any] = ["id": id, "personId": "ben", "desc": desc, "total": total, "count": count, "date": gun(-gunOnce),
                                    "category": cat, "categoryBy": "user"]
            if let card { p["cardId"] = card }
            return p
        }
        var es = harcama("p9", "Zara", "bonus", 3200, 2, 20, "alisveris")
        es["personId"] = "es"
        var kitap = harcama("p11", "Kitap", "bonus", 1200, 1, 5, "egitim")
        kitap["personId"] = "elif"
        var market = harcama("p12", "Market", "axess", 8325, 3, 15, "market")
        market["personId"] = "baba"
        var kira = harcama("p10", "Kira", nil, 25000, 1, 150, "ev")
        kira["repeat"] = 0
        // Etiket: bir gezinin harcamaları (Harcamalar → Etiketler)
        var ucak = harcama("p4", "Uçak bileti", "axess", 9600, 3, 25, "seyahat")
        ucak["tags"] = ["Kapadokya"]
        var restoran = harcama("p5", "Restoran", "bonus", 1850, 1, 6, "yeme")
        restoran["tags"] = ["Kapadokya"]
        return [
            "people": [["id": "ben", "name": "Ben", "color": 0], ["id": "es", "name": "Ayşe", "color": 1],
                       ["id": "elif", "name": "Elif", "color": 3], ["id": "baba", "name": "Hilal Baba", "color": 2]],
            "cards": [
                ["id": "bonus", "name": "Bonus", "limit": 60000, "cutoffDay": 10, "dueDay": 20, "color": 0, "trackSince": gun(-150)],
                ["id": "axess", "name": "Kuveyt Türk Sağlam Kart", "limit": 30000, "cutoffDay": 25, "dueDay": 5, "color": 2, "trackSince": gun(-150)],
            ],
            "installments": [
                harcama("p1", "iPhone", "bonus", 54000, 9, 40, "elektronik"),
                harcama("p2", "Migros", "bonus", 2400, 1, 12, "market"),
                harcama("p3", "Migros", "axess", 3100, 1, 40, "market"),
                ucak,
                restoran,
                harcama("p6", "Opet", "axess", 2200, 1, 9, "ulasim"),
                harcama("p7", "Koltuk takımı", "bonus", 42000, 12, 70, "ev"),
                harcama("p8", "Netflix", "bonus", 230, 1, 3, "eglence"),
                es, kira, kitap, market,
            ],
            "entries": [
                ["id": "e1", "personId": "ben", "asset": "TRY", "amount": 85000, "desc": "Maaş", "date": gun(-150), "repeat": 0],
                ["id": "e2", "personId": "ben", "asset": "TRY", "amount": 120000, "desc": "Açılış bakiyesi", "date": gun(-151)],
                ["id": "e3", "personId": "ben", "asset": "USD", "amount": 1000, "desc": "Dolar alımı", "date": gun(-100), "price": 41.2, "settle": true],
                ["id": "e4", "personId": "ben", "asset": "GAU", "amount": 10, "desc": "Altın alımı", "date": gun(-60), "price": 5800, "settle": true],
            ],
            "debts": [
                // Kredide amount geri ödenecek toplamdır (taksit × sayı; add_debt amount_type per_installment bunu hesaplar)
                ["id": "d1", "kind": "loan", "personId": "ben", "party": "Ziraat", "asset": "TRY", "amount": 54000, "principal": 45000,
                 "date": gun(-80), "due": gun(-50), "count": 12],
                ["id": "d2", "kind": "person", "side": "receivable", "personId": "ben", "party": "Can", "asset": "TRY", "amount": 7500,
                 "principal": 7500, "date": gun(-30), "due": gun(15)],
            ],
        ]
    }

    // ABD örneği: dolar, ABD kartları (kesim / son ödeme), taksit planı (Amex Plan It gibi), maaş, kira, araba kredisi.
    // Başka ülkede (mağazanın yerel görüntüleri: -ulke DE -AppleLanguages (de)…) aynı veri o ülkenin para biriminde;
    // yalnızca ABD'ye özgü adlar yerine genel adlar (uygulamanın dilinde) ve dünya markaları; yende tutarlar 150, riyalde 4 katı.
    private static var yerel: Bool { ulke != "US" }
    static var olcek: Double { ulke == "JP" ? 150 : ulke == "SA" ? 4 : 1 }
    private static func tutar(_ x: Double) -> Double { olcek == 1 ? x : (x * olcek).rounded() }
    // Hollanda (-ulke NL): Hollanda işyerleri, kart otomatik ödenir (döner kredi yok), Pay in 4 yerine in3, tatil
    // parası (vakantiegeld) yılda bir, banka kredisi yerine DUO öğrenim kredisi (35 yıl)
    private static var nl: Bool { ulke == "NL" }
    // Almanya (-ulke DE): Alman işyerleri, kart otomatik ödenir (döner kredi yok), Klarna, Rundfunkbeitrag üç ayda bir,
    // Weihnachtsgeld yılda bir (Kasım)
    private static var de: Bool { ulke == "DE" }
    // Yerel kart otomatik ödenen ülkeler (elle ödeme, faiz ve ekstre ödemesi yok)
    private static var otomatikKart: Bool { nl || de }
    // Bugün ya da önceki en son 28 Kasım (Weihnachtsgeld'in ilk tarihi)
    private static var sonKasim: String {
        let cal = Calendar(identifier: .gregorian), bugun = Date()
        var c = cal.dateComponents([.year], from: bugun)
        c.month = 11; c.day = 28
        let bu = cal.date(from: c) ?? bugun
        return Bicim.key(bu <= bugun ? bu : cal.date(byAdding: .year, value: -1, to: bu) ?? bu)
    }
    // Bugün ya da önceki en son 25 Mayıs (vakantiegeld'in ilk tarihi; bakiyeye girmiş olsun)
    private static var sonMayis: String {
        let cal = Calendar(identifier: .gregorian), bugun = Date()
        var c = cal.dateComponents([.year], from: bugun)
        c.month = 5; c.day = 25
        let bu = cal.date(from: c) ?? bugun
        return Bicim.key(bu <= bugun ? bu : cal.date(byAdding: .year, value: -1, to: bu) ?? bu)
    }
    private static func veriUS() -> [String: Any] {
        // Ülkenin para birimi (gelir ve borçlar onunla yazılır; harcamalar zaten ana para biriminde)
        let para = Locale(identifier: "en_\(ulke)").currency?.identifier ?? "USD"
        let harcama: (String, String, String?, Double, Int, Int, String) -> [String: Any] = { id, desc, card, total, count, gunOnce, cat in
            var p: [String: Any] = ["id": id, "personId": "ben", "desc": desc, "total": tutar(total), "count": count, "date": gun(-gunOnce),
                                    "category": cat, "categoryBy": "user"]
            if let card { p["cardId"] = card }
            return p
        }
        var sam = harcama("p9", nl || de ? "Zalando" : "Nike", "amex", 180, 1, 9, "alisveris")
        sam["personId"] = "sam"
        var kira = harcama("p10", yerel ? L("Kira") : "Rent", nil, 2400, 1, 150, "ev")
        kira["repeat"] = 0
        let gezi = nl ? "Lissabon" : de ? "Mallorca" : "Hawaii"
        var ucak = harcama("p4", nl ? "KLM" : de ? "Lufthansa" : yerel ? L("Uçak bileti") : "Delta flight", "chase", 486, 1, 25, "seyahat")
        ucak["tags"] = [gezi]
        var yemek = harcama("p5", nl ? "Time Out Market" : de ? "Tapas Bar" : yerel ? "Starbucks" : "Chipotle", "amex", 24.80, 1, 2, "yeme")
        yemek["tags"] = [gezi]
        var spotify = harcama("p11", "Spotify", "chase", 11.99, 1, 120, "eglence")
        spotify["repeat"] = 0
        // Almanya: Rundfunkbeitrag üç ayda bir, nakit (otomatik ödeme talimatı)
        var rundfunk = harcama("p14", L("Yayın katkı payı (Rundfunkbeitrag)"), nil, 55.08, 1, 113, "fatura")
        rundfunk["repeat"] = 0
        rundfunk["every"] = 3
        // Pay in 4 (Klarna, banka kartından) ve döner kredi: Chase elle ödeniyor (APR %24,99); son ekstresinin (son
        // ödeme günü 28) asgarisinden fazlası ödendi, kalanı faiziyle sonraki ekstreye devretti
        var dyson = nl ? harcama("p12", "Coolblue", nil, 699, 3, 10, "ev")
            : de ? harcama("p12", "MediaMarkt", nil, 499.99, 4, 10, "elektronik")
            : harcama("p12", "Dyson Airwrap", nil, 499.99, 4, 10, "alisveris")
        dyson["bnpl"] = nl ? "in3" : "klarna"
        let son = sonEkstre(28)
        var macbook = harcama("p13", "MacBook Air", "chase", 1299, 1, 0, "elektronik")
        macbook["date"] = gunOnce(son, 45)
        // Hollanda ve Almanya'da kart otomatik ödenir: elle ödeme, faiz ve ekstre ödemesi yok
        var chase: [String: Any] = ["id": "chase", "name": nl ? "ICS Visa World Card" : de ? "DKB Visa" : yerel ? "Visa Platinum" : "Chase Sapphire",
                                    "limit": tutar(nl ? 5000 : 12000), "cutoffDay": 3, "dueDay": 28, "color": 0, "trackSince": gun(-150)]
        if !otomatikKart { chase["manualSince"] = gunOnce(son, 20); chase["apr"] = 24.99 }
        var girisler: [[String: Any]] = [
            ["id": "e1", "personId": "ben", "asset": para, "amount": tutar(6200), "desc": yerel ? L("Maaş") : "Paycheck", "date": gun(-150), "repeat": 0],
            ["id": "e2", "personId": "ben", "asset": para, "amount": tutar(9500), "desc": yerel ? L("Açılış bakiyesi") : "Opening balance", "date": gun(-151)],
        ]
        if de {
            girisler.append(["id": "e3", "personId": "ben", "asset": para, "amount": 2800, "desc": L("Yılbaşı ikramiyesi (Weihnachtsgeld)"),
                             "date": sonKasim, "repeat": 0, "every": 12])
        }
        if nl {
            girisler.append(["id": "e3", "personId": "ben", "asset": para, "amount": 4100, "desc": L("Tatil parası (vakantiegeld)"),
                             "date": sonMayis, "repeat": 0, "every": 12])
        }
        // 48 × 465 $ (amount toplamdır); Hollanda'da DUO öğrenim kredisi: 420 × 120 € (35 yıl)
        let kredi: [String: Any] = nl
            ? ["id": "d1", "kind": "loan", "personId": "ben", "party": "DUO", "asset": para, "amount": 50400, "principal": 33000,
               "date": gun(-120), "due": gun(-90), "count": 420]
            : ["id": "d1", "kind": "loan", "personId": "ben", "party": yerel ? L("Taşıt kredisi") : "Ally Auto", "asset": para,
               "amount": tutar(22320), "principal": tutar(18000), "date": gun(-120), "due": gun(-90), "count": 48]
        var borclar: [[String: Any]] = [
            kredi,
            ["id": "d2", "kind": "person", "side": "receivable", "personId": "ben", "party": "Alex", "asset": para, "amount": tutar(250),
             "principal": tutar(250), "date": gun(-12), "due": gun(10)],
        ]
        if !otomatikKart { borclar.append(["id": "d3", "kind": "payment", "personId": "ben", "cardId": "chase", "amount": tutar(500), "date": gunOnce(son, 1)]) }
        var harcamalar: [[String: Any]] = [
            harcama("p1", "iPhone 17 Pro", "amex", 1199, 12, 40, "elektronik"),
            harcama("p2", nl ? "Albert Heijn" : de ? "REWE" : yerel ? L("Market") : "Whole Foods", "chase", 142.35, 1, 4, "market"),
            harcama("p3", nl ? "Jumbo" : de ? "Lidl" : yerel ? "Amazon" : "Trader Joe's", "chase", 88.20, 1, 11, "market"),
            ucak,
            yemek,
            harcama("p6", nl ? "NS" : de ? "Deutsche Bahn" : "Shell", "chase", 52.10, 1, 6, "ulasim"),
            harcama("p7", yerel ? "IKEA" : "IKEA sofa", "amex", 1350, 6, 70, "ev"),
            harcama("p8", "Netflix", "chase", 15.49, 1, 3, "eglence"),
            sam, kira, spotify, dyson, macbook,
        ]
        if de { harcamalar.append(rundfunk) }
        return [
            "people": [["id": "ben", "name": L("Ben"), "color": 0], ["id": "sam", "name": "Sam", "color": 1]],
            "cards": [
                chase,
                ["id": "amex", "name": "Amex Gold", "limit": tutar(8000), "cutoffDay": 18, "dueDay": 12, "color": 2, "trackSince": gun(-150)],
            ],
            "installments": harcamalar,
            "entries": girisler,
            "debts": borclar,
        ]
    }
}

// Grafiklerin bir arada görünümü (-galeri)
struct GrafikGalerisi: View {
    let sayfa: Int
    private var ulke: String { Ornek.ulke }

    var body: some View {
        if sayfa == 3 {
            HarcamaFormu(ornek: ulke == "TR" ? ("36000", "Buzdolabı", 6) : ulke == "US" ? ("1800", "Refrigerator", 6)
                         : (String(Int(1800 * Ornek.olcek)), L("Buzdolabı"), 6))
        } else if sayfa == 4 {
            BorcFormu(baslangic: "loan")
        } else if sayfa == 5 {
            HareketFormu(tur: .doviz)
        } else if sayfa == 6 {
            AyarlarEkrani()
        } else if sayfa == 7 {
            PremiumEkrani(neden: "gallery")
        } else if sayfa == 8 {
            AsistanEkrani()
        } else if sayfa == 9 {
            yeriGelince
        } else if sayfa == 10 {
            NavigationStack { MesajAyarlari() }
        } else if sayfa == 11 {
            NavigationStack { BildirimAyarlari() }
        } else if sayfa == 12 {
            // Harcamalar → Etiketler
            NavigationStack {
                Sayfa { Okunan(tool: "tag_summary") { (l: EtiketListesi) in EtiketlerKarti(etiketler: l.tags) } }
                    .navigationTitle(L("Etiketler"))
                    .sayfaZemini()
            }
        } else if sayfa == 13 {
            NavigationStack { EtiketRaporuEkrani(etiket: ornekEtiket) }
        } else if sayfa == 14 {
            // Etiketli harcamanın formu (Uçak bileti)
            Okunan(tool: "get_purchase", args: ["id": "p4"]) { (p: Harcama) in HarcamaFormu(duzenle: p) }
        } else if (30...33).contains(sayfa) {
            WidgetGalerisi(sayfa: sayfa)   // widget'lar (Ortak/WidgetGorunumleri.swift)
        } else if sayfa == 16 {
            NavigationStack { CuzdanAyarlari() }
        } else if sayfa == 15 {
            EtiketTopluEkle(etiket: ornekEtiket, ilk: Bicim.key(Date().addingTimeInterval(-30 * 86400)), son: Bicim.key(Date()))
        } else if sayfa == 17 {
            HareketFormu(tur: .gelir)   // ülkenin hazır gelirleri (Hollanda: vakantiegeld…)
        } else if sayfa == 18 {
            HarcamaFormu()   // boş harcama formu: ülkenin hazır giderleri (huur, zorgverzekering…)
        } else if sayfa == 19 {
            // Şimdi al sonra öde'li harcamanın formu (ABD'de Klarna Pay in 4, Hollanda'da in3)
            Okunan(tool: "get_purchase", args: ["id": "p12"]) { (p: Harcama) in HarcamaFormu(duzenle: p) }
        } else if sayfa == 20 {
            HareketFormu(tur: .piyasa)
        } else if sayfa == 21 {
            BorcFormu(baslangic: "lent")
        } else if sayfa == 22 {
            NavigationStack { DuzenliEkrani() }
        } else if sayfa == 23 || sayfa == 25 {
            // Tekrarlayan gelirin (maaş) düzenleme formu: tekrarın etiketi ve "Tekrarı bitir"; 25'te zam, bu tarihten itibaren
            Okunan(tool: "list_entries", args: ["repeating": true, "limit": 50]) { (l: HareketListesi) in
                if let e = l.entries.first(where: { $0.direction == "in" && $0.repeat?.nextDate != nil }) {
                    HareketFormu(duzenle: e, ornek: sayfa == 25 ? ["kapsam": "from", "amount": "95000"] : nil)
                }
            }
        } else if sayfa == 24 {
            HareketFormu(tur: .doviz, ornek: ["kind": "GAU", "direction": "out", "amount": "12,5", "price": "3450"])
        } else if sayfa == 26 {
            BorcFormu(baslangic: "lent", ornek: (tutar: "15000", kim: "Ayşe", taksit: 6))
        } else if sayfa == 28 {
            Okunan(tool: "get_purchase", args: ["id": "p10"]) { (p: Harcama) in HarcamaFormu(duzenle: p, ornekKapsam: true) }
        } else if sayfa == 27 {
            HareketFormu(tur: .piyasa, ornek: ["ticker": "AFT", "amount": "120", "price": "4,25"])
        } else {
            galeri
        }
    }

    private var ornekEtiket: String { ulke == "TR" ? "Kapadokya" : ulke == "NL" ? "Lissabon" : ulke == "DE" ? "Mallorca" : "Hawaii" }

    // Özet'te yeri gelince görünen kartlar, örnek değerlerle (gerçek veride tarihe bağlıdır): biten taksidin kutlaması,
    // "geçen ayın özeti hazır" ve ay kapanışının kartı
    private var yeriGelince: some View {
        let tr = ulke == "TR"
        let biten = BitenTaksit(id: "p7", desc: tr ? "Koltuk takımı" : "Sofa", date: "2026-10-20", monthly: tr ? 3500 : 180, count: 12, freeFrom: "2026-11")
        let market = AyOzeti.Kategori(id: "market", name: tr ? "Market" : "Groceries", value: tr ? 9200 : 460, average: tr ? 7400 : 380)
        let ozet = AyOzeti(month: "2026-10", paid: tr ? 49955 : 2480, previous: tr ? 52300 : 2610,
                           next: AyOzeti.Sonraki(month: "2026-11", total: tr ? 42075 : 2190), finished: [biten], freed: biten.monthly,
                           spent: tr ? 38200 : 1930, added: 14, top: market, rising: market)
        return NavigationStack {
            Sayfa {
                BitenTaksitKarti(bitenler: [biten], kapat: {})
                AyKapanisiKarti(ozet: ozet, ac: {}, kapat: {})
                AyOzetiKarti(ozet: ozet)
            }
            .navigationTitle(L("Özet"))
        }
    }

    private var galeri: some View {
        NavigationStack {
            Sayfa {
                if sayfa == 1 {
                    NakitKarti()
                    Okunan(tool: "spending_by_category", args: ["months": 3]) { (k: KategoriHarcamasi) in
                        KategoriKarti(months: k.months)
                    }
                } else {
                    Okunan(tool: "get_cashflow", args: ["months": 12, "include_items": false]) { (a: Akis) in AylikOdemeGrafigi(months: a.months) }
                    VarlikSeyriKarti()
                }
            }
            .navigationTitle(L("Grafikler"))
        }
    }
}

// Ekran görüntüsü turu (ekran.yml): her adımda ekranı gösterir, çizilince Documents/tur-hazir dosyasına adını yazar;
// iş akışı görüntüyü alıp dosyayı silince sonraki adıma geçer. Uygulama bir kez açılır, sabit bekleme yoktur.
struct TurEkrani: View {
    let adimlar: [String]
    @State private var i = 0
    @State private var sekme = 0

    private static let isaret: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("tur-hazir")
    }()

    var body: some View {
        let ad = adimlar[min(i, adimlar.count - 1)]
        let ekran = Group {
            if ad.hasPrefix("galeri"), let n = Int(ad.dropFirst(6)) {
                GrafikGalerisi(sayfa: n)
            } else if ad.hasPrefix("tanitim"), let n = Int(ad.dropFirst(7).prefix(while: \.isNumber)) {
                KarsilamaEkrani(baslangic: n, ornek: true, ornekBos: ad.hasSuffix("bos"), ornekAy: ad.hasSuffix("ay"))
            } else if ad == "otomatik" {
                // Harcamalar ve üstünde "Apple Pay'den eklendi" bildirimi (mağaza görüntüsü)
                Sekmeler(sekme: $sekme).overlay(alignment: .top) {
                    OrnekBildirim(metin: Ornek.bildirimMetni).vitrinOdagi("bildirim").padding(.horizontal, 10).padding(.top, 6)
                }
            } else {
                Sekmeler(sekme: $sekme)
            }
        }
        .id(ad.hasPrefix("sekme") ? "sekmeler" : ad)
        Group {
            // Mağaza görüntüsü: başlığı olan adım başlığıyla ve ekranın önceden çekilmiş görüntüsüyle (Vitrin)
            if Ornek.vitrin, let baslik = Ornek.vitrinBasligi(ad) {
                Vitrin(baslik: baslik, goruntu: Ornek.vitrinGoruntusu(ad), odak: Ornek.vitrinOdagi(ad))
            } else {
                ekran
            }
        }
        .task(id: i) { await adim(ad) }
    }

    private func adim(_ ad: String) async {
        if ad.hasPrefix("sekme"), let n = Int(ad.dropFirst(5)) { sekme = n }
        if ad == "otomatik" { sekme = 2 }
        // Çizilsin, veriler (araçlar, grafikler) yüklensin; ilk adımda soğuk başlangıç için biraz daha. Varlıklar'ın
        // seyri kur geçmişini ağdan okur: 1,2 saniyede her zaman yetişmiyor (grafik yerine yükleniyor işareti çekilmişti)
        let vitrinde = Ornek.vitrin && Ornek.vitrinBasligi(ad) != nil   // yalnızca hazır bir görüntü çizilir
        try? await Task.sleep(for: .milliseconds(vitrinde ? (i == 0 ? 1500 : 1000) : ad == "sekme4" ? 4500 : i == 0 ? 2500 : 1200))
        // İlk geçiş (ekranın kendisi): öne çıkarılacak kartın yeri; -vitrin turu onu büyütür
        if !Ornek.vitrin { VitrinOdagi.kaydet(ad) }
        try? ad.write(to: Self.isaret, atomically: true, encoding: .utf8)
        while FileManager.default.fileExists(atPath: Self.isaret.path) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        if i + 1 < adimlar.count { i += 1 }
    }
}

// iOS bildirim balonu gibi: "Apple Pay'den eklendi" (mağaza görüntüsünde Harcamalar'ın üstünde)
struct OrnekBildirim: View {
    let metin: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "creditcard.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Tema.marka, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(L("Apple Pay'den eklendi")).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(L("şimdi")).font(.caption).foregroundStyle(.secondary)
                }
                Text(metin).font(.subheadline).lineLimit(1)
            }
        }
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
    }
}

// Mağaza görüntüsünün odağı: her vitrin adımında öne çıkarılan tek kart ("Bu ay ödenecek", "Alabilir miyim?", 12 ayın
// grafiği, ilk üç harcama, Kartlar, Apple Pay bildirimi). İlk geçişte (ekranın kendisi) işaretli görünümlerin ekrandaki
// yeri Documents/vitrin/<adım>.json'a yazılır (ekranın oranı olarak; ölçekten bağımsız); -vitrin turu kartı o yerden
// keser ve büyütür. Yeri uygulama ölçtüğü için her dilde (uzayan metin, başka örnek veri) kesit doğru kalır.
enum VitrinOdagi {
    struct Kesit {
        let cerceve: CGRect      // ekranın oranı olarak (0…1)
        let yaricap: CGFloat     // köşe yarıçapı, nokta
    }

    // Adım → o adımda öne çıkarılan görünümün adı (vitrinOdagi(_:) ile işaretlenir)
    static func ad(_ adim: String) -> String? {
        switch adim {
        case "sekme0": return "buAy"
        case "galeri3": return "alabilir"
        case "otomatik": return "bildirim"
        case "sekme1": return "akis"
        case "sekme2": return "harcamalar"
        case "sekme3": return "kartlar"
        default: return nil
        }
    }

    static let acik = CommandLine.arguments.contains("-tur") && !Ornek.vitrin
    // Ad → parça → küresel çerçeve (birden çok parça birleşir: ilk üç harcama satırı)
    @MainActor static var cerceveler: [String: [String: CGRect]] = [:]

    private static func dosya(_ adim: String) -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("vitrin/\(adim).json")
    }

    @MainActor static func kaydet(_ adim: String) {
        let url = dosya(adim)
        try? FileManager.default.removeItem(at: url)   // önceki dilin turundan kalmasın
        guard let ad = ad(adim), let parcalar = cerceveler[ad], var c = parcalar.values.first else { return }
        for p in parcalar.values { c = c.union(p) }
        // Satırlar kartın içinde: kesite kartın kenar boşluğu da girsin
        if ad == "harcamalar" { c = c.insetBy(dx: -14, dy: -12) }
        let ekran = UIScreen.main.bounds.size
        // Köşe yarıçapı: kartlar Tema.yaricap, bildirim balonu da 24
        let v: [Double] = [c.minX / ekran.width, c.minY / ekran.height, c.width / ekran.width, c.height / ekran.height, Tema.yaricap]
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: v) { try? d.write(to: url) }
    }

    static func oku(_ adim: String) -> Kesit? {
        guard let d = try? Data(contentsOf: dosya(adim)),
              let v = try? JSONSerialization.jsonObject(with: d) as? [Double], v.count == 5 else { return nil }
        let c = CGRect(x: v[0], y: v[1], width: v[2], height: v[3]).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        return c.isNull || c.isEmpty ? nil : Kesit(cerceve: c, yaricap: v[4])
    }
}

extension View {
    // Mağaza görüntüsünde öne çıkarılacak görünüm (VitrinOdagi); gerçek kullanımda hiçbir şey yapmaz
    @ViewBuilder func vitrinOdagi(_ ad: String, parca: String = "", acik: Bool = true) -> some View {
        if VitrinOdagi.acik && acik {
            background {
                GeometryReader { g in
                    let c = g.frame(in: .global)
                    Color.clear
                        .onAppear { VitrinOdagi.cerceveler[ad, default: [:]][parca] = c }
                        .onChange(of: c) { _, yeni in VitrinOdagi.cerceveler[ad, default: [:]][parca] = yeni }
                }
            }
        } else {
            self
        }
    }
}

// Mağaza görüntüsü (-vitrin): marka yeşili zeminde üstte tek cümlelik başlık, altında ekranın görüntüsü bir telefonun
// içinde; telefon alttan taşar. Adımın odağı varsa (VitrinOdagi) ekran bulanık ve soluk kalır, o kart görüntüden
// kesilip büyütülerek öne konur: her görselde okunacak tek şey o kart. Başlığı uygulama çizdiği için her dilde ve yazıda
// (Arapça, Japonca) doğru dizilir; ayrı bir görüntü düzenleme aracı gerekmez. Durum çubuğu ve ana ekran çizgisi gizlenir
// (telefonun içindeki görüntüde var).
struct Vitrin: View {
    let baslik: String
    let goruntu: UIImage?
    var odak: VitrinOdagi.Kesit? = nil
    private static var olcek: CGFloat { 0.84 }
    private static var kenar: CGFloat { 11 }        // telefonun kenarı (küçültülmeden önce)
    private static var yaricap: CGFloat { 60 }
    private static var odakKenari: CGFloat { 22 }   // büyütülen kartın ekran kenarına uzaklığı

    var body: some View {
        GeometryReader { dis in
            let w = dis.size.width, h = dis.size.height + dis.safeAreaInsets.top + dis.safeAreaInsets.bottom
            let s = Self.olcek, k = Self.kenar * s, r = Self.yaricap * s
            let telefonUstu = h * 0.265   // başlık bunun üstündeki boşlukta; telefon alttan taşar
            let kesit = odak.flatMap { o in goruntu.flatMap { Self.kes($0, o.cerceve) }.map { (o, $0) } }
            ZStack(alignment: .top) {
                LinearGradient(colors: [Renk.hex(0x1fc086), Renk.hex(0x0a5c40)], startPoint: .top, endPoint: .bottom)
                Text(baslik)
                    .font(.system(size: 36, weight: .bold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    // Satırları başlık verir ("|"): sığmayan satır alta kaymaz, yazı küçülür
                    .lineLimit(baslik.split(separator: "\n").count).minimumScaleFactor(0.7)
                    .frame(width: w - 48, height: telefonUstu - 50 - 22)
                    .padding(.top, 50)
                Group {
                    if let goruntu {
                        Image(uiImage: goruntu).resizable().interpolation(.high)
                            .blur(radius: kesit == nil ? 0 : 6, opaque: true)
                            .overlay { if kesit != nil { Renk.hex(0x0a281e).opacity(0.35) } }
                    } else { Tema.zemin }
                }
                .frame(width: w * s, height: h * s)
                .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
                .padding(k)
                .background(Color(white: 0.07), in: RoundedRectangle(cornerRadius: r + k, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
                .padding(.top, telefonUstu)
                if let kesit {
                    let o = kesit.0, resim = kesit.1
                    let cw = w - 2 * Self.odakKenari
                    let oran = (o.cerceve.height * h) / (o.cerceve.width * w)
                    let ch = cw * oran
                    // Kart telefondaki yerinin üstünde durur; alta sığmazsa yukarı kayar
                    let dogal = telefonUstu + k + o.cerceve.minY * h * s - 12
                    let ust = max(min(dogal, h - ch - 36), telefonUstu - 24)
                    let buyutme = cw / (o.cerceve.width * w)
                    Image(uiImage: resim).resizable().interpolation(.high)
                        .frame(width: cw, height: ch)
                        .clipShape(RoundedRectangle(cornerRadius: o.yaricap * buyutme, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 26, y: 12)
                        .padding(.top, ust)
                }
            }
            .frame(width: w, height: h)
            .clipped()
            .ignoresSafeArea()
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }

    // Görüntünün oranla verilen parçası (piksel)
    private static func kes(_ goruntu: UIImage, _ c: CGRect) -> UIImage? {
        guard let cg = goruntu.cgImage else { return nil }
        let pw = CGFloat(cg.width), ph = CGFloat(cg.height)
        let p = CGRect(x: c.minX * pw, y: c.minY * ph, width: c.width * pw, height: c.height * ph).integral
        return cg.cropping(to: p).map { UIImage(cgImage: $0) }
    }
}

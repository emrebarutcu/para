import Foundation

// Apple Pay harcamaları (Cüzdan): Kısayollar'ın "İşlem" otomasyonu (iOS 17+; Cüzdan'daki bir kartla Apple Pay ödemesi
// yapılınca) tutarı, işyerini ve kartın Cüzdan'daki adını "Apple Pay harcaması ekle" eylemine verir (Kisayollar.swift).
// Metin değil hazır alanlardır: bankaya, dile ve ülkeye göre değişmez, model gerekmez. Banka mesajlarıyla aynı kuyruğa
// girer (Mesajlar.swift, source "wallet") ve aynı yoldan işlenir (Model.checkInbox → tools.js walletItem): kartı bilinen
// harcama eklenir, gerisi Harcamalar'da onaya düşer. Cüzdan'daki kartın hangi CashFollow kartı olduğu (ya da nakit: banka
// kartı) ilk harcamada bir kez sorulur ve bu telefonda saklanır (eslesmeler). Yalnızca Apple Pay ödemeleri gelir: kartın
// kendisiyle ya da numarası girilerek yapılanlar gelmez. Her ülkede; hesap gerekmez.
enum Cuzdan {
    private static let d = UserDefaults.standard
    private static let anahtar = "cuzdan.kartlar"

    // Kartın Cüzdan'daki adı → CashFollow kartının kimliği ya da "nakit"
    static var eslesmeler: [String: String] {
        get { d.dictionary(forKey: anahtar) as? [String: String] ?? [:] }
        set { d.set(newValue, forKey: anahtar) }
    }

    static func eslesme(_ ad: String?) -> String? {
        guard let ad = anahtarAdi(ad) else { return nil }
        return eslesmeler[ad]
    }

    // kart: kart kimliği ya da "nakit"; nil eşlemeyi siler (Ayarlar → Apple Pay harcamaları)
    static func esle(_ ad: String, kart: String?) {
        guard let a = anahtarAdi(ad) else { return }
        var e = eslesmeler
        e[a] = kart
        eslesmeler = e
    }

    private static func anahtarAdi(_ ad: String?) -> String? {
        let a = (ad ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? nil : a
    }

    // Kuyruktaki satırın görünen metni (Harcamalar → Bankadan gelenler → Göster)
    static func metin(_ i: Mesajlar.Islem) -> String {
        (["Apple Pay", i.merchant, i.amount, i.card] as [String?]).compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // Son gelen işlemin zamanı ve sonucu (kurulum çalışıyor mu)
    static var son: (zaman: Date, kod: String)? {
        guard let k = d.string(forKey: "cuzdan.son.kod") else { return nil }
        return (Date(timeIntervalSince1970: d.double(forKey: "cuzdan.son.zaman")), k)
    }

    private static func kaydet(_ s: Mesajlar.Sonuc) -> Mesajlar.Sonuc {
        d.set(s.kod, forKey: "cuzdan.son.kod")
        d.set(Date().timeIntervalSince1970, forKey: "cuzdan.son.zaman")
        Analitik.olay("wallet_received", ["result": s.kod])
        return s
    }

    // Aynı işlem iki otomasyondan (ya da iki kez) gelirse bir kez işlenir: aynı tutar, işyeri ve kart 2 dakika içinde.
    // Aynı yerden iki ayrı alışveriş daha sonra gelirse ikisi de eklenir (aynı gün aynı tutarsa sorulur: tools.js).
    private static func ilkKez(_ i: Mesajlar.Islem) -> Bool {
        let k = [i.amount, i.merchant ?? "", i.card ?? ""].joined(separator: "|")
        let simdi = Date().timeIntervalSince1970
        var once = (d.dictionary(forKey: "cuzdan.son.islemler") as? [String: Double] ?? [:]).filter { simdi - $0.value < 120 }
        defer { d.set(once, forKey: "cuzdan.son.islemler") }
        if once[k] != nil { return false }
        once[k] = simdi
        return true
    }

    // Kısayollar eyleminin girişi. Uygulama eylem için arka planda yeni açıldıysa model birazdan kurulur; kurulmadıysa
    // işlem sıraya alınır ve uygulama açılınca işlenir.
    @MainActor
    static func geldi(tutar: String, isyeri: String?, kart: String?) async -> Mesajlar.Sonuc {
        let t = tutar.trimmingCharacters(in: .whitespacesAndNewlines)
        let temiz = { (s: String?) -> String? in
            let x = (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return x.isEmpty ? nil : String(x.prefix(80))
        }
        guard !t.isEmpty, t.count <= 40 else { return kaydet(.atlandi) }
        let islem = Mesajlar.Islem(amount: t, merchant: temiz(isyeri), card: temiz(kart), cardId: nil, date: Bicim.key(Date()))
        guard ilkKez(islem) else { return kaydet(.atlandi) }
        var model = Model.etkin
        for _ in 0..<30 where model == nil {
            try? await Task.sleep(nanoseconds: 100_000_000)
            model = Model.etkin
        }
        guard let model else {
            Mesajlar.ekle(metin(islem), islem: islem)
            return kaydet(.sirada)
        }
        return kaydet(await model.cuzdanGeldi(islem))
    }
}

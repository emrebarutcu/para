import Foundation
import WidgetKit

// Widget'ların verisini yazar (Ortak/WidgetVerisi.swift; widget'lar: CashFollowWidget/, görünümler Ortak/WidgetGorunumleri.swift):
// veri değişince (AnaEkran, 2 sn içindeki değişiklikler bir kez), arka plana geçerken, banka e-postası / SMS'i eklenince ve
// uygulama kilidi açılıp kapanınca. Veri öncekiyle aynıysa widget'lar yeniden çizdirilmez (yenileme bütçesi). Çıkışta ve
// hesap silinince veri silinir. Ekran görüntüsü turlarında (-tur, -galeri) yazılmaz.
@MainActor
enum WidgetGuncelle {
    private static var son: WidgetVerisi?

    static func yaz(_ model: Model?) {
        guard Ornek.tur == nil, Ornek.galeri == nil, let model, var v = olustur(model) else { return }
        v.kilitli = UserDefaults.standard.bool(forKey: "kilit.acik")
        if let s = son {
            v.olusturma = s.olusturma   // yalnızca içerik karşılaştırılsın
            if s == v { return }
        }
        v.olusturma = Date()
        if v.yaz() {
            son = v
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    static func sil() {
        WidgetVerisi.sil()
        son = nil
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func olustur(_ model: Model) -> WidgetVerisi? {
        guard let o = try? model.read("get_overview") as Ozet else { return nil }
        return olustur(o, akis: try? model.read("get_cashflow", ["months": 3, "include_items": false]) as Akis)
    }

    // Özet'in tepesiyle aynı ay (BuAyKarti: toplam, progress.left) ve ödemeler: Özet'in sıradakileri (elle ödenen kartın
    // ödenmemiş / gecikmiş ekstreleri doğru tutarıyla). Özet en fazla 5 gösterir; dolduysa Akış'tan üç ayın geri kalanı
    // eklenir (Özet'in son gününden sonrası; elle ödenen kartta o günden sonrası, önceden ödenmiş ekstre de görünebilir).
    // Özet dolmadıysa eksiksizdir (iki yıl): Akış'tan eklenmez, elle ödenip kapanmış ekstre geri gelmez.
    static func olustur(_ o: Ozet, akis: Akis?) -> WidgetVerisi {
        let elle = Set(o.cards.filter { $0.autoPay == false }.map(\.name))
        let odeme = { (tarih: String, kart: String, tutar: Double, gec: Bool) in
            WidgetVerisi.Odeme(tarih: tarih, ad: Bicim.kartAdi(kart), nakit: kart == "Nakit", tutar: tutar, gec: gec,
                               elle: elle.contains(kart))
        }
        var liste = o.upcomingPayments.map { odeme($0.date, $0.card, $0.total, $0.late == true) }
        if o.upcomingPayments.count >= 5 {
            let ozettekiler = Set(o.upcomingPayments.map { $0.date + "|" + $0.card })
            let sinir = o.upcomingPayments.filter { $0.late != true }.map(\.date).max() ?? o.today
            for p in akis?.months.flatMap(\.payments) ?? [] where p.notCounted != true && p.total > 0.004 && p.date >= sinir {
                if ozettekiler.contains(p.date + "|" + p.card) || (elle.contains(p.card) && p.date == sinir) { continue }
                liste.append(odeme(p.date, p.card, p.total, false))
            }
        }
        liste.sort { ($0.gec ? 0 : 1, $0.tarih) < ($1.gec ? 0 : 1, $1.tarih) }
        let n = o.nextMonth.total
        return WidgetVerisi(olusturma: Date(), bugun: o.today, kilitli: false, para: Bicim.home, yerel: Bicim.locale.identifier,
                            buAy: .init(ay: o.month, toplam: o.dueThisMonth, kalan: o.progress?.left ?? o.dueThisMonth),
                            gelecekAy: .init(ay: o.nextMonth.month, toplam: n, kalan: n),
                            odemeler: Array(liste.prefix(60)))
    }
}

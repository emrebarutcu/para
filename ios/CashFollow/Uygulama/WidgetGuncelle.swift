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
        guard Ornek.tur == nil, Ornek.galeri == nil else { return }
        let kilitli = UserDefaults.standard.bool(forKey: "kilit.acik")
        guard let model, var v = olustur(model) else {
            // Veri okunamadı: kilit açıldıysa eski tutarlar widget'ta kalmasın
            if kilitli && !kilitliSilindi { sil(); kilitliSilindi = true }
            return
        }
        kilitliSilindi = false
        v.kilitli = kilitli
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
    private static var kilitliSilindi = false

    static func sil() {
        WidgetVerisi.sil()
        son = nil
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func olustur(_ model: Model) -> WidgetVerisi? {
        (try? model.read("get_overview", ["upcoming": liste]) as Ozet).map(olustur)
    }

    static let liste = 100   // get_overview'dan istenen sıradaki ödeme sayısı (üç aya yeter)

    // Özet'in tepesiyle aynı ay (BuAyKarti: toplam, progress.left) ve sıradaki ödemeleri (Özet'teki listenin uzunu): elle
    // ödenen kartın ekstresi kapanmamış kısmıyla ve manual işaretiyle, önceden ödenmiş ekstre yok, gecikmişler önce.
    // Üç ay tutulur (bu ay ve gelecek ay tamamı, sonrası 60'a kadar). Gelecek ayın kalanı listedeki açık tutarların toplamı:
    // elle ödenen kartta önceden ödenen kısım düşer (liste kesildiyse toplamı).
    static func olustur(_ o: Ozet) -> WidgetVerisi {
        let gelecek = o.nextMonth.month
        let sinir = ayEkle(o.month, 3)
        let hepsi = o.upcomingPayments.filter { $0.late == true || $0.date.prefix(7) < sinir }.map {
            WidgetVerisi.Odeme(tarih: $0.date, ad: Bicim.kartAdi($0.card), nakit: $0.cash == true, tutar: $0.total,
                               gec: $0.late == true, elle: $0.manual == true)
        }
        let yakin = hepsi.filter { $0.gec || $0.tarih.prefix(7) <= gelecek }
        let uzak = hepsi.filter { !($0.gec || $0.tarih.prefix(7) <= gelecek) }
        let n = o.nextMonth.total
        let tam = o.upcomingPayments.count < liste || (o.upcomingPayments.last?.date.prefix(7) ?? "") > gelecek
        let gelecekAcik = yakin.filter { !$0.gec && $0.tarih.hasPrefix(gelecek) }.reduce(0) { $0 + $1.tutar }
        return WidgetVerisi(olusturma: Date(), bugun: o.today, kilitli: false, para: Bicim.home, yerel: Bicim.locale.identifier,
                            buAy: .init(ay: o.month, toplam: o.dueThisMonth, kalan: o.progress?.left ?? o.dueThisMonth),
                            gelecekAy: .init(ay: gelecek, toplam: n, kalan: tam ? min(n, gelecekAcik) : n),
                            odemeler: yakin + uzak.prefix(max(0, 60 - yakin.count)))
    }

    // "2026-12" + 3 → "2027-03"
    static func ayEkle(_ ay: String, _ n: Int) -> String {
        let p = ay.prefix(7).split(separator: "-").compactMap { Int($0) }
        guard p.count == 2 else { return ay }
        let i = p[0] * 12 + (p[1] - 1) + n
        return String(format: "%04d-%02d", i / 12, i % 12 + 1)
    }
}

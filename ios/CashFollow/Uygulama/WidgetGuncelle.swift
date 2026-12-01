import Foundation
import WidgetKit

// Widget'ların verisini yazar (Ortak/WidgetVerisi.swift; widget'lar: CashFollowWidget/): veri değişince (AnaEkran,
// 2 sn içindeki değişiklikler bir kez), arka plana geçerken ve uygulama kilidi açılıp kapanınca. Veri öncekiyle aynıysa
// widget'lar yeniden çizdirilmez. Ekran görüntüsü turlarında (-tur, -galeri) yazılmaz.
@MainActor
enum WidgetGuncelle {
    private static var son: WidgetVerisi?

    static func yaz(_ model: Model?) {
        guard Ornek.tur == nil, Ornek.galeri == nil, let model, let o = try? model.read("get_overview") as Ozet else { return }
        var v = olustur(o, kilitli: UserDefaults.standard.bool(forKey: "kilit.acik"))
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

    // Özet'in tepesindekiyle aynı: bu ay ödenecek ve ilerlemesi (BuAyKarti), gelecek ay, sıradaki ödemeler
    static func olustur(_ o: Ozet, kilitli: Bool) -> WidgetVerisi {
        let paid = o.progress?.paid ?? 0, left = o.progress?.left ?? o.dueThisMonth
        let buAy = WidgetVerisi.Ay(ay: o.month, ad: AyOzetiEkrani.ayAdi(o.month), toplam: o.dueThisMonth,
                                   toplamMetin: Bicim.tl(o.dueThisMonth), odenen: paid, kalan: left,
                                   odenenMetin: Bicim.tl(paid, fraction: false), kalanMetin: Bicim.tl(left, fraction: false))
        let n = o.nextMonth.total
        let gelecek = WidgetVerisi.Ay(ay: o.nextMonth.month, ad: AyOzetiEkrani.ayAdi(o.nextMonth.month), toplam: n,
                                      toplamMetin: Bicim.tl(n), odenen: 0, kalan: n,
                                      odenenMetin: Bicim.tl(0, fraction: false), kalanMetin: Bicim.tl(n, fraction: false))
        let odemeler = o.upcomingPayments.prefix(8).map { p in
            WidgetVerisi.Odeme(tarih: p.date, gun: Bicim.day(p.date), ad: Bicim.kartAdi(p.card), nakit: p.card == "Nakit",
                               tutar: p.total, tutarMetin: Bicim.tl(p.total), kisaTutar: Bicim.tl(p.total, fraction: false),
                               gec: p.late == true)
        }
        return WidgetVerisi(olusturma: Date(), kilitli: kilitli, buAy: buAy, gelecekAy: gelecek, odemeler: Array(odemeler))
    }
}

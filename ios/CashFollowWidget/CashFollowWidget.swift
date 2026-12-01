import SwiftUI
import WidgetKit

// CashFollow widget'ları (WidgetKit eklentisi, hedef CashFollowWidget). Hesap yapmaz: uygulamanın yazdığı son durumu
// (Ortak/WidgetVerisi.swift, Uygulama/WidgetGuncelle.swift) gösterir.
//   Bu ay ödenecek     küçük, orta; kilit ekranı: dikdörtgen, yuvarlak, satır içi
//   Sıradaki ödemeler  orta, büyük
// Günler geçtikçe geçmiş ödemeler listeden düşer (her gece yeni giriş); ay dönünce gelecek ayın toplamı gösterilir,
// sonraki ay için uygulamanın açılması gerekir. Uygulama kilidi (Face ID) açıksa tutar görünmez; tutarlar
// privacySensitive: telefon kilitliyken kilit ekranında gizlenir. Dokununca Özet, + ile harcama formu açılır
// (cashfollow://ozet, cashfollow://harcama; AnaEkran.onOpenURL).
// Görünümler Ortak/WidgetGorunumleri.swift'te (uygulamanın ekran görüntüsü galerisi de çizer); metinler Ortak/<dil>.lproj/
// Widget.strings (uygulamanın sözlüğü dil/<kod>.json eklentiye gelmez). Tutarlar ve gün adları uygulamada biçimlenir.

@main
struct CashFollowWidgetlari: WidgetBundle {
    var body: some Widget {
        BuAyWidget()
        SiradakiWidget()
    }
}

// ── Zaman çizelgesi ────────────────────────────────────────────────────────────

struct Giris: TimelineEntry {
    let date: Date
    let veri: WidgetVerisi?
    var gun: String { WGun.anahtar(date) }
}

struct Saglayici: TimelineProvider {
    func placeholder(in context: Context) -> Giris { Giris(date: Date(), veri: .ornek) }

    func getSnapshot(in context: Context, completion: @escaping (Giris) -> Void) {
        completion(Giris(date: Date(), veri: WidgetVerisi.oku() ?? (context.isPreview ? .ornek : nil)))
    }

    // Şimdi ve sonraki yedi gece yarısı; sonra yeniden okunur (uygulama veri değişince ayrıca yeniletir)
    func getTimeline(in context: Context, completion: @escaping (Timeline<Giris>) -> Void) {
        let veri = WidgetVerisi.oku()
        let cal = Calendar.current
        var tarihler = [Date()]
        var gun = cal.startOfDay(for: Date())
        for _ in 0..<7 {
            guard let sonraki = cal.date(byAdding: .day, value: 1, to: gun) else { break }
            gun = sonraki
            tarihler.append(gun)
        }
        completion(Timeline(entries: tarihler.map { Giris(date: $0, veri: veri) }, policy: .atEnd))
    }
}

// ── Widget'lar ─────────────────────────────────────────────────────────────────

struct BuAyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BuAy", provider: Saglayici()) { giris in
            BuAyGirisi(giris: giris)
                .containerBackground(.background, for: .widget)
                .widgetURL(WBaglanti.ozet)
        }
        .configurationDisplayName(WMetin.t("Bu ay ödenecek"))
        .description(WMetin.t("Bu ay ne kadar ödeyeceğin, ne kadarının ödendiği ve sıradaki ödeme."))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct SiradakiWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Siradaki", provider: Saglayici()) { giris in
            SiradakiGirisi(giris: giris)
                .containerBackground(.background, for: .widget)
                .widgetURL(WBaglanti.ozet)
        }
        .configurationDisplayName(WMetin.t("Sıradaki ödemeler"))
        .description(WMetin.t("Önümüzdeki ödeme günleri: hangi kart, ne kadar, ne zaman."))
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

// Boyut ailesi ortamdan; görünüm ortak (WidgetGorunumleri.swift)
struct BuAyGirisi: View {
    let giris: Giris
    @Environment(\.widgetFamily) private var family
    var body: some View { WBuAyGorunumu(veri: giris.veri, gun: giris.gun, family: family) }
}

struct SiradakiGirisi: View {
    let giris: Giris
    @Environment(\.widgetFamily) private var family
    var body: some View { WSiradakiGorunumu(veri: giris.veri, gun: giris.gun, family: family) }
}

// ── Önizleme (widget galerisi, henüz veri yokken) ──────────────────────────────

extension WidgetVerisi {
    static var ornek: WidgetVerisi {
        let kod = Locale.current.currency?.identifier ?? "USD"
        let para = { (v: Double, kesir: Bool) in v.formatted(.currency(code: kod).precision(.fractionLength(kesir ? 2 : 0))) }
        let cal = Calendar.current, bugun = Date()
        let gun = { (n: Int) in cal.date(byAdding: .day, value: n, to: bugun) ?? bugun }
        let ay = { (d: Date, toplam: Double, odenen: Double) in
            Ay(ay: String(WGun.anahtar(d).prefix(7)), ad: d.formatted(.dateTime.month(.wide)), toplam: toplam,
               toplamMetin: para(toplam, true), odenen: odenen, kalan: toplam - odenen,
               odenenMetin: para(odenen, false), kalanMetin: para(toplam - odenen, false))
        }
        let odeme = { (n: Int, ad: String, nakit: Bool, tutar: Double) in
            Odeme(tarih: WGun.anahtar(gun(n)), gun: gun(n).formatted(.dateTime.day().month(.wide)), ad: ad, nakit: nakit,
                  tutar: tutar, tutarMetin: para(tutar, true), kisaTutar: para(tutar, false), gec: false)
        }
        return WidgetVerisi(olusturma: bugun, kilitli: false, buAy: ay(bugun, 12480, 7900),
                            gelecekAy: ay(cal.date(byAdding: .month, value: 1, to: bugun) ?? bugun, 9650, 0),
                            odemeler: [odeme(1, "Bonus", false, 2150), odeme(6, "World", false, 1780),
                                       odeme(12, WMetin.s("Nakit"), true, 650), odeme(20, "Axess", false, 3200)])
    }
}

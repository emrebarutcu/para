import SwiftUI
import WidgetKit

// CashFollow widget'ları (WidgetKit eklentisi, hedef CashFollowWidget). Hesap yapmaz: uygulamanın yazdığı son durumu
// (Ortak/WidgetVerisi.swift, Uygulama/WidgetGuncelle.swift) gösterir.
//   Bu ay ödenecek     küçük, orta; kilit ekranı: dikdörtgen, yuvarlak, satır içi
//   Sıradaki ödemeler  küçük (yalnızca tarih ve tutar), orta, büyük; kilit ekranı: dikdörtgen
//   Harcama ekle       denetim (iOS 18): Denetim Merkezi, kilit ekranı, Eylem düğmesi → harcama formu
// Günler geçtikçe widget kendisi ilerler (her gece yeni giriş): otomatik ödenen kartın ve nakdin günü geçen ödemesi
// ödenmiş sayılır, elle ödenen kartınki gecikmiş görünür (WidgetVerisi.ay / siradakiler); ay dönünce gelecek ay gösterilir,
// sonrası için uygulamanın açılması gerekir. Uygulama kilidi (Face ID) açıksa tutar görünmez; tutarlar privacySensitive:
// telefon kilitliyken kilit ekranında gizlenir. Dokununca Özet, + ile harcama formu açılır (cashfollow://ozet,
// cashfollow://harcama; AnaEkran.onOpenURL). Ödeme günü ve arifesi Akıllı Yığın'da öne çıkar (relevance).
// Görünümler Ortak/WidgetGorunumleri.swift'te (uygulamanın ekran görüntüsü galerisi de çizer); metinler Ortak/<dil>.lproj/
// Widget.strings (uygulamanın sözlüğü dil/<kod>.json eklentiye gelmez). Tutarlar uygulamanın para birimi ve yereliyle.

@main
struct CashFollowWidgetlari: WidgetBundle {
    var body: some Widget {
        BuAyWidget()
        SiradakiWidget()
        if #available(iOS 18.0, *) { HarcamaKontrolu() }
    }
}

// ── Zaman çizelgesi ────────────────────────────────────────────────────────────

struct Giris: TimelineEntry {
    let date: Date
    let veri: WidgetVerisi?
    var relevance: TimelineEntryRelevance?
    var gun: String { WGun.anahtar(date) }
}

struct Saglayici: TimelineProvider {
    func placeholder(in context: Context) -> Giris { Giris(date: Date(), veri: .ornek) }

    func getSnapshot(in context: Context, completion: @escaping (Giris) -> Void) {
        let veri: WidgetVerisi?
        if case .veri(let v) = WidgetVerisi.oku() { veri = v } else { veri = context.isPreview ? .ornek : nil }
        completion(Giris(date: Date(), veri: veri))
    }

    // Şimdi ve sonraki yedi gece yarısı; sonra yeniden okunur (uygulama veri değişince ayrıca yeniletir). Anahtar Zinciri
    // okunamadıysa (telefon yeniden başladı, kilidi henüz açılmadı) bir hafta beklemesin: 15 dakika sonra yeniden dener.
    func getTimeline(in context: Context, completion: @escaping (Timeline<Giris>) -> Void) {
        let simdi = Date()
        let veri: WidgetVerisi?
        switch WidgetVerisi.oku() {
        case .veri(let v): veri = v
        case .yok: veri = nil
        case .hata:
            completion(Timeline(entries: [Giris(date: simdi, veri: nil)], policy: .after(simdi.addingTimeInterval(15 * 60))))
            return
        }
        let cal = WGun.takvim
        var tarihler = [simdi]
        var gun = cal.startOfDay(for: simdi)
        for _ in 0..<7 {
            guard let sonraki = cal.date(byAdding: .day, value: 1, to: gun) else { break }
            gun = sonraki
            tarihler.append(gun)
        }
        completion(Timeline(entries: tarihler.map { Giris(date: $0, veri: veri, relevance: onem(veri, WGun.anahtar($0))) },
                            policy: .atEnd))
    }

    // Akıllı Yığın: ödeme günü ve gecikmiş ekstre en önde, arifesi ikinci, sonraki birkaç gün biraz
    private func onem(_ veri: WidgetVerisi?, _ gun: String) -> TimelineEntryRelevance? {
        guard let v = veri, !v.kilitli, let s = v.siradakiler(gun).first else { return nil }
        if s.gec { return .init(score: 1) }
        switch WGun.kacGun(s.tarih, bugun: gun) {
        case 0: return .init(score: 1)
        case 1: return .init(score: 0.7)
        case 2...3: return .init(score: 0.3)
        default: return .init(score: 0.05)
        }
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
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

// Denetim: dokununca uygulama harcama formuyla açılır (Ortak/HarcamaFormunuAc.swift)
@available(iOS 18.0, *)
struct HarcamaKontrolu: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "HarcamaEkle") {
            ControlWidgetButton(action: HarcamaFormunuAc()) {
                Label { Text("Harcama ekle", tableName: "Widget") } icon: { Image(systemName: "plus.circle.fill") }
            }
        }
        .displayName(LocalizedStringResource("Harcama ekle", table: "Widget"))
        .description(LocalizedStringResource("Harcama formunu Denetim Merkezi'nden, kilit ekranından ya da Eylem düğmesinden aç.",
                                             table: "Widget"))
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
        let bugun = Date()
        let gun = { (n: Int) in WGun.anahtar(WGun.takvim.date(byAdding: .day, value: n, to: bugun) ?? bugun) }
        let buAy = String(gun(0).prefix(7))
        let gelecek = String(WGun.anahtar(WGun.takvim.date(byAdding: .month, value: 1, to: bugun) ?? bugun).prefix(7))
        let odeme = { (n: Int, ad: String, nakit: Bool, tutar: Double) in
            Odeme(tarih: gun(n), ad: ad, nakit: nakit, tutar: tutar, gec: false, elle: false)
        }
        return WidgetVerisi(olusturma: bugun, bugun: gun(0), kilitli: false,
                            para: Locale.current.currency?.identifier ?? "USD", yerel: Locale.current.identifier,
                            buAy: Ay(ay: buAy, toplam: 12480, kalan: 4580), gelecekAy: Ay(ay: gelecek, toplam: 9650, kalan: 9650),
                            odemeler: [odeme(1, "Bonus", false, 2150), odeme(6, "World", false, 1780),
                                       odeme(12, WMetin.s("Nakit"), true, 650), odeme(20, "Axess", false, 3200)])
    }
}

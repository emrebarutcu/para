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
// Metinler <dil>.lproj/Localizable.strings'te (anahtar Türkçe; uygulamanın sözlüğü dil/<kod>.json eklentiye gelmez).
// Tutarlar ve gün adları uygulamada biçimlenir.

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
    var gun: String { Gun.anahtar(date) }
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
            BuAyGorunumu(giris: giris)
                .containerBackground(.background, for: .widget)
                .widgetURL(Baglanti.ozet)
        }
        .configurationDisplayName(Text("Bu ay ödenecek"))
        .description(Text("Bu ay ne kadar ödeyeceğin, ne kadarının ödendiği ve sıradaki ödeme."))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct SiradakiWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Siradaki", provider: Saglayici()) { giris in
            SiradakiGorunumu(giris: giris)
                .containerBackground(.background, for: .widget)
                .widgetURL(Baglanti.ozet)
        }
        .configurationDisplayName(Text("Sıradaki ödemeler"))
        .description(Text("Önümüzdeki ödeme günleri: hangi kart, ne kadar, ne zaman."))
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

enum Baglanti {
    static let ozet = URL(string: "cashfollow://ozet")!
    static let harcama = URL(string: "cashfollow://harcama")!
}

// Verinin o gün için durumu: gösterilecek ay ve ödemeler ya da neden gösterilemediği
enum Durum {
    case hazir(WidgetVerisi.Ay, [WidgetVerisi.Odeme])
    case kilitli
    case ac          // veri yok ya da eski: uygulamayı aç

    init(_ giris: Giris) {
        guard let v = giris.veri else { self = .ac; return }
        if v.kilitli { self = .kilitli; return }
        guard let ay = v.ay(giris.gun) else { self = .ac; return }
        self = .hazir(ay, v.siradakiler(giris.gun))
    }
}

// ── Bu ay ödenecek ─────────────────────────────────────────────────────────────

struct BuAyGorunumu: View {
    let giris: Giris
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch Durum(giris) {
        case .hazir(let ay, let odemeler):
            switch family {
            case .accessoryInline: satirIci(ay, odemeler.first)
            case .accessoryCircular: yuvarlak(ay)
            case .accessoryRectangular: dikdortgen(ay, odemeler.first)
            case .systemMedium:
                HStack(alignment: .top, spacing: 14) {
                    BuAyOzeti(ay: ay, sonraki: nil, gun: giris.gun)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("Sıradaki").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Spacer()
                            EkleDugmesi()
                        }
                        if odemeler.isEmpty {
                            Text("Ödenecek taksit yok").font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(odemeler.prefix(3), id: \.self) { OdemeSatiri(odeme: $0, gun: giris.gun, sikisik: true) }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            default:
                BuAyOzeti(ay: ay, sonraki: odemeler.first, gun: giris.gun)
            }
        case .kilitli:
            Uyari(simge: "lock.fill", baslik: "CashFollow kilitli", metin: "Tutarları görmek için uygulamayı aç")
        case .ac:
            Uyari(simge: "creditcard", baslik: "Bu ay ödenecek", metin: "Ödemelerini görmek için CashFollow'u aç")
        }
    }

    // "Bonus ₺2.150 · yarın" ya da "kalan ₺4.580"
    private func satirIci(_ ay: WidgetVerisi.Ay, _ s: WidgetVerisi.Odeme?) -> some View {
        Group {
            if let s {
                Text("\(s.ad) \(s.kisaTutar) · \(Gun.goreli(s, bugun: giris.gun))")
            } else if ay.toplam < 0.004 {
                Text("Bu ay ödemen yok")
            } else {
                Text("kalan \(ay.kalanMetin)")
            }
        }
        .privacySensitive()
    }

    // Ödenen oranı halkada, ortada yüzde
    private func yuvarlak(_ ay: WidgetVerisi.Ay) -> some View {
        let oran = ay.toplam > 0.004 ? min(max(ay.odenen / ay.toplam, 0), 1) : 1
        return Gauge(value: oran) {
            Image(systemName: "creditcard")
        } currentValueLabel: {
            Text(oran.formatted(.percent.precision(.fractionLength(0)))).privacySensitive()
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .widgetAccentable()
    }

    private func dikdortgen(_ ay: WidgetVerisi.Ay, _ s: WidgetVerisi.Odeme?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Bu ay ödenecek").font(.caption).widgetAccentable().lineLimit(1)
            Text(ay.toplamMetin).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).privacySensitive()
            Group {
                if let s {
                    Text("\(Gun.goreli(s, bugun: giris.gun)) · \(s.ad) \(s.kisaTutar)")
                } else if ay.toplam > 0.004 && ay.kalan < 0.004 {
                    Text("Hepsi ödendi")
                } else {
                    Text("kalan \(ay.kalanMetin)")
                }
            }
            .font(.caption).lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Küçük widget ve ortanın sol yarısı: ay, büyük tutar, ödenen çubuğu, kalan; küçükte altta sıradaki ödeme
struct BuAyOzeti: View {
    let ay: WidgetVerisi.Ay
    let sonraki: WidgetVerisi.Odeme?
    let gun: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Bu ay ödenecek").font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(ay.ad).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 2)
            Text(ay.toplamMetin).font(.title2.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.45)
                .privacySensitive()
            if ay.toplam > 0.004 {
                Cubuk(oran: min(max(ay.odenen / ay.toplam, 0), 1))
                if ay.kalan < 0.004 {
                    Label("Hepsi ödendi", systemImage: "checkmark.circle.fill").font(.caption2.weight(.semibold))
                        .foregroundStyle(.green).lineLimit(1)
                } else {
                    Text("kalan \(ay.kalanMetin)").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
                }
            } else {
                Text("Bu ay ödemen yok").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            if let s = sonraki {
                Spacer(minLength: 2)
                HStack(spacing: 4) {
                    Image(systemName: s.nakit ? "banknote" : "creditcard").font(.caption2)
                    Text("\(Gun.goreli(s, bugun: gun)) · \(s.kisaTutar)").font(.caption2.weight(.semibold))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
                }
                .foregroundStyle(s.gec ? Color.red : Color.primary)
            }
        }
    }
}

// ── Sıradaki ödemeler ──────────────────────────────────────────────────────────

struct SiradakiGorunumu: View {
    let giris: Giris
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch Durum(giris) {
        case .hazir(let ay, let odemeler):
            let buyuk = family == .systemLarge
            VStack(alignment: .leading, spacing: buyuk ? 10 : 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Sıradaki ödemeler").font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    EkleDugmesi()
                }
                if buyuk {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Bu ay ödenecek").font(.caption).foregroundStyle(.secondary)
                        Text(ay.ad).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(ay.toplamMetin).font(.subheadline.weight(.bold)).monospacedDigit().privacySensitive()
                    }
                    if ay.toplam > 0.004 { Cubuk(oran: min(max(ay.odenen / ay.toplam, 0), 1)) }
                    Divider()
                }
                if odemeler.isEmpty {
                    Spacer()
                    Text("Ödenecek taksit yok").font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                ForEach(odemeler.prefix(buyuk ? 7 : 3), id: \.self) { OdemeSatiri(odeme: $0, gun: giris.gun, sikisik: !buyuk) }
                Spacer(minLength: 0)
            }
        case .kilitli:
            Uyari(simge: "lock.fill", baslik: "CashFollow kilitli", metin: "Tutarları görmek için uygulamayı aç")
        case .ac:
            Uyari(simge: "calendar", baslik: "Sıradaki ödemeler", metin: "Ödemelerini görmek için CashFollow'u aç")
        }
    }
}

// ── Parçalar ───────────────────────────────────────────────────────────────────

// Tarih rozeti (gün ve ay), kart / nakit, ne zaman, tutar
struct OdemeSatiri: View {
    let odeme: WidgetVerisi.Odeme
    let gun: String
    let sikisik: Bool

    var body: some View {
        HStack(spacing: 8) {
            if !sikisik {
                VStack(spacing: 0) {
                    Text(Gun.gunNo(odeme.tarih)).font(.subheadline.weight(.bold)).monospacedDigit()
                    Text(Gun.kisaAy(odeme.tarih)).font(.caption2).foregroundStyle(.secondary)
                }
                .frame(width: 34)
                .padding(.vertical, 3)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Image(systemName: odeme.nakit ? "banknote" : "creditcard").font(.caption2).foregroundStyle(.secondary)
                    Text(odeme.ad).font((sikisik ? Font.caption : .subheadline).weight(.semibold)).lineLimit(1)
                }
                Text(sikisik ? Gun.goreli(odeme, bugun: gun) : "\(Gun.goreli(odeme, bugun: gun)) · \(odeme.gun)")
                    .font(.caption2).foregroundStyle(odeme.gec ? Color.red : Color.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(odeme.kisaTutar).font((sikisik ? Font.caption : .subheadline).weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
        }
    }
}

// Ödenen kısım yeşil
struct Cubuk: View {
    let oran: Double

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.fill.tertiary)
                Capsule().fill(Color.green).frame(width: max(g.size.width * oran, oran > 0 ? 5 : 0))
            }
        }
        .frame(height: 5)
    }
}

struct EkleDugmesi: View {
    var body: some View {
        Link(destination: Baglanti.harcama) {
            Image(systemName: "plus")
                .font(.caption.weight(.bold))
                .frame(width: 24, height: 24)
                .background(.fill.secondary, in: Circle())
        }
        .accessibilityLabel(Text("Harcama ekle"))
    }
}

struct Uyari: View {
    let simge: String
    let baslik: LocalizedStringKey
    let metin: LocalizedStringKey
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(baslik, systemImage: simge)
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: simge).font(.title3)
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label(baslik, systemImage: simge).font(.caption.weight(.semibold)).lineLimit(1)
                Text(metin).font(.caption).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: simge).font(.title3).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(baslik).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(metin).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

// ── Günler ─────────────────────────────────────────────────────────────────────

enum Gun {
    private static let bicimci: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func anahtar(_ d: Date) -> String { bicimci.string(from: d) }
    static func tarih(_ key: String) -> Date? { bicimci.date(from: key) }

    // "bugün", "yarın", "3 gün sonra", "gecikti"
    static func goreli(_ o: WidgetVerisi.Odeme, bugun: String) -> String {
        guard !o.gec, let d = tarih(o.tarih), let b = tarih(bugun) else { return String(localized: "gecikti") }
        let n = Calendar.current.dateComponents([.day], from: b, to: d).day ?? 0
        switch n {
        case ..<0: return String(localized: "gecikti")
        case 0: return String(localized: "bugün")
        case 1: return String(localized: "yarın")
        default: return String(localized: "\(n) gün sonra")
        }
    }

    static func gunNo(_ key: String) -> String { tarih(key)?.formatted(.dateTime.day()) ?? "" }
    static func kisaAy(_ key: String) -> String { tarih(key)?.formatted(.dateTime.month(.abbreviated)) ?? "" }
}

// ── Önizleme (widget galerisi, henüz veri yokken) ──────────────────────────────

extension WidgetVerisi {
    static var ornek: WidgetVerisi {
        let kod = Locale.current.currency?.identifier ?? "USD"
        let para = { (v: Double, kesir: Bool) in v.formatted(.currency(code: kod).precision(.fractionLength(kesir ? 2 : 0))) }
        let cal = Calendar.current, bugun = Date()
        let gun = { (n: Int) in cal.date(byAdding: .day, value: n, to: bugun) ?? bugun }
        let ay = { (d: Date, toplam: Double, odenen: Double) in
            Ay(ay: String(Gun.anahtar(d).prefix(7)), ad: d.formatted(.dateTime.month(.wide)), toplam: toplam,
               toplamMetin: para(toplam, true), odenen: odenen, kalan: toplam - odenen,
               odenenMetin: para(odenen, false), kalanMetin: para(toplam - odenen, false))
        }
        let odeme = { (n: Int, ad: String, nakit: Bool, tutar: Double) in
            Odeme(tarih: Gun.anahtar(gun(n)), gun: gun(n).formatted(.dateTime.day().month(.wide)), ad: ad, nakit: nakit,
                  tutar: tutar, tutarMetin: para(tutar, true), kisaTutar: para(tutar, false), gec: false)
        }
        return WidgetVerisi(olusturma: bugun, kilitli: false, buAy: ay(bugun, 12480, 7900),
                            gelecekAy: ay(cal.date(byAdding: .month, value: 1, to: bugun) ?? bugun, 9650, 0),
                            odemeler: [odeme(1, "Bonus", false, 2150), odeme(6, "World", false, 1780),
                                       odeme(12, String(localized: "Nakit"), true, 650), odeme(20, "Axess", false, 3200)])
    }
}

import SwiftUI
import WidgetKit

// Widget'ların görünümleri. İki hedefte de derlenir: eklenti (CashFollowWidget/) bunları widget olarak gösterir, uygulama
// ekran görüntüsü galerisinde (Ornek.swift → WidgetGalerisi, -galeri 16…18) aynılarını çizer. Boyut ailesi parametreyle
// gelir (eklentide ortamın widgetFamily'si). Adlar W ile başlar: uygulamada aynı adlı türler var (Gun, OdemeSatiri…).
// Metinler Widget.strings tablosunda (Ortak/<dil>.lproj; anahtar Türkçe metin), iki pakete de kopyalanır.

enum WMetin {
    static func t(_ k: LocalizedStringKey) -> Text { Text(k, tableName: "Widget") }
    static func s(_ k: String.LocalizationValue) -> String { String(localized: k, table: "Widget") }
}

enum WBaglanti {
    static let ozet = URL(string: "cashfollow://ozet")!
    static let harcama = URL(string: "cashfollow://harcama")!
}

// Verinin o gün için durumu: gösterilecek ay ve ödemeler ya da neden gösterilemediği
enum WDurum {
    case hazir(WidgetVerisi.Ay, [WidgetVerisi.Odeme])
    case kilitli
    case ac          // veri yok ya da eski: uygulamayı aç

    init(_ veri: WidgetVerisi?, gun: String) {
        guard let v = veri else { self = .ac; return }
        if v.kilitli { self = .kilitli; return }
        guard let ay = v.ay(gun) else { self = .ac; return }
        self = .hazir(ay, v.siradakiler(gun))
    }
}

// ── Bu ay ödenecek ─────────────────────────────────────────────────────────────

struct WBuAyGorunumu: View {
    let veri: WidgetVerisi?
    let gun: String
    let family: WidgetFamily

    var body: some View {
        switch WDurum(veri, gun: gun) {
        case .hazir(let ay, let odemeler):
            switch family {
            case .accessoryInline: satirIci(ay, odemeler.first)
            case .accessoryCircular: yuvarlak(ay)
            case .accessoryRectangular: dikdortgen(ay, odemeler.first)
            case .systemMedium:
                HStack(alignment: .top, spacing: 14) {
                    WBuAyOzeti(ay: ay, sonraki: nil, gun: gun)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            WMetin.t("Sıradaki").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Spacer()
                            WEkleDugmesi()
                        }
                        if odemeler.isEmpty {
                            WMetin.t("Ödenecek taksit yok").font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(odemeler.prefix(3), id: \.self) { WOdemeSatiri(odeme: $0, gun: gun, sikisik: true) }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            default:
                WBuAyOzeti(ay: ay, sonraki: odemeler.first, gun: gun)
            }
        case .kilitli:
            WUyari(simge: "lock.fill", baslik: "CashFollow kilitli", metin: "Tutarları görmek için uygulamayı aç", family: family)
        case .ac:
            WUyari(simge: "creditcard", baslik: "Bu ay ödenecek", metin: "Ödemelerini görmek için CashFollow'u aç", family: family)
        }
    }

    // "Bonus ₺2.150 · yarın" ya da "kalan ₺4.580"
    private func satirIci(_ ay: WidgetVerisi.Ay, _ s: WidgetVerisi.Odeme?) -> some View {
        Group {
            if let s {
                Text("\(s.ad) \(s.kisaTutar) · \(WGun.goreli(s, bugun: gun))")
            } else if ay.toplam < 0.004 {
                WMetin.t("Bu ay ödemen yok")
            } else {
                WMetin.t("kalan \(ay.kalanMetin)")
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
            WMetin.t("Bu ay ödenecek").font(.caption).widgetAccentable().lineLimit(1)
            Text(ay.toplamMetin).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).privacySensitive()
            Group {
                if let s {
                    Text("\(WGun.goreli(s, bugun: gun)) · \(s.ad) \(s.kisaTutar)")
                } else if ay.toplam > 0.004 && ay.kalan < 0.004 {
                    WMetin.t("Hepsi ödendi")
                } else {
                    WMetin.t("kalan \(ay.kalanMetin)")
                }
            }
            .font(.caption).lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Küçük widget ve ortanın sol yarısı: ay, büyük tutar, ödenen çubuğu, kalan; küçükte altta sıradaki ödeme
struct WBuAyOzeti: View {
    let ay: WidgetVerisi.Ay
    let sonraki: WidgetVerisi.Odeme?
    let gun: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            WMetin.t("Bu ay ödenecek").font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(ay.ad).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 2)
            Text(ay.toplamMetin).font(.title2.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.45)
                .privacySensitive()
            if ay.toplam > 0.004 {
                WCubuk(oran: min(max(ay.odenen / ay.toplam, 0), 1))
                if ay.kalan < 0.004 {
                    Label { WMetin.t("Hepsi ödendi") } icon: { Image(systemName: "checkmark.circle.fill") }
                        .font(.caption2.weight(.semibold)).foregroundStyle(.green).lineLimit(1)
                } else {
                    WMetin.t("kalan \(ay.kalanMetin)").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
                }
            } else {
                WMetin.t("Bu ay ödemen yok").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            if let s = sonraki {
                Spacer(minLength: 2)
                HStack(spacing: 4) {
                    Image(systemName: s.nakit ? "banknote" : "creditcard").font(.caption2)
                    Text("\(WGun.goreli(s, bugun: gun)) · \(s.kisaTutar)").font(.caption2.weight(.semibold))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
                }
                .foregroundStyle(s.gec ? Color.red : Color.primary)
            }
        }
    }
}

// ── Sıradaki ödemeler ──────────────────────────────────────────────────────────

struct WSiradakiGorunumu: View {
    let veri: WidgetVerisi?
    let gun: String
    let family: WidgetFamily

    var body: some View {
        switch WDurum(veri, gun: gun) {
        case .hazir(let ay, let odemeler):
            let buyuk = family == .systemLarge
            VStack(alignment: .leading, spacing: buyuk ? 10 : 6) {
                HStack(alignment: .firstTextBaseline) {
                    WMetin.t("Sıradaki ödemeler").font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    WEkleDugmesi()
                }
                if buyuk {
                    HStack(alignment: .firstTextBaseline) {
                        WMetin.t("Bu ay ödenecek").font(.caption).foregroundStyle(.secondary)
                        Text(ay.ad).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(ay.toplamMetin).font(.subheadline.weight(.bold)).monospacedDigit().privacySensitive()
                    }
                    if ay.toplam > 0.004 { WCubuk(oran: min(max(ay.odenen / ay.toplam, 0), 1)) }
                    Divider()
                }
                if odemeler.isEmpty {
                    Spacer()
                    WMetin.t("Ödenecek taksit yok").font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                ForEach(odemeler.prefix(buyuk ? 7 : 3), id: \.self) { WOdemeSatiri(odeme: $0, gun: gun, sikisik: !buyuk) }
                Spacer(minLength: 0)
            }
        case .kilitli:
            WUyari(simge: "lock.fill", baslik: "CashFollow kilitli", metin: "Tutarları görmek için uygulamayı aç", family: family)
        case .ac:
            WUyari(simge: "calendar", baslik: "Sıradaki ödemeler", metin: "Ödemelerini görmek için CashFollow'u aç", family: family)
        }
    }
}

// ── Parçalar ───────────────────────────────────────────────────────────────────

// Tarih rozeti (gün ve ay; sıkışıkta yok), kart / nakit, ne zaman, tutar
struct WOdemeSatiri: View {
    let odeme: WidgetVerisi.Odeme
    let gun: String
    let sikisik: Bool

    var body: some View {
        HStack(spacing: 8) {
            if !sikisik {
                VStack(spacing: 0) {
                    Text(WGun.gunNo(odeme.tarih)).font(.subheadline.weight(.bold)).monospacedDigit()
                    Text(WGun.kisaAy(odeme.tarih)).font(.caption2).foregroundStyle(.secondary)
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
                Text(sikisik ? WGun.goreli(odeme, bugun: gun) : "\(WGun.goreli(odeme, bugun: gun)) · \(odeme.gun)")
                    .font(.caption2).foregroundStyle(odeme.gec ? Color.red : Color.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(odeme.kisaTutar).font((sikisik ? Font.caption : .subheadline).weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
        }
    }
}

// Ödenen kısım yeşil
struct WCubuk: View {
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

struct WEkleDugmesi: View {
    var body: some View {
        Link(destination: WBaglanti.harcama) {
            Image(systemName: "plus")
                .font(.caption.weight(.bold))
                .frame(width: 24, height: 24)
                .background(.fill.secondary, in: Circle())
        }
        .accessibilityLabel(WMetin.t("Harcama ekle"))
    }
}

struct WUyari: View {
    let simge: String
    let baslik: LocalizedStringKey
    let metin: LocalizedStringKey
    let family: WidgetFamily

    var body: some View {
        switch family {
        case .accessoryInline:
            Label { WMetin.t(baslik) } icon: { Image(systemName: simge) }
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: simge).font(.title3)
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label { WMetin.t(baslik) } icon: { Image(systemName: simge) }.font(.caption.weight(.semibold)).lineLimit(1)
                WMetin.t(metin).font(.caption).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: simge).font(.title3).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                WMetin.t(baslik).font(.subheadline.weight(.semibold)).lineLimit(2)
                WMetin.t(metin).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

// ── Günler ─────────────────────────────────────────────────────────────────────

enum WGun {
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
        guard !o.gec, let d = tarih(o.tarih), let b = tarih(bugun) else { return WMetin.s("gecikti") }
        let n = Calendar.current.dateComponents([.day], from: b, to: d).day ?? 0
        switch n {
        case ..<0: return WMetin.s("gecikti")
        case 0: return WMetin.s("bugün")
        case 1: return WMetin.s("yarın")
        default: return WMetin.s("\(n) gün sonra")
        }
    }

    static func gunNo(_ key: String) -> String { tarih(key)?.formatted(.dateTime.day()) ?? "" }
    static func kisaAy(_ key: String) -> String { tarih(key)?.formatted(.dateTime.month(.abbreviated)) ?? "" }
}

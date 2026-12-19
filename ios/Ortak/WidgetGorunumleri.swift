import SwiftUI
import WidgetKit

// Widget'ların görünümleri. İki hedefte de derlenir: eklenti (CashFollowWidget/) bunları widget olarak gösterir, uygulama
// ekran görüntüsü galerisinde (Ornek.swift → WidgetGalerisi, -galeri 30…32) aynılarını çizer. Boyut ailesi parametreyle
// gelir (eklentide ortamın widgetFamily'si). Adlar W ile başlar: uygulamada aynı adlı türler var (Gun, OdemeSatiri…).
// Metinler Widget.strings tablosunda (Ortak/<dil>.lproj; anahtar Türkçe metin), iki pakete de kopyalanır.
// Tutarlar kuruşsuz (widget'ta bir bakışta okunsun), biçim uygulamanınki (WidgetVerisi.yerel, para).

enum WMetin {
    static func t(_ k: LocalizedStringKey) -> Text { Text(k, tableName: "Widget") }
    static func s(_ k: String.LocalizationValue) -> String { String(localized: k, table: "Widget") }
}

enum WBaglanti {
    static let ozet = URL(string: "cashfollow://ozet")!
    static let harcama = URL(string: "cashfollow://harcama")!
}

// Tutar, yüzde ve tarih biçimi: uygulamanın para birimi ve yereli, miladi takvim, cihazın saat dilimi
struct WBicim {
    let para: String
    let yerel: Locale

    init(_ v: WidgetVerisi) {
        para = v.para
        yerel = Locale(identifier: v.yerel)
    }

    func tutar(_ x: Double) -> String {
        x.formatted(.currency(code: para).locale(yerel).precision(.fractionLength(0)))
    }

    func yuzde(_ oran: Double) -> String {
        oran.formatted(.percent.locale(yerel).precision(.fractionLength(0)))
    }

    // sabit: şablon dile göre düzenlenmez, olduğu gibi kullanılır (rakamlar yine dilin rakamları)
    private func bicimle(_ tarih: String, _ sablon: String, sabit: Bool = false) -> String {
        guard let d = WGun.tarih(tarih) else { return "" }
        let f = DateFormatter()
        f.calendar = WGun.takvim
        f.timeZone = WGun.takvim.timeZone
        f.locale = yerel
        if sabit { f.dateFormat = sablon } else { f.setLocalizedDateFormatFromTemplate(sablon) }
        return f.string(from: d)
    }

    func ayAdi(_ ay: String) -> String { bicimle(String(ay.prefix(7)) + "-01", "LLLL") }   // "Aralık"
    // Yalnızca sayı: şablonla Japoncada "22日" olur, ödeme satırının gün kutusuna sığmaz ("…"); ay altında yazılı
    func gunNo(_ tarih: String) -> String { bicimle(tarih, "d", sabit: true) }
    func kisaAy(_ tarih: String) -> String { bicimle(tarih, "LLL") }                         // "Ara"
    func kisaTarih(_ tarih: String) -> String { bicimle(tarih, "dMMM") }                     // "20 Ara"
    func uzunTarih(_ tarih: String) -> String { bicimle(tarih, "dMMMM") }                    // "20 Aralık"
}

// Verinin o gün için durumu: gösterilecek ay ve ödemeler ya da neden gösterilemediği
enum WDurum {
    case hazir(WidgetVerisi.Gunluk, [WidgetVerisi.Odeme], WidgetVerisi)
    case kilitli
    case ac          // veri yok ya da eski: uygulamayı aç

    init(_ veri: WidgetVerisi?, gun: String) {
        guard let v = veri else { self = .ac; return }
        if v.kilitli { self = .kilitli; return }
        guard let ay = v.ay(gun) else { self = .ac; return }
        self = .hazir(ay, v.siradakiler(gun), v)
    }
}

extension WidgetVerisi.Gunluk {
    var bos: Bool { toplam < 0.004 }
    var bitti: Bool { !bos && kalan < 0.004 }
    var oran: Double { bos ? 1 : min(max(odenen / toplam, 0), 1) }
    var baslamis: Bool { odenen > 0.004 }
}

// ── Bu ay ödenecek ─────────────────────────────────────────────────────────────

struct WBuAyGorunumu: View {
    let veri: WidgetVerisi?
    let gun: String
    let family: WidgetFamily

    var body: some View {
        switch WDurum(veri, gun: gun) {
        case .hazir(let ay, let odemeler, let v):
            let b = WBicim(v)
            switch family {
            case .accessoryInline: satirIci(ay, odemeler.first, b)
            case .accessoryCircular: yuvarlak(ay, odemeler.first, b)
            case .accessoryRectangular: dikdortgen(ay, odemeler.first, b)
            case .systemMedium: WBuAyOrta(ay: ay, odemeler: odemeler, veri: v, gun: gun)
            default: WBuAyKucuk(ay: ay, sonraki: odemeler.first, gun: gun, b: b)
            }
        case .kilitli:
            WUyari(simge: "lock.fill", baslik: "CashFollow kilitli", metin: "Tutarları görmek için uygulamayı aç", family: family)
        case .ac:
            WUyari(simge: "creditcard", baslik: "Bu ay ödenecek", metin: "Ödemelerini görmek için CashFollow'u aç", family: family)
        }
    }

    // "Bonus ₺2.150 · yarın" ya da "kalan ₺4.580"
    private func satirIci(_ ay: WidgetVerisi.Gunluk, _ s: WidgetVerisi.Odeme?, _ b: WBicim) -> some View {
        Group {
            if let s {
                Text("\(s.ad) \(b.tutar(s.tutar)) · \(WGun.goreli(s, bugun: gun))")
            } else if ay.bos {
                WMetin.t("Bu ay ödemen yok")
            } else if ay.bitti {
                WMetin.t("Hepsi ödendi")
            } else {
                WMetin.t("kalan \(b.tutar(ay.kalan))")
            }
        }
        .privacySensitive()
    }

    // Ödeme başladıysa ödenen oranı halkada; başlamadıysa sıradaki ödemenin günü
    @ViewBuilder
    private func yuvarlak(_ ay: WidgetVerisi.Gunluk, _ s: WidgetVerisi.Odeme?, _ b: WBicim) -> some View {
        if let s, !ay.baslamis || s.gec {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: -2) {
                    if s.gec { Image(systemName: "exclamationmark.triangle.fill").font(.caption2) }
                    Text(b.gunNo(s.tarih)).font(.title2.weight(.bold)).monospacedDigit().widgetAccentable()
                    Text(b.kisaAy(s.tarih)).font(.caption2.weight(.semibold)).textCase(.uppercase)
                }
            }
        } else if ay.bos {
            ZStack {   // bu ay ödeme yok: "%100" değil
                AccessoryWidgetBackground()
                Image(systemName: "checkmark").font(.title2.weight(.semibold)).widgetAccentable()
            }
        } else {
            Gauge(value: ay.oran) {
                Image(systemName: "creditcard")
            } currentValueLabel: {
                Text(b.yuzde(ay.oran))
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
            .privacySensitive()
        }
    }

    private func dikdortgen(_ ay: WidgetVerisi.Gunluk, _ s: WidgetVerisi.Odeme?, _ b: WBicim) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            WMetin.t("Bu ay ödenecek").font(.caption).widgetAccentable().lineLimit(1)
            Text(b.tutar(ay.toplam)).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .privacySensitive()
            Group {
                if let s {
                    Text("\(WGun.goreli(s, bugun: gun)) · \(s.ad) \(b.tutar(s.tutar))")
                } else if ay.bitti {
                    WMetin.t("Hepsi ödendi")
                } else if ay.bos {
                    WMetin.t("Bu ay ödemen yok")
                } else {
                    WMetin.t("kalan \(b.tutar(ay.kalan))")
                }
            }
            .font(.caption).lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Küçük: başlık ve ay, büyük tutar, ödeme başladıysa çubuk ve kalan, altta sıradaki ödeme (ad, ne zaman, tutar)
struct WBuAyKucuk: View {
    let ay: WidgetVerisi.Gunluk
    let sonraki: WidgetVerisi.Odeme?
    let gun: String
    let b: WBicim

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            WMetin.t("Bu ay ödenecek").font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                .minimumScaleFactor(0.8).widgetAccentable()
            Text(b.ayAdi(ay.ay)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 2)
            Text(b.tutar(ay.toplam)).font(.title2.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.45)
                .widgetAccentable().privacySensitive()
            WAyDurumu(ay: ay, b: b, cubuk: true)
            Spacer(minLength: 2)
            if let s = sonraki {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Image(systemName: s.nakit ? "banknote" : "creditcard").font(.caption2).foregroundStyle(.secondary)
                        Text(s.ad).font(.caption2.weight(.semibold)).lineLimit(1)
                    }
                    Text("\(WGun.goreli(s, bugun: gun)) · \(b.tutar(s.tutar))").font(.caption2).monospacedDigit()
                        .foregroundStyle(s.gec ? Color.red : Color.secondary).lineLimit(1).minimumScaleFactor(0.7)
                        .privacySensitive()
                }
            } else if !ay.bos && !ay.bitti {
                WMetin.t("Ödemelerini görmek için CashFollow'u aç").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// Orta: başlık, tutar ve kalan, ayın ödeme günleri şeridi (bugün çizgisi), sıradaki ödeme, gelecek ayla karşılaştırma
struct WBuAyOrta: View {
    let ay: WidgetVerisi.Gunluk
    let odemeler: [WidgetVerisi.Odeme]
    let veri: WidgetVerisi
    let gun: String

    var body: some View {
        let b = WBicim(veri)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                WMetin.t("Bu ay ödenecek").font(.caption.weight(.semibold)).foregroundStyle(.secondary).widgetAccentable()
                Text(b.ayAdi(ay.ay)).font(.caption).foregroundStyle(.tertiary)
                Spacer(minLength: 4)
                WEkleDugmesi()
            }
            .lineLimit(1)
            HStack(alignment: .firstTextBaseline) {
                Text(b.tutar(ay.toplam)).font(.title.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                    .widgetAccentable().privacySensitive()
                Spacer(minLength: 6)
                WAyDurumu(ay: ay, b: b, cubuk: false)
            }
            Spacer(minLength: 4)
            if !ay.bos {
                WAyCizelgesi(ay: ay.ay, gun: gun, odemeler: veri.odemeler.filter { $0.tarih.hasPrefix(ay.ay) })
                Spacer(minLength: 4)
            }
            sonraki(b)
            if let gAy = ay.gelecekAy, let gToplam = ay.gelecekToplam, !(ay.bos && gToplam < 0.004) {
                Spacer(minLength: 3)
                gelecek(gAy, gToplam, b)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func sonraki(_ b: WBicim) -> some View {
        if let s = odemeler.first {
            HStack(spacing: 4) {
                Image(systemName: s.nakit ? "banknote" : "creditcard").foregroundStyle(.secondary)
                Text(s.ad).fontWeight(.semibold).lineLimit(1)
                Text("· \(WGun.goreli(s, bugun: gun))").foregroundStyle(s.gec ? Color.red : Color.secondary).lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                Text(b.tutar(s.tutar)).fontWeight(.semibold).monospacedDigit().privacySensitive().layoutPriority(1)
            }
            .font(.caption)
        } else if !ay.bos && !ay.bitti {
            WMetin.t("Ödemelerini görmek için CashFollow'u aç").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        } else {
            WMetin.t("Ödenecek taksit yok").font(.caption).foregroundStyle(.secondary)
        }
    }

    // "Gelecek ay (Ocak) ₺18.400 · ↘ ₺6.000 hafifliyor"
    private func gelecek(_ gAy: String, _ gToplam: Double, _ b: WBicim) -> some View {
        let fark = gToplam - ay.toplam
        return HStack(spacing: 4) {
            WMetin.t("Gelecek ay (\(b.ayAdi(gAy)))").foregroundStyle(.secondary).lineLimit(1)
            Text(b.tutar(gToplam)).fontWeight(.semibold).monospacedDigit().privacySensitive()
            Spacer(minLength: 4)
            if abs(fark) >= 0.5 {
                Label {
                    fark < 0 ? WMetin.t("\(b.tutar(-fark)) hafifliyor") : WMetin.t("\(b.tutar(fark)) artıyor")
                } icon: {
                    Image(systemName: fark < 0 ? "arrow.down.right" : "arrow.up.right")
                }
                .labelStyle(.titleAndIcon)
                .foregroundStyle(fark < 0 ? Color.green : Color.orange)
                .lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
            }
        }
        .font(.caption2)
    }
}

// Ayın durumu: "Hepsi ödendi", "Bu ay ödemen yok" ya da (ödeme başladıysa) "kalan ₺X"; küçükte üstünde çubuk
struct WAyDurumu: View {
    let ay: WidgetVerisi.Gunluk
    let b: WBicim
    let cubuk: Bool

    var body: some View {
        if ay.bos {
            WMetin.t("Bu ay ödemen yok").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
        } else if ay.bitti && ay.gecikmis {
            Label { WMetin.t("gecikti") } icon: { Image(systemName: "exclamationmark.circle.fill") }
                .font(.caption2.weight(.semibold)).foregroundStyle(.red).lineLimit(1)
        } else if ay.bitti {
            Label { WMetin.t("Hepsi ödendi") } icon: { Image(systemName: "checkmark.circle.fill") }
                .font(.caption2.weight(.semibold)).foregroundStyle(.green).lineLimit(1)
        } else if ay.baslamis {
            VStack(alignment: cubuk ? .leading : .trailing, spacing: 3) {
                if cubuk { WCubuk(oran: ay.oran) }
                WMetin.t("kalan \(b.tutar(ay.kalan))").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
            }
        }
    }
}

// Ayın ödeme günleri: soldan sağa ayın günleri, her ödeme bir nokta, bugün dikey çizgi. Günü geçen otomatik ödeme yeşil
// (uygulamanın son yazdığı günden beri geçenler; öncekiler veride yok), elle ödenen kartınki kırmızı (gecikti)
struct WAyCizelgesi: View {
    let ay: String
    let gun: String
    let odemeler: [WidgetVerisi.Odeme]

    var body: some View {
        let gunSayisi = WGun.gunSayisi(ay)
        let bugunNo = gun.hasPrefix(ay) ? (Int(gun.suffix(2)) ?? 1) : 1
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let x = { (d: Int) -> CGFloat in 4 + CGFloat(d - 1) / CGFloat(max(gunSayisi - 1, 1)) * (w - 8) }
            ZStack(alignment: .topLeading) {
                Capsule().fill(.fill.secondary).frame(width: w, height: 3).position(x: w / 2, y: h / 2)
                Capsule().fill(Color.green).frame(width: x(bugunNo), height: 3).position(x: x(bugunNo) / 2, y: h / 2)
                    .widgetAccentable()
                ForEach(Array(odemeler.enumerated()), id: \.offset) { _, o in
                    Circle()
                        .fill(o.gec || (o.elle && o.tarih < gun) ? Color.red : (o.tarih < gun ? Color.green : Color.primary))
                        .frame(width: 7, height: 7)
                        .position(x: x(Int(o.tarih.suffix(2)) ?? 1), y: h / 2)
                }
                Capsule().fill(Color.primary).frame(width: 2, height: h).position(x: x(bugunNo), y: h / 2)
            }
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}

// ── Sıradaki ödemeler ──────────────────────────────────────────────────────────

struct WSiradakiGorunumu: View {
    let veri: WidgetVerisi?
    let gun: String
    let family: WidgetFamily

    var body: some View {
        switch WDurum(veri, gun: gun) {
        case .hazir(let ay, let odemeler, let v):
            let b = WBicim(v)
            let buyuk = family == .systemLarge
            if family == .systemSmall {
                WSiradakiKucuk(ay: ay, odemeler: odemeler, gun: gun, b: b)
            } else if family == .accessoryRectangular {
                WSiradakiKilit(ay: ay, odemeler: odemeler, gun: gun, b: b)
            } else {
            VStack(alignment: .leading, spacing: buyuk ? 8 : 5) {
                HStack(alignment: .center) {
                    WMetin.t("Sıradaki ödemeler").font(.subheadline.weight(.semibold)).lineLimit(1).widgetAccentable()
                    Spacer()
                    WEkleDugmesi()
                }
                if buyuk {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        WMetin.t("Bu ay ödenecek").foregroundStyle(.secondary)
                        Text(b.ayAdi(ay.ay)).foregroundStyle(.tertiary)
                        Spacer()
                        Text(b.tutar(ay.toplam)).font(.subheadline.weight(.bold)).monospacedDigit().privacySensitive()
                    }
                    .font(.caption).lineLimit(1)
                    if ay.bitti {
                        WAyDurumu(ay: ay, b: b, cubuk: false).frame(maxWidth: .infinity, alignment: .trailing)
                    } else if ay.baslamis {
                        WCubuk(oran: ay.oran)
                        WMetin.t("kalan \(b.tutar(ay.kalan))").font(.caption2).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing).privacySensitive()
                    }
                }
                if odemeler.isEmpty {
                    Spacer()
                    Group {
                        if !ay.bos && !ay.bitti {
                            WMetin.t("Ödemelerini görmek için CashFollow'u aç")
                        } else {
                            WMetin.t("Ödenecek taksit yok")
                        }
                    }
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                } else if buyuk {
                    WAyliListe(odemeler: WAyliListe.sigan(odemeler, yer: ay.baslamis && !ay.bitti ? 5 : 6), gun: gun, b: b)
                } else {
                    ForEach(Array(odemeler.prefix(3).enumerated()), id: \.offset) { _, o in
                        WOdemeSatiri(odeme: o, gun: gun, b: b, sikisik: true)
                    }
                }
                Spacer(minLength: 0)
            }
            }
        case .kilitli:
            WUyari(simge: "lock.fill", baslik: "CashFollow kilitli", metin: "Tutarları görmek için uygulamayı aç", family: family)
        case .ac:
            WUyari(simge: "calendar", baslik: "Sıradaki ödemeler", metin: "Ödemelerini görmek için CashFollow'u aç", family: family)
        }
    }
}

// Küçük (kare): yalnızca tarih ve tutar. İlki büyük (tutar, gün ve ne zaman), altında sonraki ikisi tek satır
struct WSiradakiKucuk: View {
    let ay: WidgetVerisi.Gunluk
    let odemeler: [WidgetVerisi.Odeme]
    let gun: String
    let b: WBicim

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            WMetin.t("Sıradaki").font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1).widgetAccentable()
            if let s = odemeler.first {
                Spacer(minLength: 2)
                Text(b.tutar(s.tutar)).font(.title2.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.45)
                    .widgetAccentable().privacySensitive()
                Text("\(b.uzunTarih(s.tarih)) · \(WGun.goreli(s, bugun: gun))").font(.caption2.weight(.semibold))
                    .foregroundStyle(s.gec ? Color.red : Color.secondary).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                VStack(spacing: 4) {
                    ForEach(Array(odemeler.dropFirst().prefix(2).enumerated()), id: \.offset) { _, o in
                        HStack(spacing: 4) {
                            Text(b.kisaTarih(o.tarih)).foregroundStyle(o.gec ? Color.red : Color.secondary)
                            Spacer(minLength: 4)
                            Text(b.tutar(o.tutar)).fontWeight(.semibold).monospacedDigit().privacySensitive()
                        }
                        .font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
            } else {
                Spacer(minLength: 2)
                Group {
                    if !ay.bos && !ay.bitti {
                        WMetin.t("Ödemelerini görmek için CashFollow'u aç")
                    } else {
                        WMetin.t("Ödenecek taksit yok")
                    }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// Kilit ekranı (dikdörtgen): başlık ve sıradaki iki ödemenin tarihi ve tutarı
struct WSiradakiKilit: View {
    let ay: WidgetVerisi.Gunluk
    let odemeler: [WidgetVerisi.Odeme]
    let gun: String
    let b: WBicim

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            WMetin.t("Sıradaki ödemeler").font(.caption).widgetAccentable().lineLimit(1)
            if odemeler.isEmpty {
                WMetin.t("Ödenecek taksit yok").font(.caption).lineLimit(2)
            }
            ForEach(Array(odemeler.prefix(2).enumerated()), id: \.offset) { i, o in
                HStack(spacing: 4) {
                    Text(i == 0 ? WGun.goreli(o, bugun: gun) : b.kisaTarih(o.tarih))
                    Spacer(minLength: 4)
                    Text(b.tutar(o.tutar)).monospacedDigit().privacySensitive()
                }
                .font(i == 0 ? Font.headline : .caption).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Büyük widget'ın listesi: aylara ayrılmış (ay adı başlığı), gecikmişler en üstte
struct WAyliListe: View {
    let odemeler: [WidgetVerisi.Odeme]
    let gun: String
    let b: WBicim

    // Kutuya sığanlar: her satır bir, ikinci ve sonraki ay başlıkları yarım satır yer kaplar
    static func sigan(_ odemeler: [WidgetVerisi.Odeme], yer: Double) -> [WidgetVerisi.Odeme] {
        var secilen: [WidgetVerisi.Odeme] = []
        var dolu = 0.0
        for o in odemeler {
            let baslik = secilen.last.map { $0.tarih.prefix(7) != o.tarih.prefix(7) } ?? false
            dolu += 1 + (baslik ? 0.5 : 0)
            if dolu > yer { break }
            secilen.append(o)
        }
        return secilen
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(odemeler.enumerated()), id: \.offset) { i, o in
                if i == 0 || o.tarih.prefix(7) != odemeler[i - 1].tarih.prefix(7) {
                    HStack(spacing: 6) {
                        Text(b.ayAdi(o.tarih)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        VStack { Divider() }
                    }
                    .padding(.top, i == 0 ? 0 : 2)
                }
                WOdemeSatiri(odeme: o, gun: gun, b: b, sikisik: false)
            }
        }
    }
}

// ── Parçalar ───────────────────────────────────────────────────────────────────

// Tarih rozeti (gün ve kısa ay), kart / nakit ve (yakınsa ya da gecikmişse) ne zaman, tutar
struct WOdemeSatiri: View {
    let odeme: WidgetVerisi.Odeme
    let gun: String
    let b: WBicim
    let sikisik: Bool

    var body: some View {
        let yakin = odeme.gec || WGun.kacGun(odeme.tarih, bugun: gun) <= 7
        HStack(spacing: 8) {
            VStack(spacing: -1) {
                Text(b.gunNo(odeme.tarih)).font((sikisik ? Font.caption : .subheadline).weight(.bold)).monospacedDigit()
                Text(b.kisaAy(odeme.tarih)).font(.system(size: sikisik ? 8 : 9, weight: .semibold)).textCase(.uppercase)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(width: sikisik ? 30 : 34, height: sikisik ? 28 : 34)
            .background(odeme.gec ? Color.red.opacity(0.18) : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Image(systemName: odeme.nakit ? "banknote" : "creditcard").font(.caption2).foregroundStyle(.secondary)
                    Text(odeme.ad).font((sikisik ? Font.caption : .subheadline).weight(.semibold)).lineLimit(1)
                }
                if yakin {
                    Text(WGun.goreli(odeme, bugun: gun)).font(.caption2)
                        .foregroundStyle(odeme.gec ? Color.red : Color.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Text(b.tutar(odeme.tutar)).font((sikisik ? Font.caption : .subheadline).weight(.semibold)).monospacedDigit()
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
                Capsule().fill(.fill.secondary)
                Capsule().fill(Color.green).frame(width: max(g.size.width * oran, oran > 0 ? 5 : 0)).widgetAccentable()
            }
        }
        .frame(height: 5)
    }
}

struct WEkleDugmesi: View {
    @Environment(\.widgetRenderingMode) private var mod

    var body: some View {
        Link(destination: WBaglanti.harcama) {
            Group {
                if mod == .fullColor {
                    Image(systemName: "plus")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.green, in: Circle())
                } else {
                    // Renklendirilmiş / saydam ana ekranda renkler düşer: beyaz artı ile yeşil daire aynı renge boyanıp
                    // artı kayboluyordu. Dolu daire simgesinde artı oyuk olduğundan her modda okunur.
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 28))
                        .frame(width: 28, height: 28)
                }
            }
            .widgetAccentable()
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

// "2026-12-20" anahtarları: miladi takvim, cihazın o anki saat dilimi (her çağrıda; önbellekte eski dilim kalmasın)
enum WGun {
    static var takvim: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    static func anahtar(_ d: Date) -> String {
        let p = takvim.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    static func tarih(_ key: String) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return takvim.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    static func gunSayisi(_ ay: String) -> Int {
        guard let d = tarih(String(ay.prefix(7)) + "-01") else { return 30 }
        return takvim.range(of: .day, in: .month, for: d)?.count ?? 30
    }

    static func kacGun(_ key: String, bugun: String) -> Int {
        guard let d = tarih(key), let b = tarih(bugun) else { return 0 }
        return takvim.dateComponents([.day], from: b, to: d).day ?? 0
    }

    // "bugün", "yarın", "3 gün sonra", "gecikti"
    static func goreli(_ o: WidgetVerisi.Odeme, bugun: String) -> String {
        if o.gec { return WMetin.s("gecikti") }
        let n = kacGun(o.tarih, bugun: bugun)
        switch n {
        case ..<0: return WMetin.s("gecikti")
        case 0: return WMetin.s("bugün")
        case 1: return WMetin.s("yarın")
        default: return WMetin.s("\(n) gün sonra")
        }
    }
}

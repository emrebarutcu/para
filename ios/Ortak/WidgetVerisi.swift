import Foundation
import Security

// Ana ekran ve kilit ekranı widget'larının verisi. Widget hesap yapmaz: uygulama veri her değiştiğinde bu ayın ve gelecek
// ayın toplamını, yazdığı gün itibarıyla kalanı (icgoru.js progress) ve önümüzdeki üç ayın ödemelerini (get_overview
// upcomingPayments; elle ödenen kartın ekstresi manual) buraya yazar
// (Uygulama/WidgetGuncelle.swift), widget okur ve gösterir. Bu dosya iki hedefte de derlenir (uygulama ve CashFollowWidget).
//
// Uygulama açılmadan günler geçerse widget Özet'in kuralını kendisi yürütür: otomatik ödenen kartta ve nakitte günü geçen
// ödeme ödenmiş sayılır (kalan o kadar azalır, listeden düşer); elle ödenen kartın ekstresi günü geçince gecikmiş görünür
// ve kalandan düşmez. Ay dönünce gelecek ay gösterilir; ondan sonrası için uygulama açılmalı.
//
// Neden Anahtar Zinciri: uygulama ile eklenti ancak ortak bir yerden veri paylaşabilir. App Group, App ID'de elle
// kaydedilen bir grup ister (TestFlight imzası elle, App Store Connect API'siyle: ios/scripts/asc_imza.py); paylaşılan
// Anahtar Zinciri grubu ise takım önekiyle (TEAMID.app.cashfollow.ortak) her profilde zaten izinlidir
// (keychain-access-groups: TEAMID.*). Grup adı Info.plist'te (CFOrtakAnahtarGrubu = $(DEVELOPMENT_TEAM).app.cashfollow.ortak);
// takım kimliği verilmeden yapılan derlemede (simülatör, CI) boş kalır, widget "CashFollow'u aç" der.
struct WidgetVerisi: Codable, Equatable {
    // Bir ayın ödemesi: toplam ve yazıldığı gün (bugun) itibarıyla kalan
    struct Ay: Codable, Equatable {
        var ay: String            // "2026-12"
        var toplam: Double
        var kalan: Double
    }

    // Ödeme günü: kart ya da nakit (get_overview upcomingPayments)
    struct Odeme: Codable, Equatable, Hashable {
        var tarih: String         // "2026-12-20"
        var ad: String            // kartın adı ya da "Nakit" (uygulamanın dilinde)
        var nakit: Bool
        var tutar: Double
        var gec: Bool             // gecikmiş ekstre (elle ödenen kart)
        var elle: Bool            // elle ödenen kart: günü geçince ödenmiş sayılmaz
    }

    // Verilen günün ayı: toplam, ödenen, kalan; gelecekToplam bu ayken bir sonraki ayın toplamı (karşılaştırma için)
    struct Gunluk: Equatable {
        let ay: String
        let toplam: Double
        let odenen: Double
        let kalan: Double
        let gelecekAy: String?
        let gelecekToplam: Double?
        let gecikmis: Bool        // gecikmiş ekstre var (bu aydan ya da önceki aylardan)
    }

    static let surumNo = 2
    var surum = WidgetVerisi.surumNo
    var olusturma: Date
    var bugun: String             // yazıldığı gün (get_overview today)
    var kilitli: Bool             // uygulama kilidi (Face ID) açık: tutar gösterilmez
    var para: String              // ana para birimi ("TRY")
    var yerel: String             // tutar ve tarih biçimi (Bicim.locale)
    var buAy: Ay
    var gelecekAy: Ay
    var odemeler: [Odeme]         // gecikmişler önce, sonra tarihe göre; üç ay

    // ── Widget'ın günü ─────────────────────────────────────────────────────────

    // Verilen günde gösterilecek ay; veri o aydan ya da bir sonrakinden değilse nil (eski: "CashFollow'u aç")
    func ay(_ gun: String) -> Gunluk? {
        let ym = String(gun.prefix(7))
        let a: Ay
        if ym == buAy.ay { a = buAy } else if ym == gelecekAy.ay { a = gelecekAy } else { return nil }
        // Yazıldığından bu yana günü geçen, kendiliğinden ödenmiş sayılan ödemeler
        let gecen = odemeler.filter { !$0.elle && !$0.gec && $0.tarih.hasPrefix(ym) && $0.tarih >= bugun && $0.tarih < gun }
            .reduce(0) { $0 + $1.tutar }
        let kalan = max(0, min(a.toplam, a.kalan - gecen))
        let buAyda = ym == buAy.ay
        return Gunluk(ay: ym, toplam: a.toplam, odenen: max(0, a.toplam - kalan), kalan: kalan,
                      gelecekAy: buAyda ? gelecekAy.ay : nil, gelecekToplam: buAyda ? gelecekAy.toplam : nil,
                      gecikmis: odemeler.contains { $0.gec || ($0.elle && $0.tarih < gun) })
    }

    // O günden sonraki ödemeler; elle ödenen kartın günü geçen ekstresi gecikmiş olarak kalır
    func siradakiler(_ gun: String) -> [Odeme] {
        odemeler.compactMap { o in
            if o.gec || o.tarih >= gun { return o }
            if o.elle { var g = o; g.gec = true; return g }
            return nil
        }
        .sorted { ($0.gec ? 0 : 1, $0.tarih) < ($1.gec ? 0 : 1, $1.tarih) }
    }

    // ── Okuma / yazma ──────────────────────────────────────────────────────────

    enum Okuma {
        case veri(WidgetVerisi)
        case yok        // hiç yazılmamış, eski biçim ya da takımsız derleme
        case hata       // Anahtar Zinciri okunamadı (ör. yeniden başlatıldıktan sonra ilk kilit açılmadan): az sonra yeniden dene
    }

    private static let servis = "app.cashfollow.widget"
    private static let hesap = "veri"

    static var grup: String? {
        guard let g = Bundle.main.object(forInfoDictionaryKey: "CFOrtakAnahtarGrubu") as? String,
              !g.hasPrefix("."), !g.hasPrefix("$") else { return nil }
        return g
    }

    private static var sorgu: [String: Any]? {
        guard let grup else { return nil }
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: servis,
                kSecAttrAccount as String: hesap, kSecAttrAccessGroup as String: grup]
    }

    static func oku() -> Okuma {
        guard var q = sorgu else { return .yok }
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        let durum = SecItemCopyMatching(q as CFDictionary, &out)
        if durum == errSecItemNotFound { return .yok }
        guard durum == errSecSuccess, let data = out as? Data else { return .hata }
        guard let v = try? JSONDecoder().decode(WidgetVerisi.self, from: data), v.surum == surumNo else { return .yok }
        return .veri(v)
    }

    // Yazıldıysa true (grup yoksa ya da Anahtar Zinciri reddettiyse false)
    @discardableResult
    func yaz() -> Bool {
        guard let q = Self.sorgu, let data = try? JSONEncoder().encode(self) else { return false }
        let attrs: [String: Any] = [kSecValueData as String: data,
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var durum = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if durum == errSecItemNotFound { durum = SecItemAdd(q.merging(attrs) { $1 } as CFDictionary, nil) }
        return durum == errSecSuccess
    }

    // Çıkış yapınca ve hesap silinince (Model): hesabın tutarları cihazda kalmasın
    static func sil() {
        guard let q = sorgu else { return }
        SecItemDelete(q as CFDictionary)
    }
}

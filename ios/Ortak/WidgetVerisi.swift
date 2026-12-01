import Foundation
import Security

// Ana ekran ve kilit ekranı widget'larının verisi. Widget hesap yapmaz: uygulama veri her değiştiğinde Özet'teki
// "Bu ay ödenecek" ve "Sıradaki ödemeler"in o anki hâlini (tutarlar uygulamanın para biriminde, biçimlenmiş) buraya yazar
// (Uygulama/WidgetGuncelle.swift), widget okur ve gösterir. Günler geçtikçe geçmiş ödemeleri widget kendisi ayıklar;
// ay dönünce gelecek ayın toplamını gösterir. Bu dosya iki hedefte de derlenir (uygulama ve CashFollowWidget).
//
// Neden Anahtar Zinciri: uygulama ile eklenti ancak ortak bir yerden veri paylaşabilir. App Group, App ID'de elle
// kaydedilen bir grup ister (App Store Connect API'si oluşturamaz; TestFlight imzası elle: ios/scripts/asc_imza.py);
// paylaşılan Anahtar Zinciri grubu ise takım önekiyle (TEAMID.app.cashfollow.ortak) her profilde zaten izinlidir
// (keychain-access-groups: TEAMID.*). Grup adı Info.plist'te (CFOrtakAnahtarGrubu = $(DEVELOPMENT_TEAM).app.cashfollow.ortak);
// takım kimliği verilmeden yapılan derlemede (simülatör, CI) boş kalır, widget "CashFollow'u aç" der.
struct WidgetVerisi: Codable, Equatable {
    // Bir ayın ödemesi: toplam ve ilerleme (ödenen / kalan; icgoru.js progress)
    struct Ay: Codable, Equatable {
        var ay: String            // "2026-12"
        var ad: String            // "Aralık"
        var toplam: Double
        var toplamMetin: String   // "₺49.955,00"
        var odenen: Double
        var kalan: Double
        var odenenMetin: String   // "₺33.175" (kuruşsuz)
        var kalanMetin: String    // "₺16.780"
    }

    // Sıradaki ödeme (get_overview upcomingPayments): kart ya da nakit, gün, tutar
    struct Odeme: Codable, Equatable, Hashable {
        var tarih: String         // "2026-12-20"
        var gun: String           // "20 Aralık"
        var ad: String            // kartın adı ya da "Nakit" (uygulamanın dilinde)
        var nakit: Bool
        var tutar: Double
        var tutarMetin: String    // "₺12.500,00"
        var kisaTutar: String     // "₺12.500"
        var gec: Bool             // gecikmiş ekstre
    }

    static let surumNo = 1
    var surum = WidgetVerisi.surumNo
    var olusturma: Date
    var kilitli: Bool             // uygulama kilidi (Face ID) açık: tutar gösterilmez
    var buAy: Ay
    var gelecekAy: Ay             // ay dönünce, uygulama açılana kadar bu gösterilir (ödenen 0, kalan toplam)
    var odemeler: [Odeme]         // en fazla 8; gecikmişler önce

    // ── Okuma / yazma ──────────────────────────────────────────────────────────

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

    static func oku() -> WidgetVerisi? {
        guard var q = sorgu else { return nil }
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let v = try? JSONDecoder().decode(WidgetVerisi.self, from: data), v.surum == surumNo else { return nil }
        return v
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

    // Çıkış yapınca: widget boş hâline döner
    static func sil() {
        guard let q = sorgu else { return }
        SecItemDelete(q as CFDictionary)
    }

    // ── Widget'ın günü ─────────────────────────────────────────────────────────

    // Verilen günde gösterilecek ay: veri o aydaysa bu ay, bir sonraki aydaysa gelecek ay (ödenen 0), daha ilerideyse
    // nil (veri eski: "CashFollow'u aç")
    func ay(_ gun: String) -> Ay? {
        let ym = String(gun.prefix(7))
        if ym == buAy.ay { return buAy }
        if ym == gelecekAy.ay { return gelecekAy }
        return nil
    }

    // O günden sonraki ödemeler (gecikmişler kalır; ödenip ödenmediğini ancak uygulama bilir)
    func siradakiler(_ gun: String) -> [Odeme] {
        odemeler.filter { $0.gec || $0.tarih >= gun }
    }
}

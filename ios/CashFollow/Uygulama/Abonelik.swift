import Foundation
import StoreKit
import UserNotifications

// CashFollow Premium (StoreKit 2): haftalık, aylık, yıllık abonelik — App Store Connect'te "CashFollow Premium" grubu; fiyat
// ve ücretsiz deneme oradan gelir, kodda fiyat yok (örnek modu hariç). Premium = cihazdaki geçerli abonelik (girişsiz de
// çalışır) ya da hesabın sunucudaki satırı (Supabase subscriptions: ilk kullanıcılar, başka cihazda alınmış abonelik;
// kural tablo.js premium, köprüden). Girişliyken alınan abonelik hesaba bağlanır (appAccountToken = kullanıcı kimliği;
// /api/abonelik, mcp/abonelik.js) ve asistan da açılır. Ücretsiz sürümün sınırları: SETUP.md → Abonelik.
@MainActor
final class Abonelik: ObservableObject {
    static let kimlikler = ["yearly", "monthly", "weekly"].map { "app.cashfollow.ios.premium.\($0)" }
    static let ucretsizKart = 2
    static let ucretsizKisi = 2   // sen ve bir kişi daha (eşin gibi)
    static let ucretsizEtiket = 2 // farklı etiket (var olanlar harcamalara eklenebilir; web FREE_TAGS)
    // Ücretsiz tat: Akış'ta ilk 3 ay (bu ay ve sonraki iki ay; 24 Kasım 2026'ya kadar 2 ay) Premium'suz açık (web: TASTE_MONTHS). PostHog'da free_taste bayrağının
    // "off" kolu kapatır; bayrak yoksa ya da henüz gelmediyse açıktır.
    static let tatAy = 3
    static var ucretsizTat: Bool { Analitik.bayrak("free_taste") != "off" }

    // Hesabın sunucudaki satırı (yalnızca okunur; RLS)
    struct HesapSatiri: Decodable, Equatable {
        let source: String
        let product_id: String?
        let original_transaction_id: String?
        let status: String
        let expires_at: String?
        var premium = false
        private enum CodingKeys: String, CodingKey { case source, product_id, original_transaction_id, status, expires_at }
    }

    @Published private(set) var urunler: [Product] = []
    @Published private(set) var cihaz: Transaction?        // cihazdaki geçerli abonelik
    @Published private(set) var yenilenecek: Bool?         // cihazdaki abonelik dönem sonunda yenilenecek mi
    @Published private(set) var sunucu: HesapSatiri?
    @Published private(set) var calisiyor = false
    @Published var hata: String?

    // Hesabın kimliği ve geçerli oturum anahtarı (Model; girişsizse nil)
    var hesap: () async -> (id: String, token: String)? = { nil }
    private let kural: (String?) -> Bool
    private var dinleyici: Task<Void, Never>?
    private var baglanan: UInt64?      // bu açılışta hesaba bağlanan abonelik (originalID)

    var premium: Bool { Ornek.premium ?? (cihaz != nil || sunucu?.premium == true) }

    init(kural: @escaping (String?) -> Bool) {
        self.kural = kural
        guard Ornek.premium == nil else { return }
        // Başka cihazda yenileme, iade, Aile Paylaşımı, onay bekleyen alım: uygulama açıkken gelir
        dinleyici = Task { [weak self] in
            for await sonuc in Transaction.updates {
                guard case .verified(let t) = sonuc else { continue }
                await t.finish()
                await self?.cihaziYenile()
                await self?.hesabaBagla()
            }
        }
        Task { await cihaziYenile() }
    }

    // ── Ürünler ve satın alma ─────────────────────────────────────────────────

    func urunleriYukle() async {
        guard urunler.isEmpty, Ornek.premium == nil else { return }
        if let list = try? await Product.products(for: Self.kimlikler) {
            urunler = Self.kimlikler.compactMap { id in list.first { $0.id == id } }
        }
    }

    // neden: ödeme ekranının hangi kilitten açıldığı (paywall_shown reason); satın alma olaylarına da yazılır, kilit
    // başına dönüşüm böyle ölçülür
    func satinAl(_ urun: Product, neden: String = "unknown") async {
        calisiyor = true
        defer { calisiyor = false }
        hata = nil
        Analitik.olay("purchase_started", ["product": urun.id, "reason": neden])
        var secenekler: Set<Product.PurchaseOption> = []
        if let id = await hesap()?.id, let uuid = UUID(uuidString: id) { secenekler.insert(.appAccountToken(uuid)) }
        do {
            switch try await urun.purchase(options: secenekler) {
            case .success(let sonuc):
                guard case .verified(let t) = sonuc else {
                    hata = L("App Store satın alımı doğrulanamadı.")
                    Analitik.olay("purchase_failed", ["product": urun.id, "reason": neden, "error": "unverified"])
                    return
                }
                await t.finish()
                await cihaziYenile()
                // Fiyat bilgi içindir (gelir değil): deneme başlangıcında ücret alınmaz; gerçek tahsilatı sunucu gönderir.
                // environment: Production (App Store) / Sandbox (TestFlight, App Review) / Xcode; sunucunun
                // subscription_* olaylarındakiyle aynı değerler, panoda test alımlarını ayırmak için
                Analitik.olay("purchase_completed", ["product": urun.id, "reason": neden, "trial": Self.deneme(t),
                                                     "price": NSDecimalNumber(decimal: urun.price).doubleValue,
                                                     "currency": urun.priceFormatStyle.currencyCode,
                                                     "environment": t.environment.rawValue,
                                                     "original_transaction_id": String(t.originalID)])
                Analitik.takmaAd("appstore-\(t.originalID)")
                if Self.deneme(t) { await DenemeHatirlatma.kur(t, urun) }
                await hesabaBagla()
            case .pending:
                hata = L("Satın alma onay bekliyor (ör. Aile Paylaşımı'nda ebeveyn onayı). Onaylanınca Premium kendiliğinden açılır.")
                Analitik.olay("purchase_pending", ["product": urun.id, "reason": neden])
            case .userCancelled:
                Analitik.olay("purchase_cancelled", ["product": urun.id, "reason": neden])
            @unknown default:
                break
            }
        } catch {
            hata = error.localizedDescription
            Analitik.olay("purchase_failed", ["product": urun.id, "reason": neden, "error": String(String(describing: error).prefix(80))])
        }
    }

    func geriYukle() async {
        calisiyor = true
        defer { calisiyor = false }
        hata = nil
        do { try await AppStore.sync() } catch StoreKitError.userCancelled { return } catch {
            hata = error.localizedDescription
            Analitik.olay("restore", ["found": false, "error": true])
            return
        }
        await yenile()
        var ozellik: [String: Any] = ["found": premium]
        if let t = cihaz { ozellik["environment"] = t.environment.rawValue }
        Analitik.olay("restore", ozellik)
        if !premium { hata = L("Bu Apple hesabında CashFollow Premium aboneliği bulunamadı.") }
    }

    // İşlem ücretsiz denemeyle mi başladı (tanıtım teklifi)
    private static func deneme(_ t: Transaction) -> Bool {
        if #available(iOS 17.2, *) { return t.offer?.type == .introductory }
        return t.offerType == .introductory
    }

    // ── Durum ─────────────────────────────────────────────────────────────────

    // Cihazdaki geçerli abonelik: süresi bitmemiş, iade edilmemiş (Transaction.currentEntitlements); en geç biteni
    func cihaziYenile() async {
        var bulunan: Transaction?
        for await sonuc in Transaction.currentEntitlements {
            guard case .verified(let t) = sonuc, Self.kimlikler.contains(t.productID), t.revocationDate == nil else { continue }
            if let e = t.expirationDate, e < Date() { continue }
            if (t.expirationDate ?? .distantFuture) > (bulunan?.expirationDate ?? .distantPast) { bulunan = t }
        }
        cihaz = bulunan
        yenilenecek = nil
        if let t = bulunan, let durumlar = try? await Product.products(for: [t.productID]).first?.subscription?.status {
            for d in durumlar {
                if case .verified(let r) = d.renewalInfo, r.originalTransactionID == t.originalID { yenilenecek = r.willAutoRenew }
            }
        }
        await DenemeHatirlatma.guncelle(cihaz: cihaz, yenilenecek: yenilenecek)
    }

    // Uygulama açılınca ve öne gelince (Model.refresh): cihaz, hesabın satırı; cihazdaki abonelik hesaba bağlı değilse bağlanır
    func yenile() async {
        guard Ornek.premium == nil else { return }
        await cihaziYenile()
        guard let h = await hesap() else { sunucu = nil; return }
        if sunucu == nil { sunucu = kayitli(h.id) }
        await oku(h)
        await hesabaBagla()
    }

    // Çıkış ya da hesap silme: hesabın satırı unutulur (cihazdaki abonelik Apple hesabına aittir, kalır)
    func cikis(_ userId: String? = nil) {
        sunucu = nil
        baglanan = nil
        if let userId { UserDefaults.standard.removeObject(forKey: anahtar(userId)) }
    }

    private func anahtar(_ id: String) -> String { "para.premium.\(id)" }

    // Son okunan satır (çevrimdışı açılışta Premium kaybolmasın)
    private func kayitli(_ id: String) -> HesapSatiri? {
        guard let json = UserDefaults.standard.string(forKey: anahtar(id)) else { return nil }
        return cozumle(json)
    }

    private func cozumle(_ json: String?) -> HesapSatiri? {
        guard let json, var s = try? JSONDecoder().decode(HesapSatiri.self, from: Data(json.utf8)) else { return nil }
        s.premium = kural(json)
        return s
    }

    private func oku(_ h: (id: String, token: String)) async {
        var req = URLRequest(url: URL(string: Yapilandirma.supabaseURL.absoluteString
            + "/rest/v1/subscriptions?select=source,product_id,original_transaction_id,status,expires_at")!)
        req.setValue(Yapilandirma.supabaseKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(h.token)", forHTTPHeaderField: "Authorization")
        guard let (data, res) = try? await URLSession.shared.data(for: req), (res as? HTTPURLResponse)?.statusCode == 200,
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        guard let row = rows.first, let json = try? JSONSerialization.data(withJSONObject: row),
              let text = String(data: json, encoding: .utf8) else {
            sunucu = nil
            UserDefaults.standard.removeObject(forKey: anahtar(h.id))
            return
        }
        sunucu = cozumle(text)
        UserDefaults.standard.set(text, forKey: anahtar(h.id))
    }

    // Cihazdaki abonelik girişli hesaba bağlanır (asistan Premium'u sunucudan okur). İlk kullanıcının satırı ve aynı
    // abonelik zaten bağlıysa gerek yok; başka hesaba bağlıysa (409) bu açılışta yeniden denenmez.
    private func hesabaBagla() async {
        guard let t = cihaz, baglanan != t.originalID, sunucu?.source != "grandfathered" else { return }
        if sunucu?.premium == true, sunucu?.original_transaction_id == String(t.originalID) { baglanan = t.originalID; return }
        guard let h = await hesap() else { return }
        var req = URLRequest(url: Yapilandirma.site.appendingPathComponent("api/abonelik"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(h.token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["transactionId": String(t.id)])
        guard let (_, res) = try? await URLSession.shared.data(for: req) else { return }
        let kod = (res as? HTTPURLResponse)?.statusCode ?? 0
        if kod == 200 || kod == 403 || kod == 409 { baglanan = t.originalID }
        if kod == 200 { await oku(h) }
    }
}

// Ücretsiz deneme bitmeden hatırlatma (yerel bildirim). Ödeme ekranı "bitmeden 2 gün önce hatırlatırız" der: ne zaman
// ücret alınacağı kaygısı denemeyi başlatmayı en çok durduran şey; söz tutulur. Deneme satın alınınca kurulur (bildirim
// izni o an sorulur, söz verildiği yerde); abonelik yenilenmeyecekse (iptal) ya da deneme bittiyse kaldırılır.
// Saat ödeme hatırlatmasınınki (Hatirlatma.dakika); 3 günden kısa denemede 1 gün önce.
@MainActor
enum DenemeHatirlatma {
    static let onEk = "deneme-"
    static let gunOnce = 2

    static func kur(_ t: Transaction, _ urun: Product) async {
        guard let bitis = t.expirationDate, let zaman = zamani(bitis) else { return }
        let izin = await Bildirimler.izinIste()
        Analitik.olay("trial_reminder_scheduled", ["granted": izin])
        guard izin else { return }
        let i = UNMutableNotificationContent()
        i.title = L("Ücretsiz deneme {0} tarihinde bitiyor", bitis.formatted(Bicim.tarih.day().month(.wide)))
        i.body = L("Devam edersen {0} / {1} ödenir. İstemezsen o güne kadar iptal et: Ayarlar → CashFollow Premium → Aboneliği yönet.",
                   urun.displayPrice, donem(urun))
        i.sound = .default
        i.userInfo = ["sekme": 0, "tur": "trial_ending"]
        let c = UNUserNotificationCenter.current()
        try? await c.add(UNNotificationRequest(identifier: onEk + String(t.originalID), content: i,
            trigger: UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: zaman), repeats: false)))
    }

    // Cihazdaki abonelik değişince (Abonelik.cihaziYenile): yenilenmeyecekse ya da abonelik yoksa bekleyen hatırlatma
    // kalkar. Deneme ücretliye geçince bildirimin zamanı zaten geçmiştir.
    static func guncelle(cihaz: Transaction?, yenilenecek: Bool?) async {
        if let t = cihaz, yenilenecek != false, (t.expirationDate ?? .distantPast) > Date() { return }
        let c = UNUserNotificationCenter.current()
        let ids = await c.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(onEk) }
        if !ids.isEmpty { c.removePendingNotificationRequests(withIdentifiers: ids) }
    }

    // Denemenin bitişinden gunOnce gün önce (kısa denemede 1 gün), seçilen saatte; geçmişse nil
    static func zamani(_ bitis: Date, simdi: Date = Date()) -> Date? {
        let cal = Calendar.current
        let once = bitis.timeIntervalSince(simdi) > 3 * 86_400 ? gunOnce : 1
        guard let g = cal.date(byAdding: .day, value: -once, to: cal.startOfDay(for: bitis)),
              let z = cal.date(bySettingHour: Hatirlatma.dakika / 60, minute: Hatirlatma.dakika % 60, second: 0, of: g),
              z > simdi, z < bitis else { return nil }
        return z
    }

    private static func donem(_ u: Product) -> String {
        switch u.subscription?.subscriptionPeriod.unit {
        case .year: return L("yıl")
        case .month: return L("ay")
        case .week: return L("hafta")
        default: return L("gün")
        }
    }
}

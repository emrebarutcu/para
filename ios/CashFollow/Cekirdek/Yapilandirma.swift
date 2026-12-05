import Foundation

// Web'deki config.js ile aynı değerler (anon / publishable anahtar herkese açıktır; veriyi RLS korur)
enum Yapilandirma {
    static let supabaseURL = URL(string: "https://bffqfhgctlgexjdyvaup.supabase.co")!
    static let supabaseKey = "sb_publishable_KoF5Tfi74v8RSWvszPeuxQ_LWwKZGDo"
    // Kurlar (/api/kur), fon ve hisse fiyatları (/api/fiyat); e-postadaki doğrulama bağlantıları da buraya gelir
    static let site = URL(string: "https://cashfollow.app")!
    static let gizlilik = URL(string: "https://cashfollow.app/privacy.html")!
    static let kosullar = URL(string: "https://cashfollow.app/terms.html")!
    static let destek = URL(string: "https://cashfollow.app/support.html")!
    // Banka e-postalarının geldiği alan adı (config.js INBOX_DOMAIN): "<adres>@cashfollow.app"
    static let inboxDomain = "cashfollow.app"
    // Ürün analitiği ve A/B (PostHog, ABD bölgesi). Proje anahtarı herkese açıktır (phc_…); boşken analitik kapalı
    static let posthogKey = "phc_sEWqvuL259ZcLYGHQXWpnusXvLPMRPF8L4SvAsWHWfPY"
    static let posthogHost = URL(string: "https://us.i.posthog.com")!
    // Banka mesajları için hazır kısayol (Ayarlar → Banka mesajları → "Kısayolu ekle"): içinde yalnızca CashFollow'un
    // "Banka mesajından harcama ekle" eylemi vardır, girişi Kısayol Girdisi'dir. Bağlantı Supabase'deki app_config
    // tablosunda (sms_shortcut_url; UzakAyar): sürüm çıkarmadan değiştirilir. iCloud bağlantısı Kısayollar'dan alınır
    // (Paylaş → iCloud Bağlantısını Kopyala); uygulama kısayolu kendisi oluşturamaz. Boşken düğme görünmez ve kurulum
    // eylem seçilerek anlatılır. Ad, kısayola Kısayollar'da verilen addır (otomasyonun son adımında listeden bu adla
    // seçilir). "-kisayol <adres>": ekran görüntüsünde düğmeli hâli göstermek için.
    static let mesajKisayoluAdi = "CashFollow Banka Mesajı"
    static var mesajKisayolu: URL? {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "-kisayol"), i + 1 < a.count { return UzakAyar.kisayolAdresi(a[i + 1]) }
        return UzakAyar.kisayolAdresi(UzakAyar.deger("sms_shortcut_url"))
    }
    // Apple Pay harcamaları için hazır kısayol (Ayarlar → Apple Pay harcamaları → "Kısayolu ekle"): içinde CashFollow'un
    // "Cüzdan ödemesini ekle" eylemi vardır; Tutar, İşyeri ve Kart alanları Kısayol Girdisi'nin (Cüzdan'ın verdiği
    // işlemin) aynı adlı bilgilerine bağlıdır. Bağlantı app_config'te (wallet_shortcut_url); boşken kurulum eylem seçilerek
    // anlatılır. "-cuzdan-kisayol <adres>": ekran görüntüsünde düğmeli hâli göstermek için.
    static let cuzdanKisayoluAdi = "CashFollow Apple Pay"
    static var cuzdanKisayolu: URL? {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "-cuzdan-kisayol"), i + 1 < a.count { return UzakAyar.kisayolAdresi(a[i + 1]) }
        return UzakAyar.kisayolAdresi(UzakAyar.deger("wallet_shortcut_url"))
    }
    // Siri için hazır "Harcama ekle" kısayolu (Ayarlar → Siri → "Kısayolu ekle"): içinde yalnızca CashFollow'un "Harcama
    // ekle" eylemi vardır, kısayolun adı o dilde "Harcama ekle". Kişisel kısayol adıyla çalıştığından "Hey Siri, harcama
    // ekle" uygulama adı söylemeden CashFollow'u açar. Bağlantı app_config'te: siri_shortcut_url_<dil> (tr, en, de…),
    // yoksa siri_shortcut_url; boşken Ayarlar kurulumu anlatır. "-siri-kisayol <adres>": ekran görüntüsü için.
    static var siriKisayolu: URL? {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "-siri-kisayol"), i + 1 < a.count { return UzakAyar.kisayolAdresi(a[i + 1]) }
        return UzakAyar.kisayolAdresi(UzakAyar.deger("siri_shortcut_url_\(Dil.kod)") ?? UzakAyar.deger("siri_shortcut_url"))
    }
    // Günler cihazın saat diliminde (ABD'de akşam "bugün" yarına kaymasın); hesaba da yazılır (Model.refresh)
    static var timeZone: TimeZone { .current }
}

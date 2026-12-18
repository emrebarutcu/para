import AppIntents
import Foundation

// Denetim Merkezi / kilit ekranı / Eylem düğmesi denetimi "Harcama ekle"nin eylemi (CashFollowWidget → HarcamaKontrolu):
// uygulamayı harcama formuyla açar. İki hedefte de derlenir: denetim eklentide durur, eylem (openAppWhenRun) uygulamada
// çalışır. Kısayollar'da ayrıca görünmez (Siri'nin "Harcama ekle"si ayrı: Uygulama/Kisayollar.swift, uygulamayı açmadan ekler).
//
// Formu uygulamanın açılışta verdiği kapı açar (CashFollowApp.init → Yonlendirici.harcama; Siri kısayolunun yolu, soğuk
// açılışta da çalışır). Eskiden OpenURLIntent(cashfollow://harcama) döndürülüyordu: uygulamanın kendi içinden çalışınca
// iOS 18 bu adresi açmıyor ("Failed to fetch metadata for OpenURLIntent"), uygulama formsuz açılıyordu.
enum HarcamaFormuKapisi {
    @MainActor static var ac: (() -> Void)?
}

@available(iOS 18.0, *)
struct HarcamaFormunuAc: AppIntent {
    static let title = LocalizedStringResource("Harcama ekle", table: "Widget")
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        HarcamaFormuKapisi.ac?()
        return .result()
    }
}

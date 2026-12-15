import AppIntents
import Foundation

// Denetim Merkezi / kilit ekranı / Eylem düğmesi denetimi "Harcama ekle"nin eylemi (CashFollowWidget → HarcamaKontrolu):
// uygulamayı harcama formuyla açar (cashfollow://harcama; AnaEkran.onOpenURL). İki hedefte de derlenir: denetim eklentide
// durur, uygulamayı açan eylem uygulamada çalışır. Kısayollar'da ayrıca görünmez (Siri'nin "Harcama ekle"si ayrı:
// Uygulama/Kisayollar.swift, uygulamayı açmadan ekler).
@available(iOS 18.0, *)
struct HarcamaFormunuAc: AppIntent {
    static let title = LocalizedStringResource("Harcama ekle", table: "Widget")
    static let isDiscoverable = false
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(WBaglanti.harcama))
    }
}

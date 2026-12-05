import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Banka mesajını telefondaki model de okur (Apple Intelligence, FoundationModels; iOS 26 ve sonrası, destekleyen
// iPhone'larda ve açıksa; her ülkenin bankası, her dil). Model mesajın harcama bildirimi olup olmadığını, işyerini ve tutarı söyler; kurallar
// (eposta.js) sayıları ayrıca okur ve ikisi karşılaştırılır (eposta.js sms): uyuşmazsa harcama eklenmez, onaya düşer.
// Mesaj telefondan çıkmaz, maliyeti yoktur. Model yoksa, kapalıysa, dili desteklemiyorsa ya da 10 saniyede yanıt
// vermezse nil döner: yalnızca kurallar çalışır.
@MainActor
enum MesajZekasi {
    enum Durum {
        case hazir    // model kullanılabilir
        case kapali   // cihaz destekliyor ama Apple Intelligence kapalı ya da model henüz inmedi
        case yok      // cihaz desteklemiyor (ya da iOS 26'dan eski)
    }

    static var durum: Durum {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .hazir
            case .unavailable(.deviceNotEligible): return .yok
            case .unavailable: return .kapali
            @unknown default: return .kapali
            }
        }
        #endif
        return .yok
    }

    static func oku(_ metin: String) async -> Mesajlar.Ipucu? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), durum == .hazir {
            let okuma = Task { () -> Mesajlar.Ipucu in
                let oturum = LanguageModelSession(instructions: yonerge)
                let c = try await oturum.respond(to: metin, generating: BankaMesajiOkuma.self,
                                                 options: GenerationOptions(sampling: .greedy)).content
                let isyeri = c.isyeri.trimmingCharacters(in: .whitespacesAndNewlines)
                let tutar = c.tutar.trimmingCharacters(in: .whitespacesAndNewlines)
                return Mesajlar.Ipucu(purchase: c.harcama, merchant: isyeri.isEmpty ? nil : isyeri, amount: tutar.isEmpty ? nil : tutar)
            }
            let sure = Task {
                try? await Task.sleep(nanoseconds: UInt64(sureSiniri * 1_000_000_000))
                okuma.cancel()
            }
            defer { sure.cancel() }
            do {
                let i = try await okuma.value
                sonHata = nil
                return i
            } catch {
                sonHata = String(describing: error)
                return nil
            }
        }
        #endif
        return nil
    }

    // Modelin yanıtı için beklenen en uzun süre (saniye): model ilk çağrıda yüklenir, sonrakiler hızlıdır
    private static var sureSiniri: Double = 10
    // Son okumanın hatası ("Bir mesajı dene" ve "-zeka-dene" günlüğü gösterir: model neden yanıt vermedi)
    private(set) static var sonHata: String?

    // "-zeka-dene": modelin örnek banka mesajlarını nasıl okuduğu Documents/zeka-deneme.txt dosyasına yazılır (CI: ios.yml,
    // bilgi için; simülatör Mac'in modelini kullanır). Sonuç sınanmaz: model sürümden sürüme değişir, CI'da olmayabilir.
    // Mesajlar bankaların yazış biçimine benzetilmiş örneklerdir (Türkçe, İngilizce, Almanca, Fransızca).
    static func denemeIfRequested() {
        guard CommandLine.arguments.contains("-zeka-dene") else { return }
        let ornekler = [
            "1234 ile biten kartinizla 15.11.2026 14:32 tarihinde MIGROS TICARET A.S. isyerinden 450,00 TL tutarinda harcama yapilmistir. Kalan limit: 12.345,67 TL",
            "Bonus Kartinizla (***1234) 15.11.2026 tarihinde A101 den 125,50 TL lik islem gerceklestirilmistir. Kullanilabilir limitiniz 8.000,00 TL.",
            "Maximum Kartınızla 15.11.2026 14:32’de TRENDYOL’dan 1.299,90 TL tutarında 3 taksitli alışveriş yapılmıştır.",
            "X Bank ***1234: 15.11.2026 STARBUCKS 185,00 TL. Bilgi icin 4440000",
            "MIGROS isyerindeki 450,00 TL tutarindaki isleminiz icin sifreniz: 123456. Sifrenizi kimseyle paylasmayin.",
            "1234 ile biten kartinizin 10.11.2026 tarihli ekstresi kesilmistir. Donem borcu 12.345,67 TL, son odeme tarihi 20.11.2026.",
            "Kredi kartiniza 5.000,00 TL odeme yapilmistir.",
            "Hesabiniza 15.11.2026 tarihinde AHMET YILMAZ tarafindan 2.500,00 TL havale gelmistir.",
            "Chase: You made a $45.00 transaction with STARBUCKS on your card ending in 1234.",
            "Your verification code is 482910. Do not share it with anyone.",
            "Kartenzahlung über 25,90 EUR bei REWE mit Ihrer Karte endend auf 9876.",
            "Achat de 1 250,00 € chez CARREFOUR avec votre carte ****5678.",
        ]
        let dosya = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("zeka-deneme.txt")
        try? FileManager.default.removeItem(at: dosya)
        Task {
            var satirlar = ["model: \(durum), dil: \(Locale.current.identifier)"]
            sureSiniri = 40   // deneme: CI makinesi yavaştır, modelin ne dediği görülsün
            for m in ornekler {
                let bas = Date()
                let i = await oku(m)
                let sure = String(format: "%.1f sn", Date().timeIntervalSince(bas))
                let okunan = i.map { "harcama=\($0.purchase) işyeri=\($0.merchant ?? "-") tutar=\($0.amount ?? "-")" }
                    ?? "yanıt yok (\(sonHata?.prefix(160) ?? "-"))"
                satirlar.append("\(okunan) [\(sure)] ← \(m.prefix(70))")
            }
            satirlar.append("ZEKA-DENEME BITTI")
            try? satirlar.joined(separator: "\n").write(to: dosya, atomically: true, encoding: .utf8)
        }
    }

    // Mesajlar her ülkeden ve dilden gelebilir (otomasyonun sözcüğü hesabın para birimi: TL, $, €…). Yönerge İngilizce:
    // model her dilde okur, yönergenin dili mesajınkiyle aynı olmak zorunda değildir.
    private static let yonerge = """
    You read SMS text messages sent by banks and card issuers in any country and any language. Say whether the message \
    reports a completed purchase made with a card (including Apple Pay or Google Pay). If it does, extract the merchant \
    name and the purchase amount exactly as they are written in the message. Never write anything that is not in the message.
    """
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct BankaMesajiOkuma {
    @Guide(description: "true if the message reports a completed card purchase. false for a one-time password or verification code, a declined transaction, a statement, a balance or amount due, a payment to the card, a refund, a transfer or deposit, or an advertisement.")
    var harcama: Bool
    @Guide(description: "The merchant where the purchase was made, as written in the message. Empty if there is none.")
    var isyeri: String
    @Guide(description: "The purchase amount as written in the message, without the currency (examples: 1.250,00 or 45.00). Empty if there is none.")
    var tutar: String
}
#endif

import Foundation
import StoreKit
import UIKit

// App Store puanı: iOS'un puan penceresi olumlu bir anda istenir. İlk kez: kullanıcı uygulamaya geri gelip (kurulum
// gününden sonra) harcama ekleyince. İlk açılış akışında girilenler sayılmaz, kurulum günü sorulmaz (Apple: ilk
// açılışta ve onboarding'de sorma; henüz değerini görmemiştir). Sonra: en az 3 olumlu
// an (harcama eklendi, ödeme kaydedildi), bu sürümde sorulmadı, son sorudan 120 gün geçti. iOS pencereyi yılda en fazla
// 3 kez gösterir; gösterip göstermemeye kendisi karar verir.
@MainActor
enum Puanlama {
    private static let d = UserDefaults.standard
    private static let anSiniri = 3, araGun = 120.0

    private static var surum: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    // Uygulama öne gelince: bugünün tarihi ayrı gün sayılır (yalnızca bilgi için; puan sorusunun koşulu değil)
    static func acildi() {
        let bugun = Bicim.key(Date())
        guard d.string(forKey: "puan.songun") != bugun else { return }
        d.set(bugun, forKey: "puan.songun")
        d.set(d.integer(forKey: "puan.gun") + 1, forKey: "puan.gun")
    }

    // Olumlu an: harcama eklendi (harcama: true), ödeme kaydedildi. Bir başarı titreşimi de verir. İlk açılış akışı
    // bunu çağırmaz.
    static func olumluAn(harcama: Bool = false) {
        Titresim.basari()
        d.set(d.integer(forKey: "puan.an") + 1, forKey: "puan.an")
        guard uygun(harcama: harcama) else { return }
        d.set(surum, forKey: "puan.surum")
        d.set(Date().timeIntervalSince1970, forKey: "puan.tarih")
        d.set(0, forKey: "puan.an")   // sonraki soru için olumlu anlar baştan sayılır
        // Form kapanınca (pencere formun üstünde açılırsa kaybolur)
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let sahne = UIApplication.shared.connectedScenes
                .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene else { return }
            Analitik.olay("review_prompted", ["first": d.integer(forKey: "puan.kez") == 0])
            d.set(d.integer(forKey: "puan.kez") + 1, forKey: "puan.kez")
            AppStore.requestReview(in: sahne)
        }
    }

    static func uygun(harcama: Bool = false, simdi: Date = Date()) -> Bool {
        guard !CommandLine.arguments.contains("-ornek"), Ornek.tur == nil else { return false }
        let son = d.double(forKey: "puan.tarih")
        if son == 0 {   // hiç sorulmadı: kurulum gününden sonraki ilk harcamada
            let ilk = Karsilama.ilkAcilis
            return harcama && (ilk == 0 || Bicim.key(Date(timeIntervalSince1970: ilk)) != Bicim.key(simdi))
        }
        return d.integer(forKey: "puan.an") >= anSiniri
            && d.string(forKey: "puan.surum") != surum
            && simdi.timeIntervalSince1970 - son >= araGun * 86_400
    }
}

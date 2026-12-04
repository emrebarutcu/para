import SwiftUI

// Harcamaların kendiliğinden eklenmesi (Apple Pay ve banka SMS'i; Kısayollar otomasyonu, Cuzdan.swift / Mesajlar.swift)
// yeni kullanıcıya iki yerde tanıtılır:
// - ilk açılış akışında "Planın hazır"dan sonra kendi ekranında (KarsilamaEkrani → otomatik);
// - Harcamalar'ın tepesinde, yeni kurulumda bir kez (OtomatikTeklifi): akışı atlayan ya da orada "Sonra" diyen için.
// İkisi de kurulum ekranlarını açar (CuzdanAyarlari, MesajAyarlari). İlk işlem gelince (kuruldu) teklif kaybolur.
enum Otomatik {
    static var kurulu: Bool { Cuzdan.son != nil || Mesajlar.son != nil }
    static let gizliAnahtar = "otomatik.teklif.gizli"
    // Harcamalar'daki teklif: yeni kurulumda, kurulmadıysa. Gizlenince bir daha çıkmaz. Ekran görüntülerinde (örnek veri,
    // simülatör her seferinde yeni kurulum) yalnızca "-otomatik" ile: mağaza görüntülerine girmesin
    @MainActor static var teklif: Bool {
        if CommandLine.arguments.contains("-otomatik") { return !kurulu }
        return Karsilama.yeniKurulum && !CommandLine.arguments.contains("-ornek") && !kurulu
    }

    enum Yol: String, Identifiable {
        case wallet, sms
        var id: String { rawValue }
    }
}

// "Apple Pay'den eklendi" bildiriminin önizlemesi (EpostaBildirim.bildir'in metniyle): kullanıcının kendi kartıyla
struct OtomatikOnizleme: View {
    let kart: String?

    var body: some View {
        VStack(spacing: 8) {
            // Önce ödeme (Apple Pay), sonra CashFollow'un bildirimi
            HStack(spacing: 10) {
                Image(systemName: "wave.3.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(L("Apple Pay ile ödedin")).font(.subheadline.weight(.medium)).foregroundStyle(Tema.metin2)
                Spacer()
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Tema.iyi)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Tema.yuzey, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Tema.cizgi2, lineWidth: 1))

            Image(systemName: "arrow.down").font(.footnote.weight(.bold)).foregroundStyle(Tema.metin3)

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "creditcard.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Tema.marka, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(verbatim: "CashFollow").font(.footnote.weight(.semibold))
                        Spacer()
                        Text(L("şimdi")).font(.caption).foregroundStyle(Tema.metin3)
                    }
                    Text(L("Apple Pay'den eklendi")).font(.subheadline.weight(.semibold))
                    Text([L("Market"), kart].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Tema.metin2)
                }
            }
            .padding(12)
            .background(Tema.yuzey2, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .accessibilityElement(children: .combine)
    }
}

// İki yol: Apple Pay ve banka SMS'i; dokununca kurulum ekranı açılır
struct OtomatikSecenekleri: View {
    let kaynak: String          // analitik: onboarding, purchases_tip
    @Binding var acik: Otomatik.Yol?

    var body: some View {
        Kart(dolgu: 0) {
            VStack(spacing: 0) {
                satir(.wallet, "wave.3.right", L("Apple Pay ile ödeyince"), L("Cüzdan'daki her kartla; bankan ve ülken fark etmez"))
                Ayirici().padding(.leading, 56)
                satir(.sms, "message", L("Bankan harcama SMS'i gönderince"), L("Tek otomasyon bütün bankalarına yeter"))
            }
        }
    }

    private func satir(_ yol: Otomatik.Yol, _ simge: String, _ baslik: String, _ alt: String) -> some View {
        Button {
            acik = yol
            Analitik.olay("auto_add_setup_opened", ["path": yol.rawValue, "surface": kaynak])
        } label: {
            HStack(spacing: 12) {
                Image(systemName: simge).font(.body.weight(.semibold)).foregroundStyle(Tema.marka).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(baslik).font(.body.weight(.semibold)).foregroundStyle(Tema.metin)
                    Text(alt).font(.footnote).foregroundStyle(Tema.metin3).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Tema.metin3)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// Kurulum ekranı sayfa olarak (akıştan ve Harcamalar'dan): Ayarlar'dakiyle aynı ekran, üstte "Bitti"
struct OtomatikKurulum: View {
    let yol: Otomatik.Yol
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch yol {
                case .wallet: CuzdanAyarlari()
                case .sms: MesajAyarlari()
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("Bitti")) { dismiss() } }
            }
        }
    }
}

// Harcamalar'ın tepesinde, yeni kurulumda: ilk harcamadan sonra, kurulmamışsa ve gizlenmemişse
struct OtomatikTeklifi: View {
    let gizle: () -> Void
    @State private var acik: Otomatik.Yol?

    var body: some View {
        Kart(dolgu: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bolt.fill").font(.title3).foregroundStyle(Tema.marka)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Harcamaların kendiliğinden eklensin")).font(.subheadline.weight(.semibold)).foregroundStyle(Tema.metin)
                    Text(L("Apple Pay ile ödeyince ya da bankan SMS gönderince harcama kendiliğinden eklenir. Bir kez kurarsın."))
                        .font(.footnote).foregroundStyle(Tema.metin2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 16) {
                        Button { ac(.wallet) } label: { Text(verbatim: "Apple Pay") }
                        Button(L("Banka SMS'i")) { ac(.sms) }
                    }
                    .font(.subheadline.weight(.semibold)).padding(.top, 4)
                }
                Spacer(minLength: 4)
                Button(action: gizle) { Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Tema.metin3) }
                    .accessibilityLabel(L("Kapat"))
            }
        }
        .sheet(item: $acik) { OtomatikKurulum(yol: $0) }
    }

    private func ac(_ yol: Otomatik.Yol) {
        acik = yol
        Analitik.olay("auto_add_setup_opened", ["path": yol.rawValue, "surface": "purchases_tip"])
    }
}

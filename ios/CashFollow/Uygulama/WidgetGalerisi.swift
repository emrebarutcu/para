import SwiftUI
import WidgetKit

// Widget'ların ekran görüntüsü (-galeri 16…18; ekran.yml "adimlar"): eklentinin görünümleri (Ortak/WidgetGorunumleri.swift)
// örnek veriyle, gerçek boyutlarında (6,9 inç iPhone) bir ana ekran ve kilit ekranı zemininde.
//   16 ana ekran: küçük (Bu ay ödenecek, kilitli), orta (Bu ay ödenecek, Sıradaki ödemeler)
//   17 ana ekran: büyük (Sıradaki ödemeler), koyu temada orta; uygulama açılmadan beş gün geçmiş gibi
//   18 kilit ekranı: satır içi, yuvarlak, dikdörtgen; uygulama kilitliyken ve veri yokken
// Kilit ekranında sistem widget'ı tek renk (beyaz) çizer; burada koyu zeminde beyaz yazıyla benzetilir.
struct WidgetGalerisi: View {
    let sayfa: Int
    @EnvironmentObject private var model: Model

    private var veri: WidgetVerisi? { WidgetGuncelle.olustur(model) }
    private var kilitli: WidgetVerisi? { veri.map { var v = $0; v.kilitli = true; return v } }
    private var gun: String { WGun.anahtar(Date()) }
    // Uygulama açılmadan beş gün geçmiş gibi: günü geçen ödemeler düşer, kalan azalır (aynı ay içinde kalınırsa)
    private var sonraki: String {
        let g = WGun.anahtar(WGun.takvim.date(byAdding: .day, value: 5, to: Date()) ?? Date())
        return g.prefix(7) == gun.prefix(7) ? g : gun
    }

    var body: some View {
        switch sayfa {
        case 18: kilitEkrani
        default: anaEkran
        }
    }

    private var anaEkran: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.55, green: 0.75, blue: 0.95), Color(red: 0.75, green: 0.62, blue: 0.92),
                                    Color(red: 0.98, green: 0.78, blue: 0.70)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 22) {
                if sayfa == 17 {
                    kutu(364, 382) { WSiradakiGorunumu(veri: veri, gun: sonraki, family: .systemLarge) }
                    kutu(364, 170) { WBuAyGorunumu(veri: veri, gun: sonraki, family: .systemMedium) }
                        .environment(\.colorScheme, .dark)
                } else {
                    HStack(spacing: 24) {
                        kutu(170, 170) { WBuAyGorunumu(veri: veri, gun: gun, family: .systemSmall) }
                        kutu(170, 170) { WBuAyGorunumu(veri: kilitli, gun: gun, family: .systemSmall) }
                    }
                    kutu(364, 170) { WBuAyGorunumu(veri: veri, gun: gun, family: .systemMedium) }
                    kutu(364, 170) { WSiradakiGorunumu(veri: veri, gun: gun, family: .systemMedium) }
                }
                Spacer()
            }
            .padding(.top, 24)
        }
    }

    // Ana ekrandaki widget: içerik kenarından 16 nokta içeride, köşeleri yuvarlak
    private func kutu<V: View>(_ w: CGFloat, _ h: CGFloat, @ViewBuilder _ icerik: () -> V) -> some View {
        icerik()
            .padding(16)
            .frame(width: w, height: h, alignment: .topLeading)
            .background(.background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    private var kilitEkrani: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.08, green: 0.12, blue: 0.30), Color(red: 0.30, green: 0.16, blue: 0.42)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 18) {
                WBuAyGorunumu(veri: veri, gun: gun, family: .accessoryInline)
                    .font(.headline).lineLimit(1).frame(width: 300)
                Text(verbatim: "9:41")
                    .font(.system(size: 92, weight: .semibold, design: .rounded))
                HStack(spacing: 14) {
                    WBuAyGorunumu(veri: veri, gun: gun, family: .accessoryCircular).frame(width: 76, height: 76)
                    WBuAyGorunumu(veri: veri, gun: gun, family: .accessoryRectangular).frame(width: 172, height: 76)
                }
                HStack(spacing: 14) {
                    WBuAyGorunumu(veri: kilitli, gun: gun, family: .accessoryCircular).frame(width: 76, height: 76)
                    WBuAyGorunumu(veri: kilitli, gun: gun, family: .accessoryRectangular).frame(width: 172, height: 76)
                }
                HStack(spacing: 14) {
                    WBuAyGorunumu(veri: nil, gun: gun, family: .accessoryCircular).frame(width: 76, height: 76)
                    WBuAyGorunumu(veri: nil, gun: gun, family: .accessoryRectangular).frame(width: 172, height: 76)
                }
                Spacer()
            }
            .padding(.top, 20)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
        }
    }
}

import SwiftUI

// Ay kapanışı: bir ayın bir ekranlık özeti (icgoru.js monthSummary). Ödenen toplam ve önceki aya göre farkı, kart kart
// ödenen, biten taksitler ve boşalan aylık tutar, ay içinde yapılan harcama ve kategorileri, ayın en büyük harcamaları,
// sonraki ayın ödemesi. Özet'teki karttan (ayın ilk on günü), Özet'in altındaki "Ay özetleri" satırından (her zaman) ve
// ayın ilk günü gelen bildirimden açılır; ‹ › ile en eski harcamanın ayına kadar geri gidilir (geçen aydan ileri
// gidilmez: bu ay Özet'te). "Paylaş" kartın görüntüsünü paylaşır: tutarlar görünür, neyi kiminle paylaşacağını
// kullanıcı seçer; uygulama hiçbir yere göndermez.
struct AyOzetiEkrani: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: Model
    @State var ozet: AyOzeti
    var kapat: (() -> Void)? = nil
    @State private var goruntu: Image?

    // Gezinme sınırları: en eski harcamanın ayı … geçen ay
    private var gecenAy: String { Bicim.ayEkle(String(Bicim.key(Date()).prefix(7)), -1) }
    private var oncekiVar: Bool { ozet.month > (ozet.firstMonth ?? ozet.month) }
    private var sonrakiVar: Bool { ozet.month < gecenAy }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    gezinme
                    AyOzetiKarti(ozet: ozet)
                    if let g = goruntu {
                        ShareLink(item: g, preview: SharePreview(L("{0} özeti", Self.ayAdi(ozet.month)), image: g)) {
                            Label(L("Paylaş"), systemImage: "square.and.arrow.up")
                                .font(.body.weight(.semibold)).foregroundStyle(Tema.metin)
                                .frame(maxWidth: .infinity).padding(.vertical, 14)
                                .background(Tema.yuzey, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(TapGesture().onEnded { Analitik.olay("month_summary_shared") })
                    }
                }
                .padding(16)
            }
            .background(Tema.zemin)
            .navigationTitle(L("{0} özeti", Self.ayAdi(ozet.month)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("Bitti")) { kapat?(); dismiss() }.fontWeight(.semibold) }
            }
            .task(id: ozet.month) { goruntu = Self.resim(ozet) }
        }
    }

    // ‹ Ekim 2026 › : önceki / sonraki ayın özeti (köprüden, hemen)
    private var gezinme: some View {
        HStack {
            Button { git(-1) } label: { Image(systemName: "chevron.backward").frame(width: 44, height: 36) }
                .disabled(!oncekiVar).accessibilityLabel(L("Önceki ay"))
            Spacer()
            Text(Bicim.month(ozet.month)).font(.headline).foregroundStyle(Tema.metin).contentTransition(.numericText())
            Spacer()
            Button { git(1) } label: { Image(systemName: "chevron.forward").frame(width: 44, height: 36) }
                .disabled(!sonrakiVar).accessibilityLabel(L("Sonraki ay"))
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(Tema.metin)
        .buttonStyle(.plain)
        .background(Tema.yuzey, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func git(_ n: Int) {
        guard let o = model.motor?.monthSummary(Bicim.ayEkle(ozet.month, n)) else { return }
        withAnimation(.snappy(duration: 0.25)) { ozet = o }
        Analitik.olay("month_summary_navigated", ["direction": n < 0 ? "back" : "forward"])
    }

    // "2026-10" → "Ekim" (yalnızca ayın adı, uygulamanın dilinde: "October", "10月", "10월")
    static func ayAdi(_ ym: String) -> String {
        Bicim.date(ym + "-01").map { $0.formatted(Bicim.tarih.month(.wide)) } ?? ""
    }

    // Kart ve bildirim için tek satır: "₺10.200 ödedin · 1 taksit bitti"
    static func tekSatir(_ o: AyOzeti) -> String {
        var p = [L("{0} ödedin", Bicim.tl(o.paid, fraction: false))]
        if !o.finished.isEmpty { p.append(L("{0} taksit bitti", o.finished.count)) }
        return p.joined(separator: " · ")
    }

    // Paylaşılacak görüntü: kartın kendisi, sayfa zemininde (ekrandan bağımsız çizilir)
    @MainActor private static func resim(_ o: AyOzeti) -> Image? {
        let r = ImageRenderer(content: AyOzetiKarti(ozet: o, imza: true).frame(width: 360).padding(16).background(Tema.zemin))
        r.scale = 3
        return r.uiImage.map { Image(uiImage: $0) }
    }
}

// Özetin kartı (sayfada ve paylaşılan görüntüde aynı; ortam nesnesi kullanmaz: ImageRenderer ile de çizilir)
struct AyOzetiKarti: View {
    let ozet: AyOzeti
    var imza = false   // paylaşılan görüntüde altta uygulamanın adı

    var body: some View {
        let fark = ozet.paid - ozet.previous
        Kart {
            HStack {
                Text(L("{0} özeti", AyOzetiEkrani.ayAdi(ozet.month))).font(.subheadline.weight(.semibold)).foregroundStyle(Tema.metin)
                Spacer()
                Text(L("Ödenen")).font(.subheadline).foregroundStyle(Tema.metin2)
            }
            BuyukTutar(deger: ozet.paid, boyut: 40)
            if ozet.previous > 0.004, abs(fark) >= 1 {
                Label(fark < 0 ? L("Önceki aydan {0} az", Bicim.tl(-fark, fraction: false)) : L("Önceki aydan {0} fazla", Bicim.tl(fark, fraction: false)),
                      systemImage: fark < 0 ? "arrow.down" : "arrow.up")
                    .labelStyle(.titleAndIcon)
                    .font(.footnote.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(fark < 0 ? Tema.iyi : Tema.metin3)
            }
            if !ozet.finished.isEmpty {
                Ayirici()
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Tema.iyi)
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(ozet.finished.prefix(4)) { b in
                            Text(L("{0} bitti", b.desc)).font(.subheadline.weight(.semibold)).foregroundStyle(Tema.metin).lineLimit(1)
                        }
                        if ozet.finished.count > 4 {
                            Text(L("ve {0} taksit daha", ozet.finished.count - 4)).font(.footnote).foregroundStyle(Tema.metin3)
                        }
                        Text(L("Ayda {0} boşaldı", Bicim.tl(ozet.freed, fraction: false))).font(.footnote).foregroundStyle(Tema.iyi).monospacedDigit()
                    }
                }
            }
            // Kart kart ödenen (birden çok kart ya da kart ve nakit varsa)
            if ozet.cards.count > 1 {
                Ayirici()
                VStack(spacing: 8) {
                    ForEach(ozet.cards, id: \.card) { k in
                        HStack(spacing: 8) {
                            Image(systemName: k.card == "Nakit" ? "banknote" : "creditcard").font(.footnote).foregroundStyle(Tema.metin3)
                                .frame(width: 18)
                            Text(Bicim.kartAdi(k.card)).foregroundStyle(Tema.metin).lineLimit(1)
                            Spacer()
                            Text(Bicim.tl(k.total, fraction: false)).foregroundStyle(Tema.metin).monospacedDigit()
                        }
                    }
                }
                .font(.subheadline)
            }
            // Ay içinde harcanan ve kategorileri (yüzdesiyle çubuk); ortalamasının üstüne çıkan turuncu
            if ozet.spent > 0.004 {
                Ayirici()
                VStack(alignment: .leading, spacing: 10) {
                    Satir(title: L("Ay içinde harcanan"), value: Bicim.tl(ozet.spent, fraction: false))
                        .font(.subheadline.weight(.semibold))
                    ForEach(ozet.categories, id: \.self) { k in kategori(k) }
                    if let k = ozet.rising, let ort = k.average {
                        Label(L("{0} harcaman arttı", k.name) + " · " + Bicim.isaret("+", Bicim.tl(k.value - ort, fraction: false)),
                              systemImage: "arrow.up.right")
                            .font(.footnote.weight(.semibold)).foregroundStyle(Tema.uyari).monospacedDigit()
                    }
                }
            }
            // Ayın en büyük harcamaları
            if !ozet.biggest.isEmpty {
                Ayirici()
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("En büyük harcamalar")).font(.footnote.weight(.semibold)).foregroundStyle(Tema.metin2)
                    ForEach(ozet.biggest, id: \.self) { b in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(b.desc).foregroundStyle(Tema.metin).lineLimit(1)
                                Text(b.count > 1 ? L("{0} · {1} taksit", Bicim.day(b.date), b.count) : Bicim.day(b.date))
                                    .font(.caption).foregroundStyle(Tema.metin3)
                            }
                            Spacer()
                            Text(Bicim.tl(b.value, fraction: false)).foregroundStyle(Tema.metin).monospacedDigit()
                        }
                    }
                }
                .font(.subheadline)
            }
            Ayirici()
            // Özet geçmiş ayındır: "gelecek ay" demek içinde bulunulan ayı karıştırır; ayın adıyla yazılır ("Kasım ödemesi")
            Satir(title: L("{0} ödemesi", AyOzetiEkrani.ayAdi(ozet.next.month)), value: Bicim.tl(ozet.next.total, fraction: false))
                .font(.subheadline)
            if imza {
                Text("CashFollow").font(.caption.weight(.semibold)).foregroundStyle(Tema.metin3).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    // Kategori: adı, tutarı ve payı kadar çubuk (ortalamasının üstündeyse turuncu)
    private func kategori(_ k: AyOzeti.KategoriSatiri) -> some View {
        let artti = k.id != nil && k.id == ozet.rising?.id
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(k.name).foregroundStyle(Tema.metin).lineLimit(1)
                Spacer()
                Text(Bicim.tl(k.value, fraction: false)).foregroundStyle(Tema.metin2).monospacedDigit()
            }
            .font(.footnote)
            Doluluk(used: k.share, limit: 100, renk: artti ? Tema.uyari : Tema.metin2, erisim: L("Harcamanın yüzde {0} kadarı", Int(k.share.rounded())))
        }
    }
}

import SwiftUI

// Akış: ay ay ödeme planı; her ödeme günü (kart ya da nakit), içindeki taksitler (get_cashflow; web'deki Akış sekmesi).
// Hesaba katılmayan kartın (ör. eşin kartı) ekstreleri "sayılmıyor" diye görünür, toplamlara girmez.
// Ücretsiz sürümde ilk Abonelik.tatAy ay açık (ücretsiz tat), gerisi kilitli; tat kapalıysa sekmenin tamamı kilit.
struct AkisEkrani: View {
    @EnvironmentObject private var model: Model
    @EnvironmentObject private var abonelik: Abonelik
    @State private var ayCount = 12
    @State private var acik: Set<String> = []

    var body: some View {
        NavigationStack {
            Sayfa {
                if abonelik.premium {
                    Okunan(tool: "get_cashflow", args: ["months": ayCount], key: "\(ayCount)") { (a: Akis) in
                        VStack(alignment: .leading, spacing: 14) {
                            AylikOdemeGrafigi(months: Array(a.months.prefix(12)), baslik: L("Önümüzdeki 12 ay")).vitrinOdagi("akis")
                            if a.months.allSatisfy({ $0.payments.isEmpty }) {
                                Kart { Text(L("Önümüzdeki aylarda ödenecek taksit yok.")).foregroundStyle(Tema.metin3) }
                            }
                            ForEach(a.months.filter { !$0.payments.isEmpty }) { m in ay(m) }
                            if ayCount < 60 {
                                Button { withAnimation { ayCount = min(60, ayCount + 12) } } label: {
                                    Text(L("Sonraki 12 ayı da göster")).font(.subheadline.weight(.semibold)).foregroundStyle(Tema.metin)
                                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                                        .background(Tema.yuzey, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } else if Abonelik.ucretsizTat {
                    // Ücretsiz tat: ilk Abonelik.tatAy ayın (3) ödeme günleri; sonrası ve 12 aylık grafik Premium
                    Okunan(tool: "get_cashflow", args: ["months": Abonelik.tatAy], key: "tat") { (a: Akis) in
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(a.months.filter { !$0.payments.isEmpty }) { m in ay(m) }
                            PremiumKilidi(baslik: L("Sonraki aylar"), aciklama: L("Önümüzdeki ayların ödeme planı: her ödeme günü, içindeki taksitler, kişilerin payı ve 12 aylık grafik."), neden: "cash_flow")
                        }
                    }
                } else {
                    PremiumKilidi(baslik: L("Akış"), aciklama: L("Önümüzdeki ayların ödeme planı: her ödeme günü, içindeki taksitler, kişilerin payı ve 12 aylık grafik."), neden: "cash_flow")
                }
            }
            .navigationTitle(L("Akış"))
            .sayfaZemini()
            .yenilenebilir(model)
            .ekleDugmesi(.harcama)
        }
    }

    // Ay başlığı, kişilerin payı, ödeme günleri
    private func ay(_ m: Akis.Ay) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(Bicim.month(m.month)).font(.system(size: 19, weight: .bold))
                Spacer()
                Text(Bicim.tl(m.total)).font(.system(size: 17, weight: .bold)).monospacedDigit()
            }
            .padding(.horizontal, 4)
            .padding(.top, 8)
            let kisiler = m.byPerson.filter { $0.value > 0.004 }.sorted { $0.key < $1.key }
            if kisiler.count > 1 {
                Akan {
                    ForEach(Array(kisiler.enumerated()), id: \.offset) { _, k in RenkliAd(ad: "\(k.key) \(Bicim.tl(k.value, fraction: false))", renk: model.kisiRengi(k.key)) }
                }
                .padding(.horizontal, 4)
            }
            Kart(dolgu: 14) {
                SatirListesi(veri: Array(m.payments.enumerated()).map { OdemeAnahtari(ay: m.month, i: $0.offset, p: $0.element) }) { x in
                    OdemeSatiri(p: x.p, acik: binding("\(x.ay)|\(x.i)"))
                }
            }
        }
    }

    private func binding(_ key: String) -> Binding<Bool> {
        Binding(get: { acik.contains(key) }, set: { if $0 { acik.insert(key) } else { acik.remove(key) } })
    }
}

private struct OdemeAnahtari: Hashable { let ay: String; let i: Int; let p: Akis.Odeme }

// Bir ödeme günü: tarih rozeti, kart, kişiler, tutar; dokununca taksitler
struct OdemeSatiri: View {
    @EnvironmentObject private var model: Model
    let p: Akis.Odeme
    @Binding var acik: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.snappy(duration: 0.25)) { acik.toggle() } } label: {
                HStack(spacing: 12) {
                    TarihRozeti(tarih: p.date)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: p.card == "Nakit" ? "banknote" : "creditcard")
                                .font(.footnote).foregroundStyle(model.kartRengi(p.card))
                            Text(Bicim.kartAdi(p.card)).font(.body.weight(.semibold)).foregroundStyle(Tema.metin).lineLimit(1)
                        }
                        if let dk = doner(p) {
                            Text(dk).font(.footnote).foregroundStyle(Tema.metin2)
                        }
                        if p.notCounted == true {
                            Text(L("sayılmıyor")).font(.footnote).foregroundStyle(Tema.metin3)
                        } else if let by = p.byPerson, !by.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {   // web'deki gibi kişiler alt alta
                                ForEach(Array(by.sorted { $0.key < $1.key }.enumerated()), id: \.offset) { _, k in
                                    RenkliAd(ad: "\(k.key) \(Bicim.tl(k.value, fraction: false))", renk: model.kisiRengi(k.key))
                                }
                            }
                        }
                    }
                    Spacer()
                    Text(Bicim.tl(p.total)).font(.body.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(p.notCounted == true ? Tema.metin3 : Tema.metin)
                        .fixedSize()
                    if !(p.items ?? []).isEmpty {
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Tema.metin3)
                            .rotationEffect(.degrees(acik ? 180 : 0))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if acik {
                VStack(spacing: 8) {
                    ForEach(p.items ?? [], id: \.self) { x in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(x.description).font(.subheadline).lineLimit(1)
                                Text("\(x.person) · \(x.installment)").font(.footnote).foregroundStyle(Tema.metin3)
                            }
                            Spacer()
                            Text(Bicim.tl(x.amount)).font(.subheadline).monospacedDigit()
                        }
                    }
                }
                .padding(12)
                .background(Tema.yuzey2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    // Döner kredi: ekstreye eklenen devreden ve faiz, sonraki ekstreye devreden ("Devreden $700 + faiz $14", "$894 devretti")
    private func doner(_ p: Akis.Odeme) -> String? {
        var parca: [String] = []
        if let d = p.carriedIn, d > 0.004 { parca.append(L("Devreden {0}", Bicim.tl(d, fraction: false))) }
        if let f = p.interest, f > 0.004 { parca.append(L("faiz {0}", Bicim.tl(f))) }
        if let o = p.carriedOut, o > 0.004 { parca.append(L("{0} devretti", Bicim.tl(o, fraction: false))) }
        return parca.isEmpty ? nil : parca.joined(separator: " · ")
    }
}

import SwiftUI

// Düzenli (list_recurring; web'de Özet → Düzenli): süren tekrarlar — maaş ve diğer gelirler, kira, fatura, abonelikler
// (kartlı ve nakit) — sıradakiler önce, üstte aylık gelir / gider / net. Özet'te ilk birkaçı (DuzenliKarti), "Tümü" tam
// liste (DuzenliEkrani). Satıra dokununca işlemler (TekrarIslemleri): bu seferlik atla, atlananı geri al, bu tarihten
// itibaren değiştir, tekrarı bitir, düzenle.

// Tekrar işlemlerinin hedefi: hareket (update_entry) ya da harcama (update_purchase)
struct TekrarHedefi: Identifiable, Hashable {
    let harcama: Bool
    let id: String
    let ad: String
    let ilk: String               // ilk tekrarın günü
    let tutar: Double             // her seferinde, kendi biriminde
    let varlik: String
    let tekrar: TekrarGorunumu?
    var gun: String? = nil        // bir tekrarın satırından açıldıysa o gün (atla onu atlar)

    var tool: String { harcama ? "update_purchase" : "update_entry" }

    init(harcama: Bool, id: String, ad: String, ilk: String, tutar: Double, varlik: String, tekrar: TekrarGorunumu?, gun: String? = nil) {
        self.harcama = harcama; self.id = id; self.ad = ad; self.ilk = ilk; self.tutar = tutar
        self.varlik = varlik; self.tekrar = tekrar; self.gun = gun
    }

    init(_ k: DuzenliKalem) {
        self.init(harcama: k.kind == "purchase", id: k.id, ad: k.description, ilk: k.nextDate, tutar: k.amount, varlik: k.asset, tekrar: k.repeat)
    }
}

// Özet'teki kart: aylık toplamlar ve sıradaki dört tekrar; "Tümü" tam liste
struct DuzenliKarti: View {
    @State private var hedef: TekrarHedefi?

    var body: some View {
        Okunan(tool: "list_recurring", key: "ozet") { (l: DuzenliListesi) in
            if !l.items.isEmpty {
                Kart {
                    KartBasligi(baslik: L("Düzenli"), alt: nil) {
                        NavigationLink(L("Tümü ({0})", l.count)) { DuzenliEkrani() }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Tema.metin2)
                    }
                    if let t = DuzenliToplam.metin(l) { Text(t).font(.footnote).foregroundStyle(Tema.metin2) }
                    SatirListesi(veri: Array(l.items.prefix(4))) { k in
                        DuzenliSatiri(k: k).contentShape(Rectangle()).onTapGesture { hedef = TekrarHedefi(k) }
                    }
                }
            }
        }
        .tekrarIslemleri($hedef)
    }
}

enum DuzenliToplam {
    // "aylık gelir ₺50.000 · aylık gider ₺20.230 · net +₺29.770"
    static func metin(_ l: DuzenliListesi) -> String? {
        var p: [String] = []
        if l.incomeTry > 0.004 { p.append(L("aylık gelir {0}", Bicim.tl(l.incomeTry, fraction: false))) }
        if l.spendingTry > 0.004 { p.append(L("aylık gider {0}", Bicim.tl(l.spendingTry, fraction: false))) }
        if l.incomeTry > 0.004 && l.spendingTry > 0.004 {
            p.append(L("net {0}", Bicim.isaret(l.netTry < 0 ? "−" : "+", Bicim.tl(abs(l.netTry), fraction: false))))
        }
        return p.isEmpty ? nil : p.joined(separator: " · ")
    }
}

// Tam liste: gelirler ve giderler ayrı, her birinde sıradaki önce
struct DuzenliEkrani: View {
    @State private var hedef: TekrarHedefi?

    var body: some View {
        Okunan(tool: "list_recurring", key: "tum") { (l: DuzenliListesi) in
            Sayfa {
                if let t = DuzenliToplam.metin(l) { Text(t).font(.subheadline).foregroundStyle(Tema.metin2).padding(.horizontal, 4) }
                if l.items.isEmpty {
                    Kart { Text(L("Düzenli gelir ya da gider yok")).foregroundStyle(Tema.metin3) }
                }
                ForEach(["in", "out"], id: \.self) { yon in
                    let liste = l.items.filter { $0.direction == yon }
                    if !liste.isEmpty {
                        BolumBasligi(baslik: yon == "in" ? L("Gelirler") : L("Giderler"))
                        Kart(dolgu: 14) {
                            SatirListesi(veri: liste) { k in
                                DuzenliSatiri(k: k).contentShape(Rectangle()).onTapGesture { hedef = TekrarHedefi(k) }
                            }
                        }
                    }
                }
                Text(L("Dokununca: bu seferlik atla, bu tarihten itibaren değiştir ya da bitir."))
                    .font(.footnote).foregroundStyle(Tema.metin3).padding(.horizontal, 4)
            }
        }
        .navigationTitle(L("Düzenli"))
        .navigationBarTitleDisplayMode(.inline)
        .sayfaZemini()
        .tekrarIslemleri($hedef)
    }
}

// Satır: sıradaki günün rozeti, ad (kartlıysa kart), "Ayda bir · 6 gün sonra · son …", tutar
struct DuzenliSatiri: View {
    @EnvironmentObject private var model: Model
    let k: DuzenliKalem

    var body: some View {
        HStack(spacing: 12) {
            TarihRozeti(tarih: k.nextDate)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let c = k.card, c != "Nakit" {
                        Image(systemName: "creditcard").font(.footnote).foregroundStyle(model.kartRengi(c))
                    }
                    Text(k.description).font(.body.weight(.semibold)).lineLimit(1)
                }
                Text(alt).font(.footnote).foregroundStyle(Tema.metin3).lineLimit(2)
            }
            Spacer()
            Text(Bicim.isaret(k.direction == "in" ? "+" : "−", Bicim.amount(k.amount, asset: k.asset)))
                .font(.body.weight(.semibold)).monospacedDigit().fixedSize()
                .foregroundStyle(k.direction == "in" ? Tema.iyi : Tema.tehlike)
        }
    }

    private var alt: String {
        var p: [String] = []
        if let l = k.repeat?.label { p.append(l) }
        p.append(k.startsLater == true ? L("{0} başlıyor", Bicim.day(k.nextDate)) : Bicim.relative(k.nextDate))
        if let s = k.repeat?.lastDate { p.append(L("son {0}", Bicim.day(s))) }
        if let a = k.repeat?.skipped, a.contains(where: { $0 >= Bicim.key(Date()) }) { p.append(L("atlanan var")) }
        return p.joined(separator: " · ")
    }
}

// Tekrar işlemleri: bir hedef seçilince işlem listesi; değiştirme ve bitirme kendi sayfasında, atlama hemen kaydedilir.
// Düzenle: hareket formu ya da harcama formu (kayıt araçtan okunur).
struct TekrarIslemleri: ViewModifier {
    @EnvironmentObject private var model: Model
    @Binding var hedef: TekrarHedefi?
    @State private var degistir: TekrarHedefi?
    @State private var bitir: TekrarHedefi?
    @State private var hareket: Hareket?
    @State private var harcama: Harcama?
    @State private var hata: String?

    func body(content: Content) -> some View {
        content
            .confirmationDialog(hedef?.ad ?? "", isPresented: Binding(get: { hedef != nil }, set: { if !$0 { hedef = nil } }),
                                titleVisibility: .visible, presenting: hedef) { h in
                if let g = atlanacak(h) {
                    Button(L("Bu seferlik atla ({0})", Bicim.day(g))) { atla(h, g) }
                }
                ForEach(geriAlinacak(h), id: \.self) { g in
                    Button(L("{0} geri al", Bicim.day(g))) { atla(h, g, geri: true) }
                }
                Button(L("Bu tarihten itibaren değiştir")) { degistir = h }
                Button(L("Tekrarı bitir")) { bitir = h }
                Button(L("Düzenle")) { duzenle(h) }
            } message: { h in
                Text([h.tekrar?.label, h.tekrar?.nextDate.map { L("sonraki {0}", Bicim.day($0)) }].compactMap { $0 }.joined(separator: " · "))
            }
            .sheet(item: $degistir) { TekrarDegistirFormu(hedef: $0) }
            .sheet(item: $bitir) { h in TekrarBitirFormu(tool: h.tool, id: h.id, ad: h.ad, ilk: h.ilk, tekrar: h.tekrar) }
            .sheet(item: $hareket) { HareketFormu(duzenle: $0) }
            .sheet(item: $harcama) { HarcamaFormu(duzenle: $0) }
            .alert(L("Kaydedilemedi"), isPresented: Binding(get: { hata != nil }, set: { if !$0 { hata = nil } })) {
                Button(L("Tamam"), role: .cancel) {}
            } message: { Text(hata ?? "") }
    }

    // Atlanacak gün: satırın tekrarı (atlanmamışsa) ya da sıradaki
    private func atlanacak(_ h: TekrarHedefi) -> String? {
        if (h.tekrar?.skipped?.count ?? 0) >= 120 { return nil }   // atlama sınırı (tekrar.js MAX_SKIP)
        if let g = h.gun, !(h.tekrar?.skipped ?? []).contains(g) { return g }
        return h.tekrar?.nextDate
    }

    // Geri alınabilecek atlananlar: bugünden ve sonrası (en çok üç; geçmiştekiler web'de ya da asistanla)
    private func geriAlinacak(_ h: TekrarHedefi) -> [String] {
        let bugun = Bicim.key(Date())
        return Array((h.tekrar?.skipped ?? []).filter { $0 >= bugun || $0 == h.gun }.prefix(3))
    }

    private func atla(_ h: TekrarHedefi, _ gun: String, geri: Bool = false) {
        var a: [String: Any] = ["id": h.id, "date": gun]
        if geri { a["undo"] = true }
        do {
            try model.write("skip_repeat", a)
            Analitik.olay(geri ? "repeat_unskipped" : "repeat_skipped", ["kind": h.harcama ? "purchase" : "entry"])
        } catch {
            hata = error.localizedDescription
        }
    }

    private func duzenle(_ h: TekrarHedefi) {
        if h.harcama {
            harcama = try? model.read("get_purchase", ["id": h.id]) as Harcama
        } else {
            let l = try? model.read("list_entries", ["repeating": true, "limit": 1000]) as HareketListesi
            hareket = l?.entries.first { $0.id == h.id }
        }
    }
}

extension View {
    func tekrarIslemleri(_ hedef: Binding<TekrarHedefi?>) -> some View { modifier(TekrarIslemleri(hedef: hedef)) }
}

// "Bu tarihten itibaren değiştir" (update_entry / update_purchase from_date): yeni tutar seçilen günden (ya da sonraki
// ilk tekrarından) başlar; öncekiler eski tutarla kalır. Zam, kira artışı, abonelik fiyatı.
struct TekrarDegistirFormu: View {
    @EnvironmentObject private var model: Model
    @Environment(\.dismiss) private var dismiss
    let hedef: TekrarHedefi
    @State private var tutar = ""
    @State private var tarih = Date()
    @State private var hazir = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L("Yeni tutar"), text: $tutar).keyboardType(.decimalPad)
                    DatePicker(L("Bu tarihten itibaren"), selection: $tarih, displayedComponents: .date).environment(\.locale, Bicim.locale)
                } header: {
                    Text([hedef.ad, hedef.tekrar?.label].compactMap { $0 }.joined(separator: " · "))
                } footer: {
                    Text(L("Önceki tekrarlar {0} olarak kalır; seçtiğin günden sonraki ilk tekrardan yeni tutar geçerli.", Bicim.amount(hedef.tutar, asset: hedef.varlik)))
                }
                HataMetni(text: error)
            }
            .tint(Tema.metin)
            .navigationTitle(L("Bu tarihten itibaren"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Vazgeç")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Kaydet")) { kaydet() }.fontWeight(.semibold).disabled((Bicim.parse(tutar) ?? 0) <= 0)
                }
            }
            .onAppear {
                guard !hazir else { return }
                hazir = true
                tutar = hedef.tutar.formatted(.number.locale(Bicim.locale).grouping(.never).precision(.fractionLength(0...2)))
                tarih = Bicim.date(hedef.gun ?? hedef.tekrar?.nextDate ?? Bicim.key(Date())) ?? Date()
            }
        }
    }

    private func kaydet() {
        do {
            try model.write(hedef.tool, ["id": hedef.id, "amount": Bicim.parse(tutar) ?? 0, "from_date": Bicim.key(tarih)])
            Analitik.olay("repeat_changed_from", ["kind": hedef.harcama ? "purchase" : "entry"])
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

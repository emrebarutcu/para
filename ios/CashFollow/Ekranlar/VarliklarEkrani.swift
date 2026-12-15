import SwiftUI

// Varlıklar: ana para birimi, döviz, gram altın, fon ve hisse (yalnızca Türkiye) bakiyeleri güncel kurla; hareketler
// (get_assets, list_entries; web'deki Varlıklar sekmesi)
struct VarliklarEkrani: View {
    @EnvironmentObject private var model: Model
    @EnvironmentObject private var abonelik: Abonelik

    var body: some View {
        NavigationStack {
            Okunan(tool: "get_assets") { (v: Varliklar) in
                Sayfa {
                    ustKart(v)
                    if abonelik.premium { VarlikSeyriKarti() }
                    else { PremiumKilidi(baslik: L("Varlığın seyri"), aciklama: L("Varlığın, borcun ve özvarlığın aylar içinde nasıl değiştiği."), neden: "net_worth") }
                    let bakiyeler = v.assets.filter { $0.balance != 0 || $0.asset == Bicim.home }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(bakiyeler, id: \.self) { a in varlikKutusu(a) }
                        if v.receivablesTry > 0.004 {
                            kutu(simge: "⇄", ad: L("Alacak"), deger: Bicim.tl(v.receivablesTry), alt: L("kart payları · borç verdiklerin"))
                        }
                    }
                    if !v.holdings.isEmpty {
                        BolumBasligi(baslik: L("Fon ve hisse"))
                        Kart(dolgu: 14) {
                            SatirListesi(veri: v.holdings) { h in pozisyon(h) }
                        }
                    }
                    if let e = v.ratesError ?? v.pricesError {
                        Text(e.hasPrefix("Current rates") ? L("Güncel kurlar alınamadı; toplama yalnızca {0} girdi.", Bicim.homeShort) : L("Bazı fon / hisse fiyatları alınamadı."))
                            .font(.footnote).foregroundStyle(Tema.uyari)
                    }
                    HareketListesiBolumu()
                }
            }
            .navigationTitle(L("Varlıklar"))
            .durumSecici()
            .sayfaZemini()
            .yenilenebilir(model)
            .ekleDugmesi(.varlik)
        }
    }

    // Varlıkların: büyük tutar, borçlar ve borçlar düşünce kalan, bugünkü kurlar
    private func ustKart(_ v: Varliklar) -> some View {
        Kart {
            HStack {
                Text(L("Varlıkların")).font(.subheadline).foregroundStyle(Tema.metin2)
                Spacer()
                if let t = v.rates?.updatedAt, let d = ISO8601DateFormatter().date(from: t) {
                    Text(L("Kur {0}", d.formatted(Bicim.tarih.hour().minute()))).font(.footnote).foregroundStyle(Tema.metin3)
                }
            }
            BuyukTutar(deger: v.totalAssetsTry)
            Ayirici()
            IstatistikSatiri(ogeler: [
                Istatistik(etiket: L("Borçların"), deger: Bicim.tl(v.debtsTry, fraction: false), renk: v.debtsTry > 0 ? Tema.tehlike : Tema.metin),
                Istatistik(etiket: L("Borçlar düşünce"), deger: Bicim.tl(v.netWorthTry, fraction: false)),
            ])
            if let r = v.rates {
                // Gram altın Türkiye'de yaygın; başka ülkede ana para birimine göre yaygın kurlar (dolarda euro, sterlin, Kanada doları)
                let aday = model.marketsAllowed ? ["USD", "EUR", "GAU", "GBP"] : ["USD", "EUR", "GBP", "CAD", "JPY"]
                let kodlar = aday.filter { $0 != Bicim.home && r.values[$0] != nil }.prefix(3)
                if !kodlar.isEmpty {
                    Ayirici()
                    Text(L("Bugünkü kurlar")).font(.footnote.weight(.semibold)).foregroundStyle(Tema.metin3)
                    IstatistikSatiri(ogeler: kodlar.map { k in
                        Istatistik(etiket: ad(k, v), deger: Bicim.tl(r.values[k] ?? 0))
                    })
                }
            }
        }
    }

    private func ad(_ kod: String, _ v: Varliklar) -> String {
        if kod == "GAU" { return L("Gram altın") }
        return Bicim.paraAdi(kod, model.constants?.currencies.first { $0.code == kod }?.name ?? v.assets.first { $0.asset == kod }?.name ?? kod)
    }

    private func varlikKutusu(_ a: Varliklar.Bakiye) -> some View {
        let simge = a.asset == "GAU" ? L("gr") : (model.constants?.currencies.first { $0.code == a.asset }?.symbol ?? String(a.asset.prefix(1)))
        return kutu(simge: simge, ad: Bicim.paraAdi(a.asset, a.name), deger: Bicim.amount(a.balance, asset: a.asset),
                    alt: a.asset != Bicim.home ? a.tryValue.map { "≈ " + Bicim.tl($0) } : nil,
                    renk: a.balance < 0 ? Tema.tehlike : Tema.metin)
    }

    private func kutu(simge: String, ad: String, deger: String, alt: String?, renk: Color = Tema.metin) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(simge).font(.footnote.weight(.bold)).foregroundStyle(Tema.metin2)
                    .frame(width: 28, height: 28)
                    .background(Tema.yuzey2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(ad).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            Text(deger).font(.system(size: 19, weight: .bold)).foregroundStyle(renk).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(alt ?? " ").font(.footnote).foregroundStyle(Tema.metin3).lineLimit(1).monospacedDigit()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { KartZemini(yaricap: 20, golge: 0.05, golgeYaricapi: 10, golgeY: 6) }
    }

    private func pozisyon(_ h: Varliklar.Pozisyon) -> some View {
        HStack(spacing: 12) {
            Text(String(h.ticker.prefix(3))).font(.caption.weight(.bold)).foregroundStyle(Tema.metin2)
                .frame(width: 36, height: 36)
                .background(Tema.yuzey2, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(h.ticker).font(.body.weight(.semibold))
                if let n = h.name { Text(n).font(.footnote).foregroundStyle(Tema.metin3).lineLimit(1) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(h.tryValue.map { Bicim.tl($0) } ?? L("fiyat yok")).font(.body.weight(.semibold)).monospacedDigit()
                HStack(spacing: 4) {
                    Text(Bicim.amount(h.units, asset: h.asset))
                    if let p = h.profitPct { Text(Bicim.percent(p)).foregroundStyle(p >= 0 ? Tema.iyi : Tema.tehlike) }
                }
                .font(.footnote).foregroundStyle(Tema.metin3)
            }
        }
    }
}

// Hareketler (web'deki gibi): olanlar ay ay, hesap özeti gibi: tekrarlayanın her tekrarı kendi gününde (bugüne kadar),
// tek seferlik kendi gününde. Süren tekrarların kendisi Özet → Düzenli'de (DuzenliEkrani). Satır: kişinin baş harfi,
// açıklama, tarih · tekrar, tutar. Dokununca düzenleme; basılı tutunca düzenle, bu tekrarı atla, bu tarihten itibaren
// değiştir, tekrarı bitir, sil.
struct HareketListesiBolumu: View {
    @EnvironmentObject private var model: Model
    @State private var silinecek: Hareket?
    @State private var duzenle: Hareket?
    @State private var bitir: Hareket?
    @State private var degistir: TekrarHedefi?
    @State private var hata: String?
    @State private var limit = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            BolumBasligi(baslik: L("Hareketler"))
            Okunan(tool: "list_entries", args: ["occurrences": true, "limit": limit], key: "\(limit)") { (l: HareketListesi) in
                if l.entries.isEmpty {
                    Kart(dolgu: 14) { Text(L("Hareket yok")).foregroundStyle(Tema.metin3) }
                }
                ForEach(aylar(l.entries), id: \.ay) { g in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(Bicim.month(g.ay)).font(.subheadline.weight(.semibold)).foregroundStyle(Tema.metin2).padding(.horizontal, 4)
                        Kart(dolgu: 14) { SatirListesi(veri: g.liste) { satir($0) } }
                    }
                }
                if l.count > l.entries.count {
                    Button(L("Daha fazla")) { limit += 30 }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Tema.metin2)
                        .frame(maxWidth: .infinity).padding(.top, 4)
                }
            }
        }
        .sheet(item: $duzenle) { HareketFormu(duzenle: $0) }
        .sheet(item: $bitir) { e in
            TekrarBitirFormu(tool: "update_entry", id: e.id, ad: ad(e), ilk: e.firstDate ?? e.date, tekrar: e.repeat)
        }
        .sheet(item: $degistir) { TekrarDegistirFormu(hedef: $0) }
        .confirmationDialog(silinecek.map { $0.repeat != nil ? L("{0} ve bütün tekrarları silinsin mi?", ad($0)) : L("{0} silinsin mi?", ad($0)) } ?? "",
                            isPresented: Binding(get: { silinecek != nil }, set: { if !$0 { silinecek = nil } }), titleVisibility: .visible) {
            // Başlamış ve süren tekrarda (başlamamışın bugüne kadar tekrarı yok: silinir)
            if let e = silinecek, e.repeat?.nextDate != nil, (e.repeat?.processed ?? 0) > 0 {
                Button(L("Bundan sonra tekrarlamasın")) {
                    yaz("update_entry", ["id": e.id, "repeat_until": Bicim.key(Date())])
                    silinecek = nil
                }
            }
            Button(L("Sil"), role: .destructive) {
                if let e = silinecek { try? model.write("delete_entry", ["id": e.id]) }
                silinecek = nil
            }
        }
        .alert(L("Kaydedilemedi"), isPresented: Binding(get: { hata != nil }, set: { if !$0 { hata = nil } })) {
            Button(L("Tamam"), role: .cancel) {}
        } message: { Text(hata ?? "") }
    }

    // Aracın hatası kullanıcıya (sessizce kaybolmasın); başarılıysa true
    @discardableResult
    private func yaz(_ tool: String, _ args: [String: Any]) -> Bool {
        do { try model.write(tool, args); return true } catch { hata = error.localizedDescription; return false }
    }

    private func ad(_ e: Hareket) -> String { e.description.isEmpty ? e.asset : e.description }

    // Ay ay (sıra korunur: en yeni önce)
    private struct AyGrubu { let ay: String; var liste: [Hareket] }
    private func aylar(_ l: [Hareket]) -> [AyGrubu] {
        var out: [AyGrubu] = []
        for e in l {
            let ay = String(e.date.prefix(7))
            if out.last?.ay == ay { out[out.count - 1].liste.append(e) } else { out.append(AyGrubu(ay: ay, liste: [e])) }
        }
        return out
    }

    // Düzenli'de (tekrarın kendisi): "Ayda bir · son 15 Mart 2027", sağda sonraki; Hareketler'de: "15 Kasım · Ayda bir · 3. kez"
    private func satir(_ e: Hareket) -> some View {
        let tekrarin = e.repeat != nil && e.occurrence == nil
        let alt: [String?] = tekrarin
            ? [e.repeat?.label, e.repeat?.lastDate.map { L("son {0}", Bicim.day($0)) }]
            : [Bicim.day(e.date), e.repeat?.label, e.occurrence.map { L("{0}. kez", $0) }]
        return HStack(alignment: .top, spacing: 12) {
            Avatar(ad: e.person, renk: model.kisiRengi(e.person))
            VStack(alignment: .leading, spacing: 3) {
                Text(ad(e)).font(.body.weight(.semibold)).lineLimit(1)
                Text(alt.compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Tema.metin3)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(Bicim.isaret(e.direction == "in" ? "+" : "−", Bicim.amount(e.amount, asset: e.asset)) + (tekrarin ? e.repeat?.birim ?? "" : ""))
                    .font(.body.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(e.direction == "in" ? Tema.iyi : Tema.tehlike)
                if tekrarin, let n = e.repeat?.nextDate {
                    Text(L("sonraki {0}", Bicim.day(n))).font(.footnote).foregroundStyle(Tema.metin3)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { duzenle = e }
        .contextMenu {
            Button(L("Düzenle"), systemImage: "pencil") { duzenle = e }
            if e.repeat != nil {
                // Atlama sınırında (tekrar.js MAX_SKIP) gösterilmez
                if e.occurrence != nil, (e.repeat?.skipped?.count ?? 0) < 120 {
                    Button(L("Bu tekrarı atla"), systemImage: "arrow.uturn.right") {
                        if yaz("skip_repeat", ["id": e.id, "date": e.date]) { Analitik.olay("repeat_skipped", ["kind": "entry"]) }
                    }
                }
                Button(L("Bu tarihten itibaren değiştir"), systemImage: "calendar.badge.clock") {
                    degistir = TekrarHedefi(harcama: false, id: e.id, ad: ad(e), ilk: e.firstDate ?? e.date, tutar: e.amount,
                                            varlik: e.asset, tekrar: e.repeat, gun: e.occurrence != nil ? e.date : nil)
                }
                Button(L("Tekrarı bitir"), systemImage: "stop.circle") { bitir = e }
            }
            Button(L("Sil"), systemImage: "trash", role: .destructive) { silinecek = e }
        }
    }
}

// Tekrarı bitirme (update_entry / update_purchase repeat_until): bundan sonra yok (bugüne kadarkiler kalır), seçilen ayın
// sonunda ya da süresiz. Kayıtta o güne kadarki tekrar sayısı tutulur; geçmiş tekrarlar değişmez.
struct TekrarBitirFormu: View {
    @EnvironmentObject private var model: Model
    @Environment(\.dismiss) private var dismiss
    let tool: String          // update_entry | update_purchase
    let id: String
    let ad: String
    let ilk: String           // ilk tekrarın günü
    let tekrar: TekrarGorunumu?
    var bitti: (() -> Void)? = nil
    @State private var secim = ""     // "bugun" | "YYYY-MM" | "suresiz"
    @State private var error: String?

    private var basladi: Bool { (tekrar?.processed ?? 0) > 0 && tekrar?.nextDate != nil }

    // Seçilebilecek aylar: ilk tekrarın ayından (en çok iki yıl öncesinden) beş yıl sonrasına; kayıttaki son ay da
    private var aylar: [String] {
        let cal = Bicim.takvim
        guard let simdi = Bicim.date(String(Bicim.key(Date()).prefix(7)) + "-01") else { return [] }
        let enErken = cal.date(byAdding: .month, value: -24, to: simdi) ?? simdi
        let bas = max(enErken, Bicim.date(String(ilk.prefix(7)) + "-01") ?? simdi)
        let bitis = cal.date(byAdding: .month, value: 60, to: simdi) ?? simdi
        var out: [String] = []
        var d = bas
        while d <= bitis, let sonraki = cal.date(byAdding: .month, value: 1, to: d) {
            out.append(String(Bicim.key(d).prefix(7)))
            d = sonraki
        }
        if let son = tekrar?.lastDate.map({ String($0.prefix(7)) }), !out.contains(son) { out.append(son); out.sort() }
        return out
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(L("Ne zaman bitsin"), selection: $secim) {
                        if basladi { Text(L("Bundan sonra yok")).tag("bugun") }
                        ForEach(aylar, id: \.self) { ay in Text(L("{0} sonunda", Bicim.month(ay))).tag(ay) }
                        Text(L("Süresiz")).tag("suresiz")
                    }
                    .pickerStyle(.navigationLink)
                } header: {
                    Text([ad, tekrar?.label, tekrar?.lastDate.map { L("son {0}", Bicim.day($0)) } ?? L("süresiz")].compactMap { $0 }.joined(separator: " · "))
                } footer: {
                    Text((tekrar?.processed ?? 0) > 0
                         ? L("Bugüne kadarkiler olduğu gibi kalır; seçtiğin günden sonra tekrarlamaz.")
                         : L("Henüz hiç tekrarlamadı; istemiyorsan silebilirsin."))
                }
                HataMetni(text: error)
            }
            .tint(Tema.metin)
            .navigationTitle(L("Tekrarı bitir"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Vazgeç")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Kaydet")) { kaydet() }.fontWeight(.semibold).disabled(secim.isEmpty)
                }
            }
            .onAppear {
                guard secim.isEmpty else { return }
                secim = tekrar?.lastDate.map { String($0.prefix(7)) } ?? (basladi ? "bugun" : aylar.first ?? "suresiz")
            }
        }
    }

    private func kaydet() {
        var a: [String: Any] = ["id": id]
        switch secim {
        case "suresiz": a["repeat"] = 0
        case "bugun": a["repeat_until"] = Bicim.key(Date())
        // Zaten bittiği ay seçiliyse tam son günü: haftalık / günlük tekrar ay sonuna uzamasın (değiştirmeden Kaydet)
        default: a["repeat_until"] = tekrar?.lastDate.flatMap { $0.hasPrefix(secim) ? $0 : nil } ?? secim
        }
        do {
            try model.write(tool, a)
            Analitik.olay("repeat_ended", ["kind": tool == "update_entry" ? "entry" : "purchase", "choice": secim == "suresiz" || secim == "bugun" ? secim : "month"])
            dismiss()
            bitti?()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// Varlık hareketinin türü: + düğmesinin menüsünden; her biri kendi sade formuyla
enum HareketTuru: String, Identifiable, CaseIterable {
    case gelir, gider, doviz, piyasa
    var id: String { rawValue }
    var baslik: String {
        switch self {
        case .gelir: return L("Gelir")
        case .gider: return L("Nakit gider")
        case .doviz: return L("Döviz / altın")
        case .piyasa: return L("Fon / hisse")
        }
    }
    var simge: String {
        switch self {
        case .gelir: return "arrow.down.circle"
        case .gider: return "arrow.up.circle"
        case .doviz: return "dollarsign.circle"
        case .piyasa: return "chart.line.uptrend.xyaxis"
        }
    }
}

// Varlık hareketi ekleme (add_entry) ve düzenleme (update_entry): gelir (maaş), nakit gider, döviz / altın alış-satış,
// fon / hisse alış-satış
struct HareketFormu: View {
    @EnvironmentObject private var model: Model
    @Environment(\.dismiss) private var dismiss
    var tur: HareketTuru = .gelir
    var duzenle: Hareket? = nil
    var maas = false     // Başlarken'in maaş adımı: "Maaş" yazılı, her ay tekrarlar
    var ornek: [String: String]? = nil   // yalnızca ekran görüntüleri (-galeri): dolu form (amount, price, kind, direction, ticker, kapsam)
    var kisayol: KisayolGeliri? = nil    // "Gelir ekle" kısayolu (Kisayollar.swift; uygulama kilitliyken): verilenler dolu
    @State private var yuklendi = false
    @State private var kind = Bicim.home     // ana para birimi, diğer para birimleri, GAU, FON, BIST
    @State private var ticker = ""
    @State private var direction = "in"
    @State private var amount = ""
    @State private var desc = ""
    @State private var date = Date()
    @State private var monthly = false
    @State private var settle = true
    @State private var price = ""
    @State private var person = ""
    @State private var people: [Kisi] = []
    @State private var error: String?
    @State private var saving = false
    @State private var bitirAcik = false
    @State private var sablonlar: [Motor.Sablon] = []   // ülkenin hazır gelirleri (Hollanda: vakantiegeld…); giderler harcama formunda
    @FocusState private var tutarOdak: Bool
    @State private var kapsam = "all"                  // tekrarlayanı düzenlerken: all | from (bu tarihten itibaren)
    @State private var kapsamTarihi = Date()
    @State private var sablon: Motor.Sablon?            // seçilen hazır kalem: tekrarı (yıllık, 10 kez…) onunla, açıklama değişse de

    private var market: Bool { kind == "FON" || kind == "BIST" }
    private var asset: String { market ? "\(kind):\(ticker.trimmingCharacters(in: .whitespaces).uppercased())" : kind }
    private var gercekTur: HareketTuru {
        if market { return .piyasa }
        if kind != Bicim.home { return .doviz }
        return tur == .gider || (duzenle != nil && direction == "out") ? .gider : .gelir
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if gercekTur == .doviz || gercekTur == .piyasa { Kart { ustSecim } }
                    Kart { tutarBolumu }
                    tekrarBolumu
                    if gercekTur == .doviz { Kart { odemeBolumu } }
                    if !bolunur || people.count > 1 { Kart {
                        if !bolunur {   // bu tarihten itibaren: ilk tarih değişmez, tarihi kapsam seçicide
                            DatePicker(L("Tarih"), selection: $date, displayedComponents: .date)
                                .environment(\.locale, Bicim.locale)
                        }
                        if people.count > 1 {
                            if !bolunur { Ayirici() }
                            FormEtiketi(L("Kimin"))
                            KisiCipleri(kisiler: people, secim: $person)
                        }
                    }
                    .font(.subheadline)
                    .tint(Tema.metin) }
                    HataMetni(text: error)
                    AltKaydet(eksik: eksik, mesgul: saving) { Task { await save() } }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Tema.zemin)
            .navigationTitle(duzenle == nil ? gercekTur.baslik : L("Hareketi düzenle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Vazgeç")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Kaydet")) { Task { await save() } }.fontWeight(.semibold).disabled(!valid || saving)
                }
            }
            .onAppear(perform: hazirla)
            .sheet(isPresented: $bitirAcik) {
                if let e = duzenle {
                    TekrarBitirFormu(tool: "update_entry", id: e.id, ad: desc.isEmpty ? e.asset : desc, ilk: e.firstDate ?? e.date, tekrar: e.repeat) { dismiss() }
                }
            }
        }
    }

    // Döviz / altın: hangisi (sık kullanılanlar çip, gerisi Diğer'de) ve aldım / sattım. Fon / hisse: tür, kod, alış / satış.
    @ViewBuilder private var ustSecim: some View {
        if gercekTur == .doviz {
            FormEtiketi(L("Hangisi"))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sikDovizler) { a in
                        Cip(ad: a.code == "GAU" ? L("Gram altın") : a.code, secili: kind == a.code) { kind = a.code }
                    }
                    Menu {
                        Picker(L("Hangisi"), selection: $kind) {
                            ForEach(dovizler) { a in Text(Bicim.paraAdi(a.code, a.name)).tag(a.code) }
                        }
                    } label: {
                        let diger = sikDovizler.contains { $0.code == kind }
                        Text(diger ? L("Diğer") : kind)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(diger ? Tema.metin : Tema.ustMetin)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(diger ? Tema.yuzey : Tema.metin, in: Capsule())
                            .overlay(Capsule().strokeBorder(Tema.cizgi2, lineWidth: diger ? 1 : 0))
                    }
                }
            }
            SegmentSecici(parcalar: [
                .init(id: "in", ad: L("Aldım"), simge: "arrow.down", renk: Tema.iyi),
                .init(id: "out", ad: L("Sattım"), simge: "arrow.up", renk: Tema.tehlike),
            ], secim: $direction)
        } else {
            SegmentSecici(parcalar: [
                .init(id: "FON", ad: L("Fon (TEFAS)"), simge: "chart.pie"),
                .init(id: "BIST", ad: L("Hisse (BIST)"), simge: "chart.line.uptrend.xyaxis"),
            ], secim: $kind)
            TextField(kind == "FON" ? L("Fon kodu (ör. AFT)") : L("İşlem kodu (ör. THYAO)"), text: $ticker)
                .font(.title2.weight(.bold).monospaced())
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
            SegmentSecici(parcalar: [
                .init(id: "in", ad: L("Alış"), simge: "arrow.down", renk: Tema.iyi),
                .init(id: "out", ad: L("Satış"), simge: "arrow.up", renk: Tema.tehlike),
            ], secim: $direction)
        }
    }

    // Tutar: büyük, gelirde yeşil +, giderde kırmızı −; altında açıklama ve hazır kalemler
    @ViewBuilder private var tutarBolumu: some View {
        switch gercekTur {
        case .gelir, .gider:
            let gelir = gercekTur == .gelir
            TutarGirisi(metin: $amount, simge: Bicim.homeSymbol, isaret: gelir ? "+" : "−", renk: gelir ? Tema.iyi : Tema.tehlike, odak: $tutarOdak)
            Ayirici()
            TextField(gelir ? L("Ne geliri? (ör. Maaş)") : L("Ne için? (ör. Kira)"), text: $desc).font(.title3)
            if duzenle == nil, !sablonlar.isEmpty { sablonSatiri }
        case .doviz:
            TutarGirisi(metin: $amount, simge: dovizSimgesi, sonda: kind == "GAU", isaret: direction == "in" ? "+" : "−",
                        renk: direction == "in" ? Tema.iyi : Tema.tehlike, odak: $tutarOdak)
            if let k = karsilik { Text(k).font(.footnote).foregroundStyle(Tema.metin3).monospacedDigit() }
            Ayirici()
            TextField(L("Açıklama (isteğe bağlı)"), text: $desc)
        case .piyasa:
            FormEtiketi(L("Adet"))
            TutarGirisi(metin: $amount, simge: "", isaret: direction == "in" ? "+" : "−", erisim: L("Adet"),
                        renk: direction == "in" ? Tema.iyi : Tema.tehlike, odak: $tutarOdak)
            Ayirici()
            EtiketliAlan(baslik: L("Birim fiyat ({0}, boşsa bugünkü)", Bicim.homeSymbol), metin: $price)
            if let k = karsilik { Text(k).font(.footnote).foregroundStyle(Tema.metin3).monospacedDigit() }
        }
    }

    // Tekrar: yeni ya da tekrarsız harcamada anahtar; tekrarlayanda etiketi ve "Tekrarı bitir"
    // Tekrarlayan kaydın kartı her türde (döviz maaşı da tekrarlayabilir); yeni kayıtta tekrar anahtarı gelir / giderde
    @ViewBuilder private var tekrarBolumu: some View {
        if let t = duzenle?.repeat {
                Kart {
                    // Her şey tek satıra sığarsa yan yana; sığmazsa (büyük yazı, uzun diller) düğme altta. Düğme bölünmez.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            tekrarOzeti(t).fixedSize()
                            Spacer(minLength: 8)
                            bitirDugmesi
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            tekrarOzeti(t)
                            bitirDugmesi
                        }
                    }
                    if let e = duzenle, (t.processed ?? 0) > 0, t.nextDate != nil {
                        Ayirici()
                        KapsamSecici(kapsam: $kapsam, tarih: $kapsamTarihi, eskiTutar: Bicim.amount(e.amount, asset: e.asset),
                                     ilk: Bicim.date(e.firstDate ?? e.date) ?? Date(), son: t.lastDate.flatMap(Bicim.date))
                    }
                }
        } else if gercekTur == .gelir || gercekTur == .gider {
                Kart {
                    SecenekSatiri(simge: "repeat", renk: gercekTur == .gelir ? Tema.iyi : Tema.tehlike,
                                  baslik: tekrarEtiketi, aciklama: tekrarAlti, acik: $monthly)
                }
        }
    }

    private func tekrarOzeti(_ t: TekrarGorunumu) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "repeat").font(.subheadline.weight(.semibold)).foregroundStyle(Tema.ustMetin)
                .frame(width: 34, height: 34)
                .background(direction == "in" ? Tema.iyi : Tema.tehlike, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(t.label ?? L("Tekrar")).font(.subheadline.weight(.semibold))
                Text([t.lastDate.map { L("son {0}", Bicim.day($0)) } ?? L("süresiz"), t.nextDate.map { L("sonraki {0}", Bicim.day($0)) }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(Tema.metin3)
            }
        }
    }

    private var bitirDugmesi: some View {
        KucukDugme(ad: L("Tekrarı bitir"), simge: "stop.circle") { bitirAcik = true }.fixedSize()
    }

    // Döviz / altın: parası ana para biriminden mi ödendi (aktarım) ve kuru
    @ViewBuilder private var odemeBolumu: some View {
        SecenekSatiri(simge: "arrow.left.arrow.right", renk: Tema.metin2,
                      baslik: direction == "in" ? L("Parasını {0} bakiyemden ödedim", Bicim.homeShort) : L("Karşılığı {0} bakiyeme geçti", Bicim.homeShort),
                      aciklama: settle
                        ? (direction == "in" ? L("Gelir sayılmaz; paran {0}'den dövize / altına geçer.", Bicim.homeShort) : L("Gelir sayılmaz; paran dövizden / altından {0}'ye geçer.", Bicim.homeShort))
                        : L("Kapalıysa {0} ödemeden gelen ya da giden miktar (hediye, döviz maaş).", Bicim.homeShort),
                      acik: $settle)
        if settle {
            Ayirici()
            EtiketliAlan(baslik: L("Kur ({0}, boşsa bugünkü)", Bicim.homeSymbol), metin: $price).font(.subheadline)
        }
    }

    // Döviz formunda sık kullanılanlar: formların varlıkları (sık yabancılar, altın), ana para birimi hariç
    private var sikDovizler: [Sabitler.Varlik] {
        (model.constants?.assets ?? []).filter { $0.code != Bicim.home }
    }

    private var dovizSimgesi: String {
        if kind == "GAU" { return L("gr") }
        let a = (model.constants?.assets ?? []) + (model.constants?.currencies ?? [])
        return a.first { $0.code == kind }?.symbol ?? kind
    }

    // Kur ya da birim fiyat yazılıysa ana para birimindeki karşılığı ("≈ ₺43.250")
    private var karsilik: String? {
        guard let a = Bicim.parse(amount), a > 0, let p = Bicim.parse(price), p > 0 else { return nil }
        if gercekTur == .doviz && !settle { return nil }
        return "≈ " + Bicim.tl(a * p)
    }

    // Hazır kalemler: dokununca açıklama, ilk tarih ve tekrar dolar; tutarı kullanıcı yazar
    private var sablonSatiri: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(sablonlar) { s in
                    SablonDugmesi(sablon: s, secili: sablon?.id == s.id) {
                        // Seçiliye yeniden dokununca bırakılır (tekrar her aya döner)
                        if sablon?.id == s.id { sablon = nil; return }
                        sablon = s
                        desc = s.desc
                        date = Bicim.date(s.date) ?? date
                        monthly = true
                        Analitik.olay("preset_used", ["id": s.id])
                    }
                }
            }
        }
    }

    // Tekrar düğmesinin adı: seçilen hazır kalemin tekrarı ("12 ayda bir"), yoksa her ay
    private var tekrarEtiketi: String {
        guard let s = sablon else { return L("Her ay tekrarla") }
        return s.tekrar
    }
    private var tekrarAlti: String {
        if let s = sablon { return s.hint }
        if gercekTur == .gelir { return L("Maaş gibi düzenli gelirler her ay Nakit grafiğine girer.") }
        return L("Kartla ödenen harcamaları Harcamalar'dan ekle; burası nakit ödemeler için.")
    }

    private var dovizler: [Sabitler.Varlik] {
        let tum = (model.constants?.assets ?? []) + (model.constants?.currencies ?? [])
        var seen = Set<String>()
        return tum.filter { $0.code != Bicim.home && seen.insert($0.code).inserted }
    }

    private func hazirla() {
        people = (try? model.read("list_people") as KisiListesi)?.people ?? []
        if person.isEmpty { person = people.first?.id ?? "ben" }
        guard !yuklendi else { return }
        yuklendi = true
        if let e = duzenle {
            if e.asset.hasPrefix("FON:") || e.asset.hasPrefix("BIST:") {
                kind = String(e.asset.split(separator: ":")[0])
                ticker = String(e.asset.split(separator: ":").last ?? "")
            } else {
                kind = e.asset
            }
            direction = e.direction
            amount = e.amount.formatted(.number.locale(Bicim.locale).grouping(.never).precision(.fractionLength(0...4)))
            desc = e.description
            date = Bicim.date(e.firstDate ?? e.date) ?? Date()   // bir tekrarından açıldıysa da ilk tarih
            monthly = e.repeat != nil
            // Bir tekrarından (Hareketler'deki satır) açıldıysa o gün, yoksa sıradaki tekrar
            kapsamTarihi = Bicim.date(e.occurrence != nil ? e.date : e.repeat?.nextDate ?? "") ?? Date()
            settle = e.settledInTry ?? false
            if let p = e.price { price = p.formatted(.number.locale(Bicim.locale).grouping(.never).precision(.fractionLength(0...4))) }
            if let p = people.first(where: { $0.name == e.person }) { person = p.id }
            ornekUygula()
            return
        }
        if tur == .gelir, !maas { sablonlar = model.motor?.presets(side: "in") ?? [] }
        switch tur {
        case .gelir:
            direction = "in"
            if maas { monthly = true; if desc.isEmpty { desc = L("Maaş") } }
        case .gider: direction = "out"
        case .doviz: kind = sikDovizler.first?.code ?? dovizler.first?.code ?? "USD"
        case .piyasa: kind = "FON"
        }
        if tur != .piyasa, Ornek.galeri == nil, Ornek.tur == nil { tutarOdak = true }   // yeni kayıtta önce tutar
        ornekUygula()
        if let k = kisayol {
            if let t = k.tutar, t > 0 { amount = t.formatted(.number.locale(Bicim.locale).grouping(.never).precision(.fractionLength(0...2))) }
            if let a = k.ad { desc = a }
            if let h = k.herAy { monthly = h }
            if let d = k.tarih { date = d }
            if let p = k.kisi, people.contains(where: { $0.id == p }) { person = p }
            tutarOdak = amount.isEmpty
        }
    }

    private func ornekUygula() {
        guard let o = ornek else { return }
        if let v = o["kind"] { kind = v }
        if let v = o["direction"] { direction = v }
        if let v = o["ticker"] { ticker = v }
        if let v = o["amount"] { amount = v }
        if let v = o["price"] { price = v }
        if let v = o["desc"] { desc = v }
        if let v = o["kapsam"] { kapsam = v }
    }

    private var valid: Bool { eksik == nil }

    // Tekrarı başlamış, süren kayıtta "Bu tarihten itibaren" seçili: kayıt o günden ikiye bölünür
    private var bolunur: Bool { duzenle?.repeat?.nextDate != nil && (duzenle?.repeat?.processed ?? 0) > 0 && kapsam == "from" }

    // Kaydetmek için ne eksik (alttaki düğmede yazar)
    private var eksik: String? {
        if gercekTur == .piyasa && ticker.trimmingCharacters(in: .whitespaces).isEmpty { return kind == "FON" ? L("Fon kodunu yaz") : L("Hisse kodunu yaz") }
        if (Bicim.parse(amount) ?? 0) <= 0 { return gercekTur == .piyasa ? L("Adedi yaz") : L("Tutarı yaz") }
        if (gercekTur == .gelir || gercekTur == .gider) && desc.trimmingCharacters(in: .whitespaces).isEmpty { return L("Açıklamayı yaz") }
        return nil
    }

    private func save() async {
        guard !saving else { return }   // alttaki ve üstteki Kaydet'e art arda dokunmak iki kayıt yazmasın
        saving = true
        defer { saving = false }
        var a: [String: Any] = [
            "asset": asset, "direction": direction, "amount": Bicim.parse(amount) ?? 0,
            "description": desc.trimmingCharacters(in: .whitespaces), "date": Bicim.key(date), "person": person,
        ]
        let tekrarlanabilir = gercekTur == .gelir || gercekTur == .gider
        if tekrarlanabilir && monthly && duzenle?.repeat == nil {
            a["repeat"] = sablon?.repeat ?? 0
            if let n = sablon?.every, n != 1 { a["repeat_every"] = n }
        }
        // Bu tarihten itibaren: kayıt ikiye bölünür; ilk tarih değişmez (araç date ile birlikte almaz)
        if bolunur { a["from_date"] = Bicim.key(kapsamTarihi); a["date"] = nil }
        if gercekTur == .doviz { a["settle"] = settle }
        if let p = Bicim.parse(price), p > 0, market || (gercekTur == .doviz && settle) { a["price"] = p }
        // Fon / hisse kodu ve bugünkü fiyatı Worker'dan (add_entry kodu bunlarla doğrular)
        if market { await model.fetchPrices([asset]) }
        do {
            if let e = duzenle { a["id"] = e.id; try model.write("update_entry", a) } else { try model.write("add_entry", a) }
            Analitik.olay(duzenle == nil ? "entry_added" : "entry_edited", ["type": gercekTur.rawValue, "repeat": monthly, "preset": sablon?.id ?? ""])
            if bolunur { Analitik.olay("repeat_changed_from", ["kind": "entry"]) }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// Hazır kalem düğmesi (gelir formunda gelirler, harcama formunda giderler): adı ve tekrarı
struct SablonDugmesi: View {
    let sablon: Motor.Sablon
    let secili: Bool
    let eylem: () -> Void

    var body: some View {
        Button(action: eylem) {
            VStack(alignment: .leading, spacing: 1) {
                Text(sablon.desc).font(.subheadline.weight(.semibold)).foregroundStyle(Tema.metin).lineLimit(1)
                Text(sablon.tekrar).font(.caption).foregroundStyle(Tema.metin3).lineLimit(1)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(secili ? Tema.yuzey3 : Tema.yuzey2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

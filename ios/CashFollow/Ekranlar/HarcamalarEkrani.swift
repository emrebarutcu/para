import SwiftUI

// Harcamalar: kişiye göre süzme, süren / biten taksitler, arama, ekleme ve silme (list_purchases, add_purchase,
// delete_purchase; web'deki Harcamalar sekmesi). Sağ üstteki filtre düğmesi sıralama ve süzgeçleri alttan açar
// (HarcamaFiltresi).
struct HarcamalarEkrani: View {
    @AppStorage("ipucu.ekstre.gizli") private var ekstreIpucuGizli = false
    @AppStorage(Otomatik.gizliAnahtar) private var otomatikGizli = false
    @EnvironmentObject private var model: Model
    @State private var search = ""
    @State private var kisi = ""                 // "" hepsi, yoksa kişinin kimliği
    @State private var kategori: KategoriSecimi? // kategoriye dokununca liste süzülür
    @State private var bitenler = false
    @State private var gorunum = "liste"           // liste | kategori | etiket
    @State private var silinecek: Harcama?
    @State private var yine: Harcama?            // "Yine": aynı harcama bugünün tarihiyle, form dolu açılır
    @State private var tekrar: TekrarHedefi?     // tekrarlayan: atla, bu tarihten itibaren değiştir, bitir (DuzenliEkrani)
    @State private var filtre = false
    @AppStorage("harcama.sirala") private var sirala = "next_payment"
    @AppStorage("harcama.yon") private var yon = "asc"
    @State private var kart: String?             // kartın kimliği ya da "nakit"
    @State private var tur: String?              // installment | single | repeat | bnpl

    var body: some View {
        NavigationStack {
            Sayfa {
                Okunan(tool: "list_people") { (k: KisiListesi) in
                    if k.people.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                Cip(ad: L("Tümü"), sayi: k.people.reduce(0) { $0 + $1.purchaseCount }, secili: kisi.isEmpty) { kisi = "" }
                                ForEach(k.people) { p in
                                    Cip(ad: p.name, sayi: p.purchaseCount, renk: model.kisiRengi(p.id), secili: kisi == p.id) { kisi = p.id }
                                }
                            }
                        }
                    }
                }
                if search.isEmpty, !model.epostalar.isEmpty { EpostaKarti() }
                // Yeni kurulumda önce kendiliğinden ekleme (Apple Pay, SMS) tanıtılır; ekstre ipucu ondan sonra
                if search.isEmpty, model.epostalar.isEmpty, !otomatikGizli, Otomatik.teklif {
                    OtomatikTeklifi(gizle: {
                        Analitik.olay("auto_add_tip_dismissed")
                        withAnimation { otomatikGizli = true }
                    })
                } else if search.isEmpty, !ekstreIpucuGizli { EkstreIpucu(gizle: { withAnimation { ekstreIpucuGizli = true } }) }
                if search.isEmpty {
                    Secici(secim: $gorunum, ogeler: [("liste", L("Liste")), ("kategori", L("Kategoriler")), ("etiket", L("Etiketler"))])
                }
                if gorunum == "etiket" && search.isEmpty {
                    Okunan(tool: "tag_summary") { (l: EtiketListesi) in EtiketlerKarti(etiketler: l.tags) }
                } else if gorunum == "kategori" && search.isEmpty {
                    Okunan(tool: "spending_by_category", args: ["months": 3]) { (k: KategoriHarcamasi) in
                        KategoriKarti(months: k.months, secili: kategori.map { $0.id }) { k in
                            withAnimation { kategori = k; gorunum = "liste" }
                        }
                    }
                } else {
                    if let ozet = suzgecOzeti {
                        HStack {
                            Text(ozet).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Spacer()
                            Button { withAnimation { kategori = nil; kart = nil; tur = nil } } label: {
                                Label(L("Hepsini göster"), systemImage: "xmark.circle.fill").font(.subheadline)
                            }
                            .foregroundStyle(Tema.metin2)
                        }
                        .padding(.horizontal, 4)
                    }
                    liste(durum: "active", bos: search.isEmpty ? L("Süren harcama yok") : L("Bulunamadı"))
                    Button { withAnimation { bitenler.toggle() } } label: {
                        HStack {
                            Text(L("Biten harcamalar")).font(.subheadline.weight(.semibold))
                            Image(systemName: "chevron.down").font(.caption.weight(.semibold)).rotationEffect(.degrees(bitenler ? 180 : 0))
                            Spacer()
                        }
                        .foregroundStyle(Tema.metin2).padding(.horizontal, 4).padding(.top, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if bitenler { liste(durum: "done", bos: L("Biten harcama yok")) }
                }
            }
            .navigationTitle(L("Harcamalar"))
            .sayfaZemini()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { filtre = true } label: {
                        Image(systemName: suzgecOzeti != nil ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    }
                    .accessibilityLabel(L("Sırala ve süz"))
                }
            }
            .sheet(isPresented: $filtre) {
                HarcamaFiltresi(sirala: $sirala, yon: $yon, kart: $kart, tur: $tur, kategori: $kategori)
            }
            .sheet(item: $yine) { HarcamaFormu(yine: $0) }
            .tekrarIslemleri($tekrar)
            .navigationDestination(for: String.self) { id in HarcamaDetayi(id: id) }
            .navigationDestination(for: EtiketHedefi.self) { EtiketRaporuEkrani(etiket: $0.ad) }
            .searchable(text: $search, prompt: Text(L("Ara")))
            .yenilenebilir(model)
            .ekleDugmesi(.harcama)
            .confirmationDialog(silinecek.map { L("{0} ve bütün taksitleri silinsin mi?", $0.description) } ?? "",
                                isPresented: Binding(get: { silinecek != nil }, set: { if !$0 { silinecek = nil } }), titleVisibility: .visible) {
                Button(L("Sil"), role: .destructive) {
                    if let p = silinecek { try? model.write("delete_purchase", ["id": p.id]) }
                    silinecek = nil
                }
            }
        }
    }

    private func liste(durum: String, bos: String) -> some View {
        Okunan(tool: "list_purchases", args: args(durum),
               key: "\(durum)|\(search)|\(kisi)|\(kategori?.id ?? "-")|\(kategori == nil)|\(sirala)|\(yon)|\(kart ?? "-")|\(tur ?? "-")") { (l: HarcamaListesi) in
            if l.purchases.isEmpty {
                Kart { Text(bos).foregroundStyle(Tema.metin3) }
            } else {
                Kart(dolgu: 14) {
                    SatirListesi(veri: l.purchases) { p in
                        NavigationLink(value: p.id) { HarcamaSatiri(p: p) }
                            .buttonStyle(.plain)
                            // Mağaza görüntüsü: ilk üç harcama büyütülür
                            .vitrinOdagi("harcamalar", parca: "\(p.id)", acik: durum == "active" && l.purchases.prefix(3).contains { $0.id == p.id })
                            .contextMenu {
                                if p.date != nil, p.asset == Bicim.home { Button(L("Yine"), systemImage: "arrow.counterclockwise") { yine = p } }
                                if p.repeat != nil, let ilk = p.date {
                                    Button(L("Tekrar: atla, değiştir, bitir"), systemImage: "repeat") {
                                        tekrar = TekrarHedefi(harcama: true, id: p.id, ad: p.description, ilk: ilk, tutar: p.total, varlik: p.asset, tekrar: p.repeat)
                                    }
                                }
                                Button(L("Sil"), systemImage: "trash", role: .destructive) { silinecek = p }
                            }
                    }
                }
            }
        }
    }

    private func args(_ durum: String) -> [String: Any] {
        var a: [String: Any] = ["status": durum, "limit": 500]
        if !search.trimmingCharacters(in: .whitespaces).isEmpty { a["search"] = search }
        if !kisi.isEmpty { a["person"] = kisi }
        if let k = kategori { a["category"] = k.id.map { $0 as Any } ?? NSNull() }
        if let kart { a["card"] = kart }
        if let tur { a["kind"] = tur }
        a["sort"] = sirala
        a["order"] = yon
        return a
    }

    // Seçili süzgeçler tek satırda: "Bonus · Taksitli · Market"; yoksa nil
    private var suzgecOzeti: String? {
        var parca: [String] = []
        if let kart {
            parca.append(kart == "nakit" ? L("Nakit") : ((try? model.read("list_cards") as KartListesi)?.cards.first { $0.id == kart }?.name ?? kart))
        }
        if let tur { parca.append(HarcamaFiltresi.turAdi(tur, bnplAdi: model.bnplAdi)) }
        if let k = kategori { parca.append(k.ad) }
        return parca.isEmpty ? nil : parca.joined(separator: " · ")
    }
}

// Banka e-postalarından kendiliğinden eklenemeyenler (kart tanımlı değil, tutar okunamadı…; web'deki inboxPanel):
// Ekle formu doldurur, Göster e-postanın metnini açar, Yok say işlendi yapar. Kartı bilinmeyen harcamada "•••• 1234 hangi
// kartın?" sorulur (seçilen karta son 4 hane yazılır, bu hanedeki bekleyenler kendiliğinden eklenir). Apple Pay
// işleminde Cüzdan'daki kartın adı sorulur ("“Bonus” hangi kartın?", nakit de seçilebilir): cevap telefonda saklanır,
// bu karttan sonrakiler kendiliğinden eklenir (Cuzdan.swift). Gmail yönlendirme onayı ve bankanın adres doğrulaması
// harcama değildir: Onayla bağlantıyı açar, Gmail'in onay kodu kopyalanabilir.
struct EpostaKarti: View {
    @EnvironmentObject private var model: Model
    @State private var acik: Int?
    @State private var taslak: Eposta?
    @State private var kartlar: [KartGorunumu] = []
    @State private var soru: KartSorusu?
    @State private var kopyalandi: Int?
    @State private var hata: String?

    // Seçilen kartın başka bir son 4 hanesi var: değiştir mi, yalnızca bu harcama mı
    struct KartSorusu: Identifiable {
        let e: Eposta
        let kart: KartGorunumu
        var id: String { "\(e.emailId)-\(kart.id)" }
    }

    var body: some View {
        Kart(dolgu: 14) {
            // Banka e-postaları ve telefona gelen banka mesajları (SMS) aynı listede
            KartBasligi(baslik: L("Bankadan gelenler"), alt: L("{0} onay bekliyor", model.epostalar.count)) { EmptyView() }
            HataMetni(text: hata)
            SatirListesi(veri: model.epostalar) { e in satir(e) }
        }
        .sheet(item: $taslak) { HarcamaFormu(eposta: $0) }
        .task(id: model.revision) { kartlar = (try? model.read("list_cards") as KartListesi)?.cards ?? [] }
        .confirmationDialog(soru.map { L("{0} kartının son 4 hanesi {1}.", $0.kart.name, $0.kart.last4 ?? "") } ?? "",
                            isPresented: Binding(get: { soru != nil }, set: { if !$0 { soru = nil } }), titleVisibility: .visible, presenting: soru) { q in
            Button(L("Son 4 haneyi {0} yap", q.e.parsed.cardLast4 ?? "")) { karta(q.e, q.kart, son4Yaz: true) }
            Button(L("Yalnızca bu harcamayı ekle")) { karta(q.e, q.kart, son4Yaz: false) }
            Button(L("Vazgeç"), role: .cancel) {}
        } message: { _ in
            Text(L("Kart yenilendiyse son 4 haneyi değiştir; sonraki harcamalar da bu karta eklenir."))
        }
    }

    private func satir(_ e: Eposta) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if e.kind == "verification", let v = e.verification { dogrulama(e, v) } else { harcama(e) }
            if acik == e.id, let b = e.body {
                Text(Self.baglantili(b)).font(.footnote).foregroundStyle(Tema.metin2).textSelection(.enabled).padding(.top, 4)
            }
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder private func harcama(_ e: Eposta) -> some View {
        Text(e.parsed.merchant ?? e.subject ?? Self.kaynakAdi(e))
            .font(.body.weight(.semibold)).foregroundStyle(Tema.metin).lineLimit(2)
        let bilgi = [tutar(e.parsed), e.parsed.date.map { Bicim.day($0) }, (e.parsed.installments ?? 1) > 1 ? L("{0} taksit", e.parsed.installments ?? 1) : nil]
            .compactMap { $0 }
        if !bilgi.isEmpty { Text(bilgi.joined(separator: " · ")).font(.footnote).monospacedDigit().foregroundStyle(Tema.metin2) }
        // Okunan ama kartı bulunamayan harcama (tools.js emailItem): kart sorulur
        let sor = (e.needsReview?.hasPrefix("No card with last4") == true || e.needsReview == "Card could not be read") && !kartlar.isEmpty
        let cuzdan = e.needsReview == "Wallet card not matched"
        if cuzdan {
            // Apple Pay: Cüzdan'daki kart hangi CashFollow kartı ya da nakit (banka kartı); bir kez sorulur
            Text(e.walletCard.map { L("Apple Pay · “{0}” hangi kartın?", $0) } ?? L("Hangi kartla?"))
                .font(.footnote.weight(.semibold)).foregroundStyle(Tema.metin).padding(.top, 2)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(kartlar) { k in
                        Button(k.last4.map { "\(k.name) · \($0)" } ?? k.name) { cuzdanKarta(e, k.id) }
                            .buttonStyle(.bordered).font(.subheadline)
                    }
                    Button(L("Nakit / banka kartı")) { cuzdanKarta(e, "nakit") }
                        .buttonStyle(.bordered).font(.subheadline)
                }
            }
        } else if sor {
            Text(e.parsed.cardLast4.map { L("•••• {0} hangi kartın?", $0) } ?? L("Hangi kartla?"))
                .font(.footnote.weight(.semibold)).foregroundStyle(Tema.metin).padding(.top, 2)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(kartlar) { k in
                        Button(k.last4.map { "\(k.name) · \($0)" } ?? k.name) { sec(e, k) }
                            .buttonStyle(.bordered).font(.subheadline)
                    }
                }
            }
        } else if let n = Self.neden(e.needsReview, e.parsed) {
            Text(n).font(.footnote).foregroundStyle(Tema.uyari)
        }
        if let s = e.sender { Text(s).font(.caption).foregroundStyle(Tema.metin3).lineLimit(1) }
        HStack(spacing: 16) {
            Button(L("Ekle")) { taslak = e }.fontWeight(sor || cuzdan ? .regular : .semibold)
            Button(acik == e.id ? L("Gizle") : L("Göster")) { withAnimation { acik = acik == e.id ? nil : e.id } }
            Button(L("Yok say")) { Task { await model.epostaBitti(e.emailId) } }
            Spacer()
        }
        .font(.subheadline).foregroundStyle(Tema.metin).padding(.top, 4)
    }

    @ViewBuilder private func dogrulama(_ e: Eposta, _ v: Eposta.Dogrulama) -> some View {
        Text(v.gmail ? L("Gmail yönlendirme onayı") : L("Adres doğrulama")).font(.body.weight(.semibold)).foregroundStyle(Tema.metin)
        Text(v.gmail ? L("{0} bankanın e-postalarını buraya iletmek istiyor. Onayla'ya dokun; Gmail sayfası açılır.", v.from ?? L("Gmail hesabın"))
                     : L("Bankan bu adresi doğrulamanı istiyor. Onayla'ya dokun; bankanın sayfası açılır."))
            .font(.footnote).foregroundStyle(Tema.metin2)
        if let kod = v.code {
            HStack {
                Text(kod).font(.title3.weight(.semibold)).monospacedDigit().textSelection(.enabled)
                Spacer()
                Button(kopyalandi == e.emailId ? L("Kopyalandı") : L("Kodu kopyala")) {
                    UIPasteboard.general.string = kod
                    kopyalandi = e.emailId
                }
                .font(.subheadline)
            }
            .padding(10)
            .background(Tema.yuzey2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.top, 4)
        }
        if let s = e.sender { Text(s).font(.caption).foregroundStyle(Tema.metin3).lineLimit(1) }
        HStack(spacing: 16) {
            if let l = v.link.flatMap(URL.init(string:)) { Link(L("Onayla"), destination: l).fontWeight(.semibold) }
            Button(L("Onayladım")) { Task { await model.epostaBitti(e.emailId) } }
            Button(acik == e.id ? L("Gizle") : L("Göster")) { withAnimation { acik = acik == e.id ? nil : e.id } }
            Spacer()
        }
        .font(.subheadline).foregroundStyle(Tema.metin).padding(.top, 4)
    }

    // Kartın başka bir son 4 hanesi varsa sorulur; yoksa e-postadaki hane karta yazılır (hane yoksa yalnızca bu harcama)
    private func sec(_ e: Eposta, _ k: KartGorunumu) {
        if e.parsed.cardLast4 != nil, let l = k.last4, !l.isEmpty { soru = KartSorusu(e: e, kart: k); return }
        karta(e, k, son4Yaz: e.parsed.cardLast4 != nil)
    }

    private func karta(_ e: Eposta, _ k: KartGorunumu, son4Yaz: Bool) {
        Task {
            do {
                try await model.epostaKarta(e, kart: k, son4Yaz: son4Yaz)
                hata = nil
                Analitik.olay("inbox_card_assigned", ["set_last4": son4Yaz])
            } catch {
                hata = error.localizedDescription
            }
        }
    }

    // Apple Pay: seçilen kart (ya da "nakit") Cüzdan'daki bu karta eşlenir; bu karttan bekleyenler eklenir
    private func cuzdanKarta(_ e: Eposta, _ kart: String) {
        Task {
            do {
                try await model.cuzdanKarta(e, kart: kart)
                hata = nil
                Analitik.olay("wallet_card_assigned", ["cash": kart == "nakit"])
            } catch {
                hata = error.localizedDescription
            }
        }
    }

    // Satırın kaynağı (işyeri okunamadıysa başlık)
    static func kaynakAdi(_ e: Eposta) -> String {
        switch e.source {
        case "sms": return L("Banka mesajı")
        case "wallet": return "Apple Pay"
        default: return L("Banka e-postası")
        }
    }

    private func tutar(_ o: Eposta.Okunan) -> String? {
        guard let t = o.amount else { return nil }
        return o.currency == nil || o.currency == Bicim.home ? Bicim.tl(t) : "\(t.formatted(.number.locale(Bicim.locale))) \(o.currency ?? "")"
    }

    // tools.js emailItem'in nedeni (kart için İngilizce, okuma için eposta.js'in Türkçesi) uygulamanın dilinde
    static func neden(_ r: String?, _ o: Eposta.Okunan) -> String? {
        guard let r else { return nil }
        if r.hasPrefix("No card with last4"), let l = o.cardLast4 { return L("•••• {0} ile biten kart tanımlı değil", l) }
        if r == "Card could not be read" { return L("Kart okunamadı") }
        if r.hasPrefix("Yabancı para"), let c = o.currency { return L("Yabancı para ({0})", c) }
        switch r {
        case "Tutar okunamadı": return L("Tutar okunamadı")
        case "Tarih okunamadı": return L("Tarih okunamadı")
        case "İade / iptal bildirimi": return L("İade / iptal bildirimi")
        case "Gmail forwarding confirmation": return L("Gmail yönlendirme onayı")
        case "Address verification": return L("Adres doğrulama")
        case "Test e-mail": return L("Deneme e-postası")
        // Banka mesajı (eposta.js sms, tools.js smsItem)
        case "Not sure this is a purchase": return L("Harcama olduğundan emin olunamadı")
        case "Amount could not be confirmed": return L("Tutar doğrulanamadı")
        case "Looks like a purchase already added": return L("Bu harcama eklenmiş görünüyor")
        // Apple Pay (tools.js walletItem)
        case "Wallet card not matched": return L("Cüzdan'daki kart eşlenmedi")
        default: return r
        }
    }

    // Metindeki bağlantılar dokunulabilir
    private static func baglantili(_ s: String) -> AttributedString {
        var out = AttributedString(s)
        guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return out }
        for m in d.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let url = m.url, let r = Range(m.range, in: s),
                  let a = AttributedString.Index(r.lowerBound, within: out), let b = AttributedString.Index(r.upperBound, within: out) else { continue }
            out[a..<b].link = url
        }
        return out
    }
}

// Seçilen kategori: id (kategorisizler için nil) ve adı
struct KategoriSecimi: Equatable {
    let id: String?
    let ad: String
}

// Web'deki harcama satırı: başta kişinin baş harfi (tek kişilik kullanımda kategorinin simgesi), ad, kart · tarih,
// taksit · kategori; sağda aylık tutar ve kalan, taksitliyse ilerleme çubuğu
struct HarcamaSatiri: View {
    @EnvironmentObject private var model: Model
    let p: Harcama

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if model.tekKisi { KategoriSimgesi(kategori: p.category) } else { Avatar(ad: p.person, renk: model.kisiRengi(p.personId)) }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(p.description).font(.body.weight(.semibold)).foregroundStyle(Tema.metin).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(tutar).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Tema.metin)
                }
                HStack(spacing: 5) {
                    Image(systemName: p.cardId == nil ? "banknote" : "creditcard").font(.caption)
                        .foregroundStyle(p.cardId.map { model.kartRengi($0) } ?? Tema.nakit)
                    Text([Bicim.kartAdi(p.card), p.date.map { Bicim.day($0) }].compactMap { $0 }.joined(separator: " · ")).lineLimit(1)
                    Spacer(minLength: 6)
                    if let sag = sagAlt { Text(sag).monospacedDigit() }
                }
                .font(.footnote).foregroundStyle(Tema.metin3)
                let plan = p.bnpl.map(\.planAdi) ?? p.bonus?.name ?? p.repeat?.label ?? (p.installments > 1 ? L("{0} taksit", p.installments) : L("Peşin"))
                Text([plan, p.categoryName].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Tema.metin3)
                if let t = p.tags, !t.isEmpty {
                    Text(t.map { "#" + $0 }.joined(separator: " ")).font(.footnote.weight(.medium)).foregroundStyle(Tema.metin2).lineLimit(1)
                }
                if p.installments > 1, p.repeat == nil {
                    let odenen = p.bnpl?.paid ?? p.paidInstallments   // Pay in 4: çekilen ödemeler
                    HStack(spacing: 8) {
                        Doluluk(used: Double(odenen), limit: Double(p.installments), renk: Tema.metin2, erisim: L("{0}/{1} ödendi", odenen, p.installments))
                            .frame(width: 90)
                        Text(L("{0}/{1} ödendi", odenen, p.installments)).font(.caption).foregroundStyle(Tema.metin3)
                    }
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var tutar: String {
        if p.bnpl != nil || p.bonus != nil { return Bicim.amount(p.total, asset: p.asset) }   // Pay in 4, bonus: fiyat (ödemeler aylık değil)
        if let t = p.repeat { return Bicim.amount(p.perInstallment, asset: p.asset) + t.birim }
        if p.installments > 1 { return Bicim.amount(p.perInstallment, asset: p.asset) + L("/ay") }
        return Bicim.amount(p.total, asset: p.asset)
    }

    private var sagAlt: String? {
        if p.status == "done" { return "bitti" }
        if p.repeat != nil, let n = p.repeat?.nextDate { return L("sonraki {0}", Bicim.day(n)) }
        if let b = p.bnpl { return b.owedToProvider > 0.004 ? L("kalan {0}", Bicim.amount(b.owedToProvider, asset: p.asset)) : nil }
        if p.bonus != nil, let n = p.nextPayment { return L("bonus {0}", Bicim.day(n.date)) }   // sıradaki bonus günü
        if p.installments > 1 { return L("kalan {0}", Bicim.amount(p.remainingAmount, asset: p.asset)) }
        if let n = p.nextPayment { return Bicim.relative(n.date) }
        return nil
    }
}

// Harcamanın bütün taksitleri (get_purchase)
struct HarcamaDetayi: View {
    @EnvironmentObject private var model: Model
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var confirm = false
    @State private var duzenle: Harcama?
    @State private var yine: Harcama?
    @State private var tekrar: TekrarHedefi?

    var body: some View {
        Okunan(tool: "get_purchase", args: ["id": id], key: id) { (p: Harcama) in
            Sayfa {
                Kart {
                    HStack(spacing: 12) {
                        Avatar(ad: p.person, renk: model.kisiRengi(p.personId), boyut: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.description).font(.title3.weight(.bold))
                            Text([p.person, Bicim.kartAdi(p.card)].joined(separator: " · ")).font(.subheadline).foregroundStyle(Tema.metin3)
                        }
                    }
                    BuyukTutar(deger: p.total, boyut: 40)
                    Ayirici()
                    if let b = p.bnpl {
                        IstatistikSatiri(ogeler: [
                            Istatistik(etiket: L("2 haftada bir"), deger: Bicim.amount(b.perPayment, asset: p.asset)),
                            Istatistik(etiket: L("Ödenen"), deger: "\(b.paid)/\(b.payments)"),
                            Istatistik(etiket: L("{0} kalan", b.name), deger: Bicim.amount(b.owedToProvider, asset: p.asset)),
                        ])
                    } else if let b = p.bonus {
                        IstatistikSatiri(ogeler: [
                            Istatistik(etiket: b.name, deger: Bicim.amount(b.payments > 1 ? p.perInstallment : p.total, asset: p.asset)),
                            Istatistik(etiket: L("Ödenen"), deger: "\(p.paidInstallments)/\(p.installments)"),
                            Istatistik(etiket: L("Kalan"), deger: Bicim.amount(p.remainingAmount, asset: p.asset)),
                        ])
                    } else {
                        IstatistikSatiri(ogeler: [
                            Istatistik(etiket: p.repeat != nil ? L("Her ay") : L("Taksit"), deger: p.installments > 1 || p.repeat != nil ? Bicim.amount(p.perInstallment, asset: p.asset) : L("Peşin")),
                            Istatistik(etiket: L("Ödenen"), deger: p.repeat != nil ? "—" : "\(p.paidInstallments)/\(p.installments)"),
                            Istatistik(etiket: L("Kalan"), deger: Bicim.amount(p.remainingAmount, asset: p.asset)),
                        ])
                    }
                }
                Kart {
                    VStack(spacing: 10) {
                        if let d = p.date { Satir(title: L("Tarih"), value: Bicim.day(d)) }
                        if let c = p.categoryName { Satir(title: L("Kategori"), value: c) }
                        // Etiket: dokununca etiketin raporu
                        ForEach(p.tags ?? [], id: \.self) { t in
                            NavigationLink(value: EtiketHedefi(ad: t)) {
                                HStack {
                                    Text(L("Etiket")).foregroundStyle(Tema.metin2)
                                    Spacer()
                                    Text("#" + t).foregroundStyle(Tema.metin)
                                    Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(Tema.metin3)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        if let cut = p.statementCutoff { Satir(title: L("Ekstre kesimi"), value: Bicim.day(cut)) }
                        if let t = p.repeat, let r = t.label {
                            Satir(title: L("Tekrar"), value: [r, t.lastDate.map { L("son {0}", Bicim.day($0)) }].compactMap { $0 }.joined(separator: " · "))
                        }
                        if let b = p.bnpl {
                            Satir(title: L("Şimdi al sonra öde"), value: "\(b.name) · Pay in \(b.payments)")
                            if let n = b.nextCharge { Satir(title: L("Sıradaki çekim"), value: "\(Bicim.day(n.date)) · \(Bicim.amount(n.amount, asset: p.asset))") }
                        }
                        if let b = p.bonus { Satir(title: L("Bonus ödemesi"), value: b.name) }
                    }
                    .font(.subheadline)
                }
                if let odemeler = p.payments, !odemeler.isEmpty {
                    Kart(dolgu: 14) {
                        KartBasligi(L("Ödemeler"))
                        SatirListesi(veri: odemeler) { x in
                            HStack(spacing: 12) {
                                TarihRozeti(tarih: x.date)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(x.bonus.map { L($0 == "summer" ? "Yaz bonusu" : "Kış bonusu") } ?? (p.bnpl != nil ? L("{0}. ödeme", x.no) : L("{0}. taksit", x.no))).font(.body.weight(.semibold))
                                    Text(x.paid ? L("ödendi") : Bicim.relative(x.date)).font(.footnote).foregroundStyle(Tema.metin3)
                                }
                                Spacer()
                                Text(Bicim.amount(x.amount, asset: p.asset)).font(.body.weight(.semibold)).monospacedDigit()
                                    .foregroundStyle(x.paid ? Tema.metin3 : Tema.metin)
                                Image(systemName: x.paid ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(x.paid ? Tema.iyi : Tema.cizgi2)
                            }
                        }
                    }
                }
                // Aynı harcamayı bugünün tarihiyle yeniden ekle (market, benzin, kahve): form dolu açılır
                if p.date != nil, p.asset == Bicim.home {
                    Button { yine = p } label: {
                        Label(L("Yine ekle"), systemImage: "arrow.counterclockwise").font(.body.weight(.semibold)).foregroundStyle(Tema.metin)
                            .frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(Tema.yuzey, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                // Tekrarlayan harcama (kira, abonelik): bu seferlik atla, bu tarihten itibaren değiştir, bitir (Özet → Düzenli'deki
                // işlemler); geçmiştekiler kalır
                if p.repeat != nil, let ilk = p.date {
                    Button {
                        tekrar = TekrarHedefi(harcama: true, id: p.id, ad: p.description, ilk: ilk, tutar: p.total, varlik: p.asset, tekrar: p.repeat)
                    } label: {
                        Label(L("Tekrar: atla, değiştir, bitir"), systemImage: "repeat").font(.body.weight(.semibold)).foregroundStyle(Tema.metin)
                            .frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(Tema.yuzey, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                Button(role: .destructive) { confirm = true } label: {
                    Text(L("Harcamayı sil")).font(.body.weight(.semibold)).foregroundStyle(Tema.tehlike)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(Tema.yuzey, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .navigationTitle(p.description)
            .toolbar {
                // Excel'den gelen tarihsiz kayıt web'de düzenlenir (kalan taksitler ve ilk ödeme ayı)
                if p.date != nil {
                    ToolbarItem(placement: .primaryAction) { Button(L("Düzenle")) { duzenle = p } }
                }
            }
            .sheet(item: $duzenle) { HarcamaFormu(duzenle: $0) }
            .sheet(item: $yine) { HarcamaFormu(yine: $0) }
            .tekrarIslemleri($tekrar)
            .confirmationDialog(L("{0} ve bütün taksitleri silinsin mi?", p.description), isPresented: $confirm, titleVisibility: .visible) {
                Button(L("Sil"), role: .destructive) {
                    try? model.write("delete_purchase", ["id": id])
                    dismiss()
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

// Yeni harcama (add_purchase) ya da düzenleme (update_purchase). Tutar en üstte; kart ve taksit çiplerle; "her ay"
// abonelik / kira için. Yeni harcamada "Alabilir miyim?" önizlemesi (simulate_purchase): ilk ödeme, o ayın ödemesi
// önce → sonra, boşta kalan nakit, kalan limit ve ilk ödemesi en geç gelen kart önerisi.
// Yazdırmamak için: adın altında işyeri önerileri (önceki harcamalardan; dokununca kartı, taksit sayısı ve kategorisi
// de dolar), "Yine" (aynı harcama bugünün tarihiyle) ve + düğmesindeki son işyerleri. Kaydedince form sessizce
// kapanmaz: üstte kısa bir bant ilk ödeme gününü ve o ayın ödemesinin nasıl değiştiğini söyler (Bant).
struct HarcamaFormu: View {
    @EnvironmentObject private var model: Model
    @EnvironmentObject private var abonelik: Abonelik
    @Environment(\.dismiss) private var dismiss
    var duzenle: Harcama? = nil
    var ornek: (tutar: String, ad: String, taksit: Int)? = nil   // yalnızca ekran görüntüleri (-galeri 3)
    var eposta: Eposta? = nil   // onay bekleyen banka e-postasından önceden doldurulur
    var yine: Harcama? = nil    // "Yine": bu harcamanın adı, tutarı, kartı, taksidi ve kategorisiyle; tarih bugün
    var isyeri: Isyeri? = nil   // + düğmesindeki son işyeri: adı, kartı, taksidi ve kategorisi dolu; tutar yazılır
    var kisayol: KisayolHarcamasi? = nil   // "Harcama ekle" kısayolu (Kisayollar.swift): verilen tutar, ad ve taksit dolu
    var ornekKapsam = false     // yalnızca ekran görüntüleri (-galeri 28): tekrarlayanda "Bu tarihten itibaren" açık
    @AppStorage("harcama.sonKart") private var sonKart = ""
    @AppStorage("harcama.sonBnpl") private var sonBnpl = "klarna"
    @State private var bnpl = false            // şimdi al sonra öde: sağlayıcının planı (Pay in 4 ya da 3 aylık; para.js features)
    @State private var taksitli = false        // taksidin ikinci planda olduğu ülkede taksit seçimi açık mı
    @State private var bonus = 0               // bonus ödemesi (Japonya): 0 yok, 1 tek bonus, 2 iki bonusa bölünmüş
    @State private var saglayici = "klarna"
    @State private var yuklendi = false
    @State private var desc = ""
    @State private var amount = ""
    @State private var count = 1
    @State private var tekrar = false
    @State private var date = Date()
    @State private var card = "nakit"
    @State private var person = ""
    @State private var category = ""
    @State private var etiketler: [String] = []           // harcamanın etiketleri (EtiketlerEkrani.swift)
    @State private var yeniEtiket = ""
    @State private var bilinenEtiketler: [EtiketListesi.Etiket] = []
    @State private var etiketKilidi = false              // ücretsiz sürümde yeni etiket: ödeme ekranı (tags)
    @State private var cards: [KartGorunumu] = []
    @State private var people: [Kisi] = []
    @State private var preview: HarcamaSonucu?
    @State private var sim: Simulasyon?
    @State private var error: String?
    @State private var oneriler: [Isyeri] = []   // adın altındaki işyeri önerileri
    @State private var sablonlar: [Motor.Sablon] = []   // ülkenin hazır giderleri (Hollanda: huur, zorgverzekering…; para.js presets)
    @State private var sablon: Motor.Sablon?            // seçilen hazır gider: nakit, tekrarıyla (10 kez, 3 ayda bir…)
    @State private var kaynak = "manual"         // ölçüm: manual | suggestion | repeat | email | sms | wallet | preset
    @FocusState private var tutarOdak: Bool
    @State private var kapsam = "all"           // tekrarlayanı düzenlerken: all | from (bu tarihten itibaren)
    @State private var kapsamTarihi = Date()

    private let taksitler = [1, 2, 3, 6, 9, 12]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Kart {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(Bicim.homeSymbol).font(.system(size: 28, weight: .semibold)).foregroundStyle(Tema.metin3)
                            TextField(L("0"), text: $amount)
                                .font(.system(size: 40, weight: .bold)).monospacedDigit()
                                .keyboardType(.decimalPad)
                                .focused($tutarOdak)
                        }
                        Ayirici()
                        TextField(L("Ne alındı? (ör. Migros)"), text: $desc).font(.title3)
                            .submitLabel(.done)
                            .onSubmit(tekSatir)
                        // Tek satırla kayıt ipucu: yalnızca yeni ve boş formda
                        if duzenle == nil, desc.isEmpty, amount.isEmpty, eposta == nil {
                            Text(L("İpucu: tek satırda yaz, Bitti'ye bas. Örn. \"buzdolabı 36000 6 taksit\""))
                                .font(.footnote).foregroundStyle(Tema.metin3)
                        }
                        if !oneriler.isEmpty { oneriSatiri }
                        if duzenle == nil, !sablonlar.isEmpty, desc.isEmpty || sablon != nil { sablonSatiri }
                    }

                    // Tekrarlayanı düzenlerken: bütün tekrarlar ya da bu tarihten itibaren (öncekiler eski tutarla kalır)
                    if let p = duzenle, bolunebilir {
                        Kart {
                            KapsamSecici(kapsam: $kapsam, tarih: $kapsamTarihi, eskiTutar: Bicim.amount(p.total, asset: p.asset),
                                         ilk: p.date.flatMap(Bicim.date) ?? Date(), son: p.repeat?.lastDate.flatMap(Bicim.date))
                        }
                    }

                    Kart {
                        etiket(L("Nasıl ödendi"))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(cards) { c in
                                    Cip(ad: c.name, renk: model.kartRengi(c.id), secili: card == c.id) { card = c.id }
                                }
                                Cip(ad: L("Nakit"), renk: Tema.nakit, secili: card == "nakit") { card = "nakit" }
                            }
                        }
                        if model.bnplAllowed || duzenle?.bnpl != nil, !tekrar {
                            Toggle(saglayicilar.allSatisfy({ ($0.count ?? 4) == 4 }) ? L("Pay in 4 (şimdi al sonra öde)") : L("Şimdi al sonra öde"), isOn: $bnpl.animation())
                                .font(.subheadline).tint(Tema.metin)
                            if bnpl {
                                HStack {
                                    Text(L("Sağlayıcı"))
                                    Spacer()
                                    Picker(L("Sağlayıcı"), selection: $saglayici) {
                                        ForEach(saglayicilar) { s in Text(s.name).tag(s.id) }
                                    }
                                    .labelsHidden()
                                }
                                .font(.subheadline)
                                if let t = Bicim.parse(amount), t > 0 {
                                    Text(odemeMetni(t))
                                        .font(.footnote).foregroundStyle(Tema.metin3)
                                }
                            }
                        }
                        if bonusSecilebilir {
                            etiket(L("Bonus ödemesi"))
                            Picker(L("Bonus ödemesi"), selection: $bonus.animation()) {
                                Text(L("Yok")).tag(0)
                                Text(L("Bonusla")).tag(1)
                                Text(L("2 bonus")).tag(2)
                            }
                            .pickerStyle(.segmented)
                            if bonus > 0, let b = (sim?.purchase ?? preview?.purchase)?.bonus {
                                ForEach(b.schedule, id: \.date) { x in
                                    Text(L("{0} · {1}: {2}", L(x.season == "summer" ? "Yaz bonusu" : "Kış bonusu"), Bicim.day(x.date), Bicim.tl(x.amount)))
                                        .font(.footnote).foregroundStyle(Tema.metin3)
                                }
                            }
                        }
                        // Taksidin öne çıkmadığı ülkede form peşin başlar; taksit "Taksitli" düğmesinin arkasında
                        if !tekrar, !bnpl, bonusEtkin == 0, !model.installmentsPrimary {
                            Toggle(L("Taksitli"), isOn: Binding(get: { taksitli }, set: { acik in
                                withAnimation {
                                    taksitli = acik
                                    count = acik ? (count > 1 ? count : 3) : 1
                                }
                            }))
                            .font(.subheadline).tint(Tema.metin)
                        }
                        if !tekrar, !bnpl, bonusEtkin == 0, model.installmentsPrimary || taksitli {
                            if model.installmentsPrimary { etiket(L("Taksit")) }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(model.installmentsPrimary ? taksitler : taksitler.filter { $0 > 1 }, id: \.self) { n in
                                        Cip(ad: n == 1 ? L("Peşin") : "\(n)", secili: count == n) { count = n }
                                    }
                                    Menu {
                                        Picker(L("Taksit"), selection: $count) {
                                            ForEach(2...60, id: \.self) { Text(L("{0} taksit", $0)).tag($0) }
                                        }
                                    } label: {
                                        Text(taksitler.contains(count) ? L("Diğer") : L("{0} taksit", count))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(taksitler.contains(count) ? Tema.metin : Tema.ustMetin)
                                            .padding(.horizontal, 14).padding(.vertical, 8)
                                            .background(taksitler.contains(count) ? Tema.yuzey : Tema.metin, in: Capsule())
                                            .overlay(Capsule().strokeBorder(Tema.cizgi2, lineWidth: taksitler.contains(count) ? 1 : 0))
                                    }
                                }
                            }
                        }
                        if duzenle == nil, !bnpl, bonusEtkin == 0 {
                            Toggle(sablon?.tekrar ?? L("Her ay tekrarlar (abonelik, kira)"), isOn: $tekrar.animation())
                                .font(.subheadline).tint(Tema.metin)
                        }
                    }

                    if duzenle == nil, let sim {
                        if abonelik.premium { AlabilirMiyim(sim: sim, secili: card, tekrar: tekrar, cards: cards) { card = $0 }.vitrinOdagi("alabilir") }
                        else { PremiumKilidi(baslik: L("Alabilir miyim?"), aciklama: L("Bu harcamanın önümüzdeki aylara ve boşta kalan nakdine etkisi; ilk ödemesi en geç gelen kart."), neden: "afford") }
                    }
                    else if let p = preview { duzenlemeOnizlemesi(p) }
                    Kart {
                        // Bu tarihten itibaren: ilk tarih değişmez, tarihi kapsam seçicide (gelir formundaki gibi gizli)
                        let tarihVar = !(bolunebilir && kapsam == "from")
                        if tarihVar {
                            DatePicker(L("Tarih"), selection: $date, displayedComponents: .date)
                                .environment(\.locale, Bicim.locale)
                        }
                        if people.count > 1 {
                            if tarihVar { Ayirici() }
                            HStack {
                                Text(L("Kimin"))
                                Spacer()
                                Picker(L("Kimin"), selection: $person) {
                                    ForEach(people) { p in Text(p.name).tag(p.id) }
                                }
                                .labelsHidden()
                            }
                        }
                        if tarihVar || people.count > 1 { Ayirici() }
                        HStack {
                            Text(L("Kategori"))
                            Spacer()
                            Picker(L("Kategori"), selection: $category) {
                                Text(L("Otomatik")).tag("")
                                ForEach(model.constants?.categories ?? []) { c in Text(c.name).tag(c.id) }
                            }
                            .labelsHidden()
                        }
                        Ayirici()
                        etiketAlani
                    }
                    .font(.subheadline)
                    .tint(Tema.metin)

                    HataMetni(text: error)
                    AltKaydet(eksik: eksik, eylem: save)
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Tema.zemin)
            .navigationTitle(duzenle == nil ? L("Harcama ekle") : L("Harcamayı düzenle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Vazgeç")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(L("Kaydet"), action: save).fontWeight(.semibold).disabled(!valid) }
            }
            .task { load() }
            .sheet(isPresented: $etiketKilidi) { PremiumEkrani(neden: "tags") }
            .task(id: desc) { oneriler = duzenle == nil && ornek == nil ? (model.motor?.merchants(desc, limit: 4) ?? []) : [] }
            .task(id: "\(desc)|\(amount)|\(count)|\(taksitli)|\(tekrar)|\(bnpl)|\(bonus)|\(saglayici)|\(Bicim.key(date))|\(card)|\(person)|\(kapsam)|\(Bicim.key(kapsamTarihi))") { dryRun() }
        }
    }

    // Pay in 4 sağlayıcıları: ülkedekiler; düzenlenen harcamanın sağlayıcısı başka ülkeninse o da
    private var saglayicilar: [Sabitler.Kategori] { model.bnplProviders(current: duzenle?.bnpl?.provider) }

    // Taksit sayısı: taksidin ikinci planda olduğu ülkede "Taksitli" kapalıysa peşin
    private var taksitSayisi: Int { tekrar ? 1 : bnpl ? bnplSayisi : (model.installmentsPrimary || taksitli) ? count : 1 }

    // Şimdi al sonra öde'nin ödeme sayısı: düzenlenen harcamanın sağlayıcısı değişmediyse kayıttaki (asistan 2–12
    // yazabilir), yoksa sağlayıcının planı
    private var bnplSayisi: Int {
        if let b = duzenle?.bnpl, b.provider == saglayici { return b.payments }
        return plan.count
    }

    // Seçili sağlayıcının planı (taksit.js bnplPlan): Pay in 4 iki haftada bir; in3, Riverty, Billink 3 ödeme, ayda bir
    private var plan: (count: Int, days: Int) {
        let s = saglayicilar.first { $0.id == saglayici }
        return (s?.count ?? 4, s?.days ?? 14)
    }

    // "Bugün 25,02 €, sonra 2 haftada bir 3 × 24,99 €": kuruş artığı ilk ödemede (taksit.js bnplAmounts)
    private func odemeMetni(_ t: Double) -> String {
        let k = max(bnplSayisi, 2), n = Double(k), kurus = (t * 100).rounded(), taban = floor(kurus / n)
        let ilk = Bicim.tl((kurus - taban * (n - 1)) / 100), sonra = Bicim.tl(taban / 100)
        if plan.days >= 28 { return L("Bugün {0}, sonra ayda bir {1} × {2}", ilk, k - 1, sonra) }
        return L("Bugün {0}, sonra 2 haftada bir {1} × {2}", ilk, k - 1, sonra)
    }

    // Bonus ödemesi yalnızca Japonya'da, kartla, tekrarlamayan harcamada (taksit.js bonus)
    private var bonusSecilebilir: Bool { model.bonusAllowed && card != "nakit" && !tekrar && !bnpl }
    private var bonusEtkin: Int { bonusSecilebilir ? bonus : 0 }

    private func etiket(_ s: String) -> some View {
        Text(s).font(.footnote.weight(.semibold)).foregroundStyle(Tema.metin3)
    }

    // Etiketler: seçilenler (dokununca çıkar), yazıp Bitti ile yeni etiket, altında önceki etiketler (en son kullanılan önce).
    // Aynı etiket başka yazılışla varsa o yazılış kullanılır.
    private var etiketAlani: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Etiketler"))
            if !etiketler.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(etiketler, id: \.self) { t in
                            Button { withAnimation { etiketler.removeAll { $0 == t } } } label: {
                                HStack(spacing: 5) {
                                    Text("#" + t).font(.subheadline.weight(.semibold))
                                    Image(systemName: "xmark").font(.caption2.weight(.bold))
                                }
                                .foregroundStyle(Tema.ustMetin)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Tema.metin, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L("{0} etiketini çıkar", t))
                        }
                    }
                }
            }
            TextField(L("Etiket ekle"), text: $yeniEtiket)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { etiketEkle(yeniEtiket) }
                .onChange(of: yeniEtiket) { _, v in if v.contains(",") { etiketEkle(v) } }
            let oneriler = etiketOnerileri
            if !oneriler.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(oneriler) { t in
                            Cip(ad: "#" + t.tag, secili: false) { etiketEkle(t.tag) }
                        }
                    }
                }
            }
        }
    }

    // Önceki etiketler: seçilmeyenler, yazılana uyanlar, en fazla 8
    private var etiketOnerileri: [EtiketListesi.Etiket] {
        let secili = Set(etiketler.map(Etiket.anahtar))
        let q = Etiket.anahtar(yeniEtiket)
        return Array(bilinenEtiketler.filter { !secili.contains(Etiket.anahtar($0.tag)) && (q.isEmpty || Etiket.anahtar($0.tag).contains(q)) }.prefix(8))
    }

    // Yazılan (virgülle birden fazla) etiketleri ekler. Ücretsiz sürümde yeni etiket, farklı etiket sayısı sınırdaysa
    // ödeme ekranını açar ve false döner
    @discardableResult
    private func etiketEkle(_ ham: String) -> Bool {
        for parca in ham.split(separator: ",") {
            guard let ad = Etiket.ad(String(parca)) else { continue }
            let k = Etiket.anahtar(ad)
            if etiketler.contains(where: { Etiket.anahtar($0) == k }) { continue }
            if etiketler.count >= Etiket.enFazla { error = L("Bir harcamaya en fazla {0} etiket eklenir.", Etiket.enFazla); return false }
            let varOlan = bilinenEtiketler.first { Etiket.anahtar($0.tag) == k }
            if varOlan == nil, !abonelik.premium {
                let hepsi = Set(bilinenEtiketler.map { Etiket.anahtar($0.tag) } + etiketler.map(Etiket.anahtar))
                if hepsi.count >= Abonelik.ucretsizEtiket { etiketKilidi = true; return false }
            }
            withAnimation { etiketler.append(varOlan?.tag ?? ad) }
        }
        yeniEtiket = ""
        return true
    }

    // Hazır giderler: dokununca ad, ilk tarih, nakit ve tekrar dolar; tutarı kullanıcı yazar. Seçiliye yeniden dokununca
    // bırakılır.
    private var sablonSatiri: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(sablonlar) { s in
                    SablonDugmesi(sablon: s, secili: sablon?.id == s.id) {
                        if sablon?.id == s.id { sablon = nil; return }
                        sablon = s
                        desc = s.desc
                        date = Bicim.date(s.date) ?? date
                        card = "nakit"
                        bnpl = false
                        tekrar = true
                        if let c = s.category { category = c }
                        kaynak = "preset"
                        Analitik.olay("preset_used", ["id": s.id])
                    }
                }
            }
        }
    }

    // İşyeri önerileri: "Migros" / "Bonus · Peşin · Market"; dokununca ad, kart, taksit ve kategori dolar
    private var oneriSatiri: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(oneriler) { m in
                    Button { uygula(m); Analitik.olay("merchant_suggestion_used") } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.desc).font(.subheadline.weight(.semibold)).foregroundStyle(Tema.metin).lineLimit(1)
                            Text(oneriAlti(m)).font(.caption).foregroundStyle(Tema.metin3).lineLimit(1)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Tema.yuzey2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func oneriAlti(_ m: Isyeri) -> String {
        let kart = m.cardId.flatMap { id in cards.first { $0.id == id }?.name } ?? L("Nakit")
        let kategori = m.category.flatMap { id in model.constants?.categories.first { $0.id == id }?.name }
        return [kart, m.count > 1 ? L("{0} taksit", m.count) : L("Peşin"), kategori].compactMap { $0 }.joined(separator: " · ")
    }

    // Önerilen işyeri: adı, son kullanılan kartı (duruyorsa), taksit sayısı ve kategorisi; tutar ve tarih kullanıcının
    // Tek satırla kayıt: tutar boşken ada "buzdolabı 36000 bonus 6 taksit" yazıp Bitti'ye basınca form dolar
    // (taksit.js parseLine). Kaydı kullanıcı onaylar.
    private func tekSatir() {
        guard duzenle == nil, (Bicim.parse(amount) ?? 0) <= 0,
              let r = model.motor?.parseLine(desc, decimal: Bicim.locale.decimalSeparator ?? ","), r.sure else { return }
        amount = r.amount.formatted(.number.locale(Bicim.locale).grouping(.never).precision(.fractionLength(0...2)))
        desc = r.desc
        if let n = r.count { count = min(max(n, 1), 60); taksitli = count > 1 }
        if let k = r.cardId, k == "nakit" || cards.contains(where: { $0.id == k }) { card = k }
        kaynak = "quick"
        Analitik.olay("quick_line_used", ["installments": r.count != nil, "card": r.cardId != nil])
    }

    private func uygula(_ m: Isyeri) {
        desc = m.desc
        if let c = m.cardId { if cards.contains(where: { $0.id == c }) { card = c } } else { card = "nakit" }
        count = min(max(m.count, 1), 60)
        taksitli = count > 1
        category = m.category ?? ""
        if people.contains(where: { $0.id == m.personId }) { person = m.personId }
        kaynak = "suggestion"
        if amount.isEmpty { tutarOdak = true }
    }

    // "Yine": harcamanın kendisi, tarih bugün (Pay in 4 ve bonus ödemesi taşınmaz: yeniden seçilir)
    private func doldur(yine p: Harcama) {
        desc = p.description
        amount = p.total.formatted(.number.locale(Bicim.locale).grouping(.never).precision(.fractionLength(0...2)))
        count = p.bnpl != nil || p.bonus != nil ? 1 : min(max(p.installments, 1), 60)
        if let c = p.cardId { if cards.contains(where: { $0.id == c }) { card = c } } else { card = "nakit" }
        person = p.personId
        category = p.category ?? ""
        etiketler = p.tags ?? []
        kaynak = "repeat"
    }

    // Kaydın sonucu (form kapanınca üstteki bantta): "Kaydedildi · ilk ödeme 20 Kasım" ve ödemenin düştüğü ilk ayın
    // toplamı önce → sonra (simulate_purchase'tan; önizleme kilitli olsa da hesaplanır, kaydedilen harcamanın planıdır)
    private func kayitSonucu(_ s: HarcamaSonucu) -> Bant.Mesaj {
        let ilk = s.preview?.firstPayment ?? s.purchase.nextPayment?.date
        var alt: String?
        if let m = sim?.months.first, abs(m.paymentsAfter - m.paymentsBefore) > 0.004 {
            alt = L("{0} ödemen {1} → {2}", AyOzetiEkrani.ayAdi(m.month), Bicim.tl(m.paymentsBefore, fraction: false), Bicim.tl(m.paymentsAfter, fraction: false))
        }
        return Bant.Mesaj(baslik: ilk.map { L("Kaydedildi · ilk ödeme {0}", Bicim.day($0)) } ?? L("Kaydedildi"), alt: alt)
    }

    private func duzenlemeOnizlemesi(_ p: HarcamaSonucu) -> some View {
        Kart {
            KartBasligi(L("Ödeme planı"))
            VStack(spacing: 8) {
                if let cut = p.preview?.statementCutoff { Satir(title: L("Ekstre kesimi"), value: Bicim.day(cut)) }
                Satir(title: L("İlk ödeme"), value: Bicim.day(p.preview?.firstPayment ?? p.purchase.nextPayment?.date))
                if taksitSayisi > 1 || bonusEtkin > 1 {
                    Satir(title: L("Son ödeme"), value: Bicim.day(p.preview?.lastPayment ?? p.purchase.lastPaymentDate))
                    Satir(title: L("Taksit tutarı"), value: Bicim.tl(p.purchase.perInstallment))
                }
            }
            .font(.subheadline)
        }
    }

    private var valid: Bool { eksik == nil }

    // Kaydetmek için ne eksik (alttaki düğmede yazar)
    private var eksik: String? {
        if (Bicim.parse(amount) ?? 0) <= 0 { return L("Tutarı yaz") }
        if desc.trimmingCharacters(in: .whitespaces).isEmpty { return L("Ne alındığını yaz") }
        return nil
    }

    private func load() {
        cards = (try? model.read("list_cards") as KartListesi)?.cards ?? []
        people = (try? model.read("list_people") as KisiListesi)?.people ?? []
        bilinenEtiketler = (try? model.read("tag_summary") as EtiketListesi)?.tags ?? []
        if !yuklendi, let p = duzenle {
            desc = p.description
            amount = p.total.formatted(.number.locale(Bicim.locale).grouping(.never).precision(.fractionLength(0...2)))
            count = min(max(p.installments, 1), 60)
            date = p.date.flatMap(Bicim.date) ?? Date()
            card = p.cardId ?? "nakit"
            person = p.personId
            category = p.category ?? ""
            etiketler = p.tags ?? []
            if let b = p.bnpl { bnpl = true; saglayici = b.provider }
            taksitli = count > 1
            if let b = p.bonus { bonus = b.payments }
            kapsamTarihi = Bicim.date(p.repeat?.nextDate ?? "") ?? Date()
            if ornekKapsam { kapsam = "from"; amount = (p.total * 1.1).formatted(.number.locale(Bicim.locale).grouping(.never).precision(.fractionLength(0...2))) }
        } else if !yuklendi, card == "nakit" {
            saglayici = sonBnpl
            // Son kullanılan kart; yoksa ilk kart
            if cards.contains(where: { $0.id == sonKart }) || sonKart == "nakit" { card = sonKart }
            else if let first = cards.first { card = first.id }
            if !saglayicilar.contains(where: { $0.id == saglayici }) { saglayici = saglayicilar.first?.id ?? "other" }
            if let e = eposta { doldur(e); kaynak = e.source.flatMap { ["sms", "wallet"].contains($0) ? $0 : nil } ?? "email" }
            else if let y = yine { doldur(yine: y) }
            else if let m = isyeri { uygula(m); tutarOdak = true }
            else if let o = ornek { amount = o.tutar; desc = o.ad; count = o.taksit }
            else if let k = kisayol {
                if let t = k.tutar, t > 0 { amount = t.formatted(.number.locale(Bicim.locale).grouping(.never).precision(.fractionLength(0...2))) }
                desc = k.ad ?? ""
                count = min(max(k.taksit ?? 1, 1), 60)
                if let c = k.kategori { category = c }
                if let p = k.kisi { person = p }
                if let d = k.tarih { date = d }
                if k.herAy { tekrar = true }
                kaynak = "shortcut"
                if amount.isEmpty { tutarOdak = true }
            } else {
                tutarOdak = true
                sablonlar = model.motor?.presets(side: "out") ?? []
            }
            taksitli = count > 1
        }
        yuklendi = true
        if person.isEmpty { person = people.first?.id ?? "ben" }
    }

    // E-postadan okunanlar; okunamayan alan boş kalır (yabancı para tutarı yazılmaz)
    private func doldur(_ e: Eposta) {
        let o = e.parsed
        desc = o.merchant ?? ""
        if let t = o.amount, o.currency == nil || o.currency == Bicim.home {
            amount = t.formatted(.number.locale(Bicim.locale).grouping(.never).precision(.fractionLength(0...2)))
        }
        count = min(max(o.installments ?? 1, 1), 60)
        if let d = o.date.flatMap(Bicim.date) { date = d }
        if let c = cards.first(where: { o.cardLast4 != nil && $0.last4 == o.cardLast4 }) ?? cards.first(where: { $0.name == e.matchedCard }) {
            card = c.id
        } else if e.cash == true {
            card = "nakit"   // Apple Pay: banka kartı nakit olarak eşlenmiş
        }
        if amount.isEmpty { tutarOdak = true }
    }

    private var args: [String: Any] {
        var a: [String: Any] = [
            "description": desc.trimmingCharacters(in: .whitespaces), "amount": Bicim.parse(amount) ?? 0,
            "installments": taksitSayisi, "date": Bicim.key(date), "card": card, "person": person,
        ]
        if bonusEtkin > 0 { a["bonus"] = bonusEtkin == 2 ? "twice" : "once"; a["installments"] = nil }
        else if duzenle?.bonus != nil { a["bonus"] = NSNull() }
        if tekrar {
            a["repeat"] = sablon?.repeat ?? 0
            if let n = sablon?.every, n != 1 { a["repeat_every"] = n }
        }
        if bnpl { a["bnpl"] = saglayici } else if duzenle?.bnpl != nil { a["bnpl"] = NSNull() }
        if !category.isEmpty { a["category"] = category } else if duzenle?.category != nil { a["category"] = NSNull() }
        if !etiketler.isEmpty { a["tags"] = etiketler } else if !(duzenle?.tags ?? []).isEmpty { a["tags"] = NSNull() }
        if let p = duzenle {
            a["id"] = p.id
            if p.asset != Bicim.home { a["asset"] = p.asset }
            // Bu tarihten itibaren: kayıt ikiye bölünür; ilk tarih değişmez (araç date ile birlikte almaz)
            if bolunebilir, kapsam == "from" { a["from_date"] = Bicim.key(kapsamTarihi); a["date"] = nil }
        }
        return a
    }

    // Düzenlenen tekrarlayan harcamanın tekrarı başlamış ve sürüyorsa değişiklik bir tarihten itibaren yapılabilir
    private var bolunebilir: Bool { (duzenle?.repeat?.processed ?? 0) > 0 && duzenle?.repeat?.nextDate != nil }

    private func dryRun() {
        guard (Bicim.parse(amount) ?? 0) > 0 else { preview = nil; sim = nil; return }
        var a = args
        a["id"] = nil
        // Bu tarihten itibaren: önizleme değişen kısmın (seçilen günden başlayan yeni kaydın) planı; add_purchase ile
        if let f = a["from_date"] { a["from_date"] = nil; a["date"] = f }
        if a["description"] as? String == "" { a["description"] = "Harcama" }
        if duzenle == nil {
            a["repeat"] = nil      // önizleme ilk ödemenin etkisini gösterir
            sim = try? model.read("simulate_purchase", a) as Simulasyon
        } else {
            a["dry_run"] = true
            preview = try? model.read("add_purchase", a) as HarcamaSonucu
        }
    }

    private func save() {
        // Etiket alanında yazılı kalan da eklenir; sınıra takılırsa (ödeme ekranı) kayıt durur
        if Etiket.ad(yeniEtiket) != nil, !etiketEkle(yeniEtiket) { return }
        do {
            let sonuc = try model.write(duzenle == nil ? "add_purchase" : "update_purchase", args, as: HarcamaSonucu.self)
            if duzenle == nil { sonKart = card; Puanlama.olumluAn(harcama: true); Bant.goster(kayitSonucu(sonuc)) }
            if let e = eposta { Task { await model.epostaBitti(e.emailId) } }
            if bnpl { sonBnpl = saglayici }
            // source: kayıt nereden geldi (elle, işyeri önerisi, "Yine", banka e-postası): otomatik kayıt payı bununla ölçülür
            let onceki = Set((duzenle?.tags ?? []).map(Etiket.anahtar))
            let eklenen = etiketler.filter { !onceki.contains(Etiket.anahtar($0)) }.count
            if eklenen > 0 { Analitik.olay("tag_added", ["count": eklenen, "tags": etiketler.count, "source": "form"]) }
            if bolunebilir, kapsam == "from" { Analitik.olay("repeat_changed_from", ["kind": "purchase"]) }
            Analitik.olay(duzenle == nil ? "purchase_added" : "purchase_edited",
                          ["installments": bonusEtkin > 0 ? bonusEtkin : taksitSayisi, "repeat": tekrar, "bnpl": bnpl, "bonus": bonusEtkin, "cash": card == "nakit", "afford_shown": sim != nil && abonelik.premium, "source": kaynak])
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// "Alabilir miyim?": harcamanın ödemelere ve boşta kalan nakde etkisi; ilk ödemesi daha geç gelen kart önerisi
struct AlabilirMiyim: View {
    let sim: Simulasyon
    let secili: String
    let tekrar: Bool
    let cards: [KartGorunumu]
    let sec: (String) -> Void

    var body: some View {
        let p = sim.purchase
        let ilk = sim.months.first
        let enDusuk = sim.months.min { $0.freeCashAfter < $1.freeCashAfter }
        let nakitVar = sim.months.contains { abs($0.freeCashBefore) > 0.004 }
        let oneri = sim.cardsCompared.max { $0.daysUntilFirstPayment < $1.daysUntilFirstPayment }
        let seciliAd = cards.first { $0.id == secili }?.name
        let limitYok = (sim.card?.availableAfter ?? 0) < 0 && (sim.card?.limit ?? 0) > 0
        Kart {
            KartBasligi(baslik: L("Alabilir miyim?")) {
                if let n = p.nextPayment { Text(Bicim.relative(n.date)).font(.footnote).foregroundStyle(Tema.metin3) }
            }
            VStack(spacing: 8) {
                Satir(title: L("İlk ödeme"), value: Bicim.day(p.nextPayment?.date ?? p.payments?.first?.date))
                if !tekrar, p.installments > 1 {
                    Satir(title: L("Taksit"), value: "\(Bicim.tl(p.perInstallment)) × \(p.installments)")
                    Satir(title: L("Son ödeme"), value: Bicim.day(p.lastPaymentDate))
                }
                if let ilk {
                    Satir(title: L("{0} ödemesi", Bicim.month(ilk.month)), value: "\(Bicim.tl(ilk.paymentsBefore, fraction: false)) \(Dil.ok) \(Bicim.tl(ilk.paymentsAfter, fraction: false))")
                }
                if let c = sim.card, c.limit > 0, let kalan = c.availableAfter {
                    Satir(title: L("Kalan limit"), value: Bicim.tl(kalan, fraction: false), color: kalan < 0 ? Tema.tehlike : Tema.metin)
                }
            }
            .font(.subheadline)
            if nakitVar, let d = enDusuk {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: d.freeCashAfter < 0 ? "exclamationmark.triangle" : "checkmark.circle")
                    Text(d.freeCashAfter < 0
                         ? L("Gelirin ödemeleri karşılamıyor. En sıkışık ay {0}: {1}", Bicim.month(d.month), Bicim.tl(d.freeCashAfter, fraction: false))
                         : L("Her ay gelirin ödemeleri karşılıyor; en sıkışık ay {0}, boşta {1} kalıyor.", Bicim.month(d.month), Bicim.tl(d.freeCashAfter, fraction: false)))
                }
                .font(.footnote)
                .foregroundStyle(d.freeCashAfter < 0 ? Tema.tehlike : Tema.iyi)
            }
            if !tekrar, let o = oneri, o.card != seciliAd, let id = cards.first(where: { $0.name == o.card })?.id,
               limitYok || (sim.cardsCompared.first(where: { $0.card == seciliAd }).map { o.daysUntilFirstPayment - $0.daysUntilFirstPayment >= 10 } ?? false) {
                Button { sec(id); Analitik.olay("afford_card_suggestion_used") } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "lightbulb")
                        Text((limitYok ? L("Limit yetmiyor.") + " " : "") + L("{0} ile alırsan ilk ödeme {1} ({2} gün sonra)", o.card, Bicim.day(o.firstPayment), o.daysUntilFirstPayment))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Text(L("Seç")).fontWeight(.semibold)
                    }
                    .font(.footnote)
                    .foregroundStyle(Tema.metin)
                    .padding(10)
                    .background(Tema.yuzey2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// Bir kez gösterilen ipucu: elle beş ve üstü harcama girmiş kullanıcıya ekstreyi asistana verebileceği söylenir.
// "Nasıl?" asistan ekranını açar; açınca ya da kapatınca bir daha görünmez.
struct EkstreIpucu: View {
    let gizle: () -> Void
    @State private var acik = false

    var body: some View {
        Okunan(tool: "list_people") { (k: KisiListesi) in
            if k.people.reduce(0, { $0 + $1.purchaseCount }) >= 5 {
                Kart(dolgu: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "sparkles").font(.title3).foregroundStyle(Tema.metin2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("Çok harcama mı giriyorsun?")).font(.subheadline.weight(.semibold)).foregroundStyle(Tema.metin)
                            Text(L("Ekstreni yapay zekâ asistanına ver, taksitleri o eklesin.")).font(.footnote).foregroundStyle(Tema.metin2)
                            Button(L("Nasıl?")) {
                                acik = true
                                Analitik.olay("statement_tip_opened")
                            }
                            .font(.subheadline.weight(.semibold)).padding(.top, 2)
                        }
                        Spacer(minLength: 4)
                        Button(action: gizle) { Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Tema.metin3) }
                            .accessibilityLabel(L("Kapat"))
                    }
                }
                .sheet(isPresented: $acik, onDismiss: gizle) { AsistanEkrani(ekstre: true) }
            }
        }
    }
}

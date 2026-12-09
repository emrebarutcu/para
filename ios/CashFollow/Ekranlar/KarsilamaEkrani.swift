import SwiftUI
import UserNotifications

// İlk açılış akışı (Uygulama/Karsilama.swift; ios/UX.md → akış 1). Beş ekran, her biri tek soru; ücretsiz kullanıcıya bir de
// Premium ekranı:
//   1 giris    ne işe yaradığı + ülke → "Hesap açmadan başla" (ya da "Hesabım var, giriş yap")
//   2 kart     kartın adı (hazır marka listesi yok; kullanıcı yazar) — "Kredi kartım yok" ile geçilir
//   3 kesim    ekstre ayın kaçında kesiliyor (son ödeme günü tahmin edilir, değiştirilebilir)
//   4 harcama  bir taksitli harcama: tutar, taksit, ne zaman; ödeme planı yazarken görünür
//   5 ay       "Ayını kendin kur" (IKEA etkisi: insan kendi kurduğuna daha çok değer verir): maaş ve ülkenin düzenli
//              giderleri (para.js planItems: Almanya'da Miete, Strom, Rundfunkbeitrag…) parça parça eklenir, her
//              parça ay çubuğuna oturur, "ay sonunda kalan" canlı değişir. Kartı olmayan da burada değeri görür
//   6 sonuc    "Planın hazır": bu ay ödenecek (ya da ilk ödeme) + ödeme günü hatırlatması; kurulan ay "Kendi kurduğun ay"
//   6 asistan  "Kartlarını yapay zekâya sor": Premium'un yapay zekâ asistanı, kullanıcının kendi ödemesiyle örnek bir soru
//              ve cevap; "Premium'u gör" ödeme ekranını açar (paywall_shown reason onboarding_ai). Yalnızca Premium'u
//              olmayana ve "Planın hazır"ı görene (etkinleşmeden sonra, hatırlatma sorusunun ardından)
// Kart ve harcama gerçek kayıttır (add_card, add_purchase): pencere kapanınca Özet dolu açılır, Başlarken'de iki adım
// işaretli. Ayın parçaları da gerçek kayıttır: gelir add_entry, gider nakit ve tekrarlayan add_purchase. ✕ her adımda Özet'e geçer. Uygulama 1. ekrandan sonra kapanırsa sonraki açılış Özet'le başlar.

// Kapı: yeni kullanıcıya akış; daha önce kullanmış olana giriş ekranı (GirisEkrani)
struct KarsilamaKapisi: View {
    @EnvironmentObject private var model: Model
    @State private var kol: String?

    var body: some View {
        let kol = self.kol ?? Karsilama.hazirKol
        Group {
            if kol == "eylem" {
                KarsilamaEkrani()
            } else if kol != nil {
                GirisEkrani(welcome: true)
            } else {
                Tema.zemin.ignoresSafeArea()   // bayrak beklenirken (en fazla 1,5 sn)
            }
        }
        .interactiveDismissDisabled()
        .task { if self.kol == nil { self.kol = await Karsilama.kolSec() } }
        // Pencere kapandı: giriş ekranından ya da akıştan giriş yapılarak; akışın kendi sonu önce yazılır
        .onDisappear { Karsilama.bitir(yol: model.session != nil ? "account" : "offline") }
    }
}

struct KarsilamaEkrani: View {
    enum Adim: Int {
        // Sıra: … sonuc → otomatik → asistan (otomatik sonradan eklendi; ham değerler ekran görüntülerindeki "tanitimN")
        // ay ("Ayını kendin kur") harcamayla sonuc arasında görünür; ham değeri sonda (tanitim7)
        case giris, kart, kesim, harcama, sonuc, asistan, otomatik, ay
        var ad: String { ["intro", "card", "cutoff", "purchase", "aha", "assistant", "auto_add", "build"][rawValue] }   // analitikte adımın adı
    }

    @EnvironmentObject private var model: Model
    @EnvironmentObject private var abonelik: Abonelik
    @Environment(\.scenePhase) private var scenePhase
    var baslangic = 0       // ekran görüntüleri: açılacak adım (Ornek.swift TurEkrani, "tanitimN")
    var ornek = false       // ekran görüntüsü: cevaplar dolu; analitik, bildirim izni ve pencerenin kapanması yok
    var ornekBos = false    // ekran görüntüsü: açılan adımın cevabı boş (kart adı yazılmamış, kesim günü seçilmemiş)
    var ornekAy = false     // ekran görüntüsü: "Planın hazır" kurulmuş bir ayla ("tanitim4ay")

    @State private var adim: Adim = .giris
    @State private var hazir = false
    @State private var ulke = ""
    @State private var ulkeKesin = true          // varsayılan ülke bulundu; bulunmadıysa listede "Ülkeni seç"
    @State private var kartAdi = ""
    @State private var kesim: Int?
    @State private var sonOdeme = 20
    @State private var kartId: String?
    @State private var tutar = ""
    @State private var taksit = 6
    @State private var ayOnce = 0
    @State private var onizleme: HarcamaSonucu?
    @State private var bugun: KartGorunumu.Bugun?   // kartın bugünkü harcamasının kesimi ve son ödemesi
    @State private var ozet: Ozet?
    @State private var izin: UNAuthorizationStatus?
    @State private var eklenen = 0
    @State private var atlanan = 0
    @State private var ahaYazildi = false
    @State private var hata: String?
    @State private var girisAcik = false
    @State private var odemeAcik = false
    @State private var saglayici: String?       // Pay in 4 yolu: sağlayıcı (klarna…); nil ise kart / nakit yolu
    @State private var hatirlatmaAcildi = false
    @State private var otomatikYol: Otomatik.Yol?   // açık kurulum ekranı (Apple Pay / SMS)
    @State private var otomatikAcildi: String?      // akışta açılan kurulum (analitik: wallet / sms)
    @State private var bekliyor = false
    @State private var akisBasi = Date()
    @State private var adimBasi = Date()
    @FocusState private var tutarOdak: Bool
    @FocusState private var kartOdak: Bool
    // "Ayını kendin kur"
    @State private var kalemler: [Motor.Sablon] = []   // eklenebilecek parçalar (para.js planItems)
    @State private var bloklar: [Blok] = []            // eklenen parçalar (tutarı yazılır)
    @State private var kurulan: [AyParcasi] = []           // kaydedilen ay ("Planın hazır"da gösterilir)
    @State private var ayBuAy = 0.0                    // akışta girilen kart / harcamanın bu ay ödenecek tutarı
    @State private var ayGoruldu = false
    @State private var ayBitti = false                  // "Ayını kendin kur"dan ileri geçildi (kaydedildi ya da atlandı)
    @State private var planOlayi = false                // onboarding_plan_built gönderildi
    @FocusState private var blokOdak: String?

    private let taksitler = [1, 2, 3, 6, 9, 12]

    var body: some View {
        ScrollView {
            Group {
                switch adim {
                case .giris: giris
                case .kart: kart
                case .kesim: kesimAdimi
                case .harcama: harcama
                case .sonuc: sonuc
                case .asistan: asistanAdimi
                case .otomatik: otomatikAdimi
                case .ay: ayAdimi
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(adim)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .background(Tema.zemin.ignoresSafeArea())
        .safeAreaInset(edge: .top, spacing: 0) { if adim != .giris { ustCubuk } }
        .safeAreaInset(edge: .bottom, spacing: 0) { dugmeler }
        .tint(Tema.metin)
        .onAppear(perform: hazirla)
        .onChange(of: adim) { _, a in adimGosterildi(a) }
        .onChange(of: scenePhase) { _, faz in
            if faz == .background, !ornek {
                Karsilama.olay("onboarding_backgrounded", ["step": adim.ad])
                Analitik.gonder()   // uygulama arka planda kapatılırsa kaybolmasın
            }
        }
        .sheet(isPresented: $girisAcik) { GirisEkrani(welcome: false, kaynak: "onboarding") }
        // Ödeme ekranı kapanınca (alınsa da alınmasa da) akış biter
        .sheet(isPresented: $odemeAcik, onDismiss: { bitir(hatirlatma: hatirlatmaAcildi) }) {
            PremiumEkrani(neden: "onboarding_ai")
        }
        .sheet(item: $otomatikYol) { OtomatikKurulum(yol: $0) }
    }

    // ── Adımlar ─────────────────────────────────────────────────────────────────

    private var giris: some View {
        VStack(alignment: .leading, spacing: 16) {
            KartYigini()
            baslik(L("Kartına bu ay ne ödeyeceğini bil"), L("Kartını ve bir harcamanı gir; ödeme gününü ve tutarını hemen gör."))
            Label(L("Banka şifresi gerekmez"), systemImage: "lock.fill")
                .font(.footnote).foregroundStyle(Tema.metin3)
            Kart(dolgu: 14) {
                HStack {
                    Text(L("Ülke")).lineLimit(1)
                    Spacer(minLength: 8)
                    UlkeSecici(secim: $ulke, secimYok: !ulkeKesin).fixedSize()   // "United States · USD" tek satır
                }
            }
        }
    }

    private var kart: some View {
        VStack(alignment: .leading, spacing: 16) {
            baslik(L("Hangi kartı kullanıyorsun?"), L("En çok kullandığın kartın adını yaz; diğerlerini sonra eklersin."))
            Kart(dolgu: 14) {
                TextField(L("Kartın adı (ör. Bonus, Axess)"), text: $kartAdi)
                    .font(.title3)
                    .submitLabel(.next)
                    .focused($kartOdak)
                    .onSubmit { if !kartAdiBos { ilerle(.kesim, yontem: "typed") } }
            }
            if payIn4Var { payIn4Secenegi }
        }
        .task {
            guard !ornek || ornekBos, kartAdi.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 350_000_000)   // geçiş bitsin
            kartOdak = true
        }
    }

    private var kesimAdimi: some View {
        VStack(alignment: .leading, spacing: 16) {
            baslik(L("{0} ekstresi ayın kaçında kesiliyor?", kartAdiTemiz), L("Ekstrende ya da banka uygulamanda yazar."))
            GunIzgarasi(secili: kesim) { g in
                kesim = g
                sonOdeme = Karsilama.sonOdemeGunu(kesim: g, ulke: model.country)
            }
            if kesim != nil {
                Kart(dolgu: 14) {
                    HStack {
                        Text(L("Son ödeme günü"))
                        Spacer()
                        Picker(L("Son ödeme günü"), selection: $sonOdeme) {
                            ForEach(1...31, id: \.self) { Text(L("Ayın {0}", $0)).tag($0) }
                        }
                        .labelsHidden()
                    }
                }
                Text(L("Kesim günü dahil yapılan harcama o ayın ekstresine girer; ekstre son ödeme gününde ödenir."))
                    .font(.footnote).foregroundStyle(Tema.metin3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HataMetni(text: hata)
        }
    }

    private var harcama: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Taksidin öne çıktığı ülkede evet / hayır sorusu ("Taksitle aldığın bir şey var mı?") "Şimdilik atla"ya
            // götürüyordu (Kasım 2026: Türkiye'de kartı giren 5 kişiden hiçbiri bu adımı bitirmedi); yapılacak iş ve
            // "yaklaşık yeter" güvencesi. Başka ülkede soru kalır (orada bitiriliyordu)
            if saglayici != nil {
                if payIn4 {
                    baslik(L("Pay in 4 ile ne aldın?"), L("Tutarı yaz; dört ödemenin tarihlerini hemen göstereyim."))
                } else {
                    baslik(L("Sonra ödemeli ne aldın?"), L("Tutarı yaz; ödemelerin tarihlerini hemen göstereyim."))
                }
            } else if kartId != nil && model.installmentsPrimary {
                baslik(L("Taksitli bir alışverişini yaz"), L("Yaklaşık tutar yeter; sonra düzeltebilirsin."))
            } else {
                baslik(L("Son harcaman ne kadardı?"), nil)
            }
            Kart {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Bicim.homeSymbol).font(.system(size: 28, weight: .semibold)).foregroundStyle(Tema.metin3)
                    TextField(L("0"), text: $tutar)
                        .font(.system(size: 40, weight: .bold)).monospacedDigit()
                        .keyboardType(.decimalPad)
                        .focused($tutarOdak)
                }
            }
            if kartId != nil {
                Kart {
                    taksitSecimi
                    if taksit > 1 { neZaman }
                }
            } else if saglayici != nil {
                Kart {
                    etiket(L("Sağlayıcı"))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(saglayicilar) { s in Cip(ad: s.name, secili: saglayici == s.id) { saglayici = s.id } }
                        }
                    }
                }
            }
            if let p = onizleme { OdemePlani(sonuc: p, taksitli: taksitSayisi > 1) }
            HataMetni(text: hata)
        }
        .task(id: "\(tutar)|\(taksit)|\(ayOnce)|\(kartId ?? "")|\(saglayici ?? "")") { onizle() }
        .onChange(of: taksit) { _, n in if ayOnce >= n { ayOnce = max(n - 1, 0) } }
        .task {
            guard !ornek, tutar.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 350_000_000)   // geçiş bitsin
            tutarOdak = true
        }
    }

    // Ayını kendin kur: önce maaş (boş, odakta), altında eklenebilecek parçalar; eklenen her parça ay çubuğuna oturur
    private var ayAdimi: some View {
        VStack(alignment: .leading, spacing: 16) {
            baslik(L("Ayını kendin kur"), L("Gelirini ve düzenli giderlerini parça parça ekle; ay sonunda ne kaldığını gör."))
            KurulanAy(parcalar: parcalar, buAy: ayBuAy, baslik: L("Senin ayın"))
            ForEach($bloklar) { $b in blokSatiri($b) }
            if !eklenmemis.isEmpty {
                etiket(bloklar.isEmpty ? L("Parça ekle") : L("Başka parça ekle"))
                Akan(aralik: 8, satirAraligi: 8) {
                    ForEach(eklenmemis) { k in
                        Button { blokEkle(k) } label: {
                            Label(k.desc, systemImage: "plus")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Tema.metin)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Tema.yuzey, in: Capsule())
                                .overlay(Capsule().strokeBorder(Tema.cizgi2, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Text(L("Tutarlar yaklaşık olabilir; sonra Harcamalar ve Varlıklar'dan düzeltirsin."))
                .font(.footnote).foregroundStyle(Tema.metin3)
                .fixedSize(horizontal: false, vertical: true)
            HataMetni(text: hata)
        }
        .sensoryFeedback(.increase, trigger: bloklar.count)
    }

    private func blokSatiri(_ b: Binding<Blok>) -> some View {
        let blok = b.wrappedValue
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 3).fill(renk(blok.id)).frame(width: 6, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(blok.kalem.desc).font(.body.weight(.semibold)).foregroundStyle(Tema.metin)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(blok.kalem.hint.isEmpty || blok.kalem.hint == blok.kalem.tekrar ? blok.kalem.tekrar : "\(blok.kalem.tekrar) · \(blok.kalem.hint)")
                    .font(.caption).foregroundStyle(Tema.metin3).lineLimit(3).fixedSize(horizontal: false, vertical: true)   // Almanya'nın açıklamaları uzun (Nebenkosten, Abschlag)
            }
            Spacer(minLength: 6)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(Bicim.homeSymbol).font(.subheadline.weight(.semibold)).foregroundStyle(Tema.metin3)
                TextField(L("0"), text: b.tutar)
                    .font(.title3.weight(.bold)).monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.decimalPad)
                    .focused($blokOdak, equals: blok.id)
                    .frame(width: 96)
            }
            Button { blokSil(blok.id) } label: {
                Image(systemName: "xmark.circle.fill").font(.body).foregroundStyle(Tema.metin3)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Kaldır"))
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background { KartZemini(yaricap: Tema.yaricapOrta, cizgi: true, golge: 0.04) }
        .transition(.asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity), removal: .opacity))
    }

    private var sonuc: some View {
        VStack(alignment: .leading, spacing: 16) {
            baslik(L("Planın hazır"), nil)
            if let o = ozet {
                if !kurulan.isEmpty {
                    // Kurulan ayın nakit kalemleri (kira, faturalar) Özet'in toplamlarına da girer: "Bu ay ödenecek" ya da
                    // "İlk ödemen" onları kartın ödemesi gibi göstermesin. Kartın ödemesi ayrı, ayın kalanı çubukta
                    if let k = kartOdemesi(o) { ilkOdemeKarti(k, o, kalan: false) }
                    else if let b = bugun { kartTakvimi(b) }
                    KurulanAy(parcalar: kurulan, buAy: ayBuAy, baslik: L("Kendi kurduğun ay"))
                } else if o.dueThisMonth > 0.004 {
                    BuAyKarti(o: o)
                } else if let ilk = o.upcomingPayments.first {
                    ilkOdemeKarti(ilk, o)
                } else if let b = bugun {
                    kartTakvimi(b)   // kartı girip harcamayı atlayan: bugünkü alışverişin ödeme günü
                } else {
                    Kart { Text(L("Ödenecek taksit yok")).font(.subheadline).foregroundStyle(Tema.metin2) }
                }
                // Hatırlatma teklifi tutarın hemen altında: altındaki düğmeler ondan sorar. Önceden "Bir harcama daha
                // ekle"nin altındaydı; Kasım 2026'da teklifi gören 4 kişinin 4'ü "Şimdi değil" dedi
                if let p = hatirlatilacak {
                    hatirlatmaKarti(BildirimOnizlemesi(odeme: p), L("Son ödeme gününden bir gün önce bildirim gelir. Ayarlar'dan değiştirebilirsin."))
                } else if kesimTeklifi, let b = bugun {
                    hatirlatmaKarti(BildirimOnizlemesi(kesimKarti: kartAdiTemiz, kesim: b.statementCutoff, sonOdeme: b.dueDate),
                                    L("Kesim gününden bir gün önce bildirim gelir. Ayarlar'dan değiştirebilirsin."))
                }
                if let aciklama, kurulan.isEmpty ? !o.upcomingPayments.isEmpty : kartOdemesi(o) != nil {
                    Label(aciklama, systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(Tema.metin2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                KucukDugme(ad: eklenen > 0 ? L("Bir harcama daha ekle") : L("Bir harcama ekle"), simge: "plus") { dahaEkle() }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .sensoryFeedback(.success, trigger: ozet != nil)
    }

    // Harcamaların kendiliğinden eklenmesi (Apple Pay, banka SMS'i): ücretsiz, her ülkede. "Planın hazır"dan sonra, değeri
    // görmüş kullanıcıya: elle yazmanın yükünü kaldırır, uygulamaya her ödemede geri getirir (bildirim). Kurulum Kısayollar'da
    // olduğundan akış kurulumu beklemez: ekran açılır, dönünce "Devam"
    private var otomatikAdimi: some View {
        VStack(alignment: .leading, spacing: 16) {
            baslik(L("Harcamaların kendiliğinden eklensin"),
                   L("Ödeme yapınca CashFollow kaydı kendisi tutar; tek tek yazman gerekmez. Bir kez kurarsın."))
            OtomatikOnizleme(kart: kartId != nil && !kartAdiBos ? kartAdiTemiz : nil)
            OtomatikSecenekleri(kaynak: "onboarding", acik: Binding(get: { otomatikYol }, set: { y in
                otomatikYol = y
                if let y { otomatikAcildi = y.rawValue }
            }))
            Text(L("Ücretsiz. Ödemelerin ve mesajların telefonundan çıkmaz. İstersen sonra Ayarlar'dan kurarsın."))
                .font(.footnote).foregroundStyle(Tema.metin3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // Premium'un yapay zekâ asistanı: kullanıcının kendi sıradaki ödemesiyle örnek bir soru ve cevap
    private var asistanAdimi: some View {
        VStack(alignment: .leading, spacing: 16) {
            baslik(L("Kartlarını yapay zekâya sor"),
                   L("CashFollow'u Claude, ChatGPT ya da Gemini'ye bağla; yazarak sor, o hesaplasın ve eklesin."))
            SohbetOnizlemesi(soru: L("Kartıma sıradaki ödemem ne zaman?"), cevap: asistanCevabi)
            Kart(dolgu: 14) {
                madde("doc.text.viewfinder", L("Ekstreni ver, taksitleri o eklesin"))
                madde("text.bubble", L("“Telefonu 6 taksitle karta ekle” demen yeter"))
                madde("questionmark.circle", L("Almadan önce sor: hangi ay ne ödersin?"))
            }
            Text(L("Yapay zekâ asistanı CashFollow Premium'da. Bağlamak için ücretsiz bir hesap açarsın."))
                .font(.footnote).foregroundStyle(Tema.metin3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func madde(_ simge: String, _ metin: String) -> some View {
        Label { Text(metin).fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: simge).foregroundStyle(Tema.marka).frame(width: 22)
        }
        .font(.subheadline)
    }

    // Örnek cevap: kartın sıradaki ödemesi (karşılamada girilen kayıttan); yoksa genel bir cümle
    private var asistanCevabi: String {
        guard let p = ozet?.upcomingPayments.first(where: { $0.card != "Nakit" }) ?? ozet?.upcomingPayments.first else {
            return L("Kartını ve harcamalarını ekledikçe her ayın ödemesini söylerim.")
        }
        return L("{0} günü {1} için {2} ödeyeceksin.", Bicim.day(p.date), Bicim.kartAdi(p.card), Bicim.tl(p.total))
    }

    // ── Parçalar ────────────────────────────────────────────────────────────────

    private func baslik(_ b: String, _ alt: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(b).font(.title.bold()).foregroundStyle(Tema.metin)
                .fixedSize(horizontal: false, vertical: true)
            if let alt {
                Text(alt).font(.body).foregroundStyle(Tema.metin2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 2)
    }

    private func etiket(_ s: String) -> some View {
        Text(s).font(.footnote.weight(.semibold)).foregroundStyle(Tema.metin3)
    }

    // Menülü çip ("Diğer"; seçiliyse değeri yazar)
    private func menuEtiketi(_ s: String, secili: Bool) -> some View {
        Text(s).font(.subheadline.weight(.semibold))
            .foregroundStyle(secili ? Tema.ustMetin : Tema.metin)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(secili ? Tema.metin : Tema.yuzey, in: Capsule())
            .overlay(Capsule().strokeBorder(Tema.cizgi2, lineWidth: secili ? 0 : 1))
    }

    // Taksit: taksidin öne çıktığı ülkede çipler (harcama formundaki gibi), başka ülkede "Taksitli" anahtarı
    @ViewBuilder private var taksitSecimi: some View {
        if model.installmentsPrimary {
            etiket(L("Taksit"))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(taksitler, id: \.self) { n in
                        Cip(ad: n == 1 ? L("Peşin") : "\(n)", secili: taksit == n) { taksit = n }
                    }
                    Menu {
                        Picker(L("Taksit"), selection: $taksit) {
                            ForEach(2...60, id: \.self) { Text(L("{0} taksit", $0)).tag($0) }
                        }
                    } label: {
                        menuEtiketi(taksitler.contains(taksit) ? L("Diğer") : L("{0} taksit", taksit), secili: !taksitler.contains(taksit))
                    }
                }
            }
        } else {
            Toggle(L("Taksitli"), isOn: Binding(get: { taksit > 1 }, set: { acik in withAnimation { taksit = acik ? 3 : 1 } }))
                .font(.subheadline)
        }
    }

    // Taksitli harcama ne zaman alındı: geçmiş aylarda alınanın ödenen taksitleri düşer. Seçenekler taksit sayısından
    // az ay önce (n taksitli harcama n ay önce alındıysa bütün taksitleri ödenmiştir; "Planın hazır" boş kalırdı)
    @ViewBuilder private var neZaman: some View {
        let enFazla = min(taksit - 1, 12)
        etiket(L("Ne zaman aldın?"))
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Cip(ad: L("Bu ay"), secili: ayOnce == 0) { ayOnce = 0 }
                Cip(ad: L("Geçen ay"), secili: ayOnce == 1) { ayOnce = 1 }
                ForEach([2, 3].filter { $0 <= enFazla }, id: \.self) { n in
                    Cip(ad: L("{0} ay önce", n), secili: ayOnce == n) { ayOnce = n }
                }
                if enFazla >= 4 {
                    Menu {
                        Picker(L("Ne zaman aldın?"), selection: $ayOnce) {
                            ForEach(4...enFazla, id: \.self) { Text(L("{0} ay önce", $0)).tag($0) }
                        }
                    } label: {
                        menuEtiketi(ayOnce > 3 ? L("{0} ay önce", ayOnce) : L("Diğer"), secili: ayOnce > 3)
                    }
                }
            }
        }
    }

    private func ilkOdemeKarti(_ ilk: Ozet.Yaklasan, _ o: Ozet, kalan: Bool = true) -> some View {
        Kart {
            HStack {
                Text(L("İlk ödemen")).font(.subheadline).foregroundStyle(Tema.metin2)
                Spacer()
                Text(Bicim.relative(ilk.date)).font(.subheadline.weight(.semibold))
            }
            BuyukTutar(deger: ilk.total)
            Text("\(Bicim.kartAdi(ilk.card)) · \(Bicim.day(ilk.date))").font(.subheadline).foregroundStyle(Tema.metin2)
            if kalan {   // kurulan ayın süresiz kirası, faturaları da kalan toplama girer: o zaman gösterilmez
                Ayirici()
                IstatistikSatiri(ogeler: [Istatistik(etiket: L("Kalan bütün taksitler"), deger: Bicim.tl(o.remainingTotal))])
            }
        }
    }

    private func hatirlatmaKarti(_ onizleme: BildirimOnizlemesi, _ not: String) -> some View {
        Kart {
            HStack(spacing: 10) {
                Image(systemName: "bell.badge").font(.title3).foregroundStyle(Tema.metin2)
                Text(L("Ödeme günlerini hatırlatayım mı?")).font(.body.weight(.semibold))
            }
            onizleme
            Text(not)
                .font(.footnote).foregroundStyle(Tema.metin2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // Kartı girip harcamayı atlayan: bugünkü alışverişin hangi gün ödeneceği (kesim ve son ödeme gününden)
    private func kartTakvimi(_ b: KartGorunumu.Bugun) -> some View {
        Kart {
            HStack {
                Text(L("Bugün alırsan ödeme günü")).font(.subheadline).foregroundStyle(Tema.metin2)
                Spacer()
                Text(Bicim.relative(b.dueDate)).font(.subheadline.weight(.semibold))
            }
            Text(Bicim.day(b.dueDate)).font(.system(size: 34, weight: .bold)).foregroundStyle(Tema.metin)
            Text(kartAdiTemiz).font(.subheadline).foregroundStyle(Tema.metin2)
            Ayirici()
            Text(L("{0} dahil yapılan harcamalar {1} günü ödenir; sonrakiler bir ay sonra.", Bicim.day(b.statementCutoff), Bicim.day(b.dueDate)))
                .font(.footnote).foregroundStyle(Tema.metin2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // Pay in 4 (şimdi al sonra öde): taksidin ikincil olduğu ve sağlayıcıların sunulduğu ülkede kart adımında ikinci yol.
    // Türkiye dışında kart adımında ✕ ile kapatma yüksekti (Kasım 2026: 6 kişinin 5'i); kartı olmayan ya da Pay in 4
    // kullanan kart adını yazmadan harcamaya geçer
    private var payIn4Var: Bool { model.bnplAllowed && !model.installmentsPrimary && !saglayicilar.isEmpty }
    private var saglayicilar: [Sabitler.Kategori] { model.bnplProviders().filter { $0.id != "other" } }
    // Sağlayıcıların hepsi Pay in 4 mü (Hollanda'da in3, Riverty ve Billink 3 ödeme: taksit.js bnplPlan)
    private var payIn4: Bool { saglayicilar.allSatisfy({ ($0.count ?? 4) == 4 }) }

    private var payIn4Secenegi: some View {
        Button { payIn4Sec() } label: {
            HStack(spacing: 12) {
                Image(systemName: "calendar.badge.clock").font(.title3).foregroundStyle(Tema.marka)
                VStack(alignment: .leading, spacing: 2) {
                    Text(payIn4 ? L("Pay in 4 ile ödüyorum") : L("Sonra ödemeli alıyorum")).font(.body.weight(.semibold)).foregroundStyle(Tema.metin)
                    Text(saglayicilar.prefix(3).map(\.name).joined(separator: ", ")).font(.footnote).foregroundStyle(Tema.metin2)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Tema.metin3)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { KartZemini(cizgi: true, golge: 0.04) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func payIn4Sec() {
        saglayici = saglayicilar.first?.id
        kartOdak = false
        ilerle(.harcama, yontem: "bnpl")
    }

    // Üstteki ilerlemede adımın yeri (ham değer değil: ay sonradan eklendi)
    private var cubukAdimi: Int {
        switch adim {
        case .giris: return 0
        case .kart: return 1
        case .kesim: return 2
        case .harcama: return 3
        case .ay: return 4
        default: return 5
        }
    }

    // Üstte: geri, ilerleme (5 adım), kapat
    private var ustCubuk: some View {
        HStack(spacing: 8) {
            Button { if let g = geriHedef { git(g) } } label: {
                Image(systemName: "chevron.backward").font(.body.weight(.semibold))
                    .frame(width: 40, height: 40).contentShape(Rectangle())
            }
            .accessibilityLabel(L("Geri"))
            .opacity(geriHedef == nil ? 0 : 1)
            .disabled(geriHedef == nil)
            AdimCubugu(adim: cubukAdimi, toplam: 5)
            Button(action: kapat) {
                Image(systemName: "xmark").font(.body.weight(.semibold))
                    .frame(width: 40, height: 40).contentShape(Rectangle())
            }
            .accessibilityLabel(L("Kapat"))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Tema.metin)
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
        .background(Tema.zemin)
    }

    // Altta (klavyenin üstünde kalır): büyük düğme eksik olanı yazar; altında ikinci seçenek
    private var dugmeler: some View {
        VStack(spacing: 4) {
            switch adim {
            case .giris:
                AltKaydet(eksik: ulke.isEmpty ? L("Ülkeni seç") : nil, baslik: L("Hesap açmadan başla")) { girissizBasla() }
                ikincil(L("Hesabım var, giriş yap")) { girisAc() }
            case .kart:
                AltKaydet(eksik: kartAdiBos ? L("Kartın adını yaz") : nil, baslik: L("Devam")) { ilerle(.kesim, yontem: "typed") }
                if kartId == nil { ikincil(L("Kredi kartım yok")) { atla(.harcama, neden: "no_card") } }
            case .kesim:
                AltKaydet(eksik: kesim == nil ? L("Kesim gününe dokun") : nil, baslik: L("Devam")) {
                    if kartiKaydet() { ilerle(.harcama, yontem: "entered") }
                }
                if kartId == nil { ikincil(L("Bilmiyorum, kartı sonra eklerim")) { atla(.harcama, neden: "unknown") } }
            case .harcama:
                AltKaydet(eksik: (Bicim.parse(tutar) ?? 0) <= 0 ? L("Tutarı yaz") : nil, baslik: L("Hesapla")) {
                    if harcamayiKaydet() { ilerle(ayBitti ? .sonuc : .ay, yontem: "button") }
                }
                // Harcamayı atlayan "Ayını kendin kur"a geçer (kartı olmayan da: önceden akış burada bitiyordu); kartı girip
                // harcamayı atlayan da "Planın hazır"ı görür (bugünkü alışverişin ödeme günü, kesim hatırlatması)
                ikincil(L("Şimdilik atla")) {
                    if eklenen > 0 { git(ayBitti ? .sonuc : .ay) }
                    else if !ayBitti { atla(.ay, neden: "skipped") }
                    else { atla(kartId != nil || !kurulan.isEmpty ? .sonuc : nil, neden: "skipped") }
                }
            case .ay:
                AltKaydet(eksik: ayEksik, baslik: L("Ayımı kaydet")) {
                    if ayiKaydet() { ayBitti = true; ilerle(.sonuc, yontem: "built") }
                }
                ikincil(L("Şimdilik atla")) {
                    ayBitti = true
                    planOlayiniYaz(yarim: true)   // bir kısmı kaydedilip gerisi hata verdiyse
                    atla(kartId != nil || eklenen > 0 || !kurulan.isEmpty ? .sonuc : nil, neden: "skipped")
                }
            case .sonuc:
                if hatirlatilacak != nil || kesimTeklifi {
                    AltKaydet(eksik: nil, baslik: L("Hatırlat")) { hatirlat() }
                    ikincil(L("Şimdi değil")) {
                        if !ornek { Hatirlatma.ertele(kaynak: "onboarding") }
                        sonucSonrasi()
                    }
                } else {
                    AltKaydet(eksik: nil, baslik: L("Devam")) { sonucSonrasi() }
                }
            case .otomatik:
                AltKaydet(eksik: nil, baslik: L("Devam")) { otomatiktenSonra(atlandi: false) }
                if otomatikAcildi == nil { ikincil(L("Sonra kurarım")) { otomatiktenSonra(atlandi: true) } }
            case .asistan:
                AltKaydet(eksik: nil, baslik: L("Premium'u gör")) { premiumuAc() }
                ikincil(L("Şimdi değil")) { asistaniAtla() }
            }
        }
        .disabled(bekliyor)
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Tema.zemin)
    }

    private func ikincil(_ ad: String, _ eylem: @escaping () -> Void) -> some View {
        Button(action: eylem) {
            Text(ad).font(.subheadline.weight(.medium)).foregroundStyle(Tema.metin2)
                .frame(maxWidth: .infinity).padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // ── Durum ───────────────────────────────────────────────────────────────────

    private var kartAdiTemiz: String { kartAdi.trimmingCharacters(in: .whitespaces) }
    private var kartAdiBos: Bool { kartAdiTemiz.isEmpty }
    private var taksitSayisi: Int {
        if let s = saglayici { return saglayicilar.first(where: { $0.id == s })?.count ?? 4 }
        return kartId == nil ? 1 : taksit
    }

    // Geri: kart kaydedildikten sonra kesime dönülebilir (günler düzeltilir); harcama kaydedildikten sonra dönülmez
    private var geriHedef: Adim? {
        switch adim {
        case .kesim: return .kart
        case .harcama: return eklenen > 0 ? nil : (kartId != nil ? .kesim : .kart)
        case .ay: return eklenen > 0 ? nil : .harcama
        default: return nil
        }
    }

    // "Bugünkü harcamalar ne zaman ödenir" (kartın bugünkü kesimi ve son ödemesi)
    private var aciklama: String? {
        guard let b = bugun else { return nil }
        return L("{0} dahil yapılan harcamalar {1} günü ödenir.", Bicim.day(b.statementCutoff), Bicim.day(b.dueDate))
    }

    // Hatırlatma sorulacak ödeme: kartın sıradaki ödemesi; bildirim izni daha önce sorulmadıysa
    private var hatirlatilacak: Ozet.Yaklasan? { hatirlatilacak(ozet) }

    // Harcamasız kartlı kullanıcıya kesim günü hatırlatması (ödeme hatırlatmasıyla aynı izin, Hatirlatma.ac)
    private var kesimTeklifi: Bool {
        guard let o = ozet, kartOdemesi(o) == nil, bugun != nil else { return false }
        return ornek || (!Hatirlatma.acik && izin == .notDetermined)
    }

    // Kartın sıradaki ödemesi (kurulan ayın nakit kalemleri değil)
    private func kartOdemesi(_ o: Ozet) -> Ozet.Yaklasan? { o.upcomingPayments.first { $0.card != "Nakit" } }

    private func hatirlatilacak(_ o: Ozet?) -> Ozet.Yaklasan? {
        guard let o, let p = o.upcomingPayments.first(where: { $0.card != "Nakit" && $0.late != true }) else { return nil }
        if ornek { return p }
        return !Hatirlatma.acik && izin == .notDetermined ? p : nil
    }

    private var kisi: String { ((try? model.read("list_people") as KisiListesi)?.people.first?.id) ?? "ben" }

    private func hazirla() {
        guard !hazir else { return }
        hazir = true
        if ornek {
            let tr = Ornek.ulke == "TR"
            ulke = Ornek.ulke
            kartAdi = (ornekBos && baslangic == 1) ? "" : (tr ? "Bonus" : "Chase Sapphire")
            kesim = (ornekBos && baslangic == 2) ? nil : (tr ? 10 : 3)
            sonOdeme = tr ? 20 : 24
            taksit = tr ? 6 : 1
            if baslangic >= 3 {
                kartId = ornekKart()
                tutar = tr ? "36000" : "1800"
            }
            if baslangic >= 4, ((try? model.read("list_purchases", ["status": "all", "limit": 1]) as HarcamaListesi)?.count ?? 0) == 0 {
                harcamayiKaydet()
            }
            if ornekAy, baslangic == 4 {
                kalemler = model.motor?.planItems() ?? []
                bloklar = zip(kalemler.prefix(4), ornekTutarlar).map { Blok(kalem: $0, tutar: $1) }
                ayiKaydet()
            }
        } else {
            ulke = Karsilama.varsayilanUlke(kayitli: Depo.offlineCountry, bolge: Locale.current.region?.identifier,
                                            paraBirimi: Locale.current.currency?.identifier, ulkeler: model.constants?.countries ?? [])
            ulkeKesin = !ulke.isEmpty
        }
        adim = Adim(rawValue: min(max(baslangic, 0), 7)) ?? .giris
        if adim == .ay { ayiHazirla() } else if adim.rawValue >= Adim.sonuc.rawValue { sonucuHazirla() }
        adimGosterildi(adim)
    }

    private func adimGosterildi(_ a: Adim) {
        adimBasi = Date()
        guard !ornek else { return }
        Karsilama.olay("onboarding_step_viewed", ["step": a.ad, "step_index": a.rawValue])
    }

    private func saniye(_ d: Date, _ ust: Int) -> Int { min(max(Int(Date().timeIntervalSince(d)), 0), ust) }

    // Adım tamam: olayı yazar, sonrakine geçer
    private func ilerle(_ hedef: Adim, yontem: String) {
        if !ornek {
            Karsilama.olay("onboarding_step_completed", ["step": adim.ad, "step_index": adim.rawValue,
                                                         "seconds": saniye(adimBasi, 600), "method": yontem])
        }
        git(hedef)
    }

    private func atla(_ hedef: Adim?, neden: String) {
        atlanan += 1
        if !ornek {
            Karsilama.olay("onboarding_step_skipped", ["step": adim.ad, "reason": neden, "seconds": saniye(adimBasi, 600)])
        }
        if let hedef { git(hedef) } else { bitir() }
    }

    private func git(_ hedef: Adim) {
        hata = nil
        // Harcamaya ilk gelişte taksit: kartla ve taksidin öne çıktığı ülkede 6, değilse peşin
        if hedef == .harcama, tutar.isEmpty { taksit = kartId != nil && model.installmentsPrimary ? 6 : 1 }
        if hedef == .kart { saglayici = nil }   // Pay in 4'ten geri dönüldü
        withAnimation(.snappy(duration: 0.3)) { adim = hedef }
        if hedef == .ay { ayiHazirla() }
        if hedef == .sonuc { sonucuHazirla() }
    }

    private func girissizBasla() {
        guard !ornek else { return git(.kart) }
        model.continueOffline(country: ulke, kaynak: "onboarding", kapat: false)
        ilerle(.kart, yontem: "button")
    }

    private func girisAc() {
        guard !ornek else { return }
        Karsilama.olay("onboarding_account_choice", ["choice": "login"])
        girisAcik = true
    }

    // Kart: ilk kayıtta add_card (limit yok, otomatik ödenir; ayrıntısı sonra Kartlar'da), geri dönülünce update_card
    @discardableResult
    private func kartiKaydet() -> Bool {
        guard let k = kesim, !kartAdiBos else { return false }
        do {
            if let id = kartId {
                try model.write("update_card", ["card": id, "name": kartAdiTemiz, "cutoff_day": k, "due_day": sonOdeme])
            } else {
                kartId = try model.write("add_card", ["name": kartAdiTemiz, "cutoff_day": k, "due_day": sonOdeme, "auto_pay": true,
                                                      "limit": 0, "last4": ""], as: KartEklendi.self).card.id
                if !ornek { Analitik.olay("card_added", ["source": "onboarding", "is_first": true]) }
            }
            return true
        } catch {
            hata = error.localizedDescription
            return false
        }
    }

    private func harcamaArgumanlari() -> [String: Any]? {
        guard let t = Bicim.parse(tutar), t > 0 else { return nil }
        let n = taksitSayisi
        var a: [String: Any] = ["description": n > 1 ? L("Taksitli alışveriş") : L("Harcama"), "amount": t, "installments": n,
                                "date": Bicim.key(Karsilama.tarih(ayOnce: n > 1 && saglayici == nil ? ayOnce : 0)),
                                "card": kartId ?? "nakit", "person": kisi]
        if let s = saglayici {
            a["bnpl"] = s
            a["description"] = saglayicilar.first { $0.id == s }?.name ?? "Pay in 4"
        }
        return a
    }

    // Ödeme planı önizlemesi (kaydetmeden; harcama düzenlemedeki gibi add_purchase dry_run)
    private func onizle() {
        guard var a = harcamaArgumanlari() else { onizleme = nil; return }
        a["dry_run"] = true
        onizleme = try? model.read("add_purchase", a) as HarcamaSonucu
    }

    @discardableResult
    private func harcamayiKaydet() -> Bool {
        guard let a = harcamaArgumanlari() else { return false }
        do {
            _ = try model.write("add_purchase", a, as: HarcamaSonucu.self)
            eklenen += 1
            guard !ornek else { return true }
            Puanlama.olumluAn(titresim: false)
            let n = taksitSayisi
            Analitik.olay("purchase_added", ["installments": n, "repeat": false, "bnpl": saglayici != nil, "bonus": 0, "cash": kartId == nil,
                                             "afford_shown": false, "source": "onboarding", "is_first": eklenen == 1,
                                             "months_ago": n > 1 ? ayOnce : 0])
            return true
        } catch {
            hata = error.localizedDescription
            return false
        }
    }

    // "Planın hazır": Özet'in hesabı, kartın bugünkü kesimi, bildirim izni
    private func sonucuHazirla() {
        Task {
            if !ornek { izin = await Hatirlatma.izinDurumu() }
            if let id = kartId {
                bugun = (try? model.read("list_cards") as KartBugunu)?.cards.first { $0.id == id }?.purchaseToday
            }
            let o = try? model.read("get_overview") as Ozet
            if let o { ayBuAy = buAyKurulansiz(o) }   // "Bir harcama ekle"den dönünce de güncel
            withAnimation(.snappy) { ozet = o }
            guard !ornek, let o else { return }
            Karsilama.etkinlesmeyiDenetle(model, akista: true)
            guard !ahaYazildi else { return }
            ahaYazildi = true
            let yaklasan = kurulan.isEmpty ? o.upcomingPayments : o.upcomingPayments.filter { $0.card != "Nakit" }
            Karsilama.olay("onboarding_aha_viewed", ["has_due_this_month": buAyKurulansiz(o) > 0.004,
                                                     "upcoming_count": min(yaklasan.count, 10),
                                                     "installments": taksitSayisi, "seconds_since_start": saniye(akisBasi, 1800),
                                                     "reminder_offered": hatirlatilacak(o) != nil || kesimTeklifi,
                                                     "card_only": yaklasan.isEmpty && bugun != nil,
                                                     "bnpl": saglayici != nil, "plan_blocks": kurulan.count])
        }
    }

    // ── Ayını kendin kur ──

    private var parcalar: [AyParcasi] {
        bloklar.map { b in
            AyParcasi(id: b.id, ad: b.kalem.desc, gelir: b.kalem.side == "in", aylik: (Bicim.parse(b.tutar) ?? 0) / Double(max(b.kalem.every ?? 1, 1)),
                  renk: renk(b.id), tarih: b.kalem.date, tutar: Bicim.parse(b.tutar) ?? 0)
        }
    }
    private var eklenmemis: [Motor.Sablon] { kalemler.filter { k in !bloklar.contains { $0.id == k.id } } }
    private var ayEksik: String? {
        if bloklar.isEmpty { return L("Bir parça ekle") }
        return bloklar.contains { (Bicim.parse($0.tutar) ?? 0) > 0 } ? nil : L("Tutarı yaz")
    }
    // Gelir yeşil; giderler eklenme sırasıyla serinin yeşil olmayan renkleri (gelirle karışmasın)
    private func renk(_ id: String) -> Color {
        guard let b = bloklar.first(where: { $0.id == id }) else {
            return kurulan.first { $0.id == id }?.renk ?? Tema.nakit
        }
        if b.kalem.side == "in" { return Tema.iyi }
        let giderler = bloklar.filter { $0.kalem.side != "in" }
        let sira = [0, 1, 3, 4, 6, 7]
        return Tema.seri(sira[(giderler.firstIndex { $0.id == id } ?? 0) % sira.count])
    }

    // Adıma ilk gelişte: parçalar, akışta girilenin bu ayki ödemesi; maaş hazır eklenir (odakta)
    private func ayiHazirla() {
        if kalemler.isEmpty { kalemler = model.motor?.planItems() ?? [] }
        if let o = try? model.read("get_overview") as Ozet { ayBuAy = buAyKurulansiz(o) }
        guard !ayGoruldu else { return }
        ayGoruldu = true
        if ornek {
            bloklar = zip(kalemler.prefix(4), ornekTutarlar).map { Blok(kalem: $0, tutar: ornekBos ? "" : $1) }
            return
        }
        if let maas = kalemler.first(where: { $0.side == "in" }) {
            bloklar = [Blok(kalem: maas, tutar: "")]
            Task {
                try? await Task.sleep(nanoseconds: 350_000_000)   // geçiş bitsin
                blokOdak = maas.id
            }
        }
    }

    // Örnek ay: maaş, kira, faturalar, dördüncü kalem (yerel biçimde: en_US'de "55,08" 5508 okunur)
    private var ornekTutarlar: [String] {
        Ornek.ulke == "TR" ? ["45000", "20000", "2500", "1200"]
            : ["3200", "1150", "95", 55.08.formatted(.number.precision(.fractionLength(2)).grouping(.never))]
    }

    private func blokEkle(_ k: Motor.Sablon) {
        withAnimation(.snappy(duration: 0.25)) { bloklar.append(Blok(kalem: k, tutar: "")) }
        blokOdak = k.id
    }

    private func blokSil(_ id: String) {
        withAnimation(.snappy(duration: 0.25)) { bloklar.removeAll { $0.id == id } }
    }

    // Parçaları kaydeder: gelir add_entry (ana para biriminde), gider nakit ve tekrarlayan add_purchase; tutarsızlar atlanır
    @discardableResult
    private func ayiKaydet() -> Bool {
        let dolu = bloklar.filter { (Bicim.parse($0.tutar) ?? 0) > 0 }
        guard !dolu.isEmpty else { return false }
        let renkler = Dictionary(uniqueKeysWithValues: dolu.map { ($0.id, renk($0.id)) })
        var kaydedilen: [AyParcasi] = []
        do {
            for b in dolu {
                let k = b.kalem, t = Bicim.parse(b.tutar) ?? 0
                var a: [String: Any] = ["amount": t, "description": k.desc, "date": k.date, "person": kisi, "repeat": k.repeat]
                if let n = k.every, n != 1 { a["repeat_every"] = n }
                if k.side == "in" {
                    a["asset"] = Bicim.home
                    a["direction"] = "in"
                    try model.write("add_entry", a)
                } else {
                    a["installments"] = 1
                    a["card"] = "nakit"
                    if let c = k.category { a["category"] = c }
                    try model.write("add_purchase", a)
                }
                kaydedilen.append(AyParcasi(id: b.id, ad: k.desc, gelir: k.side == "in", aylik: t / Double(max(k.every ?? 1, 1)),
                                        renk: renkler[b.id] ?? Tema.nakit, tarih: k.date, tutar: t))
            }
        } catch {
            hata = error.localizedDescription
            bloklar.removeAll { b in kaydedilen.contains { $0.id == b.id } }   // kaydedilenler yeniden yazılmasın
            kurulan += kaydedilen
            return false
        }
        kurulan += kaydedilen
        bloklar = []
        planOlayiniYaz(yarim: false)
        return true
    }

    private func planOlayiniYaz(yarim: Bool) {
        guard !ornek, !planOlayi, !kurulan.isEmpty else { return }
        planOlayi = true
        Karsilama.olay("onboarding_plan_built", ["blocks": kurulan.count, "income": kurulan.contains(where: \.gelir),
                                                 "items": kurulan.map(\.id).joined(separator: ","), "partial": yarim,
                                                 "with_card": kartId != nil, "seconds": saniye(adimBasi, 600)])
    }

    // Özet'in bu ayki toplamından kurulan ayın bu ay düşen nakit giderleri çıkar: kalan, akışta girilen kart / harcamanınki
    private func buAyKurulansiz(_ o: Ozet) -> Double {
        let kurulanBuAy = kurulan.filter { !$0.gelir && $0.tarih.hasPrefix(o.month) }.reduce(0.0) { $0 + $1.tutar }
        return max(0, o.dueThisMonth - kurulanBuAy)
    }

    private func dahaEkle() {
        if !ornek { Karsilama.olay("onboarding_add_another", ["count": eklenen]) }
        tutar = ""
        ayOnce = 0
        onizleme = nil
        git(.harcama)
    }

    private func hatirlat() {
        guard !ornek, !bekliyor else { return }
        bekliyor = true
        Task {
            hatirlatmaAcildi = await Hatirlatma.ac(model, kaynak: "onboarding")
            bekliyor = false
            sonucSonrasi()
        }
    }

    // "Planın hazır"dan sonra: kendiliğinden ekleme (kurulmadıysa), sonra Premium'u olmayana yapay zekâ asistanı ekranı
    private func sonucSonrasi() {
        if ornek { return }
        if Otomatik.kurulu { asistanaYaDaSona() } else { git(.otomatik) }
    }

    private func otomatiktenSonra(atlandi: Bool) {
        guard !ornek else { return }
        if atlandi {
            Karsilama.olay("onboarding_step_skipped", ["step": adim.ad, "reason": "later", "seconds": saniye(adimBasi, 600)])
        } else {
            Karsilama.olay("onboarding_step_completed", ["step": adim.ad, "step_index": adim.rawValue,
                                                         "seconds": saniye(adimBasi, 600), "method": otomatikAcildi ?? "continue"])
        }
        asistanaYaDaSona()
    }

    private func asistanaYaDaSona() {
        if abonelik.premium { bitir(hatirlatma: hatirlatmaAcildi) } else { git(.asistan) }
    }

    private func premiumuAc() {
        guard !ornek else { return }
        Karsilama.olay("onboarding_step_completed", ["step": adim.ad, "step_index": adim.rawValue,
                                                     "seconds": saniye(adimBasi, 600), "method": "paywall"])
        odemeAcik = true   // kapanınca bitir (sheet onDismiss)
    }

    private func asistaniAtla() {
        guard !ornek else { return }
        Karsilama.olay("onboarding_step_skipped", ["step": adim.ad, "reason": "not_now", "seconds": saniye(adimBasi, 600)])
        bitir(hatirlatma: hatirlatmaAcildi)
    }

    private func kapat() {
        guard !ornek else { return }
        if adim == .asistan { return asistaniAtla() }   // akış zaten tamamlandı: ✕ "Şimdi değil" demek
        if adim == .otomatik {
            Karsilama.olay("onboarding_step_skipped", ["step": adim.ad, "reason": "closed", "seconds": saniye(adimBasi, 600)])
            return bitir(hatirlatma: hatirlatmaAcildi)
        }
        Karsilama.olay("onboarding_closed", ["step": adim.ad, "seconds": saniye(adimBasi, 600)])
        bitir(yol: "closed")
    }

    private func bitir(yol: String = "offline", hatirlatma: Bool = false) {
        guard !ornek else { return }
        Karsilama.bitir(yol: yol, ["seconds_total": saniye(akisBasi, 1800), "card": kartId != nil, "purchase": eklenen > 0,
                                   "reminders": hatirlatma, "steps_skipped": atlanan, "auto_add_opened": otomatikAcildi ?? "none",
                                   "plan_blocks": kurulan.count])
        model.showWelcome = false
    }

    // Ekran görüntüleri: örnek kart (yoksa eklenir)
    private func ornekKart() -> String? {
        if let c = (try? model.read("list_cards") as KartListesi)?.cards.first { return c.id }
        return try? model.write("add_card", ["name": kartAdi, "cutoff_day": kesim ?? 10, "due_day": sonOdeme, "auto_pay": true,
                                             "limit": 0, "last4": ""], as: KartEklendi.self).card.id
    }
}

// add_card'ın cevabından yalnızca kartın kimliği
private struct KartEklendi: Decodable {
    struct Kimlik: Decodable { let id: String }
    let card: Kimlik
}

// list_cards'tan kartın bugünkü harcamasının kesimi ve son ödemesi
private struct KartBugunu: Decodable {
    struct Gun: Decodable { let id: String; let purchaseToday: KartGorunumu.Bugun? }
    let cards: [Gun]
}

// Harcamanın ödeme planı: ekstre kesimi, ilk ödeme; taksitliyse son ödeme ve taksit tutarı
private struct OdemePlani: View {
    let sonuc: HarcamaSonucu
    let taksitli: Bool

    var body: some View {
        let p = sonuc.preview
        Kart {
            KartBasligi(L("Ödeme planı"))
            VStack(spacing: 8) {
                if let cut = p?.statementCutoff { Satir(title: L("Ekstre kesimi"), value: Bicim.day(cut)) }
                Satir(title: L("İlk ödeme"), value: Bicim.day(p?.firstPayment ?? sonuc.purchase.nextPayment?.date))
                if taksitli {
                    Satir(title: L("Son ödeme"), value: Bicim.day(p?.lastPayment ?? sonuc.purchase.lastPaymentDate))
                    Satir(title: L("Taksit tutarı"), value: Bicim.tl(p?.perInstallment ?? sonuc.purchase.perInstallment))
                }
            }
            .font(.subheadline)
        }
    }
}

// İlerleme: dört çizgi, geçilenler koyu
private struct AdimCubugu: View {
    let adim: Int
    let toplam: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...toplam, id: \.self) { i in
                Capsule().fill(i <= adim ? Tema.metin : Tema.yuzey3).frame(height: 4)
            }
        }
        .animation(.snappy, value: adim)
        .accessibilityElement()
        .accessibilityLabel(L("Adım {0} / {1}", adim, toplam))
    }
}

// Ayın günleri (1…31), 7 sütun; dokunulan seçilir
private struct GunIzgarasi: View {
    let secili: Int?
    let sec: (Int) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 8) {
            ForEach(1...31, id: \.self) { g in
                Button { sec(g) } label: {
                    Text("\(g)")
                        .font(.body.weight(secili == g ? .bold : .medium)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(secili == g ? Tema.ustMetin : Tema.metin)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(secili == g ? Tema.metin : Tema.yuzey, in: Circle())
                        .overlay(Circle().strokeBorder(secili == g ? Color.clear : Tema.cizgi2, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Ayın {0}", g))
                .accessibilityAddTraits(secili == g ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: secili)
    }
}

// Asistanla örnek sohbet: sağda kullanıcının sorusu, solda asistanın cevabı (marka adı yok: hangi asistan olduğu fark etmez)
private struct SohbetOnizlemesi: View {
    let soru: String
    let cevap: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(soru)
                .font(.subheadline.weight(.medium)).foregroundStyle(Tema.ustMetin)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Tema.metin, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 40)
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Tema.marka, in: Circle())
                Text(cevap)
                    .font(.subheadline).foregroundStyle(Tema.metin)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Tema.yuzey2, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .padding(.trailing, 32)
        }
        .accessibilityElement(children: .combine)
    }
}

// Bildirimin önizlemesi: Hatirlatma.kur'un gönderdiği metinle (bir gün önce)
private struct BildirimOnizlemesi: View {
    let baslik: String
    let metin: String
    let gun: Date?   // bildirimin geleceği gün

    // Ödeme günü hatırlatması: son ödemeden bir gün önce
    init(odeme: Ozet.Yaklasan) {
        baslik = L("Yarın ödeme var")
        metin = "\(Bicim.kartAdi(odeme.card)) · \(Bicim.tl(odeme.total))"
        gun = Bicim.date(odeme.date).flatMap { Calendar.current.date(byAdding: .day, value: -1, to: $0) }
    }

    // Kesim günü hatırlatması (Hatirlatma.ekleriKur'daki metinle): kesimden bir gün önce
    init(kesimKarti: String, kesim: String, sonOdeme: String) {
        baslik = L("Yarın {0} kesimi", kesimKarti)
        metin = L("Yarına kadarki alışveriş: son ödeme {0}.", Bicim.day(sonOdeme))
        gun = Bicim.date(kesim).flatMap { Calendar.current.date(byAdding: .day, value: -1, to: $0) }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "creditcard.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Tema.marka, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(verbatim: "CashFollow").font(.footnote.weight(.semibold))
                    Spacer()
                    if let gun { Text(Bicim.day(Bicim.key(gun))).font(.caption).foregroundStyle(Tema.metin3) }
                }
                Text(baslik).font(.subheadline.weight(.semibold))
                Text(metin).font(.subheadline).foregroundStyle(Tema.metin2)
            }
        }
        .padding(12)
        .background(Tema.yuzey2, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// 1. ekranın görseli: arkada iki kart, önde "Bu ay ödenecek" kartının taslağı (tutar yok; para birimi fark etmez)
private struct KartYigini: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            kart(Tema.seri(2)).rotationEffect(.degrees(9)).offset(x: 58)
                .frame(maxHeight: .infinity, alignment: .top)
            kart(Tema.seri(0)).rotationEffect(.degrees(-6)).offset(x: -50, y: 16)
                .frame(maxHeight: .infinity, alignment: .top)
            on
        }
        .frame(maxWidth: .infinity)
        .frame(height: 260)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityHidden(true)
    }

    private func kart(_ renk: Color) -> some View {
        let sekil = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return sekil.fill(renk)
            .overlay(sekil.fill(LinearGradient(colors: [.white.opacity(0.14), .black.opacity(0.24)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(alignment: .topLeading) {
                Image(systemName: "wave.3.right").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.8)).padding(14)
            }
            .frame(width: 200, height: 124)
            .shadow(color: renk.opacity(0.3), radius: 12, y: 8)
    }

    private var on: some View {
        let simdi = Date()
        let gun = { (n: Int) in Bicim.key(Calendar.current.date(byAdding: .day, value: n, to: simdi) ?? simdi) }
        return VStack(alignment: .leading, spacing: 8) {
            Text(L("Bu ay ödenecek")).font(.footnote).foregroundStyle(Tema.metin2)
            Capsule().fill(Tema.yuzey3).frame(width: 128, height: 24)
            Ayirici()
            ForEach([6, 33], id: \.self) { n in   // 27 gün arayla: iki rozet aynı gün numarasını göstermez
                HStack(spacing: 10) {
                    TarihRozeti(tarih: gun(n))
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Circle().fill(Tema.seri(0)).frame(width: 7, height: 7)
                            Capsule().fill(Tema.yuzey3).frame(width: 70, height: 9)
                        }
                        Capsule().fill(Tema.yuzey2).frame(width: 96, height: 8)
                    }
                    Spacer()
                    Capsule().fill(Tema.yuzey3).frame(width: 54, height: 10)
                }
            }
        }
        .padding(14)
        .frame(width: 270)
        .background { KartZemini(cizgi: true, golge: 0.1) }
    }
}

// "Ayını kendin kur"un parçası: hazır kalem ve yazılan tutar
private struct Blok: Identifiable {
    let kalem: Motor.Sablon
    var tutar: String
    var id: String { kalem.id }
}

// Aya oturmuş parça: aylık karşılığıyla (3 ayda bir 55 → 18,33)
private struct AyParcasi: Identifiable {
    let id: String
    let ad: String
    let gelir: Bool
    let aylik: Double
    let renk: Color
    var tarih = ""      // ilk ödeme günü (YYYY-MM-DD)
    var tutar = 0.0     // bir ödemenin tutarı (aylik: aya düşen payı)
}

// Kurulan ay: ay sonunda kalan (gelir yoksa düzenli giderlerin toplamı) ve parçaların yan yana dizildiği çubuk. Çubuğun
// boyu gelir ile giderlerin büyüğü; giderler renk renk, akışta girilen kart / harcamanın bu ayki ödemesi gri, kalan yeşil
private struct KurulanAy: View {
    let parcalar: [AyParcasi]
    let buAy: Double
    let baslik: String

    var body: some View {
        let gelir = parcalar.filter(\.gelir).reduce(0.0) { $0 + $1.aylik }
        let giderler = parcalar.filter { !$0.gelir && $0.aylik > 0 }
        let duzenli = giderler.reduce(0.0) { $0 + $1.aylik }
        let gider = duzenli + buAy   // ay sonunda kalan, kartın bu ayki ödemesinden de sonra
        let kalan = gelir - gider
        Kart {
            KartBasligi(baslik, alt: parcalar.count < 2 ? nil : L("{0} parça", parcalar.count))   // tekili çevrilmez ("1 pieces")
            VStack(alignment: .leading, spacing: 4) {
                Text(gelir > 0 ? L("Ay sonunda kalan") : L("Aylık düzenli giderler")).font(.subheadline).foregroundStyle(Tema.metin2)
                BuyukTutar(deger: gelir > 0 ? kalan : duzenli, boyut: 40, renk: gelir > 0 && kalan < 0 ? Tema.tehlike : Tema.metin)
                    .contentTransition(.numericText())
            }
            cubuk(giderler: giderler, gelir: gelir, gider: gider)
            if gelir > 0 || gider > 0 {
                Akan(aralik: 12, satirAraligi: 6) {
                    if gelir > 0 { lejant(Tema.iyi, "\(L("Gelir")) \(Bicim.tl(gelir, fraction: false))") }
                    ForEach(giderler) { p in lejant(p.renk, p.ad) }
                    if buAy > 0.004 { lejant(Tema.nakit, L("Bu ay ödenecek")) }
                }
            }
        }
        .animation(.snappy(duration: 0.3), value: parcalar.map(\.aylik))
        .accessibilityElement(children: .combine)
    }

    private func cubuk(giderler: [AyParcasi], gelir: Double, gider: Double) -> some View {
        let toplam = max(gelir, gider)
        // Dilimler: giderler, bu ayki ödeme, kalan. Genişlikler aralıklardan sonra kalan alana sığdırılır; küçük dilim en az
        // 3 pt (görünsün), toplam taşarsa hepsi aynı oranda küçülür (sondakiler kırpılmasın)
        let tutarlar = giderler.map(\.aylik) + [buAy > 0.004 ? buAy : 0, gelir > gider ? gelir - gider : 0]
        return GeometryReader { g in
            let dolu = tutarlar.filter { $0 > 0 }.count
            let alan = max(g.size.width - CGFloat(max(dolu - 1, 0)) * 2, 0)
            let ham = tutarlar.map { $0 > 0 && toplam > 0 ? max(CGFloat($0 / toplam) * alan, 3) : 0 }
            let olcek = min(1, alan / max(ham.reduce(0, +), 1))
            let pay = { (i: Int) in ham[i] * olcek }
            HStack(spacing: 2) {
                if toplam <= 0 {
                    Capsule().fill(Tema.yuzey3).frame(maxWidth: .infinity)
                } else {
                    ForEach(Array(giderler.enumerated()), id: \.element.id) { i, p in
                        RoundedRectangle(cornerRadius: 4).fill(p.renk).frame(width: pay(i))
                            .transition(.scale(scale: 0.2, anchor: .leading).combined(with: .opacity))
                    }
                    if buAy > 0.004 { RoundedRectangle(cornerRadius: 4).fill(Tema.nakit).frame(width: pay(giderler.count)) }
                    if gelir > gider { RoundedRectangle(cornerRadius: 4).fill(Tema.iyi.opacity(0.3)).frame(width: pay(giderler.count + 1)) }
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(height: 22)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func lejant(_ renk: Color, _ ad: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(renk).frame(width: 8, height: 8)
            Text(ad).font(.caption).foregroundStyle(Tema.metin2).lineLimit(1)
        }
    }
}

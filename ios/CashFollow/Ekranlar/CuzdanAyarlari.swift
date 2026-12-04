import SwiftUI

// Ayarlar → Apple Pay harcamaları: Cüzdan'daki bir kartla Apple Pay ödemesi yapılınca Kısayollar'ın "İşlem" otomasyonu
// tutarı, işyerini ve kartın adını uygulamaya verir (Cuzdan.swift, Kisayollar.swift → ApplePayHarcamasiEkle). Kurulum
// adımları, gelen son işlemin sonucu ve Cüzdan'daki kartların hangi CashFollow kartına eşlendiği (sola kaydırınca unutulur,
// sonraki harcamada yeniden sorulur). Her ülkede; hesap gerekmez, işlemler telefondan çıkmaz.
struct CuzdanAyarlari: View {
    @EnvironmentObject private var model: Model
    @Environment(\.openURL) private var openURL
    @State private var kisayol = Yapilandirma.cuzdanKisayolu   // app_config'ten (UzakAyar); ekran açılınca yeniden okunur
    @State private var eslesmeler = Cuzdan.eslesmeler
    @State private var kartlar: [KartGorunumu] = []

    var body: some View {
        List {
            Section {
                Text(L("Cüzdan'daki bir kartla Apple Pay ödemesi yapınca iPhone'un Kısayollar uygulaması tutarı, işyerini ve kartı CashFollow'a verir; harcama kendiliğinden eklenir. Bankandan ve ülkenden bağımsız çalışır; hiçbir şey telefonundan çıkmaz."))
                    .font(.footnote).foregroundStyle(Tema.metin2)
                durum
            }

            Section {
                // Hazır kısayol paylaşılmışsa alanları o bağlar: otomasyonun son adımında yalnızca kısayol seçilir
                if let kisayol {
                    adim(1, L("\"Kısayolu ekle\"ye dokun; açılan sayfada kısayolu ekle."))
                    Button(L("Kısayolu ekle")) {
                        Analitik.olay("wallet_shortcut_added")
                        openURL(kisayol)
                    }
                    .fontWeight(.semibold)
                    adim(2, L("Kısayollar uygulamasını aç, alttan Otomasyon'a geç ve yeni otomasyon ekle."))
                    adim(3, L("Cüzdan'ı seç ve Apple Pay ile ödediğin kartları işaretle."))
                    adim(4, L("\"Hemen Çalıştır\"ı seç, \"Çalıştığında Bildir\"i kapat."))
                    adim(5, L("Listeden \"{0}\" kısayolunu seç.", Yapilandirma.cuzdanKisayoluAdi))
                } else {
                    adim(1, L("Kısayollar uygulamasını aç, alttan Otomasyon'a geç ve yeni otomasyon ekle."))
                    adim(2, L("Cüzdan'ı seç ve Apple Pay ile ödediğin kartları işaretle."))
                    adim(3, L("\"Hemen Çalıştır\"ı seç, \"Çalıştığında Bildir\"i kapat."))
                    adim(4, L("Yeni boş otomasyon oluştur ve CashFollow'un \"Apple Pay harcaması ekle\" eylemini ekle."))
                    adim(5, L("Eylemdeki Tutar alanına dokun ve \"Kısayol Girdisi\"ni seç; sonra ona yeniden dokunup Tutar'ı seç. İşyeri ve Kart alanlarını da aynı yolla bağla."))
                }
                Button(L("Kısayollar'ı aç")) {
                    Analitik.olay("wallet_setup_opened")
                    if let u = URL(string: "shortcuts://") { openURL(u) }
                }
            } header: { Text(L("Kurulum")) } footer: {
                Text(L("Yalnızca Apple Pay ile yapılan ödemeler gelir (iOS 17 ve sonrası); kartın kendisiyle ya da numarası girilerek yapılanlar gelmez. Kartın hangisi olduğu ilk harcamada bir kez sorulur."))
            }
            .font(.footnote)

            if !eslesmeler.isEmpty {
                Section {
                    ForEach(eslesmeler.keys.sorted(), id: \.self) { ad in
                        Satir(title: ad, value: kartAdi(eslesmeler[ad]))
                            .swipeActions {
                                Button(L("Unut"), role: .destructive) {
                                    Cuzdan.esle(ad, kart: nil)
                                    eslesmeler = Cuzdan.eslesmeler
                                }
                            }
                    }
                } header: { Text(L("Eşlenen kartlar")) } footer: {
                    Text(L("Cüzdan'daki kart → CashFollow'daki kart. Sola kaydırıp unutursan o karttan gelen sonraki harcamada yeniden sorulur."))
                }
            }

            Section {
                BildirimSatiri()
            } footer: {
                Text(L("Harcama eklenince ve onay bekleyen olunca gelen bildirimler."))
            }
        }
        .navigationTitle(L("Apple Pay harcamaları"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.revision) {
            kartlar = (try? model.read("list_cards") as KartListesi)?.cards ?? []
            eslesmeler = Cuzdan.eslesmeler
        }
        .task {
            await UzakAyar.yenile()
            kisayol = Yapilandirma.cuzdanKisayolu
        }
    }

    private func adim(_ n: Int, _ metin: String) -> some View {
        Text("\(n). \(metin)").foregroundStyle(Tema.metin2)
    }

    private func kartAdi(_ id: String?) -> String {
        guard let id else { return "—" }
        if id == "nakit" { return L("Nakit") }
        return kartlar.first { $0.id == id }?.name ?? L("Silinmiş kart")
    }

    // Kurulum çalışıyor mu: gelen son işlemin zamanı ve sonucu
    @ViewBuilder private var durum: some View {
        if let s = Cuzdan.son {
            let ne = ["added": L("harcama eklendi"), "pending": L("onay bekliyor"), "queued": L("sıraya alındı"),
                      "skipped": L("eklenmedi")][s.kod] ?? s.kod
            Label { Text(L("Son Apple Pay harcaması {0}: {1}", EpostaAyarlari.once(s.zaman), ne)).font(.footnote) }
                icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Tema.iyi) }
        } else {
            Label { Text(L("Henüz Apple Pay harcaması gelmedi. Otomasyonu kurduktan sonra ilk ödemende burada görünür.")).font(.footnote) }
                icon: { Image(systemName: "clock").foregroundStyle(Tema.metin3) }
                .foregroundStyle(Tema.metin2)
        }
    }
}

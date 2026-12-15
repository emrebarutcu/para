import Foundation
import SwiftUI

// Uygulamanın durumu: oturum, ekrandaki veri (Motor.box), eşitleme. Ekranlar veriyi araçlarla okur ve değiştirir
// (read / write); her değişiklikte revision artar, ekranlar yeniden okur, değişen satırlar 1.5 sn sonra buluta yazılır.
@MainActor
final class Model: ObservableObject {
    @Published private(set) var revision = 0
    @Published private(set) var session: Oturum?
    @Published private(set) var syncing = false
    @Published var syncError: String?
    @Published private(set) var lastSync: Date?
    @Published var showWelcome = false
    @Published var askMove = false          // girişsiz kullanımın verisi hesaba taşınsın mı (sync.js "Hesabıma taşı")
    @Published private(set) var country = "TR"   // hesabın ülkesi; ana para birimi ondan (para.js)
    @Published private(set) var epostalar: [Eposta] = []   // banka e-postalarından onay bekleyenler (Harcamalar)
    @Published private(set) var sonEposta: SonEposta?       // kutuya gelen son e-posta (Banka e-postaları'ndaki durum)
    let motor: Motor?
    let startupError: String?
    let abonelik: Abonelik                       // CashFollow Premium (ekranlara ayrı environmentObject olarak verilir)
    private(set) var constants: Sabitler?

    // Ekranın kullandığı Model: uygulamayı açmadan çalışan kısayollar veriyi bundan okur (Kisayollar.swift)
    static weak var etkin: Model?

    private var senkron: Senkron?
    private var chain: Task<Void, Never>?
    private var pushTimer: Task<Void, Never>?

    init() {
        var motor: Motor?, failure: String?
        do { motor = try Motor() } catch { failure = error.localizedDescription }
        self.motor = motor
        self.startupError = failure
        abonelik = Abonelik { [motor] row in motor?.premium(row: row) ?? false }
        constants = motor?.constants()
        motor?.setRates(Depo.read(Depo.url("kur.json")))
        motor?.setPrices(Depo.read(Depo.url("fiyat.json")))
        session = Auth.stored()
        open(session?.userId)
        applyCountry()
        showWelcome = session == nil && !Depo.offlineChosen
        if session != nil, let local = Depo.read(Depo.stateFile(nil)), motor?.isBlank(local) == false { askMove = true }
        abonelik.hesap = { [weak self] in await self?.hesapAnahtari() }
        if Model.etkin == nil { Model.etkin = self }
    }

    // ── Veri ────────────────────────────────────────────────────────────────────

    // Ekrandaki veri: kullanıcının (ya da girişsiz kullanımın) dosyası
    private func open(_ userId: String?) {
        guard let motor else { return }
        let file = Depo.stateFile(userId)
        epostalar = []
        sonEposta = nil
        motor.box.json = Depo.read(file) ?? motor.defaultState
        motor.box.onSave = { [weak self] json in
            Depo.write(file, json)
            self?.changed()
        }
        senkron = userId.map { uid in
            Senkron(userId: uid, motor: motor, token: { [weak self] in try await self?.token() ?? "" }, apply: { [weak self] json in
                guard let self, self.session?.userId == uid else { return }
                motor.box.json = json
                Depo.write(file, json)
                self.revision += 1
            })
        }
        revision += 1
    }

    private func changed() {
        revision += 1
        schedulePush()
    }

    // Kişi ve kart renkleri (grafikler, avatarlar); revision değişince yeniden okunur
    private var renkOnbellek: (rev: Int, r: Renkler)?
    var renkler: Renkler {
        if let c = renkOnbellek, c.rev == revision { return c.r }
        let r = motor?.colors() ?? Renkler(people: [:], cards: [:])
        renkOnbellek = (revision, r)
        return r
    }
    func kisiRengi(_ key: String) -> Color { Tema.seri(renkler.people[key] ?? 0) }
    func kartRengi(_ key: String) -> Color { key == "Nakit" ? Tema.nakit : Tema.seri(renkler.cards[key] ?? 0) }

    // Tek kişi mi (harcama satırında kişinin baş harfi yerine kategori simgesi); revision değişince yeniden okunur
    private var kisiOnbellek: (rev: Int, n: Int)?
    var tekKisi: Bool {
        if let c = kisiOnbellek, c.rev == revision { return c.n <= 1 }
        let n = (try? read("list_people") as KisiListesi)?.people.count ?? 1
        kisiOnbellek = (revision, n)
        return n <= 1
    }

    private func engine() throws -> Motor {
        guard let motor else { throw AracHatasi(message: startupError ?? L("Uygulama çekirdeği açılamadı"), user: false) }
        return motor
    }

    // Okuyan araçlar (get_overview, list_cards…)
    func read<T: Decodable>(_ tool: String, _ args: [String: Any] = [:]) throws -> T {
        try engine().run(tool, args)
    }

    // Değiştiren araçlar (add_purchase, delete_card…): veri kaydedilir, ekranlar yenilenir, buluta yazılır
    func write<T: Decodable>(_ tool: String, _ args: [String: Any] = [:], as type: T.Type) throws -> T {
        try engine().run(tool, args)
    }

    @discardableResult
    func write(_ tool: String, _ args: [String: Any] = [:]) throws -> Data {
        try engine().runJSON(tool, args)
    }

    // ── Grafikler (nakit.js) ───────────────────────────────────────────────────

    func cash(start: String, shift: Int) throws -> NakitSerisi {
        try engine().cash(start: start, shift: shift)
    }

    // Geçmiş kapanışlar (/api/gecmis) dönem başına bir saat saklanır
    private var histories: [Int: (codes: String, json: String, at: Date)] = [:]

    // Varlığın seyri: range 1m, 3m, 6m, 1y, all; kayıt yoksa nil
    func assetSeries(range: String) async throws -> VarlikSerisi? {
        let motor = try engine()
        let plan = try motor.assetPlan(range: range)
        guard let span = plan.span else { return nil }
        var series = "{}"
        if !plan.codes.isEmpty {
            let key = plan.codes.joined(separator: ",")
            if let h = histories[span], h.codes == key, Date().timeIntervalSince(h.at) < 3600 {
                series = h.json
            } else if let json = try? await Piyasa.history(plan.codes, days: span) {
                histories[span] = (key, json, Date())
                series = json
            }
        }
        return try motor.asset(range: range, seriesJSON: series)
    }

    // ── Eşitleme ───────────────────────────────────────────────────────────────

    // Uygulama açılınca, öne gelince ve aşağı çekince: kurlar, fiyatlar; girişliyse çek ve yaz
    func refresh() async {
        async let market: Void = refreshMarket()
        async let ayarlar: Void = UzakAyar.yenile()   // app_config (ör. hazır kısayolun bağlantısı)
        await run { try await $0.pull(); try await $0.push() }
        await checkInbox()
        await market
        await ayarlar
        await sendProfile()
        await abonelik.yenile()
    }

    // Cihazın saat dilimi ya da uygulamanın dili değiştiyse hesaba yazılır (asistan "bugün"ü saat dilimine göre
    // hesaplar, giriş e-postaları bu dilde gider; şablonlar şimdilik Türkçe / İngilizce: "tr" dışındaki dillere İngilizce)
    private func sendProfile() async {
        let tz = TimeZone.current.identifier, profil = "\(tz)|\(Dil.kod)"
        guard let uid = session?.userId, UserDefaults.standard.string(forKey: "para.profil.\(uid)") != profil,
              let t = try? await token(), var s = session, s.userId == uid else { return }
        s.accessToken = t
        if (try? await Auth.updateProfile(s, tz: tz, lang: Dil.kod)) != nil {
            UserDefaults.standard.set(profil, forKey: "para.profil.\(uid)")
        }
    }

    // ── Banka e-postaları (yalnızca Türkiye), banka mesajları ve Apple Pay işlemleri (her ülkede); web'deki checkInbox ──

    // Okunabilen ve kartı bulunan e-postalar harcama olarak eklenir (ilk kişiye); kalanlar Harcamalar'da onaya bekler.
    // Deneme e-postası (Banka e-postaları → Deneme e-postası gönder) yalnızca işlendi yapılır.
    // Önce sunucuda işlendi yapılır: başka cihaz aynı anda okuduysa harcama iki kez eklenmez.
    // Telefona gelen banka mesajları (SMS; Mesajlar.swift) ve Apple Pay işlemleri (Cuzdan.swift) aynı listeye eksi
    // kimlikle girer: yalnızca telefonda durur, giriş yapılmamışsa da işlenir; sunucuya sorulmaz. Banka e-postası olmayan
    // ülkede yalnızca onlar işlenir.
    // Eklenen harcamalar ve gelen deneme sayısı; denenemediyse (ağ, başka kontrol sürüyor) nil
    struct EpostaKontrolu { let eklenen: [Harcama]; let deneme: Int }
    private var inboxBusy = false
    @discardableResult
    private func checkInbox() async -> EpostaKontrolu? {
        // Ülke Türkiye değilse sunucudaki e-postalar okunmaz (onay bekleyenler de gizlenir); telefondakiler işlenir
        if !bankEmailsAllowed, Mesajlar.hepsi().isEmpty {
            epostalar = []
            sonEposta = nil
            return nil
        }
        let s = bankEmailsAllowed ? senkron : nil
        guard let motor, senkron?.pulled ?? true, !inboxBusy else { return nil }
        inboxBusy = true
        defer { inboxBusy = false }
        var eklenen: [Harcama] = [], deneme = 0
        do {
            var sunucu = "[]", latest = "", sunucuVar = s != nil
            if let s {
                do {
                    sunucu = try await s.inboxPending()
                    latest = (try? await s.inboxLatest()) ?? ""   // durum için; alınamazsa e-postalar yine işlenir
                } catch {
                    // Tablo kurulmamış ya da ağ yok: e-postalar sonraki yenilemeye kalır; telefondaki mesajlar yine işlenir
                    guard !Mesajlar.hepsi().isEmpty else { return nil }
                    sunucuVar = false
                }
                guard senkron === s else { return nil }
            }
            let rows = Mesajlar.birlestir(sunucu)
            motor.setInbox(rows: rows, latest: latest)
            let ilk = (try motor.run("list_inbox") as EpostaListesi).emails
            // Harcama olmayan mesaj sıraya alınmışsa (uygulama kapalıyken gelen) silinir
            let diger = ilk.filter { $0.emailId < 0 && $0.kind == "other" }.map(\.emailId)
            let ready = ilk.filter { $0.needsReview == nil || $0.kind == "test" }.map(\.emailId)
            let yerel = ready.filter { $0 < 0 }, uzak = ready.filter { $0 > 0 }
            if !ready.isEmpty {
                var granted: [Int] = []
                if let s, !uzak.isEmpty {
                    granted = try await s.inboxClaim(uzak)
                    guard senkron === s else { try? await s.inboxRelease(granted); return nil }
                }
                motor.setInbox(rows: rows, granted: granted + yerel, latest: latest)
                if let out = try? motor.run("check_inbox") as EpostaSonucu {
                    eklenen = out.added
                    deneme = out.tests ?? 0
                    if !eklenen.isEmpty { Analitik.olay("inbox_added", ["count": eklenen.count]) }
                    if deneme > 0 { Analitik.olay("inbox_test_received") }
                }
                let released = motor.inboxReleased()
                if let s, released.contains(where: { $0 > 0 }) { try? await s.inboxRelease(released.filter { $0 > 0 }) }
                Mesajlar.sil(yerel.filter { !released.contains($0) })
            }
            Mesajlar.sil(diger)
            let liste = try motor.run("list_inbox", ["include_body": true]) as EpostaListesi
            let yeni = liste.emails.filter { !diger.contains($0.emailId) }
            if sunucuVar || s == nil {
                epostalar = yeni
                sonEposta = liste.lastEmail
            } else {
                epostalar = epostalar.filter { $0.emailId > 0 } + yeni.filter { $0.emailId < 0 }   // e-postalar alınamadı: eskileri kalır
            }
            // Uygulama açıkken görülenler için arka planda bildirim gönderilmez
            if UIApplication.shared.applicationState == .active { EpostaBildirim.goruldu(epostalar.map(\.emailId)) }
            return EpostaKontrolu(eklenen: eklenen, deneme: deneme)
        } catch {
            // Sonraki yenilemede yeniden denenir
            return nil
        }
    }

    // Banka mesajı (SMS) geldi (Kısayollar eylemi → Mesajlar.geldi). Şifre mesajında model hiç çağrılmaz; harcama olmayan
    // mesaj hiçbir yere yazılmaz. Gerisi e-postalarla aynı: eklenir ya da Harcamalar'da onaya düşer. İkinci değer: mesajı
    // telefondaki model de okudu mu (kullanım verisi için).
    func mesajGeldi(_ metin: String) async -> (Mesajlar.Sonuc, Bool) {
        guard let motor else { Mesajlar.ekle(metin); return (.sirada, false) }
        if motor.smsKind(metin) == "otp" { return (.atlandi, false) }
        let ipucu = await MesajZekasi.oku(metin)
        if motor.smsSkip(metin, ipucu: ipucu) { return (.atlandi, ipucu != nil) }
        let id = Mesajlar.ekle(metin, ipucu: ipucu)
        return (await yerelIsle(id, kaynak: "sms"), ipucu != nil)
    }

    // Apple Pay işlemi geldi (Kısayollar'ın Cüzdan otomasyonu → Cuzdan.geldi): mesaj gibi kuyruğa girer ve işlenir
    func cuzdanGeldi(_ i: Mesajlar.Islem) async -> Mesajlar.Sonuc {
        await yerelIsle(Mesajlar.ekle(Cuzdan.metin(i), islem: i), kaynak: "wallet")
    }

    // Kuyruğa yeni giren satır (banka mesajı ya da Apple Pay işlemi) hemen işlenir: eklenir, onaya düşer ya da (işlenemezse)
    // sırada kalır. Uygulama arka plandaysa sonuç bildirimle söylenir.
    private func yerelIsle(_ id: Int, kaynak: String) async -> Mesajlar.Sonuc {
        if senkron != nil { await run { try await $0.pull() } }
        let k = await checkInbox()
        if let k, !k.eklenen.isEmpty, senkron != nil { await run { try await $0.push() } }
        let bekleyen = epostalar.first { $0.emailId == id }
        let sonuc: Mesajlar.Sonuc
        if bekleyen != nil { sonuc = .bekliyor }
        else if Mesajlar.hepsi().contains(where: { $0.id == id }) { sonuc = .sirada }   // işlenemedi: sonraki yenilemede
        else if let h = k?.eklenen.last { sonuc = .eklendi(h) }
        else { sonuc = .atlandi }
        if EpostaBildirim.acik, UIApplication.shared.applicationState != .active {
            if case .eklendi(let h) = sonuc { await EpostaBildirim.bildir(eklenen: [h], bekleyen: [], kaynak: kaynak) }
            else if let bekleyen { await EpostaBildirim.bildir(eklenen: [], bekleyen: [bekleyen], kaynak: kaynak) }
        }
        return sonuc
    }

    // Siri'nin "Harcama ekle"si (Kisayollar.swift → HarcamaEkleKisayolu): uygulama açılmadan eklenir, hemen buluta yazılır
    func kisayolHarcamasi(_ a: [String: Any]) async throws -> HarcamaSonucu {
        if senkron != nil { await run { try await $0.pull() } }
        let h = try write("add_purchase", a, as: HarcamaSonucu.self)
        if senkron != nil { await run { try await $0.push() } }
        return h
    }

    // "Gelir ekle" kısayolu: harcamadaki gibi önce eşitlenir, eklenen hemen buluta yazılır
    func kisayolGeliri(_ a: [String: Any]) async throws -> HareketSonucu {
        if senkron != nil { await run { try await $0.pull() } }
        let e = try write("add_entry", a, as: HareketSonucu.self)
        if senkron != nil { await run { try await $0.push() } }
        return e
    }

    // "Apple Pay: Cüzdan'daki X kartı hangisi?": cevap bu telefonda saklanır (Cuzdan.eslesmeler) ve bu karttan bekleyenler
    // (sonrakiler de) kendiliğinden eklenir. kart: kart kimliği ya da "nakit". Cüzdan kartın adını vermediyse yalnızca bu
    // harcama eklenir.
    func cuzdanKarta(_ e: Eposta, kart: String) async throws {
        if let ad = e.walletCard {
            Cuzdan.esle(ad, kart: kart)
            let k = await checkInbox()
            if let k, !k.eklenen.isEmpty, senkron != nil { await run { try await $0.push() } }
            return
        }
        guard let tutar = e.parsed.amount else { return }
        var a: [String: Any] = ["description": e.parsed.merchant ?? "Apple Pay", "amount": tutar, "card": kart, "installments": 1]
        if let d = e.parsed.date { a["date"] = d }
        _ = try write("add_purchase", a, as: HarcamaSonucu.self)
        await epostaBitti(e.emailId)
    }

    // Ayarlar → Banka e-postaları: "Şimdi kontrol et"; önce eşitlenir (kartların son 4 hanesi güncel olsun)
    func epostaKontrol() async -> EpostaKontrolu? {
        await run { try await $0.pull() }
        return await checkInbox()
    }

    // Arka plan yenilemesi (EpostaBildirim): eşitle, e-postaları işle, eklenenleri hemen buluta yaz
    func epostaArkaPlan() async -> EpostaKontrolu? {
        guard session != nil, bankEmailsAllowed else { return nil }
        await run { try await $0.pull() }
        let k = await checkInbox()
        if let k, !k.eklenen.isEmpty { await run { try await $0.push() } }
        return k
    }

    // "•••• 1234 hangi kartın?": son4Yaz ise son 4 hane karta yazılır ve bu hanedeki bekleyenler (sonrakiler de)
    // kendiliğinden eklenir; değilse yalnızca bu harcama o karta eklenir (e-postada son 4 hane yoksa da). Web'deki emailToCard.
    func epostaKarta(_ e: Eposta, kart: KartGorunumu, son4Yaz: Bool) async throws {
        if son4Yaz, let son4 = e.parsed.cardLast4 {
            try write("update_card", ["card": kart.id, "last4": son4])
            await run { try await $0.push() }
            await checkInbox()
            return
        }
        guard let tutar = e.parsed.amount else { return }
        var a: [String: Any] = ["description": e.parsed.merchant ?? "Kart harcaması", "amount": tutar, "card": kart.id,   // tools.js emailPurchase
                                "installments": max(e.parsed.installments ?? 1, 1)]
        if let d = e.parsed.date { a["date"] = d }
        _ = try write("add_purchase", a, as: HarcamaSonucu.self)
        await epostaBitti(e.emailId)
    }

    // "<adres>@cashfollow.app"; renew eskisini siler (bankadaki adres de değişmeli)
    func epostaAdresi(yenile: Bool) async throws -> String {
        _ = try await token()
        guard let s = senkron else { throw AracHatasi(message: L("Önce giriş yap"), user: true) }
        return "\(try await s.inboxAddress(renew: yenile))@\(Yapilandirma.inboxDomain)"
    }

    // Onay bekleyen e-posta eklendi ya da yok sayıldı: sunucuda işlendi yapılır (banka mesajı telefondaki kuyruktan silinir)
    func epostaBitti(_ id: Int) async {
        epostalar.removeAll { $0.emailId == id }
        if id < 0 { Mesajlar.sil([id]); return }
        _ = try? await senkron?.inboxClaim([id])
    }

    func schedulePush() {
        guard senkron != nil else { return }
        pushTimer?.cancel()
        pushTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await self?.run { try await $0.push() }
        }
    }

    // Eşitlemeler sırayla çalışır (taban aynı anda iki yerden değişmesin); hata sonraki denemeye kalır
    private func run(_ task: @escaping (Senkron) async throws -> Void) async {
        let previous = chain
        let next = Task { [weak self] in
            await previous?.value
            guard let self, let s = self.senkron else { return }
            self.syncing = true
            defer { self.syncing = false }
            do {
                try await task(s)
                if self.senkron === s { self.syncError = nil; self.lastSync = Date() }
            } catch {
                if self.senkron === s { self.syncError = (error as? AuthHatasi)?.turkish ?? error.localizedDescription }
            }
        }
        chain = next
        await next.value
    }

    private func refreshMarket() async {
        guard let motor else { return }
        if let json = try? await Piyasa.rates() {
            Depo.write(Depo.url("kur.json"), json)
            motor.setRates(json)
        }
        let codes = motor.marketCodes()
        if !codes.isEmpty, let json = try? await Piyasa.prices(codes) {
            Depo.write(Depo.url("fiyat.json"), json)
            motor.setPrices(json)
        }
        revision += 1
    }

    // Fon / hisse alışından önce o kodun güncel fiyatı (add_entry kodu doğrular, fiyatı bugünkü işlemde kendisi koyar)
    func fetchPrices(_ extra: [String]) async {
        guard let motor else { return }
        let codes = Array(Set(motor.marketCodes() + extra)).sorted()
        guard !codes.isEmpty, let json = try? await Piyasa.prices(codes) else { return }
        Depo.write(Depo.url("fiyat.json"), json)
        motor.setPrices(json)
    }

    // ── Oturum ─────────────────────────────────────────────────────────────────

    // Süresi dolmak üzereyse yenilenir; yenileme reddedilirse (oturum kapatılmış) yeniden giriş gerekir
    private func token() async throws -> String {
        guard var s = session else { throw AuthHatasi(status: 401, code: nil, message: L("Giriş yapılmadı")) }
        if s.expiresAt.timeIntervalSinceNow < 60 {
            do {
                s = try await Auth.refresh(s)
            } catch let e as AuthHatasi where (400..<500).contains(e.status) {
                expire()
                throw AuthHatasi(status: 401, code: nil, message: L("Oturumun süresi doldu, yeniden giriş yap."))
            }
            guard session?.userId == s.userId else { throw CancellationError() }
            session = s
            Auth.store(s)
        }
        return s.accessToken
    }

    // Girişliyse hesabın kimliği ve geçerli anahtar (Abonelik: hesabın Premium satırı, aboneliği hesaba bağlama)
    func hesapAnahtari() async -> (id: String, token: String)? {
        guard let id = session?.userId, let t = try? await token(), session?.userId == id else { return nil }
        return (id, t)
    }

    // Oturum geçersiz: veri cihazda kalır, aynı hesapla girince kaldığı yerden eşitlenir
    private func expire() {
        abonelik.cikis()
        Auth.store(nil)
        session = nil
        open(nil)
        applyCountry()
    }

    func signedIn(_ s: Oturum) {
        Analitik.girisYapti(s.userId)
        Analitik.olay("signed_in")
        Auth.store(s)
        session = s
        showWelcome = false
        open(s.userId)
        applyCountry()
        let local = Depo.read(Depo.stateFile(nil))
        if let local, let motor, !motor.isBlank(local) { askMove = true }
        Task { await refresh() }
    }

    // Girişsizken girilen veri: hesaba eklenir (önce hesaptaki veri çekilir) ya da silinir. Seçilene kadar silinmez.
    func moveLocal(_ keep: Bool) async {
        askMove = false
        let file = Depo.stateFile(nil)
        guard keep else { Depo.remove(file); return }
        guard let motor, let local = Depo.read(file), let uid = session?.userId else { return }
        await run { try await $0.pull() }
        guard senkron?.pulled == true, session?.userId == uid else {
            syncError = L("Hesaptaki veri alınamadı; cihazdaki veri taşınmadı. Bağlantı gelince yeniden dene.")
            askMove = true
            return
        }
        do {
            let combined = try motor.combine(account: motor.box.json, local: local)
            motor.box.json = combined
            motor.box.onSave?(combined)
            Depo.remove(file)
        } catch {
            syncError = error.localizedDescription
        }
    }

    func signOut() async {
        Analitik.olay("signed_out")
        defer { Analitik.cikisYapti() }
        pushTimer?.cancel()
        await run { try await $0.push() }   // bekleyen değişiklikler yazılsın
        guard let s = session else { return }
        await Auth.signOut(s)
        Auth.store(nil)
        abonelik.cikis(s.userId)
        // Hesabın verisi cihazdan silinir (bulutta durur)
        Depo.remove(Depo.stateFile(s.userId))
        Depo.remove(Depo.metaFile(s.userId))
        session = nil
        syncError = nil
        lastSync = nil
        WidgetGuncelle.sil()   // widget'ta hesabın tutarları kalmasın (az sonra girişsiz verisi yazılır)
        open(nil)
        applyCountry()
    }

    // Hesabı ve bütün verisini siler (buluttan ve bu cihazdan); sonra uygulama girişsiz, boş açılır
    func deleteAccount() async throws {
        pushTimer?.cancel()
        guard var s = session else { return }
        s.accessToken = try await token()
        // Apple ile açılan hesapta önce Apple belirteci iptal edilir (vazgeçerse CancellationError: silinmez)
        if s.appleIle {
            let kod = try await AppleYenidenOnay.kod()
            let r = await Auth.revokeApple(code: kod, s)
            Analitik.olay(r.ok ? "apple_token_revoked" : "apple_revoke_failed", ["status": r.status])
        }
        try await Auth.deleteAccount(s)
        Analitik.olay("account_deleted")
        Analitik.cikisYapti()
        Auth.store(nil)
        Depo.remove(Depo.stateFile(s.userId))
        Depo.remove(Depo.metaFile(s.userId))
        UserDefaults.standard.removeObject(forKey: "para.profil.\(s.userId)")
        UserDefaults.standard.removeObject(forKey: "para.tz.\(s.userId)")
        abonelik.cikis(s.userId)
        session = nil
        syncError = nil
        lastSync = nil
        WidgetGuncelle.sil()   // widget'ta hesabın tutarları kalmasın (az sonra girişsiz verisi yazılır)
        open(nil)
        applyCountry()
    }

    // ── Ülke ve ana para birimi ────────────────────────────────────────────────

    // Hesabın (ya da girişsiz kullanımın) ülkesi: veri, kurlar, araçlar ve biçimler o ülkenin para birimiyle
    private func applyCountry() {
        let code = session.map { $0.country ?? "TR" } ?? Depo.offlineCountry ?? "TR"
        country = code
        Analitik.ulkeAyarla(code)
        guard let motor else { return }
        let home = motor.setCountry(code)   // ana para birimi ve ülkenin özellikleri (para.js features)
        motor.setCashDef(Depo.cashDef)
        constants = motor.constants()
        let c = constants?.currencies.first { $0.code == home }
        Bicim.home = home
        Bicim.homeSymbol = c?.symbol ?? home
        Bicim.homeDigits = c?.digits ?? 2
        // Kısa ad metinlerde ("TL bakiyemden"): İngilizcede para birimi kodu (USD), TL hariç
        Bicim.homeShort = Dil.turkceDegil ? (home == "TRY" ? "TL" : home) : (c?.short ?? home)
        if !bankEmailsAllowed { epostalar = epostalar.filter { $0.emailId < 0 } }   // banka e-postaları yalnızca Türkiye'de; mesajlar ve Apple Pay her yerde
        revision += 1
    }

    var home: String { Bicim.home }

    // Nakit sayılanlar (Özet'teki Nakit grafiği); nil varsayılana döner
    // Para piyasası fonları yalnızca Türkiye'de (marketsAllowed)
    var cashDef: [String] { (Depo.cashDef ?? constants?.cashDefault ?? [home, "MMF"]).filter { $0 != "MMF" || marketsAllowed } }
    func setCashDef(_ list: [String]?) {
        Depo.cashDef = list
        motor?.setCashDef(list)
        revision += 1
    }
    // Ülkeye göre özellikler (para.js features): formlar yalnızca ülkede olanı sunar
    var marketsAllowed: Bool { constants?.markets ?? true }              // fon / hisse, para piyasası fonları, Excel
    var bankEmailsAllowed: Bool { constants?.bankEmails ?? marketsAllowed }   // banka e-postaları
    var excelImportAllowed: Bool { constants?.excelImport ?? marketsAllowed }  // Excel içe aktarma (web)
    var aprAllowed: Bool { constants?.apr ?? false }      // kartın APR'si (döner kredi)
    var bnplAllowed: Bool { constants?.bnpl ?? false }    // Pay in 4
    // Şimdi al sonra öde'nin adı: ülkenin sağlayıcılarının hepsi Pay in 4'se o, değilse (Hollanda: in3…) genel ad
    var bnplAdi: String {
        (constants?.bnplProviders ?? []).allSatisfy({ ($0.count ?? 4) == 4 }) ? L("Pay in 4") : L("Şimdi al sonra öde")
    }
    var bonusAllowed: Bool { constants?.bonus ?? false }  // bonus ödemesi (ボーナス払い), Japonya
    // Taksit öne çıkıyor mu: değilse harcama formu peşin başlar, taksit "Taksitli" düğmesinin arkasında
    var installmentsPrimary: Bool { constants?.installments != "secondary" }
    // Pay in 4 sağlayıcıları: ülkedekiler; kayıttaki sağlayıcı (current) listede yoksa o da (adıyla)
    func bnplProviders(current: String? = nil) -> [Sabitler.Kategori] {
        var list = constants?.bnplProviders ?? []
        if let current, !list.contains(where: { $0.id == current }) {
            list.insert(constants?.bnplAll?.first { $0.id == current } ?? Sabitler.Kategori(id: current, name: current, hint: ""), at: 0)
        }
        return list
    }

    // Ülke değişince tutarlar çevrilmez: kayıtlar yazıldıkları para biriminde kalır
    func setCountry(_ code: String) async throws {
        if session != nil {
            _ = try await token()   // süresi dolmak üzereyse yenilenir
            guard let s = session else { return }
            let next = try await Auth.updateCountry(s, code)
            session = next
            Auth.store(next)
        } else {
            Depo.offlineCountry = code
        }
        applyCountry()
        schedulePush()
    }

    // Hesap açmadan başla. İlk açılış akışında (kaynak "onboarding") pencere kapanmaz: kart ve harcama adımları sürer;
    // ülke hemen uygulanır (para birimi, taksidin öne çıkması). Uygulama bu arada kapanırsa sonraki açılış Özet'le başlar.
    func continueOffline(country: String, kaynak: String = "welcome", kapat: Bool = true) {
        Analitik.olay("started_without_account", ["country": country, "source": kaynak])
        Depo.offlineCountry = country
        applyCountry()
        Depo.offlineChosen = true
        if kapat { showWelcome = false }
    }
}

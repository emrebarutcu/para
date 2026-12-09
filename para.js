// ---------- Ülkeler ve para birimleri (DOM'dan bağımsız) ----------
// Her hesabın bir ülkesi ve ondan gelen ana para birimi (home) vardır: kartlar, nakit harcamalar, ekstreler, kişilerin
// payları ve bütün toplamlar ana para birimindedir; diğer para birimleri ve altın ana para birimine güncel kurla
// çevrilir. Ülke kayıtta sorulur, hesabın bilgisidir (Supabase user_metadata.country; girişsizken cihazda). Ana para
// birimi veride state.home'dur (taksit.js hydrate: yoksa TRY). Ülke değişince tutarlar çevrilmez: kayıtlar yazıldıkları
// para biriminde kalır.
// Ülkeye göre özellikler (taksit, şimdi al sonra öde, kartın faizi, fon / hisse, banka e-postaları): features.
(function (root) {
  // Para birimleri: kur kaynağının (mcp/kur.js) verdikleri. digits: kuruş hanesi
  const CURRENCIES = [
    ["TRY", "Türk lirası", "TL", "₺"], ["USD", "Amerikan doları", "Dolar", "$"], ["EUR", "Euro", "Euro", "€"],
    ["GBP", "İngiliz sterlini", "Sterlin", "£"], ["CHF", "İsviçre frangı", "Frank", "CHF"], ["CAD", "Kanada doları", "CAD", "CA$"],
    ["AUD", "Avustralya doları", "AUD", "A$"], ["NZD", "Yeni Zelanda doları", "NZD", "NZ$"], ["JPY", "Japon yeni", "Yen", "¥", 0],
    ["SEK", "İsveç kronu", "SEK", "kr"], ["NOK", "Norveç kronu", "NOK", "kr"], ["DKK", "Danimarka kronu", "DKK", "kr"],
    ["PLN", "Polonya zlotisi", "Zloti", "zł"], ["CZK", "Çek korunası", "Koruna", "Kč"], ["HUF", "Macar forinti", "Forint", "Ft"],
    ["RON", "Romen leyi", "Ley", "lei"], ["AED", "BAE dirhemi", "Dirhem", "AED"], ["SAR", "Suudi riyali", "Riyal", "SAR"],
    ["QAR", "Katar riyali", "QAR", "QAR"], ["KWD", "Kuveyt dinarı", "KWD", "KWD", 3], ["AZN", "Azerbaycan manatı", "Manat", "₼"],
    ["GEL", "Gürcü larisi", "Lari", "₾"], ["KZT", "Kazak tengesi", "Tenge", "₸"], ["RUB", "Rus rublesi", "Ruble", "₽"],
    ["UAH", "Ukrayna grivnası", "Grivna", "₴"], ["CNY", "Çin yuanı", "Yuan", "CN¥"],
  ].map(([code, name, short, symbol, digits = 2]) => ({ code, name, short, symbol, digits }));
  const BY_CODE = new Map(CURRENCIES.map(c => [c.code, c]));

  // Ülkeler (ad sırasıyla) ve para birimleri
  const COUNTRIES = [
    ["TR", "Türkiye", "TRY"], ["DE", "Almanya", "EUR"], ["US", "Amerika Birleşik Devletleri", "USD"], ["AU", "Avustralya", "AUD"],
    ["AT", "Avusturya", "EUR"], ["AZ", "Azerbaycan", "AZN"], ["AE", "Birleşik Arap Emirlikleri", "AED"], ["BE", "Belçika", "EUR"],
    ["GB", "Birleşik Krallık", "GBP"], ["BG", "Bulgaristan", "EUR"], ["CZ", "Çekya", "CZK"], ["CN", "Çin", "CNY"],
    ["DK", "Danimarka", "DKK"], ["EE", "Estonya", "EUR"], ["FI", "Finlandiya", "EUR"], ["FR", "Fransa", "EUR"],
    ["GE", "Gürcistan", "GEL"], ["HR", "Hırvatistan", "EUR"], ["NL", "Hollanda", "EUR"], ["IE", "İrlanda", "EUR"],
    ["ES", "İspanya", "EUR"], ["SE", "İsveç", "SEK"], ["CH", "İsviçre", "CHF"], ["IT", "İtalya", "EUR"], ["JP", "Japonya", "JPY"],
    ["CA", "Kanada", "CAD"], ["QA", "Katar", "QAR"], ["KZ", "Kazakistan", "KZT"], ["KW", "Kuveyt", "KWD"], ["LV", "Letonya", "EUR"],
    ["LT", "Litvanya", "EUR"], ["LU", "Lüksemburg", "EUR"], ["HU", "Macaristan", "HUF"], ["MT", "Malta", "EUR"],
    ["NO", "Norveç", "NOK"], ["PL", "Polonya", "PLN"], ["PT", "Portekiz", "EUR"], ["RO", "Romanya", "RON"], ["RU", "Rusya", "RUB"],
    ["SK", "Slovakya", "EUR"], ["SI", "Slovenya", "EUR"], ["SA", "Suudi Arabistan", "SAR"], ["UA", "Ukrayna", "UAH"],
    ["GR", "Yunanistan", "EUR"], ["NZ", "Yeni Zelanda", "NZD"],
  ].map(([code, name, currency]) => ({ code, name, currency }));
  const BY_COUNTRY = new Map(COUNTRIES.map(c => [c.code, c]));

  // Ülkenin başlıca saat dilimi: hesabın saat dilimi bilinmiyorsa "bugün" bununla hesaplanır (asistan sunucusu).
  // Uygulama ve web cihazın saat dilimini kullanır ve hesaba yazar (user_metadata.tz).
  const ZONES = {
    TR: "Europe/Istanbul", US: "America/New_York", GB: "Europe/London", DE: "Europe/Berlin", FR: "Europe/Paris",
    NL: "Europe/Amsterdam", IT: "Europe/Rome", ES: "Europe/Madrid", CA: "America/Toronto", AU: "Australia/Sydney",
    AZ: "Asia/Baku", AE: "Asia/Dubai", JP: "Asia/Tokyo", CN: "Asia/Shanghai", RU: "Europe/Moscow", NZ: "Pacific/Auckland",
  };
  const zoneOfCountry = code => ZONES[String(code ?? "").toUpperCase()] ?? "UTC";
  // Geçerli IANA saat dilimi mi (ör. "America/Chicago")
  function isZone(z) {
    if (typeof z !== "string" || !z) return false;
    try { new Intl.DateTimeFormat("en-US", { timeZone: z }); return true; } catch { return false; }
  }

  const DEFAULT_COUNTRY = "TR";
  const DEFAULT_HOME = "TRY";

  const currency = code => BY_CODE.get(code) ?? null;
  const isCurrency = code => BY_CODE.has(code);
  const country = code => BY_COUNTRY.get(String(code ?? "").toUpperCase()) ?? null;
  // Ülkenin para birimi; bilinmeyen ülke için TL
  const homeOfCountry = code => country(code)?.currency ?? DEFAULT_HOME;
  // Verinin ana para birimi
  const homeOf = state => (isCurrency(state?.home) ? state.home : DEFAULT_HOME);
  // ── Ülkeye göre özellikler ──
  // Bir ülkede kullanılmayan özellik orada görünmez; web, iPhone ve asistan aynı tabloya bakar (hesabın ülkesiyle:
  // user_metadata.country). Para birimi yetmez: euro birçok ülkenin. Listede olmayan ülke DEFAULT_FEATURES'ı alır;
  // listedekiler yalnızca farklı olanı yazar. Yeni bir özellik: DEFAULT_FEATURES'a varsayılanı, ülkelere kendi değeri
  // (ör. Japonya'nın bonus ödemesi).
  //   installments  kart taksidi: "primary" harcama formunda taksit seçenekleri hep açık; "secondary" form peşin
  //                 başlar, taksit seçimi "Taksitli" düğmesinin arkasında. Taksit hiçbir ülkede gizlenmez.
  //   bnpl          "şimdi al sonra öde" (Pay in 4) sağlayıcıları (taksit.js BNPL); boşsa yok. features() listenin
  //                 sonuna "other"ı (Diğer) ekler.
  //   apr           kartın yıllık faizi: döner kredi, asgari ödeme (borc.js revolving)
  //   markets       fon ve hisse (TEFAS, Borsa İstanbul), para piyasası fonları
  //   bankEmails    banka e-postaları (Türk bankalarının bildirimleri; eposta.js)
  //   excelImport   Excel içe aktarma (Türkçe sayfa biçimi)
  //   bonus         bonus ödemesi (ボーナス払い): kartlı harcama yaz / kış bonusu ayında ödenir (taksit.js bonus)
  //   presets       hazır düzenli gelir / giderler (ülkenin bilinen kalemleri; aşağıda PRESETS): gelir / gider formunda
  //                 dokununca açıklama, ilk tarih ve tekrar dolar, tutarı kullanıcı yazar
  const DEFAULT_FEATURES = { installments: "secondary", bnpl: [], apr: false, markets: false, bankEmails: false, excelImport: false, bonus: false, presets: [] };
  const EU_BNPL = ["klarna", "paypal"];
  // Hazır kalemler: { id, side ("in" gelir, "out" gider), desc, hint, every? (ay; varsayılan 1), repeat? (N kez; yoksa
  // süresiz), month? (ilk tarihin ayı, 1–12; süresiz tekrarda döngünün bir ayı), day? (ayın günü), category? (giderin
  // harcama kategorisi, kategori.js) }. desc ve hint Türkçe anahtardır, görünürken çevrilir
  // (dil/<kod>.json; Hollandaca adı parantezde kalır). Tutar kişiye göre değiştiği için yazılmaz.
  const NL_PRESETS = [
    { id: "vakantiegeld", side: "in", desc: "Tatil parası (vakantiegeld)", hint: "Brüt yıllık maaşın en az %8'i; çoğu işveren Mayıs'ta öder", every: 12, month: 5, day: 25 },
    { id: "dertiende", side: "in", desc: "13. maaş (dertiende maand)", hint: "Toplu sözleşmende varsa; çoğu zaman Aralık'ta", every: 12, month: 12, day: 25 },
    { id: "toeslagen", side: "in", desc: "Devlet desteği (toeslagen)", hint: "Sağlık ve kira desteği her ay 20'sine doğru yatar", day: 20 },
    { id: "huur", side: "out", desc: "Kira (huur)", hint: "Ayın başında", day: 1 },
    { id: "zorgverzekering", side: "out", desc: "Sağlık sigortası (zorgverzekering)", hint: "Zorunlu temel sigorta, her ay", day: 1 },
    { id: "energie", side: "out", desc: "Enerji (energie)", hint: "Aylık avans; yıl sonu hesabı (jaarafrekening) ayrıca gelir", day: 1 },
    { id: "gemeentebelastingen", side: "out", desc: "Belediye vergileri (gemeentebelastingen)", hint: "Çoğu belediyede Şubat'tan 10 taksit", repeat: 10, month: 2, day: 28 },
    { id: "motorrijtuigenbelasting", side: "out", desc: "Taşıt vergisi (motorrijtuigenbelasting)", hint: "Üç ayda bir", every: 3 },
  ];
  // Almanya: tarih yazılmayanlar bugünden başlar (Kindergeld'in günü çocuk parası numarasına göre değişir). Rundfunkbeitrag
  // üç aylık dönemin ortasında peşin (15 Şubat, Mayıs, Ağustos, Kasım: presetDate döngüdeki sıradakini verir)
  const DE_PRESETS = [
    { id: "urlaubsgeld", side: "in", desc: "Tatil parası (Urlaubsgeld)", hint: "Sözleşmende varsa; çoğu zaman Haziran maaşıyla", every: 12, month: 6, day: 28 },
    { id: "weihnachtsgeld", side: "in", desc: "Yılbaşı ikramiyesi (Weihnachtsgeld)", hint: "Sözleşmende varsa; çoğu zaman Kasım maaşıyla", every: 12, month: 11, day: 28 },
    { id: "kindergeld", side: "in", desc: "Çocuk parası (Kindergeld)", hint: "Çocuk başına her ay; günü çocuk parası numarasına göre değişir" },
    { id: "miete", side: "out", desc: "Kira (Warmmiete)", hint: "Ek giderler (Nebenkosten) dahil; ayın üçüncü iş gününe kadar", day: 1, category: "ev" },
    { id: "strom", side: "out", desc: "Elektrik (Strom)", hint: "Aylık avans (Abschlag); yıl sonu hesabı ayrıca gelir", day: 1, category: "fatura" },
    { id: "rundfunkbeitrag", side: "out", desc: "Yayın katkı payı (Rundfunkbeitrag)", hint: "Hane başına, üç ayda bir: Şubat, Mayıs, Ağustos ve Kasım ortası", every: 3, month: 2, day: 15, category: "fatura" },
    { id: "deutschlandticket", side: "out", desc: "Deutschlandticket", hint: "Aylık abonelik, ayın başında", day: 1, category: "ulasim" },
    { id: "handy", side: "out", desc: "Telefon ve internet", hint: "Hat ve ev interneti", category: "fatura" },
    { id: "kfz_versicherung", side: "out", desc: "Araç sigortası (Kfz-Versicherung)", hint: "Çoğu sigortada yılda bir, 1 Ocak'ta", every: 12, month: 1, day: 1, category: "ulasim" },
    { id: "kfz_steuer", side: "out", desc: "Taşıt vergisi (Kfz-Steuer)", hint: "Yılda bir, otomatik ödeme talimatıyla", every: 12, category: "ulasim" },
  ];
  const GULF = { installments: "primary", bnpl: ["tabby", "tamara"] };
  const PRIMARY = { installments: "primary" };
  const FEATURES = {
    TR: { installments: "primary", markets: true, bankEmails: true, excelImport: true },
    US: { apr: true, bnpl: ["klarna", "afterpay", "affirm", "paypal", "zip", "sezzle"] },
    CA: { apr: true, bnpl: ["klarna", "afterpay", "affirm", "paypal"] },
    GB: { apr: true, bnpl: ["klarna", "clearpay", "paypal"] },
    AU: { apr: true, bnpl: ["afterpay", "zip", "klarna", "paypal"] },
    NZ: { apr: true, bnpl: ["afterpay", "zip", "klarna"] },
    JP: { installments: "primary", apr: true, bonus: true },
    KR: PRIMARY,
    // Hollanda: achteraf betalen; in3, Riverty ve Billink 3 ödeme, ayda bir (taksit.js bnplPlan)
    NL: { bnpl: ["klarna", "riverty", "in3", "billink", "paypal"], presets: NL_PRESETS },
    // Almanya: hazır gelir / giderler (Miete, Strom, Rundfunkbeitrag, Deutschlandticket…)
    DE: { bnpl: EU_BNPL, presets: DE_PRESETS }, AT: { bnpl: EU_BNPL }, BE: { bnpl: EU_BNPL },
    SE: { bnpl: EU_BNPL }, NO: { bnpl: EU_BNPL }, DK: { bnpl: EU_BNPL }, FI: { bnpl: EU_BNPL },
    FR: { bnpl: ["klarna", "paypal", "alma"] }, ES: { bnpl: EU_BNPL }, IT: { bnpl: ["klarna", "paypal", "scalapay"] },
    AE: GULF, SA: GULF, QA: GULF, KW: GULF,
    // Taksidin yaygın olduğu, henüz ülke listesinde (COUNTRIES) olmayanlar: eklenince hazır
    IL: PRIMARY, BR: PRIMARY, MX: PRIMARY, AR: PRIMARY, CL: PRIMARY, CO: PRIMARY, PE: PRIMARY, UY: PRIMARY,
  };
  // Ülkenin özellikleri (yeni nesne; değiştirmek tabloyu bozmaz). Bilinmeyen ya da boş ülke varsayılanı alır.
  function features(code) {
    const c = String(code ?? "").toUpperCase();
    const f = { ...DEFAULT_FEATURES, ...FEATURES[c] };
    return { ...f, bnpl: f.bnpl.length ? [...f.bnpl, "other"] : [], presets: f.presets.map(x => ({ ...x })) };
  }
  // Hazır kalemin bugünden sonraki ilk tarihi ("YYYY-MM-DD"; bugün dahil): month'u varsa o ayın day'i (yoksa bugünün
  // günü), yalnızca day'i varsa ilk o gün, hiçbiri yoksa bugün. Ay kısaysa son güne çekilir.
  function presetDate(x, today) {
    const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(today ?? ""));
    if (!m) return null;
    let y = Number(m[1]), mo = Number(m[2]);
    const d = Number(m[3]), day = x?.day ?? d;
    const last = (yy, mm) => new Date(Date.UTC(yy, mm, 0)).getUTCDate();
    const at = (yy, mm) => `${yy}-${String(mm).padStart(2, "0")}-${String(Math.min(day, last(yy, mm))).padStart(2, "0")}`;
    if (x?.month) {
      // Süresiz tekrarda ay döngünün biridir (every 3, month 2: Şubat, Mayıs, Ağustos, Kasım); sayılı tekrar o ayda başlar
      const step = !x.repeat && (x.every ?? 1) > 1 && (x.every ?? 1) < 12 ? x.every : 12;
      for (let k = 0; k <= 12; k++) {
        const mm = ((mo - 1 + k) % 12) + 1, yy = y + Math.floor((mo - 1 + k) / 12);
        if (((mm - x.month) % step + step) % step !== 0) continue;
        if (k === 0 && Math.min(day, last(yy, mm)) < d) continue;
        return at(yy, mm);
      }
    }
    if (Math.min(day, last(y, mo)) < d) { mo++; if (mo > 12) { mo = 1; y++; } }
    return at(y, mo);
  }
  // Hazır kalemin tekrarı (tekrar.js alanları): { repeat (N ya da 0 süresiz), every? }
  function presetRepeat(x) {
    const out = { repeat: x?.repeat ?? 0 };
    if ((x?.every ?? 1) !== 1) out.every = x.every;
    return out;
  }
  // ── Ayın planı (ilk açılışta "Ayını kur"; iPhone KarsilamaEkrani) ──
  // Kullanıcının parça parça kurduğu ay: önce maaş, sonra ülkenin hazır giderleri ve gelirleri; ülkenin hazır kalemi
  // yoksa her yerde geçen temel giderler. Kalemler presets biçimindedir (presetDate / presetRepeat ile kaydedilir).
  const PLAN_SALARY = { id: "maas", side: "in", desc: "Maaş", hint: "Eline geçen net tutar" };
  const PLAN_BASICS = [
    { id: "kira", side: "out", desc: "Kira", hint: "Ayın başında", day: 1, category: "ev" },
    { id: "faturalar", side: "out", desc: "Faturalar", hint: "Elektrik, su, ısınma", category: "fatura" },
    { id: "telefon", side: "out", desc: "Telefon ve internet", hint: "Hat ve ev interneti", category: "fatura" },
    { id: "ulasim", side: "out", desc: "Ulaşım", hint: "Toplu taşıma ya da yakıt", category: "ulasim" },
    { id: "abonelikler", side: "out", desc: "Abonelikler", hint: "Dizi, müzik, spor salonu", category: "eglence" },
    { id: "sigorta", side: "out", desc: "Sigorta", hint: "Sağlık, konut, araç", category: "diger" },
  ];
  function planItems(code) {
    const own = features(code).presets;
    const list = own.length ? own : PLAN_BASICS.map(x => ({ ...x }));
    return [{ ...PLAN_SALARY }, ...list.filter(x => x.side === "out"), ...list.filter(x => x.side === "in")];
  }
  // Kalemin aylık karşılığı (3 ayda bir 55 → 18,33)
  const perMonth = (x, amount) => amount / Math.max(1, x?.every ?? 1);

  // Para biriminden ülke, ülkesi bilinmeyen eski çağrılar için: yalnızca tek ülkenin para birimiyse o ülke (TRY → TR,
  // USD → US); euro gibi birden çok ülkeninki null (özellikler varsayılan)
  function countryOfHome(home) {
    const list = COUNTRIES.filter(c => c.currency === home);
    return list.length === 1 ? list[0].code : null;
  }
  // Para birimine göre eski sorular (yeni kod features(ülke) kullanır). Fon / hisse ve para piyasası fonları TL'de
  // (yalnızca Türkiye'nin para birimi), diğerleri para biriminin tek ülkesine göre
  const marketsFor = home => home === "TRY";
  const aprFor = home => features(countryOfHome(home)).apr;
  const bnplFor = home => features(countryOfHome(home)).bnpl.length > 0;
  // Bonus ödemesi (Japonya, ボーナス払い; taksit.js bonus): features(ülke).bonus
  const bonusFor = code => features(code).bonus;
  // Formlarda önce sunulan yabancı para birimleri: ana para biriminin dışında dolar, euro, sterlin
  const commonForeign = home => ["USD", "EUR", "GBP", "TRY"].filter(c => c !== home).slice(0, 3);

  // Kur kaynağı TL karşılıklarını verir (/api/kur: { TRY: 1, USD: 49.9, … }); ana para birimine göre kurlar: kod → bir
  // biriminin ana para birimi karşılığı. Fon ve hisse fiyatları da TL'dir, aynı oranla çevrilir. Ana para biriminin TL
  // karşılığı bilinmiyorsa null.
  function homeRates(tryRates, home) {
    if (!tryRates) return null;
    const base = home === "TRY" ? 1 : tryRates[home];
    if (!(base > 0)) return null;
    const out = {};
    for (const [code, v] of Object.entries(tryRates)) if (Number.isFinite(v) && v > 0) out[code] = v / base;
    out.TRY = 1 / base;
    out[home] = 1;
    return out;
  }

  const api = { CURRENCIES, COUNTRIES, DEFAULT_COUNTRY, DEFAULT_HOME, currency, isCurrency, country, homeOfCountry, homeOf, FEATURES, DEFAULT_FEATURES, features, countryOfHome, presetDate, presetRepeat, PLAN_SALARY, PLAN_BASICS, planItems, perMonth, marketsFor, aprFor, bnplFor, bonusFor, commonForeign, homeRates, zoneOfCountry, isZone };
  if (typeof module === "object" && module.exports) module.exports = api;
  else root.Para = api;
})(this);

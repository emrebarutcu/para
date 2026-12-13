// ---------- iOS köprüsü: uygulamanın JavaScriptCore'da çalışan çekirdeği ----------
// iOS uygulaması (ios/CashFollow) hesap ve doğrulama kurallarını yeniden yazmaz: web'in DOM'dan bağımsız modüllerini
// (tekrar, taksit, varlik, borc, kategori, eposta, icgoru, tablo) ve asistanların araçlarını (mcp/tools.js) olduğu gibi
// çalıştırır. Ekranlar araçları çağırır (get_overview, list_cards, add_purchase…); veri, eşitleme tabanı ve ağ Swift'tedir.
// Yükleme sırası (Motor.swift): para, tekrar, taksit, varlik, borc, kategori, eposta, icgoru, nakit, tablo, kopru; sonra
// Kopru.loadTools(mcp/tools.js'in metni).
//
// Swift'in verdiği yerel işlevler (globalThis.native):
//   native.load()          → kayıtlı verinin JSON'u (yoksa "")
//   native.save(json)      veriyi kaydeder (araç değiştirdiyse)
//   native.random(n)       → n rastgele bayt (dizi)
//   native.log(level, msg)
// Banka e-postaları (check_inbox, list_inbox): Swift işlenmemişleri setInbox ile verir (yukarıda inbox). Telefona gelen
// banka mesajları (SMS) ve Apple Pay işlemleri aynı listeye eksi kimlikle ve source "sms" / "wallet" ile girer; onlar
// yalnızca telefonda durur.
(function (root) {
  const T = root.Taksit, V = root.Varlik, K = root.Kategori, Tablo = root.Tablo, N = root.Nakit, P = root.Para;

  // Hesabın ülkesi ve ana para birimi (ülkesinden; para.js). Swift ayarlar (setCountry; Model.applyCountry); veri ana
  // para birimiyle okunur ve eşitlenir, özellikler (Pay in 4, kartın faizi, fon / hisse…) ülkeden: P.features.
  let country = P.DEFAULT_COUNTRY;
  let home = "TRY";
  // Yalnızca para birimi verilirse (eski çağrı) ülke ondan: tek ülkenin para birimiyse o ülke, değilse bilinmez (null)
  function setHome(code) {
    home = P.isCurrency(code) ? code : "TRY";
    if (P.homeOfCountry(country) !== home) country = P.countryOfHome(home);
  }
  function setCountry(code) {
    country = P.country(code)?.code ?? P.DEFAULT_COUNTRY;
    setHome(P.homeOfCountry(country));
    return home;
  }
  // Nakit sayılanlar (Ayarlar → Nakit; web'deki gibi cihazda): varlık kodları ve "MMF" (para piyasası fonları); null varsayılan
  let cashDef = null;
  function setCashDef(json) { cashDef = json ? V.cashDef(JSON.parse(json), home) : null; }

  // JavaScriptCore'da console ve crypto yoktur
  const say = level => (...args) => {
    const msg = args.map(a => (typeof a === "string" ? a : (() => { try { return JSON.stringify(a); } catch { return String(a); } })())).join(" ");
    if (root.native?.log) root.native.log(level, msg);
  };
  if (!root.console) root.console = { log: say("log"), info: say("log"), warn: say("warn"), error: say("error"), debug: say("log") };
  if (!root.crypto?.getRandomValues) {
    root.crypto = {
      getRandomValues(a) {
        const bytes = root.native?.random ? root.native.random(a.length) : null;
        for (let i = 0; i < a.length; i++) a[i] = bytes ? bytes[i] : Math.floor(Math.random() * 256);
        return a;
      },
    };
  }

  // mcp/tools.js bir ES modülüdür (import / export); JavaScriptCore'un düz betiğine çevrilir. İçe aktardığı modüller
  // yukarıda yüklenmiş genel nesnelerdir.
  const GLOBALS = { dil: "Dil", para: "Para", taksit: "Taksit", eposta: "Eposta", varlik: "Varlik", tekrar: "Tekrar", kategori: "Kategori", icgoru: "Icgoru", borc: "Borc", tablo: "Tablo" };
  function toScript(src) {
    const body = String(src)
      .replace(/^import\s+(\w+)\s+from\s+"\.\.\/(\w+)\.js";?\s*$/gm, (line, name, file) => {
        if (!GLOBALS[file]) throw new Error(`kopru: bilinmeyen modül ${file}.js`);
        return `const ${name} = globalThis.${GLOBALS[file]};`;
      })
      .replace(/^export\s+(?=(?:async\s+)?(?:const|let|function|class)\s)/gm, "");
    if (/^\s*(import|export)\s/m.test(body)) throw new Error("kopru: çevrilemeyen import / export");
    return body;
  }

  let tools = null;   // { TOOLS, ToolError, todayKey }
  function loadTools(src) {
    const body = toScript(src);
    // eslint-disable-next-line no-new-func
    tools = new Function(`"use strict";\n${body}\nreturn { TOOLS, ToolError, todayKey, TIME_ZONE };`)();
    return tools.TOOLS.map(t => t.name);
  }

  // ── Kurlar ve fiyatlar: Swift önceden çeker (cashfollow.app/api/kur, /api/fiyat), araç çağrısında hazırdır ──
  let rates = null;                    // { rates: { TRY, USD, EUR, GAU }, updatedAt, source }
  let prices = {};                     // "BIST:THYAO" → { price, … }
  let pricesFailed = [];               // fiyatı alınamayan pazarlar ("FON", "BIST")
  function setRates(json) { rates = json ? JSON.parse(json) : null; }
  function setPrices(json) {
    const x = json ? JSON.parse(json) : {};
    prices = x.prices || {};
    pricesFailed = x.failed || [];
  }

  // ── Banka e-postaları: Swift çeker ve işaretler (Senkron.swift inbox*), araçlar hazır listeyle çalışır ──
  // rows: işlenmemiş e-postalar (inbox_messages); granted: Swift'in sunucuda işlendi yaptığı id'ler (başka cihaz önce
  // davrandıysa orada yoktur, harcama iki kez eklenmez); released: araç geri bıraktı, Swift sunucuda geri açar;
  // latest: gelen son e-posta (işlenmiş olsa da; Ayarlar → Banka e-postaları'ndaki durum).
  let inbox = { rows: [], granted: new Set(), released: [], latest: null };
  function setInbox(rowsJson, grantedJson, latestJson) {
    const latest = latestJson ? JSON.parse(latestJson) : null;
    inbox = {
      rows: rowsJson ? JSON.parse(rowsJson) : [], granted: new Set(grantedJson ? JSON.parse(grantedJson) : []), released: [],
      latest: Array.isArray(latest) ? latest[0] ?? null : latest,
    };
  }
  // Banka mesajı (SMS) kuyruğa alınmasın mı: şifre, ekstre gibi harcama olmayan mesajlar hiçbir yere yazılmaz
  // (eposta.js sms; hint: telefondaki modelin okuduğu, Mesajlar.swift)
  // Hesabın para birimiyle okunur: tutarın yazılışı ("1 250,00 €"), "$" hangi dolar
  function smsSkip(text, hintJson) {
    return !!root.Eposta.sms(String(text ?? ""), hintJson ? JSON.parse(hintJson) : null, null, home).skip;
  }
  // Kuralların gördüğü tür: "otp" ise model hiç çağrılmaz (eposta.js smsKind)
  function smsKind(text) {
    return root.Eposta.smsKind(String(text ?? ""), home);
  }
  function inboxReleased() {
    const out = inbox.released;
    inbox.released = [];
    return JSON.stringify(out);
  }
  // phone: liste telefondaki banka mesajlarını ve Apple Pay işlemlerini de taşır; onlar her ülkede (tools.js checkInboxAllowed)
  const inboxCtx = {
    phone: true,
    pending: async () => inbox.rows,
    claim: async ids => {
      const ok = ids.map(Number).filter(id => inbox.granted.has(id));
      inbox.rows = inbox.rows.filter(r => !ok.includes(r.id));
      return ok;
    },
    release: async ids => { inbox.released.push(...ids.map(Number)); },
    latest: async () => inbox.latest,
    address: async () => { throw Object.assign(new Error("Banka e-postası adresi web'de (Ayarlar → E-postadan harcama)."), { userFacing: true }); },
  };

  function loadState() {
    const raw = root.native?.load ? root.native.load() : "";
    let data = null;
    try { data = raw ? JSON.parse(raw) : null; } catch {}
    return T.hydrate({ ...(data || T.defaultState()), home });
  }

  function ctxFor(today) {
    return {
      today,
      home,
      country,
      load: async () => loadState(),
      // Uygulamadaki gibi: araç veriyi değiştirir, Swift kaydeder ve değişen satırları eşitler (Tablo.changes)
      mutate: async fn => {
        const state = loadState();
        const result = await fn(state);
        root.native.save(JSON.stringify(state));
        return result;
      },
      rates: async () => { if (!rates) throw new Error("kurlar yok"); return rates; },
      prices: async codes => {
        const out = { prices: {}, missing: [], failed: [] };
        for (const c of codes) {
          if (prices[c]) out.prices[c] = prices[c];
          else {
            const m = V.market(c)?.market;
            if (m && !out.failed.includes(m)) out.failed.push(m);
          }
        }
        for (const m of pricesFailed) if (!out.failed.includes(m)) out.failed.push(m);
        return out;
      },
      searchFunds: async () => { throw Object.assign(new Error("Fon araması uygulamada henüz yok."), { userFacing: true }); },
      inbox: inboxCtx,
    };
  }

  // Aracı çalıştırır; done(sonucunJSON'u, null) ya da done(null, { message, user }). Araçlar beklenen hiçbir şeyi ağdan
  // almaz (kurlar hazır): sonuç JavaScriptCore çağrıdan dönerken (mikro görevler) gelir.
  function run(name, argsJson, today, done) {
    let finished = false;
    const finish = (out, err) => { if (!finished) { finished = true; done(out, err); } };
    try {
      if (!tools) throw new Error("araçlar yüklenmedi");
      const tool = tools.TOOLS.find(t => t.name === name);
      if (!tool) throw new Error(`bilinmeyen araç: ${name}`);
      const args = argsJson ? JSON.parse(argsJson) : {};
      Promise.resolve()
        .then(() => tool.run(args, ctxFor(today || T.todayKey())))
        .then(
          out => finish(JSON.stringify(out ?? null), null),
          err => finish(null, { message: String(err?.message || err), user: err instanceof tools.ToolError || err?.userFacing === true }),
        );
    } catch (err) {
      finish(null, { message: String(err?.message || err), user: false });
    }
  }

  // Fiyatı çekilecek fon / hisse kodları (kayıtlı hareketlerden)
  function marketCodes() {
    const s = loadState();
    return [...new Set(s.entries.map(e => e.asset).filter(c => V.market(c)))].sort();
  }

  // ── Grafikler (nakit.js; web'deki Nakit ve Varlığın seyri ile aynı hesap) ──
  // Bugünkü kurlar ve fon / hisse fiyatları tek tabloda (web: curRates)
  // Kurlar ve fiyatlar TL'dir (/api/kur, /api/fiyat); ana para birimine çevrilir (para.js homeRates)
  function curRates() {
    const lira = { TRY: 1, ...(rates && rates.rates) };
    for (const [code, x] of Object.entries(prices)) if (x?.price > 0) lira[code] = x.price;
    return P.homeRates(lira, home) ?? { [home]: 1 };
  }
  // Nakit sayılan varlıklar: varsayılan tanım (ana para birimi ve para piyasası fonları; web'de Ayarlar → Nakit)
  function isCash(code) {
    const fund = V.market(code)?.market === "FON" ? prices[code] : null;
    return V.isCash(code, cashDef ?? V.cashDefault(home), fund);
  }
  const todayOf = () => T.todayKey();   // cihazın saat diliminde (JavaScriptCore yerel saati)

  // Nakit grafiği: start "today" ya da ayın günü ("1"…"31"), shift dönem kaydırır
  function cash(start, shift) {
    const today = todayOf();
    const { from, to } = N.cashPeriod(today, start || "today", Number(shift) || 0);
    const out = N.cashSeries(loadState(), from, to, today, { rates: curRates(), isCash });
    return JSON.stringify({ from, to, today, ...out });
  }

  // Varlığın seyri iki adımda: önce dönem ve geçmişi gereken kodlar (Swift /api/gecmis'ten çeker), sonra seri
  function assetPlan(range) {
    const state = loadState(), today = todayOf();
    return JSON.stringify({ span: N.assetSpan(state, range, today), codes: N.historyCodes(state) });
  }
  function asset(range, seriesJson, pid) {
    const state = loadState(), today = todayOf();
    const span = N.assetSpan(state, range, today);
    if (span == null) return "null";
    const codes = N.historyCodes(state);
    const series = seriesJson ? JSON.parse(seriesJson) : {};
    return JSON.stringify({ span, codes, ...N.assetPoints(state, { today, span, codes, cur: curRates(), series, pid: pid || undefined }) });
  }

  // ── Kayıt kolaylıkları, kutlama ve ay kapanışı (icgoru.js; web aynı işlevleri doğrudan çağırır) ──
  const I = root.Icgoru;
  // Harcama formunun işyeri önerileri: q yazılan metin (boşsa en son kullanılanlar)
  // Ülkenin hazır düzenli gelir / giderleri (para.js presets; side "in" | "out"), bugüne göre ilk tarihleriyle:
  // [{ id, side, desc, hint, date, repeat, every?, label ("Ayda bir", "12 ayda bir") }]
  function presetView(x, today) {
    const rep = P.presetRepeat(x);
    return { id: x.id, side: x.side, desc: root.Dil.t(x.desc), hint: root.Dil.t(x.hint), date: P.presetDate(x, today), ...rep,
      label: root.Tekrar.label(rep), ...(x.category ? { category: x.category } : {}) };
  }
  function presets(side) {
    const today = todayOf();
    return JSON.stringify(P.features(country).presets.filter(x => !side || x.side === side).map(x => presetView(x, today)));
  }
  // İlk açılışın "Ayını kur" adımının kalemleri (para.js planItems): maaş, sonra ülkenin giderleri ve gelirleri
  function planItems() {
    const today = todayOf();
    return JSON.stringify(P.planItems(country).map(x => presetView(x, today)));
  }

  // Siri'nin harcaması: kullanıcının bu işyerine daha önce verdiği kategori (add_purchase'ın kendiliğinden koyduğu;
  // yoksa Siri sorar). JSON: kategori kimliği ya da null
  function rememberedCategory(desc) {
    return JSON.stringify(K.remembered(String(desc ?? ""), K.learned(loadState().installments || [])) || null);
  }

  function merchants(q, limit) {
    return JSON.stringify(I.merchants(loadState(), q || "", Number(limit) || 6));
  }
  // Tek satırla kayıt (taksit.js parseLine): "buzdolabı 36000 bonus 6 taksit" → { desc, amount, count, cardId, sure }; değilse null
  function parseLine(text, decimal) {
    return JSON.stringify(T.parseLine(text, { cards: loadState().cards || [], decimal: decimal || "," }));
  }
  // Son ödemesi from–to arasında olan taksitli harcamalar (Özet'teki kutlama kartı, bildirim)
  function finishing(from, to) {
    return JSON.stringify(I.finishing(loadState(), from, to));
  }
  // Ay kapanışı: month "YYYY-MM"; verilmezse geçen ay
  function monthSummary(month) {
    const today = todayOf(), t = T.parseDate(today).idx;
    const m = /^(\d{4})-(\d{2})$/.exec(month || "");
    const idx = m ? Number(m[1]) * 12 + Number(m[2]) - 1 : t - 1;
    return JSON.stringify(I.monthSummary(loadState(), idx, today, curRates()));
  }
  // Kartların sıradaki kesim günleri (kesim günü bildirimi): bugünden sonraki ilk kesim ve o gün ile ertesi gün yapılan
  // alışverişin son ödeme günü. Hesaba katılmayan kart yok. [{ card, cut, dueBefore, dueAfter }]
  function cutoffs() {
    const today = todayOf(), state = loadState();
    return JSON.stringify(state.cards.filter(c => root.Borc.tracked(c)).map(c => {
      let s = T.statementOf(c, today);
      if (s.cut <= today) s = T.statementOf(c, T.addDays(s.cut, 1));
      return { card: c.name, cut: s.cut, dueBefore: s.due, dueAfter: T.statementOf(c, T.addDays(s.cut, 1)).due };
    }));
  }

  // Kişi ve kart renkleri (web'deki --s1…--s8 sırası; kayıttaki color): ada ve kimliğe göre
  function colors() {
    const state = loadState(), out = { people: {}, cards: {} };
    for (const p of state.people) { out.people[p.id] = p.color || 0; out.people[p.name] = p.color || 0; }
    for (const c of state.cards) { out.cards[c.id] = c.color || 0; out.cards[c.name] = c.color || 0; }
    return JSON.stringify(out);
  }

  // Formlar için sabitler
  function constants() {
    const f = P.features(country);
    // Sağlayıcı ve planı: count ödeme, days günde bir (taksit.js bnplPlan; Pay in 4 ya da Hollanda'nın 3 aylık ödemesi)
    const provider = id => ({ id, name: T.bnplName({ bnpl: id }), hint: "", ...T.bnplPlan(id) });
    return JSON.stringify({
      categories: K.CATEGORIES.map(c => ({ id: c.id, name: c.name, hint: c.hint })),
      // Formlarda sunulan varlıklar (ana para birimi, sık kullanılan yabancılar, altın) ve bütün para birimleri
      assets: V.assetsFor(home).map(a => ({ code: a.code, name: a.name, short: a.short, symbol: a.symbol, digits: a.digits })),
      currencies: P.CURRENCIES.map(a => ({ code: a.code, name: a.name, short: a.short, symbol: a.symbol, digits: a.digits })),
      countries: P.COUNTRIES,
      home,
      country,
      // Ülkenin özellikleri (para.js features): formlar yalnızca ülkede olanı sunar
      installments: f.installments,   // "primary": taksit seçenekleri hep açık; "secondary": peşin başlar, "Taksitli"
      markets: f.markets,
      apr: f.apr,
      bnpl: f.bnpl.length > 0,
      bankEmails: f.bankEmails,
      excelImport: f.excelImport,
      bonus: f.bonus,                             // bonus ödemesi (ボーナス払い; Japonya)
      bonusMonths: T.BONUS_MONTHS,                // varsayılan bonus ayları [yaz, kış]
      bnplProviders: f.bnpl.map(provider),        // ülkede sunulan sağlayıcılar (sonda Diğer)
      bnplAll: T.BNPL.map(provider),              // bütün sağlayıcılar: kayıtlı harcamanın sağlayıcısı başka ülkeninse adı
      cashDefault: V.cashDefault(home),
      inboxBanks: root.Eposta.BANKS,   // banka e-postaları: denenmiş bankalar (eposta.js)
      smsWords: root.Eposta.smsWords(home),   // banka mesajları: otomasyonun "Mesaj şunu içerir" sözcükleri (eposta.js)
    });
  }

  // ── Eşitleme (Senkron.swift): sync.js'in kullandığı Tablo işlevleri, JSON içinde JSON dışında ──
  const withHome = json => T.hydrate({ ...JSON.parse(json), home });
  const sync = {
    TABLES: Tablo.TABLES,
    SCHEMA: Tablo.SCHEMA,
    state: () => JSON.stringify(loadState()),
    // Veri boş mu (yalnızca varsayılan kişi; kart, harcama, hareket, borç yok): Tablo.stale'in "boş" koşulu
    isBlank: json => Tablo.stale(T.hydrate(json ? JSON.parse(json) : null), { cards: { _: "1" } }),
    homeOf: country => P.homeOfCountry(country),
    stale: (stateJson, baseJson) => Tablo.stale(withHome(stateJson), JSON.parse(baseJson)),
    rekey: baseJson => JSON.stringify(Tablo.rekey(JSON.parse(baseJson), home)),
    changes: (stateJson, baseJson) => JSON.stringify(Tablo.changes(withHome(stateJson), JSON.parse(baseJson))),
    // Hiç eşitlenmemiş cihaz: tablolar esastır (ekrandaki verinin üstüne yazılır)
    fromRows: (stateJson, rowsJson) => {
      const rows = JSON.parse(rowsJson);
      const state = { ...withHome(stateJson), ...Tablo.toState(rows, home) };
      return JSON.stringify({ state: T.hydrate(state), base: Tablo.baseOf(rows, home) });
    },
    merge: (stateJson, baseJson, rowsJson) => {
      let state = withHome(stateJson), base = JSON.parse(baseJson), changed = false;
      const rows = JSON.parse(rowsJson);
      for (const t of Tablo.TABLES) {
        const out = Tablo.merge(state, base, t, rows[t] || []);
        ({ state, base } = out);
        changed = changed || out.changed;
      }
      return JSON.stringify({ state, base, changed });
    },
    combine: (accountJson, localJson) => JSON.stringify(Tablo.combine(withHome(accountJson), withHome(localJson))),
    // CashFollow Premium: hesabın subscriptions satırı (Abonelik.swift; web ve asistanla aynı kural)
    premium: (rowJson, now) => Tablo.premium(rowJson ? JSON.parse(rowJson) : null, now),
  };

  root.Kopru = {
    loadTools, toScript, setRates, setPrices, setHome, setCountry, setCashDef, setInbox, inboxReleased, smsSkip, smsKind, run, marketCodes, constants, colors, sync, cash, assetPlan, asset,
    merchants, rememberedCategory, presets, planItems, finishing, monthSummary, cutoffs, parseLine,
    defaultState: () => JSON.stringify(T.defaultState()),
  };
})(this);

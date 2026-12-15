// iOS köprüsü (ios/js/kopru.js): JavaScriptCore'a benzer bir ortamda (module, require, console, crypto yok) web
// modülleri ve mcp/tools.js yüklenir, araçlar Motor.swift'in çağırdığı gibi çağrılır.
// Çalıştırma: node --test ios/test
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const root = new URL("../../", import.meta.url);
const read = p => readFileSync(new URL(p, root), "utf8");
// Motor.swift'teki sıra
const SCRIPTS = ["dil.js", "para.js", "tekrar.js", "taksit.js", "varlik.js", "borc.js", "kategori.js", "eposta.js", "icgoru.js", "nakit.js", "tablo.js", "ios/js/kopru.js"];

function engine(initial = "") {
  let saved = initial;
  const logs = [];
  const sandbox = {
    native: {
      load: () => saved,
      save: json => { saved = json; },
      random: n => Array.from({ length: n }, (_, i) => (i * 37 + 11) % 256),
      log: (level, msg) => logs.push(`${level}: ${msg}`),
    },
  };
  vm.createContext(sandbox);
  for (const f of SCRIPTS) vm.runInContext(read(f), sandbox, { filename: f });
  const names = sandbox.Kopru.loadTools(read("mcp/tools.js"));
  // Motor.swift gibi: sonuç çağrı dönerken gelir (mikro görevler); burada bir tur beklenir
  const call = async (name, args = {}, today = "2026-10-31") => {
    let out;
    sandbox.Kopru.run(name, JSON.stringify(args), today, (json, err) => { out = err ? { err } : { ok: JSON.parse(json) }; });
    await new Promise(r => setImmediate(r));
    assert.ok(out, `${name} sonuç vermedi`);
    return out;
  };
  return { sandbox, names, call, saved: () => saved, logs };
}

test("araçlar düz betiğe çevrilip yüklenir", () => {
  const { names, sandbox } = engine();
  for (const n of ["get_overview", "list_cards", "card_statements", "add_card", "list_purchases", "add_purchase", "get_assets", "add_entry", "list_people"]) {
    assert.ok(names.includes(n), n);
  }
  assert.equal(typeof sandbox.module, "undefined");
  const c = JSON.parse(sandbox.Kopru.constants());
  assert.ok(c.categories.some(x => x.id === "market"));
  assert.deepEqual(c.assets.map(a => a.code), ["TRY", "USD", "EUR", "GAU"]);
});

test("kart, harcama, özet: hesaplar web ile aynı modüllerden", async () => {
  const e = engine();
  const card = await e.call("add_card", { name: "Bonus", limit: 50000, cutoff_day: 10, due_day: 20, last4: "1234" });
  assert.equal(card.ok.saved, true);
  const p = await e.call("add_purchase", { description: "Telefon", amount: 12000, installments: 3, date: "2026-10-05", card: "Bonus" });
  assert.equal(p.ok.saved, true);
  // 10'unda kesilen ekstreye girer, 20 Ekim'de ödenir; sonraki taksitler Kasım ve Aralık
  assert.deepEqual(p.ok.purchase.nextPayment, { date: "2026-11-20", amount: 4000 });
  const g = await e.call("get_purchase", { id: p.ok.purchase.id });
  assert.deepEqual(g.ok.payments.map(x => x.date), ["2026-10-20", "2026-11-20", "2026-12-20"]);
  const o = await e.call("get_overview");
  assert.equal(o.ok.nextMonth.total, 4000);
  assert.equal(o.ok.remainingTotal, 12000);
  const cards = await e.call("list_cards");
  assert.equal(cards.ok.cards[0].used, 8000);
  // Kayıtlı veri web'in biçimindedir (localStorage cashflow.v1 gibi)
  const state = JSON.parse(e.saved());
  assert.equal(state.installments[0].desc, "Telefon");
  assert.equal(state.cards[0].cutoffDay, 10);
  assert.match(state.cards[0].id, /^[0-9a-z]{8}$/);
});

// İlk açılış akışı (KarsilamaEkrani.swift): boş veride kart (limitsiz, otomatik) + taksitli harcama; önizleme kaydetmez,
// kaydedince "Planın hazır" ekranındaki tutarlar Özet'in hesabından. Kesimden önce alınan bu ay, sonra alınan gelecek ay ödenir.
test("ilk açılış: boş veride kart + taksit, önizleme ve Planın hazır", async () => {
  const bugun = "2026-11-06";
  for (const [kesim, son, buAy, ilk, kesilir] of [[10, 20, 6000, "2026-11-20", "2026-11-10"], [5, 15, 0, "2026-12-15", "2026-12-05"]]) {
    const e = engine();
    const kart = await e.call("add_card", { name: "Bonus", cutoff_day: kesim, due_day: son, auto_pay: true, limit: 0, last4: "" }, bugun);
    assert.equal(kart.ok.saved, true);
    assert.deepEqual(kart.ok.card.purchaseToday, { statementCutoff: kesilir, dueDate: ilk });
    const harcama = { description: "Taksitli alışveriş", amount: 36000, installments: 6, date: bugun, card: kart.ok.card.id, person: "ben" };
    const on = await e.call("add_purchase", { ...harcama, dry_run: true }, bugun);
    assert.equal(on.ok.saved, false);
    assert.equal(on.ok.preview.firstPayment, ilk);
    assert.equal(on.ok.preview.statementCutoff, kesilir);
    assert.equal(on.ok.preview.perInstallment, 6000);
    assert.equal((await e.call("list_purchases", { status: "all" }, bugun)).ok.count, 0);
    assert.equal((await e.call("add_purchase", harcama, bugun)).ok.saved, true);
    const o = await e.call("get_overview", {}, bugun);
    assert.equal(o.ok.dueThisMonth, buAy);
    assert.equal(o.ok.upcomingPayments[0].date, ilk);
    assert.equal(o.ok.upcomingPayments[0].total, 6000);
    assert.equal(o.ok.remainingTotal, 36000);
  }
  // Kartsız: nakit harcama bugün ödenir (bu ay ödenecek)
  const e = engine();
  await e.call("add_purchase", { description: "Harcama", amount: 500, installments: 1, date: bugun, card: "nakit", person: "ben" }, bugun);
  const o = await e.call("get_overview", {}, bugun);
  assert.equal(o.ok.dueThisMonth, 500);
  assert.equal(o.ok.upcomingPayments[0].card, "Nakit");
});

test("doğrulama hatası kullanıcıya gösterilecek hata olarak döner", async () => {
  const e = engine();
  const r = await e.call("add_purchase", { description: "x", amount: -5 });
  assert.equal(r.err.user, true);
  const u = await e.call("yok_boyle");
  assert.equal(u.err.user, false);
});

test("varlıklar: kur yokken yalnızca TL, kur verilince TL karşılığı", async () => {
  const e = engine();
  await e.call("add_entry", { asset: "TRY", direction: "in", amount: 1000, description: "Maaş", date: "2026-10-01" });
  await e.call("add_entry", { asset: "USD", direction: "in", amount: 10, description: "Hediye", date: "2026-10-01" });
  let a = await e.call("get_assets");
  assert.equal(a.ok.totalTry, 1000);
  assert.ok(a.ok.ratesError);
  e.sandbox.Kopru.setRates(JSON.stringify({ rates: { TRY: 1, USD: 40, EUR: 45, GAU: 4000 }, updatedAt: "2026-10-31T10:00:00Z", source: "test" }));
  a = await e.call("get_assets");
  assert.equal(a.ok.totalTry, 1400);
});

test("eşitleme: değişen satırlar, uzaktan gelenler, boş veri", async () => {
  const e = engine();
  const S = e.sandbox.Kopru.sync;
  assert.equal(S.isBlank(S.state()), true);
  await e.call("add_person", { name: "Ayşe" });
  assert.equal(S.isBlank(S.state()), false);
  const plan = JSON.parse(S.changes(S.state(), "{}"));
  assert.deepEqual(plan.people.upsert.map(x => x.row.name).sort(), ["Ayşe", "Ben"]);
  // Uzaktan gelen kart (sync.js pull → Tablo.merge)
  const row = { id: "k1", name: "Axess", credit_limit: 1000, cutoff_day: 5, due_day: 15, color: 1, last4: null, history: null,
    track_since: "2026-10-01", track_off: false, manual_since: null, created_at: "2026-10-01T00:00:00Z", updated_at: "2026-10-01T00:00:00Z", deleted_at: null };
  const m = JSON.parse(S.merge(S.state(), "{}", JSON.stringify({ cards: [row] })));
  assert.equal(m.changed, true);
  assert.equal(m.state.cards[0].name, "Axess");
  assert.ok(m.base.cards.k1);
  // Hiç eşitlenmemiş cihaz: tablolar esastır
  const f = JSON.parse(S.fromRows(e.sandbox.Kopru.defaultState(), JSON.stringify({ cards: [row] })));
  assert.equal(f.state.cards.length, 1);
  assert.equal(f.state.people[0].id, "ben");
  assert.equal(S.SCHEMA, 11);
});

test("grafikler: Nakit ve Varlığın seyri web'deki nakit.js ile", async () => {
  const e = engine();
  const K = e.sandbox.Kopru;
  K.setRates(JSON.stringify({ rates: { TRY: 1, USD: 40, EUR: 45, GAU: 4000 }, updatedAt: "x", source: "t" }));
  const today = JSON.parse(K.cash("today", 0)).today;
  await e.call("add_entry", { asset: "TRY", direction: "in", amount: 1000, description: "Maaş", date: today }, today);
  await e.call("add_entry", { asset: "USD", direction: "in", amount: 10, description: "Hediye", date: today }, today);
  const c = JSON.parse(K.cash("today", 0));
  assert.equal(c.from, today);
  assert.equal(c.days[0].balance, 1000);           // dolar nakit sayılmaz (varsayılan: TL ve para piyasası fonları)
  assert.ok(c.days[0].moves.some(m => m.desc === "Maaş" && m.value === 1000));
  const plan = JSON.parse(K.assetPlan("1m"));
  assert.equal(plan.span, 30);
  assert.deepEqual(plan.codes, ["USD"]);
  const a = JSON.parse(K.asset("1m", JSON.stringify({ USD: [[today, 40]] })));
  assert.equal(a.points.at(-1).date, today);
  assert.equal(a.points.at(-1).value, 1400);
  assert.equal(a.points[0].value, 0);              // 30 gün önce kayıt yok
});

test("ülke: euro hesabında tutarlar, kurlar ve formlar euroya göre", async () => {
  const e = engine();
  const K = e.sandbox.Kopru;
  K.setHome("EUR");
  K.setRates(JSON.stringify({ rates: { TRY: 1, USD: 50, EUR: 55, GBP: 66, GAU: 6000 }, updatedAt: "x", source: "t" }));
  const c = JSON.parse(K.constants());
  assert.equal(c.home, "EUR");
  assert.equal(c.markets, false);
  assert.deepEqual(c.assets.map(a => a.code), ["EUR", "USD", "GBP", "TRY", "GAU"]);
  assert.ok(c.countries.some(x => x.code === "DE" && x.currency === "EUR"));
  assert.equal(K.sync.homeOf("GB"), "GBP");
  const today = JSON.parse(K.cash("today", 0)).today;
  await e.call("add_entry", { asset: "EUR", direction: "in", amount: 1000, description: "Gehalt", date: today }, today);
  await e.call("add_entry", { asset: "USD", direction: "in", amount: 110, description: "Geschenk", date: today }, today);
  const a = await e.call("get_assets", {}, today);
  assert.equal(a.ok.currency, "EUR");
  assert.equal(a.ok.totalTry, 1100);                          // 110 $ × 50 / 55
  assert.equal(JSON.parse(K.cash("today", 0)).days[0].balance, 1000);
  assert.equal(JSON.parse(e.saved()).home, "EUR");
  const fon = await e.call("add_entry", { asset: "FON:AFT", direction: "in", amount: 1 }, today);
  assert.equal(fon.err.user, true);
  // Eşitleme: euro hesabında euro harcaması satırda boş varlıkla yazılır
  await e.call("add_purchase", { description: "Brot", amount: 3, card: "nakit", date: today }, today);
  const plan = JSON.parse(K.sync.changes(K.sync.state(), "{}"));
  assert.equal(plan.purchases.upsert[0].row.asset, null);
});

test("ülkeye göre özellikler: setCountry, sabitler ve araçlar (para.js features)", async () => {
  const e = engine();
  const K = e.sandbox.Kopru;
  const c0 = JSON.parse(K.constants());
  assert.deepEqual([c0.country, c0.home, c0.installments, c0.markets, c0.bnpl, c0.apr, c0.bankEmails], ["TR", "TRY", "primary", true, false, false, true]);
  assert.deepEqual(c0.bnplProviders, []);
  // Birleşik Krallık: sterlin, taksit ikinci planda, Klarna / Clearpay / PayPal, APR
  assert.equal(K.setCountry("GB"), "GBP");
  const gb = JSON.parse(K.constants());
  assert.deepEqual([gb.country, gb.home, gb.installments, gb.markets, gb.bnpl, gb.apr, gb.bankEmails], ["GB", "GBP", "secondary", false, true, true, false]);
  assert.deepEqual(gb.bnplProviders.map(p => p.id), ["klarna", "clearpay", "paypal", "other"]);
  assert.equal(gb.bnplProviders[1].name, "Clearpay");
  assert.ok(gb.bnplAll.some(p => p.id === "tabby" && p.name === "Tabby"));
  const ok = await e.call("add_purchase", { description: "Coat", amount: 80, card: "nakit", bnpl: "clearpay", date: "2026-10-31" });
  assert.equal(ok.ok.purchase.bnpl.name, "Clearpay");
  const no = await e.call("add_purchase", { description: "x", amount: 80, card: "nakit", bnpl: "afterpay", date: "2026-10-31" });
  assert.equal(no.err.user, true);
  assert.match(no.err.message, /klarna, clearpay, paypal, other/);
  // Japonya: taksit öne çıkar, Pay in 4 yok, APR var
  K.setCountry("JP");
  const jp = JSON.parse(K.constants());
  assert.deepEqual([jp.home, jp.installments, jp.bnpl, jp.apr], ["JPY", "primary", false, true]);
  assert.equal((await e.call("add_card", { name: "Rakuten", cutoff_day: 15, due_day: 10, apr: 15 })).ok.card.name, "Rakuten");
  // Almanya: euro, Klarna ve PayPal; Clearpay'li kayıt yine görünür
  K.setCountry("DE");
  const de = JSON.parse(K.constants());
  assert.deepEqual([de.home, de.installments, de.apr], ["EUR", "secondary", false]);
  assert.deepEqual(de.bnplProviders.map(p => p.id), ["klarna", "paypal", "other"]);
  const list = await e.call("list_purchases");
  assert.equal(list.ok.purchases.find(p => p.description === "Coat").bnpl.name, "Clearpay");
  // Almanya'nın hazır kalemleri (kategoriyle) ve "Ayını kur"un kalemleri
  const deGider = JSON.parse(K.presets("out"));
  assert.deepEqual(deGider.find(x => x.id === "rundfunkbeitrag") && [deGider.find(x => x.id === "rundfunkbeitrag").every, deGider.find(x => x.id === "rundfunkbeitrag").category], [3, "fatura"]);
  assert.match(deGider.find(x => x.id === "rundfunkbeitrag").date, /^\d{4}-(02|05|08|11)-15$/);
  assert.deepEqual(JSON.parse(K.presets("in")).map(x => x.id), ["urlaubsgeld", "weihnachtsgeld", "kindergeld"]);
  const plan = JSON.parse(K.planItems());
  assert.deepEqual([plan[0].id, plan[0].desc, plan[0].repeat, plan[1].id], ["maas", "Maaş", 0, "miete"]);
  // Hollanda: in3 / Riverty / Billink planlarıyla (3 ödeme, 30 günde bir) ve hazır gelir / giderler
  K.setCountry("NL");
  const nl = JSON.parse(K.constants());
  assert.deepEqual(nl.bnplProviders.map(p => [p.id, p.count, p.days]),
    [["klarna", 4, 14], ["riverty", 3, 30], ["in3", 3, 30], ["billink", 3, 30], ["paypal", 4, 14], ["other", 4, 14]]);
  const gelir = JSON.parse(K.presets("in")), gider = JSON.parse(K.presets("out"));
  assert.deepEqual(gelir.map(x => x.id), ["vakantiegeld", "dertiende", "toeslagen"]);
  assert.ok(gider.every(x => x.side === "out") && gider.some(x => x.id === "zorgverzekering"));
  const vg = gelir[0];
  assert.deepEqual([vg.desc, vg.repeat, vg.every, vg.label], ["Tatil parası (vakantiegeld)", 0, 12, "12 ayda bir"]);
  assert.match(vg.date, /^\d{4}-05-25$/);
  assert.equal(JSON.parse(K.presets("")).length, 8);
  K.setCountry("TR");
  assert.deepEqual(JSON.parse(K.planItems()).map(x => x.id), ["maas", "kira", "faturalar", "telefon", "ulasim", "abonelikler", "sigorta"]);
  // Bilinmeyen ülke Türkiye; yalnızca para birimi verilirse ülke ondan
  K.setCountry("XX");
  assert.equal(JSON.parse(K.constants()).country, "TR");
  K.setHome("USD");
  const us = JSON.parse(K.constants());
  assert.deepEqual([us.country, us.bnpl, us.apr], ["US", true, true]);
});

// İngilizce (telefon Türkçe değilken Motor.swift Dil.setLang("en", sözlük) çağırır)
test("İngilizce: kategoriler, tekrar etiketi, içgörüler ve ay adları sözlükten", async () => {
  const { sandbox, call } = engine();
  sandbox.Dil.setLang("en", read("dil/en.json"));
  try {
    const c = JSON.parse(sandbox.Kopru.constants());
    assert.equal(c.categories.find(x => x.id === "market").name, "Groceries");
    await call("add_card", { name: "Chase", cutoff_day: 10, due_day: 5, limit: 1000 });
    await call("add_purchase", { description: "Netflix", amount: 15, card: "Chase", repeat: 0 });
    const list = (await call("list_purchases", {})).ok.purchases;
    assert.equal(list[0].repeat.label, "Monthly");
    await call("add_purchase", { description: "TV", amount: 1500, installments: 3, card: "Chase" });
    const ins = (await call("get_insights", {})).ok.insights;
    const limit = ins.find(i => i.id.startsWith("limit-"));
    assert.ok(limit && /Chase is maxed out|Chase is \d+% used/.test(limit.title), JSON.stringify(ins.map(i => i.title)));
    assert.equal(sandbox.Taksit.monthName(10), "November");
  } finally {
    sandbox.Dil.setLang("tr");
  }
});

// Diğer diller: Motor.swift Dil.setLang(kod, sözlük, İngilizce sözlük) çağırır; eksik anahtar İngilizceden
test("Almanca ve Japonca: sözlükten, ay adları yerel, eksik anahtar İngilizceden", async () => {
  const { sandbox, call } = engine();
  const en = JSON.parse(read("dil/en.json"));
  try {
    sandbox.Dil.setLang("de", read("dil/de.json"), read("dil/en.json"));
    const c = JSON.parse(sandbox.Kopru.constants());
    assert.equal(c.categories.find(x => x.id === "market").name, "Lebensmittel");
    await call("add_card", { name: "DKB", cutoff_day: 10, due_day: 5, limit: 1000 });
    await call("add_purchase", { description: "Netflix", amount: 15, card: "DKB", repeat: 0 });
    assert.equal((await call("list_purchases", {})).ok.purchases[0].repeat.label, "Monatlich");
    assert.equal(sandbox.Taksit.monthName(10), "November");
    // Almanca sözlükte olmayan anahtar İngilizce sözlükten
    sandbox.Dil.setLang("de", { "Market": "Lebensmittel" }, en);
    assert.equal(sandbox.Dil.t("Her ay"), "Monthly");
    sandbox.Dil.setLang("ja", read("dil/ja.json"), read("dil/en.json"));
    assert.equal(sandbox.Taksit.monthName(10), "11月");
    assert.equal(sandbox.Dil.locale(), "ja-JP");
    assert.equal(sandbox.Dil.choose(["sv-SE", "pt-PT", "en"]), "pt");
    assert.equal(sandbox.Dil.choose(["sv-SE"]), "en");
  } finally {
    sandbox.Dil.setLang("tr");
  }
});

// Arapça (telefon Arapçayken Motor.swift Dil.setLang("ar", sözlük, İngilizce) çağırır): sağdan sola, Batı rakamları
test("Arapça: kategoriler, tekrar etiketi, ay adları ve sayı biçimi", async () => {
  const { sandbox, call } = engine();
  sandbox.Dil.setLang("ar", read("dil/ar.json"), read("dil/en.json"));
  try {
    assert.equal(sandbox.Dil.lang, "ar");
    assert.equal(sandbox.Dil.dir(), "rtl");
    assert.equal(sandbox.Dil.choose(["ar-AE", "en"]), "ar");
    assert.equal(sandbox.Dil.pct(45), "45%");
    assert.equal(new Intl.NumberFormat(sandbox.Dil.locale()).format(1234.5), "1,234.5");   // ١٬٢٣٤٫٥ değil
    const c = JSON.parse(sandbox.Kopru.constants());
    assert.equal(c.categories.find(x => x.id === "market").name, "البقالة");
    await call("add_card", { name: "Rajhi", cutoff_day: 10, due_day: 5, limit: 1000 });
    await call("add_purchase", { description: "Netflix", amount: 15, card: "Rajhi", repeat: 0 });
    const list = (await call("list_purchases", {})).ok.purchases;
    assert.equal(list[0].repeat.label, "شهرياً");
    assert.equal(sandbox.Taksit.monthName(10), "نوفمبر");   // Miladi ay adı (Hicri değil)
  } finally {
    sandbox.Dil.setLang("tr");
  }
});

test("banka e-postaları: Swift'in verdiği liste; yalnızca sunucuda işaretlenenler eklenir", async () => {
  const e = engine();
  await e.call("add_card", { name: "Bonus", limit: 50000, cutoff_day: 10, due_day: 20, last4: "1234" });
  const rows = [
    { id: 1, sender: "banka", subject: null, received_at: "2026-10-17T10:00:00Z", body: "1234 ile biten kartınızdan 17.10.2026 tarihinde MIGROS işyerinde 1.250,00 TL tutarında harcama yapılmıştır." },
    { id: 2, sender: "banka", subject: null, received_at: "2026-10-17T11:00:00Z", body: "1234 ile biten kartınızdan 17.10.2026 tarihinde A101 işyerinde 99,00 TL tutarında harcama yapılmıştır." },
    { id: 3, sender: "banka", subject: null, received_at: "2026-10-17T12:00:00Z", body: "9999 ile biten kartınızdan 17.10.2026 tarihinde AMAZON işyerinde 600,00 TL tutarında harcama yapılmıştır." },
  ];
  e.sandbox.Kopru.setInbox(JSON.stringify(rows), "[]");
  const list = await e.call("list_inbox");
  assert.deepEqual(list.ok.emails.filter(x => !x.needsReview).map(x => x.emailId), [1, 2]);
  // 2'yi başka cihaz önce işledi: sunucu yalnızca 1'i verdi
  e.sandbox.Kopru.setInbox(JSON.stringify(rows), "[1]");
  const out = await e.call("check_inbox");
  assert.deepEqual(out.ok.added.map(p => p.description), ["MIGROS"]);
  assert.deepEqual(out.ok.needsReview.map(x => x.emailId), [3]);
  assert.equal(JSON.parse(e.saved()).installments.length, 1);
  const rest = await e.call("list_inbox", { include_body: true });
  assert.deepEqual(rest.ok.emails.map(x => x.emailId), [2, 3]);
  assert.match(rest.ok.emails[1].body, /AMAZON/);
  assert.equal(e.sandbox.Kopru.inboxReleased(), "[]");
  assert.equal(rest.ok.lastEmail, null);   // Swift son e-postayı vermedi
});

test("banka e-postaları: deneme ve Gmail onayı ayrılır, son e-posta Swift'ten (dizi olarak da)", async () => {
  const e = engine();
  const rows = [
    { id: 7, sender: "Gmail <forwarding-noreply@google.com>", subject: "(#123456789) Gmail Yönlendirme Onayı - ali@gmail.com adresinden posta al", received_at: "2026-10-17T10:00:00Z", body: "Onay kodu: 123456789\nhttps://mail-settings.google.com/mail/vf-%5BA%5D-B" },
    { id: 8, sender: "ben", subject: "CashFollow deneme", received_at: "2026-10-17T11:00:00Z", body: "Deneme" },
  ];
  const latest = [{ ...rows[1], processed_at: null }];
  e.sandbox.Kopru.setInbox(JSON.stringify(rows), "[]", JSON.stringify(latest));
  const list = await e.call("list_inbox");
  assert.deepEqual(list.ok.emails.map(x => x.kind), ["verification", "test"]);
  assert.equal(list.ok.emails[0].verification.code, "123456789");
  assert.deepEqual(list.ok.lastEmail, { receivedAt: "2026-10-17T11:00:00Z", sender: "ben", kind: "test", processed: false });
  e.sandbox.Kopru.setInbox(JSON.stringify(rows), "[8]", JSON.stringify(latest));
  const out = await e.call("check_inbox");
  assert.equal(out.ok.tests, 1);
  assert.deepEqual(out.ok.needsReview.map(x => x.emailId), [7]);
});

// Japonya: bonus ödemesi (ボーナス払い) yalnızca ülkesi JP olan hesapta; Swift ülkeyi setHome ile verir
test("Japonya: bonus ödemesi sabitlerde ve araçlarda, başka ülkede yok", async () => {
  const e = engine();
  const K = e.sandbox.Kopru;
  K.setCountry("JP");
  const c = JSON.parse(K.constants());
  assert.equal(c.bonus, true);
  assert.deepEqual(c.bonusMonths, [8, 1]);
  await e.call("add_card", { name: "JCB", cutoff_day: 15, due_day: 10, bonus_months: [7, 12] });
  const p = await e.call("add_purchase", { description: "テレビ", amount: 98000, bonus: "once", date: "2026-10-05", card: "JCB" });
  assert.equal(p.ok?.saved, true, JSON.stringify(p.err));
  assert.equal(p.ok.purchase.nextPayment.date, "2026-12-10");   // 15 Eki kesim → kış bonusu Aralık
  assert.equal(p.ok.purchase.bonus.name, "Kış bonusu");
  const plan = JSON.parse(K.sync.changes(K.sync.state(), "{}"));
  assert.equal(plan.purchases.upsert[0].row.bonus, true);
  assert.deepEqual(plan.cards.upsert[0].row.bonus_months, [7, 12]);

  K.setCountry("US");
  assert.equal(JSON.parse(K.constants()).bonus, false);
  const us = await e.call("add_purchase", { description: "TV", amount: 900, bonus: "once", card: "JCB" });
  assert.equal(us.err.user, true);
});

// Özet'in tepesi (get_overview progress, lastInstallmentMonth) ve Swift'in çağırdığı yardımcılar: işyeri önerileri,
// biten taksitler, ay kapanışı, kesim günleri (icgoru.js; web aynı işlevleri kullanır)
test("Özet'in tepesi, işyeri önerileri, biten taksit, ay kapanışı ve kesim günleri", async () => {
  const e = engine();
  await e.call("add_card", { name: "Bonus", limit: 50000, cutoff_day: 10, due_day: 20 });
  await e.call("add_purchase", { description: "Telefon", amount: 12000, installments: 3, date: "2026-08-05", card: "Bonus", category: "elektronik" });   // 20 Ağu, 20 Eyl, 20 Eki
  await e.call("add_purchase", { description: "Kira", amount: 5000, date: "2026-10-28", card: "nakit" });   // 28 Eki
  const o = await e.call("get_overview", {}, "2026-10-25");
  assert.equal(o.ok.dueThisMonth, 9000);
  assert.deepEqual(o.ok.progress, { paid: 4000, left: 5000, next: "2026-10-28" });
  assert.equal(o.ok.lastInstallmentMonth, "2026-10");
  // Başka ayın özetinde ilerleme yok
  assert.equal((await e.call("get_overview", { month: "2026-11" }, "2026-10-25")).ok.progress, undefined);
  const K = e.sandbox.Kopru;
  const m = JSON.parse(K.merchants("", 6));
  assert.deepEqual(m.map(x => x.desc), ["Kira", "Telefon"]);
  assert.deepEqual([m[1].count, m[1].category, m[1].total], [3, "elektronik", 12000]);
  assert.deepEqual(JSON.parse(K.merchants("tel")).map(x => x.desc), ["Telefon"]);
  // Siri: bu işyerine daha önce verilen kategori (varsa sorulmaz; add_purchase kendisi koyar)
  assert.equal(JSON.parse(K.rememberedCategory("telefon")), "elektronik");
  assert.equal(JSON.parse(K.rememberedCategory("Yeni dükkân")), null);
  assert.deepEqual(JSON.parse(K.finishing("2026-10-01", "2026-10-31")).map(x => [x.desc, x.date, x.monthly, x.freeFrom]), [["Telefon", "2026-10-20", 4000, "2026-11"]]);
  const s = JSON.parse(K.monthSummary("2026-10"));
  assert.deepEqual([s.month, s.paid, s.previous, s.next.total, s.freed], ["2026-10", 9000, 4000, 0, 4000]);
  assert.equal(JSON.parse(K.monthSummary("")).month.length, 7);   // verilmezse geçen ay
  // Asistanın aracı aynı hesabı verir (get_month_summary; verilmezse bugünden önceki ay)
  const arac = await e.call("get_month_summary", { month: "2026-10" }, "2026-11-03");
  assert.deepEqual([arac.ok.month, arac.ok.paid, arac.ok.freed, arac.ok.finished.map(x => x.desc), arac.ok.currency], ["2026-10", 9000, 4000, ["Telefon"], "TRY"]);
  assert.equal((await e.call("get_month_summary", {}, "2026-11-03")).ok.month, "2026-10");
  // Kesim günü: bugünden sonraki ilk kesim; o güne kadar alınan ve sonrası ayrı günlerde ödenir
  const c = JSON.parse(K.cutoffs());
  assert.equal(c.length, 1);
  assert.equal(c[0].card, "Bonus");
  assert.match(c[0].cut, /^\d{4}-\d{2}-10$/);
  assert.ok(c[0].dueBefore < c[0].dueAfter && c[0].dueBefore > c[0].cut);
});

// Banka mesajları (SMS): Kısayollar otomasyonunun verdiği metin aynı listeye eksi kimlikle girer (Mesajlar.swift).
// Metinler bankaların yazış biçimine benzetilmiş örneklerdir, gerçek mesajların kopyası değildir.
test("banka mesajları: şifre ve ekstre eklenmez, harcama eklenir, model anlaşamazsa onaya düşer", async () => {
  const e = engine();
  await e.call("add_card", { name: "Bonus", limit: 50000, cutoff_day: 10, due_day: 20, last4: "1234" });
  const K = e.sandbox.Kopru, E = e.sandbox.Eposta;
  const sifre = "MIGROS isyerindeki 450,00 TL tutarindaki isleminiz icin sifreniz: 123456. Sifrenizi kimseyle paylasmayin.";
  const ekstre = "1234 ile biten kartinizin 10.10.2026 tarihli ekstresi kesilmistir. Donem borcu 12.345,67 TL, son odeme tarihi 20.10.2026.";
  const odeme = "Kredi kartiniza 5.000,00 TL odeme yapilmistir.";
  const harcama = "Bonus Kartinizla (***1234) 17.10.2026 tarihinde A101 den 125,50 TL lik islem gerceklestirilmistir. Kullanilabilir limitiniz 8.000,00 TL.";
  const taksitli = "1234 ile biten kartinizla 17.10.2026 14:32'de TRENDYOL'dan 1.299,90 TL tutarinda 3 taksitli alisveris yapilmistir.";
  const belirsiz = "X Bank ***1234: 17.10.2026 STARBUCKS 185,00 TL. Bilgi icin 4440000";
  assert.equal(E.smsKind(sifre), "otp");
  assert.equal(E.smsKind(ekstre), "other");
  assert.equal(E.smsKind(odeme), "other");
  assert.equal(E.smsKind(harcama), "spend");
  assert.equal(E.smsKind(belirsiz), "unsure");
  // Şifre mesajını model harcama sansa da alınmaz; harcama olmayanı model harcama derse onaya düşer
  assert.equal(K.smsSkip(sifre, JSON.stringify({ purchase: true, merchant: "MIGROS", amount: "450,00" })), true);
  assert.equal(K.smsSkip(ekstre, ""), true);
  assert.equal(K.smsSkip(odeme, JSON.stringify({ purchase: false })), true);
  assert.equal(K.smsSkip(harcama, ""), false);
  assert.equal(K.smsSkip(belirsiz, ""), false);
  assert.equal(K.smsSkip(belirsiz, JSON.stringify({ purchase: false })), true);
  // Otomasyon içinde "TL" geçen her mesajı verir: kişisel mesaj model yokken alınmaz, model harcama demezse de alınmaz
  const kisisel = "Dun aksam icin sana 500 TL gonderdim, bakar misin";
  assert.equal(K.smsSkip(kisisel, ""), true);
  assert.equal(K.smsSkip(kisisel, JSON.stringify({ purchase: false })), true);
  assert.equal(K.smsSkip("STARBUCKS 185,00 TL 17.10.2026", ""), true);                                        // karttan söz etmiyor, model yok
  assert.equal(K.smsSkip("STARBUCKS 185,00 TL 17.10.2026", JSON.stringify({ purchase: true })), false);     // model harcama diyor

  const satir = (id, body, hint) => ({ id, body, received_at: "2026-10-17T12:00:00Z", source: "sms", ...(hint && { hint }) });
  const rows = [
    satir(-1, harcama),                                                                   // kural yeter: eklenir
    satir(-2, taksitli, { purchase: true, merchant: "TRENDYOL", amount: "433,30" }),      // model taksit tutarını okumuş: uyuşur
    satir(-3, belirsiz),                                                                  // model yok, kural emin değil: onay
    satir(-4, belirsiz.replace("185,00", "95,00"), { purchase: true, merchant: "STARBUCKS", amount: "95,00" }),   // model tamamlar: eklenir
    satir(-5, harcama.replace("125,50", "300,00"), { purchase: true, merchant: "A101", amount: "30,00" }),        // tutar uyuşmuyor: onay
    satir(-6, harcama.replace("A101", "BIM").replace("125,50", "80,00"), { purchase: true, merchant: "UYDURMA MARKET", amount: "80,00" }),   // mesajda geçmeyen ad kullanılmaz
  ];
  K.setInbox(JSON.stringify(rows), "[]");
  const list = (await e.call("list_inbox")).ok.emails;
  assert.deepEqual(list.map(x => x.source), Array(6).fill("sms"));
  assert.deepEqual(list.filter(x => !x.needsReview).map(x => x.emailId), [-1, -2, -4, -6]);
  assert.equal(list[2].needsReview, "Not sure this is a purchase");
  assert.equal(list[4].needsReview, "Amount could not be confirmed");
  assert.equal(list[1].parsed.installments, 3);
  assert.equal(list[5].parsed.merchant, "BIM");

  K.setInbox(JSON.stringify(rows), "[-1,-2,-4,-6]");
  const out = (await e.call("check_inbox")).ok;
  assert.deepEqual(out.added.map(p => [p.description, p.total, p.installments]), [["A101", 125.5, 1], ["TRENDYOL", 1299.9, 3], ["STARBUCKS", 95, 1], ["BIM", 80, 1]]);
  assert.deepEqual(out.needsReview.map(x => x.emailId), [-3, -5]);

  // Aynı harcamanın mesajı yeniden gelirse (ya da e-postası da geldiyse) ikinci kez eklenmez, sorulur
  K.setInbox(JSON.stringify([satir(-7, harcama)]), "[]");
  assert.equal((await e.call("list_inbox")).ok.emails[0].needsReview, "Looks like a purchase already added");
});


// Banka mesajları her ülkede: kurallar ve araçlar hesabın para birimiyle okur (otomasyonun sözcüğü $, €…; eposta.js
// smsWords). Banka e-postası olmayan ülkede de telefondaki liste işlenir (kopru.js inbox phone).
test("banka mesajları: ABD ve Almanya'da da okunur, şifre ve reddedilen işlem eklenmez", async () => {
  const e = engine();
  const K = e.sandbox.Kopru, E = e.sandbox.Eposta;
  K.setCountry("US");
  assert.deepEqual(JSON.parse(K.constants()).smsWords, ["$"]);
  await e.call("add_card", { name: "Sapphire", limit: 5000, cutoff_day: 10, due_day: 5, last4: "1234" });
  const harcama = "Chase: You made a $45.00 transaction with STARBUCKS on your card ending in 1234. Available credit: $4,955.00";
  const sifre = "Your verification code is 482910. Do not share it with anyone.";
  const red = "Transaction declined: $45.00 at STARBUCKS, card ending 1234.";
  const ekstre = "Your statement is ready. Minimum payment due $35.00.";
  const kisisel = "Hey, I owe you $20 for dinner";
  assert.equal(K.smsKind(sifre), "otp");
  assert.equal(K.smsSkip(red, ""), true);
  assert.equal(K.smsSkip(ekstre, ""), true);
  assert.equal(K.smsSkip(kisisel, ""), true);
  assert.equal(K.smsSkip(harcama, ""), false);
  const satir = (id, body, hint) => ({ id, body, received_at: "2026-10-17T12:00:00Z", source: "sms", ...(hint && { hint }) });
  K.setInbox(JSON.stringify([satir(-1, harcama), satir(-2, "Amex: A charge of $1,250.99 at AMAZON.COM was made on your card ending 9999.")]), "[]");
  const list = (await e.call("list_inbox")).ok.emails;
  assert.deepEqual(list.map(x => [x.parsed.amount, x.parsed.currency, x.parsed.merchant, x.parsed.cardLast4]),
    [[45, "USD", "STARBUCKS", "1234"], [1250.99, "USD", "AMAZON.COM", "9999"]]);
  assert.equal(list[0].needsReview, null);
  assert.equal(list[1].needsReview, "No card with last4 9999");
  // Maskeli kart numarası tutarın önünde: "***4821 $18.75" → 18,75 (4821 değil)
  const maske = JSON.parse(JSON.stringify(E.parse({ body: "Bank alert: card ***4821 $18.75 BLUE BOTTLE COFFEE", home: "USD" })));
  assert.deepEqual([maske.amount, maske.currency, maske.last4], [18.75, "USD", "4821"]);
  K.setInbox(JSON.stringify([satir(-1, harcama)]), "[-1]");
  assert.deepEqual((await e.call("check_inbox")).ok.added.map(p => [p.description, p.total]), [["STARBUCKS", 45]]);

  // Almanya: "25,90 EUR", "1 250,00 €"; avro dışındaki tutar yabancı para
  K.setCountry("DE");
  assert.deepEqual(JSON.parse(K.constants()).smsWords, ["€", "EUR"]);
  const de = "Kartenzahlung über 25,90 EUR bei REWE mit Karte endend auf 1234.";
  const fr = "Achat de 1 250,00 € chez CARREFOUR avec votre carte ****1234 à 14:32.";
  assert.equal(E.smsKind(de, "EUR"), "spend");
  assert.equal(E.smsKind(fr, "EUR"), "spend");
  assert.deepEqual([E.parse({ body: fr, home: "EUR" }).amount, E.parse({ body: fr, home: "EUR" }).merchant], [1250, "CARREFOUR"]);
  assert.equal(E.parse({ body: "Purchase of $45.00 at STARBUCKS", home: "EUR" }).reason, "Yabancı para (USD)");
  // Türkiye'de TL sayısı boşlukla birleşmez (saatten sonra gelen tutar: "14:32 450,00 TL")
  assert.equal(E.parse({ body: "Kartinizla 15.11.2026 14:32 450,00 TL tutarinda harcama yapilmistir." }).amount, 450);
});

// Apple Pay (Cuzdan.swift): Kısayollar'ın Cüzdan otomasyonu tutarı, işyerini ve kartın Cüzdan'daki adını verir; kart
// kullanıcının eşlediğiyse (cardId: kimlik ya da "nakit"), adı bir kartınkiyle aynıysa ya da adında son 4 hanesi geçiyorsa
// eklenir, yoksa bir kez sorulur.
test("Apple Pay: eşlenen kart ve nakit eklenir, bilinmeyen kart ve yabancı para onaya düşer", async () => {
  const e = engine();
  const K = e.sandbox.Kopru;
  const bonus = (await e.call("add_card", { name: "Bonus", limit: 50000, cutoff_day: 10, due_day: 20, last4: "1234" })).ok.card;
  // Denemenin rastgele baytları hep aynı: ikinci kartın kimliği farklı olsun
  e.sandbox.native.random = n => Array.from({ length: n }, (_, i) => (i * 53 + 7) % 256);
  await e.call("add_card", { name: "World", limit: 30000, cutoff_day: 5, due_day: 15, last4: "5678" });
  const satir = (id, wallet) => ({ id, body: "Apple Pay", received_at: "2026-10-17T12:00:00Z", source: "wallet", wallet: { date: "2026-10-17", ...wallet } });
  const rows = [
    satir(-1, { amount: "₺450,00", merchant: "Migros", card: "Garanti BBVA", cardId: bonus.id }),   // kullanıcı eşledi
    satir(-2, { amount: "₺85,50", merchant: "Starbucks", card: "World" }),                         // ad aynı
    satir(-3, { amount: "120", merchant: "Simit Sarayı", card: "Debit •••• 4321", cardId: "nakit" }),   // banka kartı: nakit
    satir(-4, { amount: "₺60,00", merchant: "Kahve", card: "Enpara" }),                            // bilinmiyor: sorulur
    satir(-5, { amount: "€12,00", merchant: "Café", card: "World" }),                              // yurt dışı: yabancı para
    satir(-6, { amount: "-₺85,50", merchant: "Starbucks", card: "World" }),                        // iade
    satir(-7, { amount: "₺99,90", merchant: "Kitapçı", card: "Kart 5678" }),                        // adında son 4 hane
  ];
  K.setInbox(JSON.stringify(rows), "[]");
  const list = (await e.call("list_inbox")).ok.emails;
  assert.deepEqual(list.map(x => x.source), Array(7).fill("wallet"));
  assert.deepEqual(list.map(x => x.needsReview), [null, null, null, "Wallet card not matched", "Yabancı para (EUR)", "İade / iptal bildirimi", null]);
  assert.deepEqual(list.map(x => x.matchedCard), ["Bonus", "World", null, null, "World", "World", "World"]);
  assert.equal(list[2].cash, true);
  assert.equal(list[3].walletCard, "Enpara");
  assert.deepEqual([list[0].parsed.amount, list[0].parsed.currency, list[0].parsed.date, list[0].parsed.installments], [450, "TRY", "2026-10-17", 1]);

  K.setInbox(JSON.stringify(rows), "[-1,-2,-3,-7]");
  const out = (await e.call("check_inbox")).ok;
  assert.deepEqual(out.added.map(p => [p.description, p.total, p.card]), [["Migros", 450, "Bonus"], ["Starbucks", 85.5, "World"], ["Simit Sarayı", 120, "Nakit"], ["Kitapçı", 99.9, "World"]]);
  assert.deepEqual(out.needsReview.map(x => x.emailId), [-4, -5, -6]);

  // Aynı gün aynı kartta aynı tutar (iki kez gelen işlem ya da elle girilmiş): sorulur
  K.setInbox(JSON.stringify([satir(-8, { amount: "₺85,50", merchant: "Starbucks", card: "World" })]), "[]");
  assert.equal((await e.call("list_inbox")).ok.emails[0].needsReview, "Looks like a purchase already added");
  // Kartı sorulan harcama nakit olarak eklenebilir (add_inbox_purchase)
  K.setInbox(JSON.stringify([satir(-4, { amount: "₺60,00", merchant: "Kahve", card: "Enpara", cardId: "nakit" })]), "[-4]");
  const a = (await e.call("add_inbox_purchase", { email_id: -4 })).ok;
  assert.deepEqual([a.purchase.description, a.purchase.total, a.purchase.card], ["Kahve", 60, "Nakit"]);
});

// Apple Pay tutarı: Cüzdan para birimiyle yazar; yazmıyorsa hesabınki
test("Apple Pay: tutarın yazılışı", () => {
  const { sandbox } = engine();
  const W = (amount, home) => { const r = sandbox.Eposta.wallet({ amount, merchant: " Blue  Bottle " }, home); return [r.amount, r.currency, r.refund, r.merchant]; };
  assert.deepEqual(W("$45.00", "USD"), [45, "USD", false, "Blue Bottle"]);
  assert.deepEqual(W("1 250,50 €", "EUR"), [1250.5, "EUR", false, "Blue Bottle"]);
  assert.deepEqual(W("¥1,250", "JPY"), [1250, "JPY", false, "Blue Bottle"]);
  assert.deepEqual(W("CA$12.00", "CAD"), [12, "CAD", false, "Blue Bottle"]);
  assert.deepEqual(W("$12.00", "CAD"), [12, "CAD", false, "Blue Bottle"]);
  assert.deepEqual(W("450", "TRY"), [450, "TRY", false, "Blue Bottle"]);
  assert.deepEqual(W("-$5.00", "USD"), [5, "USD", true, "Blue Bottle"]);
  assert.deepEqual(W("", "USD"), [null, null, false, "Blue Bottle"]);
});

// Etiketler: harcama formu add_purchase tags ile yazar, Etiketler görünümü list_tags, rapor tag_summary okur
// (EtiketlerEkrani.swift; Gorunumler.swift EtiketListesi / EtiketRaporu)
test("etiketler: formdan etiket, liste ve rapor; köprüde de aynı araçlar", async () => {
  const e = engine();
  await e.call("add_card", { name: "Bonus", limit: 50000, cutoff_day: 10, due_day: 20 });
  const a = await e.call("add_purchase", { description: "Uçak", amount: 12000, installments: 3, date: "2026-10-05", card: "Bonus", tags: ["#Maldivler"] });
  assert.deepEqual(a.ok.purchase.tags, ["Maldivler"]);
  await e.call("add_purchase", { description: "Otel", amount: 8000, date: "2026-10-20", card: "nakit", tags: ["maldivler", "Balayı"] });
  const l = await e.call("tag_summary");
  assert.deepEqual(l.ok.tags.map(t => [t.tag, t.purchases, t.total]), [["Maldivler", 2, 20000], ["Balayı", 1, 8000]]);
  const r = await e.call("tag_summary", { tag: "MALDİVLER" });
  assert.equal(r.ok.total, 20000);
  assert.equal(r.ok.list.length, 2);
  for (const k of ["paid", "left", "byCurrency", "byCategory", "byPerson", "byMonth", "list"]) assert.ok(k in r.ok, k);
  // Etiket kaydedilen veride de (eşitleme purchases.tags yazar)
  assert.deepEqual(JSON.parse(e.saved()).installments.map(p => p.tags), [["Maldivler"], ["Maldivler", "Balayı"]]);
});

// Rapor menüsü (EtiketRaporuEkrani) ve eski harcamaları etiketleme (EtiketTopluEkle): list_purchases from / to,
// tag_purchases, rename_tag (boş ad siler)
test("etiketler: tarih aralığı, yeniden adlandırma ve silme köprüde", async () => {
  const e = engine();
  await e.call("add_card", { name: "Bonus", limit: 50000, cutoff_day: 10, due_day: 20 });
  // Köprünün denemesinde rastgele kimlikler aynı çıkar: etiket kimlikle değil formdaki gibi verilir
  await e.call("add_purchase", { description: "Uçak", amount: 12000, date: "2026-10-20", card: "Bonus", tags: ["MALDİVLER"] });
  const l = await e.call("list_purchases", { status: "all", from: "2026-10-15", to: "2026-10-25" });
  assert.deepEqual(l.ok.purchases.map(p => [p.description, p.tags]), [["Uçak", ["MALDİVLER"]]]);
  const n = await e.call("rename_tag", { tag: "maldivler", new_name: "Maldivler 2026" });
  assert.equal(n.ok.tag, "Maldivler 2026");
  const r = await e.call("tag_summary", { tag: "maldivler 2026" });
  for (const k of ["paid", "left", "byCurrency", "byCategory", "byPerson", "byMonth", "list"]) assert.ok(k in r.ok, k);
  for (const k of ["person", "category", "card"]) assert.ok(k in r.ok.list[0], k);
  const d = await e.call("rename_tag", { tag: "Maldivler 2026", new_name: "" });
  assert.equal(d.ok.deleted, true);
  assert.ok(JSON.parse(e.saved()).installments.every(p => !p.tags));
  assert.deepEqual((await e.call("tag_summary")).ok.tags, []);
});

test("tekrarı bitirmek ve hareketler ay ay: iPhone'un çağırdığı gibi", async () => {
  const e = engine();
  await e.call("add_person", { name: "Ben" });
  const maas = await e.call("add_entry", { asset: "TRY", direction: "in", amount: 1000, description: "Maaş", date: "2026-08-15", repeat: 0, person: "Ben" });
  // Hareketler: her maaş kendi gününde (31 Ekim'e kadar 3 kez); Düzenli: süren tekrar
  const ay = await e.call("list_entries", { occurrences: true, limit: 30 });
  assert.deepEqual(ay.ok.entries.map(x => [x.date, x.occurrence, x.firstDate]),
    [["2026-10-15", 3, "2026-08-15"], ["2026-09-15", 2, "2026-08-15"], ["2026-08-15", 1, "2026-08-15"]]);
  const duz = await e.call("list_entries", { repeating: true });
  assert.equal(duz.ok.entries[0].repeat.nextDate, "2026-11-15");
  // TekrarBitirFormu: Mart 2027 sonunda; sonra bundan sonra yok; süresize dönüş
  const mart = await e.call("update_entry", { id: maas.ok.entry.id, repeat_until: "2027-03" });
  assert.equal(mart.ok.entry.repeat.lastDate, "2027-03-15");
  const dur = await e.call("update_entry", { id: maas.ok.entry.id, repeat_until: "2026-10-31" });
  assert.equal(dur.ok.entry.repeat.nextDate, null);
  assert.equal(dur.ok.entry.repeat.processed, 3);
  const sure = await e.call("update_entry", { id: maas.ok.entry.id, repeat: 0 });
  assert.equal(sure.ok.entry.repeat.lastDate, null);
});

// Siri kısayollarının araçlara gönderdikleri (Kisayollar.swift: HarcamaEkleKisayolu, GelirEkleKisayolu)
test("Siri: ayrıntılı harcama ve gelir", async () => {
  const e = engine();
  await e.call("add_card", { name: "Bonus", limit: 50000, cutoff_day: 10, due_day: 20 });
  await e.call("add_person", { name: "Ayşe" });
  const kisi = (await e.call("list_people")).ok.people.find(p => p.name === "Ayşe").id;
  const h = await e.call("add_purchase", { description: "Buzdolabı", amount: 36000, card: (await e.call("list_cards")).ok.cards[0].id,
    installments: 6, date: "2026-10-20", person: kisi, category: "elektronik" }, "2026-10-20");
  assert.deepEqual([h.ok.purchase.installments, h.ok.purchase.categoryName != null, h.ok.purchase.person, h.ok.purchase.date], [6, true, "Ayşe", "2026-10-20"]);
  const abonelik = await e.call("add_purchase", { description: "Netflix", amount: 230, card: "nakit", installments: 1, date: "2026-10-20", repeat: 0 }, "2026-10-20");
  assert.equal(abonelik.ok.purchase.repeat.label != null, true);
  const g = await e.call("add_entry", { asset: "TRY", direction: "in", amount: 50000, description: "Maaş", date: "2026-10-15", person: kisi, repeat: 0 }, "2026-10-20");
  assert.deepEqual([g.ok.entry.direction, g.ok.entry.person, g.ok.entry.repeat.label != null, g.ok.entry.repeat.nextDate], ["in", "Ayşe", true, "2026-11-15"]);
  const d = await e.call("add_entry", { asset: "USD", direction: "in", amount: 500, description: "Freelance", date: "2026-10-20" }, "2026-10-20");
  assert.deepEqual([d.ok.entry.asset, d.ok.entry.repeat], ["USD", undefined]);
});

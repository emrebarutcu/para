// Ülkeye göre özellikler (para.js features): taksit, şimdi al sonra öde sağlayıcıları, kartın faizi, fon / hisse,
// banka e-postaları; asistan araçları hesabın ülkesine göre doğrular ve listeler.
import { test } from "node:test";
import assert from "node:assert/strict";
import P from "../../para.js";
import T from "../../taksit.js";
import K from "../../kategori.js";
import { TOOLS, toolsFor, instructionsFor, featuresOf } from "../tools.js";

function ctxFor(country, today = "2026-11-01") {
  const home = P.homeOfCountry(country);
  let state = T.hydrate({ home });
  return {
    today, home, country,
    load: async () => T.hydrate(JSON.parse(JSON.stringify(state))),
    mutate: async fn => { const s = T.hydrate(JSON.parse(JSON.stringify(state))); const out = await fn(s); state = s; return out; },
    rates: async () => ({ rates: { TRY: 1, USD: 50, EUR: 55, GBP: 66, JPY: 0.33, AED: 13.6, GAU: 6000 }, updatedAt: "2026-11-01T10:00:00Z", source: "test" }),
    prices: async () => ({ prices: {}, missing: [], failed: [] }),
    raw: () => state,
    set: s => { state = T.hydrate(s); },
  };
}
const run = async (ctx, name, args = {}) => {
  try { return await TOOLS.find(t => t.name === name).run(args, ctx); } catch (e) { return { error: e.message }; }
};

test("tablo: taksit, Pay in 4 sağlayıcıları ve kartın faizi ülkeye göre", () => {
  const f = P.features;
  // Taksit: öne çıkan ülkeler; diğerlerinde ikinci planda (hiçbir yerde gizlenmez)
  for (const c of ["TR", "JP", "KR", "AE", "SA", "QA", "KW", "IL", "BR", "MX"]) assert.equal(f(c).installments, "primary", c);
  for (const c of ["US", "GB", "DE", "FR", "CA", "AU", "CH", "PL", "XX", "", null]) assert.equal(f(c).installments, "secondary", String(c));
  // Pay in 4: ülkenin sağlayıcıları, sonda hep "other"
  assert.deepEqual(f("US").bnpl, ["klarna", "afterpay", "affirm", "paypal", "zip", "sezzle", "other"]);
  assert.deepEqual(f("CA").bnpl, ["klarna", "afterpay", "affirm", "paypal", "other"]);
  assert.deepEqual(f("GB").bnpl, ["klarna", "clearpay", "paypal", "other"]);
  assert.deepEqual(f("AU").bnpl, ["afterpay", "zip", "klarna", "paypal", "other"]);
  assert.deepEqual(f("NZ").bnpl, ["afterpay", "zip", "klarna", "other"]);
  for (const c of ["DE", "AT", "BE", "SE", "NO", "DK", "FI", "ES"]) assert.deepEqual(f(c).bnpl, ["klarna", "paypal", "other"], c);
  assert.deepEqual(f("NL").bnpl, ["klarna", "riverty", "in3", "billink", "paypal", "other"]);
  assert.deepEqual(f("FR").bnpl, ["klarna", "paypal", "alma", "other"]);
  assert.deepEqual(f("IT").bnpl, ["klarna", "paypal", "scalapay", "other"]);
  for (const c of ["AE", "SA", "QA", "KW"]) assert.deepEqual(f(c).bnpl, ["tabby", "tamara", "other"], c);
  for (const c of ["TR", "JP", "CH", "PL", "XX"]) assert.deepEqual(f(c).bnpl, [], c);
  // Bütün sağlayıcılar taksit.js'te ve adları var
  for (const c of Object.keys(P.FEATURES)) for (const id of f(c).bnpl) {
    assert.ok(T.BNPL.includes(id), id);
    assert.ok(T.BNPL_NAMES[id], id);
  }
  // Kartın faizi (döner kredi)
  for (const c of ["US", "CA", "GB", "AU", "NZ", "JP"]) assert.equal(f(c).apr, true, c);
  for (const c of ["TR", "DE", "FR", "AE", "XX"]) assert.equal(f(c).apr, false, c);
  // Türkiye'ye özel olanlar
  for (const k of ["markets", "bankEmails", "excelImport"]) {
    assert.equal(f("TR")[k], true, k);
    for (const c of ["US", "DE", "JP", "XX"]) assert.equal(f(c)[k], false, `${c} ${k}`);
  }
  // Küçük harf; dönen nesneyi değiştirmek tabloyu bozmaz
  assert.deepEqual(f("de"), f("DE"));
  f("US").bnpl.push("acme");
  assert.equal(f("US").bnpl.includes("acme"), false);
  // Tablodaki ülkelerin hepsi bilinen alanlarla
  for (const [c, v] of Object.entries(P.FEATURES)) for (const k of Object.keys(v)) assert.ok(k in P.DEFAULT_FEATURES, `${c}.${k}`);
});

test("eski, para birimine göre sorular: tek ülkenin para birimi o ülke; euro varsayılan", () => {
  assert.equal(P.countryOfHome("TRY"), "TR");
  assert.equal(P.countryOfHome("USD"), "US");
  assert.equal(P.countryOfHome("GBP"), "GB");
  assert.equal(P.countryOfHome("EUR"), null);
  assert.equal(P.marketsFor("TRY"), true);
  assert.equal(P.marketsFor("USD"), false);
  assert.equal(P.aprFor("USD"), true);
  assert.equal(P.aprFor("JPY"), true);
  assert.equal(P.aprFor("EUR"), false);
  assert.equal(P.bnplFor("USD"), true);
  assert.equal(P.bnplFor("TRY"), false);
  // Asistan: ülke verilmezse para biriminden
  assert.deepEqual(featuresOf({ home: "USD" }), P.features("US"));
  assert.deepEqual(featuresOf({}), P.features("TR"));
  assert.deepEqual(featuresOf({ home: "EUR", country: "FR" }), P.features("FR"));
});

test("Pay in 4: yalnızca ülkenin sağlayıcıları; kayıttaki başka sağlayıcı korunur", async () => {
  const de = ctxFor("DE");
  const ok = await run(de, "add_purchase", { description: "Schuhe", amount: 120, card: "nakit", bnpl: "klarna", date: "2026-11-01" });
  assert.equal(ok.purchase.bnpl.provider, "klarna");
  assert.match((await run(de, "add_purchase", { description: "x", amount: 40, card: "nakit", bnpl: "afterpay" })).error, /bnpl must be one of klarna, paypal, other \(the providers offered in Germany\)/);
  const gb = ctxFor("GB");
  assert.equal((await run(gb, "add_purchase", { description: "Coat", amount: 80, card: "nakit", bnpl: "clearpay" })).purchase.bnpl.name, "Clearpay");
  const ae = ctxFor("AE");
  assert.equal((await run(ae, "add_purchase", { description: "Phone", amount: 4000, card: "nakit", bnpl: "tabby" })).purchase.bnpl.name, "Tabby");
  const jp = ctxFor("JP");
  assert.match((await run(jp, "add_purchase", { description: "x", amount: 4000, card: "nakit", bnpl: "klarna" })).error, /not available for accounts in Japan/);
  // Ülkesi değişmiş hesap: ABD'de girilmiş Afterpay harcaması Almanya'da görünür ve düzenlenir
  de.set({ home: "EUR", installments: [{ id: "a1", personId: de.raw().people[0].id, desc: "Sneakers", total: 100, count: 4, date: "2026-10-20", cardId: null, bnpl: "afterpay" }] });
  const list = await run(de, "list_purchases");
  assert.equal(list.purchases[0].bnpl.name, "Afterpay");
  const up = await run(de, "update_purchase", { id: "a1", description: "Trainers" });
  assert.equal(up.purchase.bnpl.provider, "afterpay");
  assert.equal((await run(de, "update_purchase", { id: "a1", bnpl: "afterpay", amount: 120 })).purchase.bnpl.provider, "afterpay");
  // Kaldırılabilir, ama başka bir yabancı sağlayıcıya geçilemez
  assert.match((await run(de, "update_purchase", { id: "a1", bnpl: "zip" })).error, /bnpl must be one of/);
  assert.equal((await run(de, "update_purchase", { id: "a1", bnpl: null, installments: 1 })).purchase.bnpl, undefined);
});

test("Hollanda: in3, Riverty ve Billink 3 ödeme, 30 günde bir; Klarna Pay in 4 kalır", async () => {
  assert.deepEqual(T.bnplPlan("in3"), { count: 3, days: 30 });
  assert.deepEqual(T.bnplPlan("klarna"), { count: 4, days: 14 });
  assert.deepEqual(T.bnplPlan("other"), { count: 4, days: 14 });
  const p = { total: 100, count: 3, date: "2026-11-01", bnpl: "in3" };
  assert.deepEqual(T.payments(p, null).map(x => [x.key, x.amount]), [["2026-11-01", 33.34], ["2026-12-01", 33.33], ["2026-12-31", 33.33]]);
  const nl = ctxFor("NL");
  const a = await run(nl, "add_purchase", { description: "Wasmachine", amount: 600, card: "nakit", bnpl: "in3", date: "2026-11-01" });
  assert.deepEqual([a.purchase.installments, a.purchase.bnpl.everyDays, a.purchase.bnpl.name], [3, 30, "in3"]);
  assert.match(a.preview.note, /in3 Pay in 3: 200 on 2026-11-01, then 200 every 30 days/);
  const k = await run(nl, "add_purchase", { description: "Jas", amount: 120, card: "nakit", bnpl: "klarna", date: "2026-11-01" });
  assert.deepEqual([k.purchase.installments, k.purchase.bnpl.everyDays], [4, 14]);
  // Sağlayıcı değişince ödeme sayısı yeni sağlayıcının planından; aynı kalınca kayıttaki
  const r = await run(nl, "update_purchase", { id: k.purchase.id, bnpl: "riverty" });
  assert.deepEqual([r.purchase.installments, r.purchase.bnpl.everyDays], [3, 30]);
  assert.equal((await run(nl, "update_purchase", { id: k.purchase.id, bnpl: "riverty", amount: 90 })).purchase.installments, 3);
  assert.match((await run(ctxFor("DE"), "add_purchase", { description: "x", amount: 40, card: "nakit", bnpl: "in3" })).error, /bnpl must be one of/);
  // Elle verilmiş ödeme sayısı sağlayıcı değişince kalır
  const six = await run(nl, "add_purchase", { description: "Bank", amount: 600, card: "nakit", bnpl: "klarna", installments: 6, date: "2026-11-01" });
  assert.equal((await run(nl, "update_purchase", { id: six.purchase.id, bnpl: "in3" })).purchase.installments, 6);
  // Sağlayıcıların planı yalnızca Hollanda hesabının bilgisinde
  assert.match(instructionsFor({ home: "EUR", country: "NL" }), /in3 \(3 payments, every 30 days\)/);
  assert.doesNotMatch(instructionsFor({ home: "EUR", country: "DE" }), /in3|Riverty|30 days/);
  const desc = ctx => toolsFor(ctx).find(t => t.name === "add_purchase").inputSchema.properties.bnpl.description;
  assert.match(desc({ home: "EUR", country: "NL" }), /Riverty \(3 payments, every 30 days\)/);
  assert.doesNotMatch(desc({ home: "USD", country: "US" }), /in3|Riverty/);
});

test("Hollanda'nın hazır düzenli gelir / giderleri: ilk tarih ve tekrar", () => {
  const ps = P.features("NL").presets;
  assert.deepEqual(ps.map(x => x.id), ["vakantiegeld", "dertiende", "toeslagen", "huur", "zorgverzekering", "energie",
    "gemeentebelastingen", "motorrijtuigenbelasting"]);
  for (const c of ["TR", "US", "AT", "XX"]) assert.deepEqual(P.features(c).presets, [], c);
  const by = id => ps.find(x => x.id === id);
  // Yıllık (12 ayda bir): o ay geçtiyse gelecek yıl
  assert.equal(P.presetDate(by("vakantiegeld"), "2026-12-04"), "2027-05-25");
  assert.equal(P.presetDate(by("vakantiegeld"), "2026-05-25"), "2026-05-25");
  assert.equal(P.presetDate(by("vakantiegeld"), "2026-05-26"), "2027-05-25");
  assert.deepEqual(P.presetRepeat(by("vakantiegeld")), { repeat: 0, every: 12 });
  // Ayın günü: geçtiyse gelecek ay; ay kısaysa son gün
  assert.equal(P.presetDate(by("toeslagen"), "2026-12-21"), "2027-01-20");
  assert.equal(P.presetDate(by("huur"), "2026-12-01"), "2026-12-01");
  assert.equal(P.presetDate(by("gemeentebelastingen"), "2027-03-01"), "2028-02-28");
  assert.deepEqual(P.presetRepeat(by("gemeentebelastingen")), { repeat: 10 });
  assert.deepEqual(P.presetRepeat(by("motorrijtuigenbelasting")), { repeat: 0, every: 3 });
  assert.equal(P.presetDate(by("motorrijtuigenbelasting"), "2026-12-04"), "2026-12-04");
  // Dönen liste kopyadır
  ps[0].desc = "x";
  assert.notEqual(P.features("NL").presets[0].desc, "x");
});

test("Almanya'nın hazır kalemleri: üç ayda bir Rundfunkbeitrag döngüsü, kategori", () => {
  const ps = P.features("DE").presets;
  assert.deepEqual(ps.map(x => x.id), ["urlaubsgeld", "weihnachtsgeld", "kindergeld", "miete", "strom", "rundfunkbeitrag",
    "deutschlandticket", "handy", "kfz_versicherung", "kfz_steuer"]);
  const by = id => ps.find(x => x.id === id);
  // Şubat, Mayıs, Ağustos, Kasım ortası: sıradaki
  const r = by("rundfunkbeitrag");
  assert.equal(P.presetDate(r, "2026-12-06"), "2027-02-15");
  assert.equal(P.presetDate(r, "2026-06-01"), "2026-08-15");
  assert.equal(P.presetDate(r, "2026-05-15"), "2026-05-15");
  assert.equal(P.presetDate(r, "2026-05-16"), "2026-08-15");
  assert.deepEqual(P.presetRepeat(r), { repeat: 0, every: 3 });
  assert.equal(P.presetDate(by("weihnachtsgeld"), "2026-12-06"), "2027-11-28");
  assert.equal(P.presetDate(by("kindergeld"), "2026-12-06"), "2026-12-06");
  assert.equal(by("miete").category, "ev");
  for (const x of ps) assert.ok(x.side === "in" || K.CATEGORIES.some(c => c.id === x.category), x.id);
});

test("Ayını kur: maaş, ülkenin kalemleri ya da temel giderler; aylık karşılık", () => {
  assert.deepEqual(P.planItems("DE").slice(0, 3).map(x => x.id), ["maas", "miete", "strom"]);
  assert.equal(P.planItems("DE").at(-1).id, "kindergeld");
  assert.deepEqual(P.planItems("TR").map(x => x.id), ["maas", "kira", "faturalar", "telefon", "ulasim", "abonelikler", "sigorta"]);
  assert.deepEqual(P.planItems("NL").map(x => x.id).slice(0, 2), ["maas", "huur"]);
  assert.equal(P.perMonth({ every: 3 }, 55.08).toFixed(2), "18.36");
  assert.equal(P.perMonth({}, 900), 900);
  // Kopyadır
  P.planItems("TR")[0].desc = "x";
  assert.equal(P.planItems("TR")[0].desc, "Maaş");
});

test("Ayını kur'un kayıtları (iPhone karşılaması): maaş add_entry, giderler nakit ve tekrarlayan add_purchase", async () => {
  const ctx = ctxFor("DE", "2026-12-06");
  const items = P.planItems("DE"), by = id => items.find(x => x.id === id);
  const at = x => ({ date: P.presetDate(x, ctx.today), ...P.presetRepeat(x) });
  const maas = at(by("maas"));
  const e = await run(ctx, "add_entry", { asset: "EUR", direction: "in", amount: 3200, description: "Maaş", date: maas.date,
    person: "ben", repeat: maas.repeat });
  assert.equal(e.error, undefined, e.error);
  for (const [id, amount] of [["miete", 1150], ["rundfunkbeitrag", 55.08]]) {
    const x = by(id), d = at(x);
    const args = { description: x.desc, amount, installments: 1, date: d.date, card: "nakit", person: "ben", repeat: d.repeat, category: x.category };
    if (d.every) args.repeat_every = d.every;
    const r = await run(ctx, "add_purchase", args);
    assert.equal(r.error, undefined, r.error);
  }
  const list = (await run(ctx, "list_purchases", { status: "all" })).purchases;
  const rf = list.find(p => p.category === "fatura");
  assert.deepEqual([rf.date, rf.repeat.every, rf.repeat.unit, rf.cardId], ["2027-02-15", 3, "month", null]);
  assert.equal(list.find(p => p.category === "ev").date, "2027-01-01");
  assert.equal(ctx.raw().entries.length, 1);
});

test("kartın faizi (APR): yalnızca döner kredi olan ülkelerde; kayıtlı olan korunur", async () => {
  for (const c of ["GB", "CA", "AU", "NZ", "JP"]) {
    const ctx = ctxFor(c);
    assert.equal((await run(ctx, "add_card", { name: "Visa", cutoff_day: 3, due_day: 28, apr: 20 })).card.apr, 20, c);
  }
  const de = ctxFor("DE");
  assert.match((await run(de, "add_card", { name: "Visa", cutoff_day: 3, due_day: 28, apr: 20 })).error, /not available for accounts in Germany/);
  de.set({ home: "EUR", cards: [{ id: "c1", name: "Chase", cutoffDay: 3, dueDay: 28, limit: 0, apr: 24 }] });
  assert.equal((await run(de, "update_card", { card: "Chase", name: "Chase Visa" })).card.name, "Chase Visa");
  assert.equal((await run(de, "update_card", { card: "c1", apr: null })).saved, true);
});

test("araç listesi ve bilgi hesabın ülkesine göre", () => {
  const names = ctx => toolsFor(ctx).map(t => t.name);
  const tool = (ctx, name) => toolsFor(ctx).find(t => t.name === name);
  // Türkiye: banka e-postaları ve fon araması var; Pay in 4 ve APR alanı yok
  const tr = { country: "TR", home: "TRY" };
  assert.ok(names(tr).includes("check_inbox"));
  assert.ok(names(tr).includes("search_market"));
  assert.equal(tool(tr, "add_purchase").inputSchema.properties.bnpl, undefined);
  assert.equal(tool(tr, "add_card").inputSchema.properties.apr, undefined);
  assert.ok(tool(tr, "add_purchase").inputSchema.properties.installments);   // taksit her yerde
  // ABD: sağlayıcılar ve APR; banka e-postaları ve fon yok
  const us = { country: "US", home: "USD" };
  for (const n of ["check_inbox", "list_inbox", "try_bank_email", "get_inbox_address", "search_market"]) assert.equal(names(us).includes(n), false, n);
  const bnpl = tool(us, "add_purchase").inputSchema.properties.bnpl;
  assert.deepEqual(bnpl.enum, ["klarna", "afterpay", "affirm", "paypal", "zip", "sezzle", "other", null]);
  assert.match(bnpl.description, /offered in United States: Klarna, Afterpay, Affirm, PayPal, Zip, Sezzle, other/);
  assert.deepEqual(tool(us, "update_purchase").inputSchema.properties.bnpl.enum, bnpl.enum);
  assert.ok(tool(us, "update_card").inputSchema.properties.apr);
  // Almanya: Klarna, PayPal; APR yok
  const de = { country: "DE", home: "EUR" };
  assert.deepEqual(tool(de, "simulate_purchase").inputSchema.properties.bnpl.enum, ["klarna", "paypal", "other", null]);
  assert.equal(tool(de, "add_card").inputSchema.properties.apr, undefined);
  // Asıl araç tanımları değişmez
  assert.deepEqual(TOOLS.find(t => t.name === "add_purchase").inputSchema.properties.bnpl.enum, [...T.BNPL, null]);
  assert.match(instructionsFor(us), /This account is in United States: .*buy now, pay later with Klarna, Afterpay/);
  assert.match(instructionsFor(tr), /This account is in Türkiye: card installments are common.*no buy now, pay later.*TEFAS funds.*bank e-mails/);
  assert.match(instructionsFor({ country: "JP", home: "JPY" }), /Japan: card installments are common.*card APR/);
});

// ---------- CashFollow MCP araçları ----------
// Ön yüzdeki çekirdek işlemler (özet, akış, harcama / kart / kişi, varlıklar, borçlar, banka e-postaları, yedek)
// LLM'lere araç olarak açılır. Hesaplar uygulamayla aynı modüllerden (taksit.js, borc.js, eposta.js…) gelir; doğrulama
// kuralları app.js'teki formlarla aynıdır. Araçlar kullanıcının verisine yalnızca ctx üzerinden erişir (bkz. server.js):
//   ctx.today            "YYYY-MM-DD" (Türkiye saati); ekstre, kredi taksiti ve ödemelerin varlığa etkisi buna göre
//   ctx.home, ctx.country  hesabın ana para birimi ve ülkesi; ülkeye göre özellikler (para.js features: şimdi al sonra
//                        öde, kartın faizi, fon / hisse, banka e-postaları). Ülke yoksa para biriminden (eski çağrılar).
//   ctx.load()           → hydrate edilmiş veri
//   ctx.mutate(fn)       → fn(veri) çalışır, değişen kişi / kart / harcama / hareket / borç kayıtları kaydedilir
//   ctx.inbox            → pending(), claim(ids), release(ids), address(renew), latest() (gelen son e-posta)
//   ctx.rates()          → { rates: { TRY, USD, EUR, GAU }, updatedAt, source } (kur.js)
//   ctx.prices(codes)    → { prices: { "BIST:THYAO": { price, … } }, missing, failed } fon ve hisse fiyatları (piyasa.js)
//   ctx.searchFunds(q)   → [{ code: "FON:AFT", name, kind, price, date }] TEFAS fon araması (piyasa.js)
import T from "../taksit.js";
import E from "../eposta.js";
import V from "../varlik.js";
import R from "../tekrar.js";
import K from "../kategori.js";
import I from "../icgoru.js";
import B from "../borc.js";
import P from "../para.js";
import Tb from "../tablo.js";

// Hesabın ana para birimi (para.js; state.home, ctx.load verir): kartlar, nakit harcamalar ve toplamlar onunla
const homeOf = state => P.homeOf(state);
// Hesabın ülkesi (ctx.country; sunucuda user_metadata.country, iPhone'da Ayarlar) ve özellikleri. Ülkesi verilmeyen
// eski çağrı: ana para biriminin ülkesi (TRY → Türkiye; yoksa Türkiye).
function countryOf(ctx) {
  return P.country(ctx?.country)?.code ?? (P.isCurrency(ctx?.home) ? P.countryOfHome(ctx.home) : P.DEFAULT_COUNTRY);
}
export const featuresOf = ctx => P.features(countryOf(ctx));
// Hata metinlerinde ülkenin adı (İngilizce)
function countryLabel(ctx) {
  const c = countryOf(ctx);
  if (!c) return "this country";
  try { return new Intl.DisplayNames(["en"], { type: "region" }).of(c) ?? c; } catch { return c; }
}

export const TIME_ZONE = "Europe/Istanbul";   // saat dilimi verilmezse (eski çağrılar); sunucu kullanıcınınkini verir
const MAX_MONTHS = 60;       // akıştaki en fazla ay (app.js ile aynı)
const MAX_COUNT = 60;        // en fazla taksit (formdaki sınır)
const MAX_DEBT_COUNT = 600;  // borç / kredide en fazla taksit (tablodaki sınır)
const UPCOMING = 5;          // özetteki yaklaşan ödeme sayısı
const BODY_LIMIT = 4000;     // list_inbox'ta döndürülen e-posta metninin uzunluğu

// Kullanıcıya (LLM'e) isError ile dönen hata; diğer hatalar sunucu hatasıdır
export class ToolError extends Error {}
function fail(message) { throw new ToolError(message); }

const round = n => Math.round((n || 0) * 100) / 100;
const EPS = 0.005;   // kuruştan küçük fark yok sayılır (borc.js ile aynı)

export function todayKey(now = new Date(), timeZone = TIME_ZONE) {
  const parts = new Intl.DateTimeFormat("en-US", { timeZone, year: "numeric", month: "2-digit", day: "2-digit" }).formatToParts(now);
  const get = type => parts.find(p => p.type === type).value;
  return `${get("year")}-${get("month")}-${get("day")}`;
}

function uid() {
  const bytes = crypto.getRandomValues(new Uint8Array(8));
  return Array.from(bytes, b => (b % 36).toString(36)).join("");
}

// ---------- Argümanlar ----------
function text(v, name) {
  if (typeof v !== "string") fail(`${name} must be a string`);
  return v.trim();
}

function validDate(s) {
  const d = T.parseDate(s);
  return !!d && /^\d{4}-\d{2}-\d{2}$/.test(s) && d.day >= 1 && d.day <= T.daysInMonth(d.idx) && Number(s.slice(5, 7)) <= 12;
}

function monthArg(v, name, today) {
  if (v == null || v === "") return T.parseDate(today).idx;
  if (typeof v !== "string" || !/^\d{4}-(0[1-9]|1[0-2])$/.test(v)) fail(`${name} must be a month like "2026-10"`);
  return T.monthIndex(v);
}

function intArg(v, name, min, max, fallback) {
  if (v == null) return fallback;
  if (typeof v === "boolean" || (typeof v === "string" && !v.trim())) fail(`${name} must be an integer between ${min} and ${max}`);
  const n = Number(v);
  if (!Number.isInteger(n) || n < min || n > max) fail(`${name} must be an integer between ${min} and ${max}`);
  return n;
}

// ---------- Kişi / kart bulma ----------
function personById(state, id) { return state.people.find(p => p.id === id); }
function cardById(state, id) { return state.cards.find(c => c.id === id); }
function cardName(state, id) { return cardById(state, id)?.name ?? "Nakit"; }
function personName(state, id) { return personById(state, id)?.name ?? "?"; }
const list = items => items.map(x => `"${x.name}" (${x.id})`).join(", ");

// Kimlik ya da ad (büyük/küçük harf ve Türkçe harf duyarsız)
function findPerson(state, ref) {
  const s = String(ref ?? "").trim();
  return personById(state, s)
    ?? state.people.find(p => T.normalize(p.name) === T.normalize(s))
    ?? fail(`Unknown person "${s}". People: ${list(state.people)}`);
}

// Kimlik, ad ya da son 4 hane; "nakit" / "cash" → null (kartsız)
function findCard(state, ref) {
  if (ref === null) return null;
  const s = String(ref ?? "").trim();
  if (["nakit", "cash", "none", ""].includes(T.normalize(s))) return null;
  return cardById(state, s)
    ?? state.cards.find(c => T.normalize(c.name) === T.normalize(s))
    ?? (/^\d{4}$/.test(s) ? state.cards.find(c => c.last4 === s) : null)
    ?? fail(`Unknown card "${s}". Cards: ${state.cards.length ? list(state.cards) : "none"} — use "nakit" for cash / debit card.`);
}

function findPurchase(state, id) {
  return state.installments.find(p => p.id === String(id ?? "")) ?? fail(`No purchase with id "${id}". Use list_purchases to find ids.`);
}

function findEntry(state, id) {
  return state.entries.find(e => e.id === String(id ?? "")) ?? fail(`No entry with id "${id}". Use list_entries to find ids.`);
}

// "USD", "dolar", "gram altın"… → varlık kodu
const ASSET_NAMES = { tl: "TRY", try: "TRY", lira: "TRY", usd: "USD", dolar: "USD", dollar: "USD", eur: "EUR", euro: "EUR",
  gau: "GAU", altın: "GAU", altin: "GAU", gold: "GAU", "gram altın": "GAU", "gram altin": "GAU", "gram gold": "GAU" };
// Para birimi (ISO 4217 kodu: TRY, USD, EUR, GBP…; para.js) ya da gram altın
function assetArg(v, name = "asset") {
  const code = ASSET_NAMES[T.normalize(v)] ?? (P.isCurrency(String(v ?? "").trim().toUpperCase()) ? String(v).trim().toUpperCase() : null);
  return code ?? fail(`${name} must be a currency code (${P.CURRENCIES.map(c => c.code).join(", ")}) or GAU (gram gold).`);
}

// Varlık hareketinde ayrıca fon ve hisse: "FON:AFT", "bist:thyao" → "BIST:THYAO"
function entryAssetArg(v, name = "asset") {
  const m = /^\s*(fon|bist)\s*:\s*(\S+)\s*$/i.exec(String(v ?? ""));
  if (!m) return assetArg(v, name);
  return V.marketCode(m[1], m[2]) ?? fail(`${String(v).trim()} is not a valid code: a TEFAS fund is FON: and its 3-character code (FON:AFT), a BIST stock BIST: and its ticker (BIST:THYAO).`);
}

// Kategori kimliği ya da adı ("market", "Yeme-içme", "yeme içme"…); null kategoriyi kaldırır
// Etiketler (tablo.js tags): liste ya da virgülle ayrılmış metin; null / [] / "" hepsini kaldırır. Hesapta aynı etiket
// başka yazılışla varsa (büyük / küçük harf) o yazılış kullanılır: "maldivler" → "Maldivler".
function tagsArg(state, v) {
  if (v === null || v === "") return null;
  if (typeof v !== "string" && !(Array.isArray(v) && v.every(x => typeof x === "string"))) fail("tags must be a list of strings (or null to remove them).");
  return canonicalTags(state, Tb.tags(v));
}
function canonicalTags(state, list) {
  if (!list) return null;
  const known = new Map();
  for (const p of state.installments) for (const t of Tb.tags(p.tags) || []) if (!known.has(Tb.tagKey(t))) known.set(Tb.tagKey(t), t);
  return Tb.tags(list.map(t => known.get(Tb.tagKey(t)) ?? t));
}

function categoryArg(v) {
  if (v === null || v === "") return null;
  const s = K.keyOf(v);
  const c = K.CATEGORIES.find(x => x.id === s || K.keyOf(x.name) === s);
  return c ? c.id : fail(`category must be one of ${K.CATEGORIES.map(x => `"${x.id}" (${x.name})`).join(", ")}, or null.`);
}

// Tekrar: repeat (1 tek seferlik, N kez, 0 süresiz), repeat_every (her N…), repeat_unit (day / week / month); verilmeyen
// base'den gelir. repeat_until: son tekrar bu günde ya da önce ("YYYY-MM": o ayın sonunda); date kaydın ilk tarihi.
// → kayda yazılacak alanlar (tekrar.js fields)
function repeatArgs(args, base, date) {
  const until = args.repeat_until ?? undefined;
  // repeat_until bitişi baştan koyar: kayıttaki N kez yerine süresizden kesilir (uzatmak da olur)
  const n = args.repeat !== undefined ? intArg(args.repeat, "repeat", 0, R.MAX_REPEAT)
    : until !== undefined && R.count(base) != null ? 0 : R.count(base) ?? 1;
  if (n === 1) {
    if (args.repeat_every !== undefined || args.repeat_unit !== undefined) fail("repeat_every / repeat_unit need repeat (0 = no end, N = N times).");
    if (until !== undefined) fail("repeat_until is for a repeating one: it doesn't repeat (pass repeat 0 to make it repeat until then).");
    return {};
  }
  const every = args.repeat_every !== undefined ? intArg(args.repeat_every, "repeat_every", 1, R.MAX_EVERY) : R.every(base);
  const unit = args.repeat_unit === undefined ? R.unit(base)
    : R.UNITS.includes(args.repeat_unit) ? args.repeat_unit : fail('repeat_unit must be "day", "week" or "month".');
  // Atlananlar düzenlemede kalır (yeni tarih ya da sıklıkta tekrarın günü olmayanlar düşer)
  const rep = R.fields({ date, repeat: n, every, unit, skip: R.skips(base) });
  if (until === undefined) return rep;
  const end = R.endOf(until) ?? fail('repeat_until must be a date like "2027-03-31" or a month like "2027-03".');
  if (!date) fail("A repeating one needs a date.");
  const cut = R.endBy({ date, ...rep }, end);
  if (!cut.n) fail(`Nothing is left on or before ${end}: the first time is ${date}. Delete it instead.`);
  if (!cut.fields) fail(`That is more than ${R.MAX_REPEAT} times; pick an earlier end.`);
  return cut.fields;
}

// Tekrarın görünümü (cevaplarda)
function repeatView(x, today) {
  const r = R.rule(x);
  return r && {
    every: r.every, unit: r.unit, label: R.label(x), times: r.n || null,
    lastDate: R.lastDate(x), processed: R.countUntil(x, today), nextDate: R.nextDate(x, today),
    ...(R.skips(x).length && { skipped: R.skips(x).filter(d => R.isSkipped(x, d)) }),
  };
}

// Atlananları atılmış kayıt
function withoutSkip(x) {
  const { skip, ...rest } = x;
  return rest;
}

// Kaydın tekrar alanları atılmış hali (bölmede yeni alanlar eklenir)
function withoutRepeat(x) {
  const { repeat, every, unit, skip, ...rest } = x;
  return rest;
}

// "Bu tarihten itibaren" (from_date): kayıt from'dan önceki tekrarlarla kalır, değişiklikler from'da ya da sonraki ilk
// tekrardan başlayan yeni kayda yazılır (tekrar.js split). → { old, base } (old null: from'dan önce tekrar yok, kaydın
// tamamı değişir; base yeni kaydın tabanı)
function splitArgs(cur, args) {
  if (!validDate(args.from_date)) fail('from_date must be a date like "2026-12-01".');
  if (!R.rule(cur) || !T.parseDate(cur.date)) fail("from_date is for a repeating one: this doesn't repeat.");
  if (args.date !== undefined) fail("from_date decides where the changed part starts: leave out date.");
  const sp = R.split(cur, args.from_date);
  if (sp.fazla) fail(`It happened more than ${R.MAX_REPEAT} times before ${args.from_date}; one entry can't keep that many. Change all of its times instead (leave out from_date).`);
  if (!sp.after) fail(`It doesn't repeat on or after ${args.from_date}; nothing to change from then.`);
  const base = { ...withoutRepeat(cur), ...sp.after };
  return { old: sp.before && { ...withoutRepeat(cur), ...sp.before }, base };
}

// Kart belirtilmezse: tek kart varsa o, hiç yoksa nakit; birden çok kartta LLM sormalı
function defaultCardFor(state) {
  if (state.cards.length <= 1) return state.cards[0] ?? null;
  fail(`The user has several cards; pass card (one of ${list(state.cards)}, or "nakit").`);
}

// ---------- Görünümler ----------
// Harcamanın türü (list_purchases kind): tekrarlayan, şimdi al sonra öde, taksitli ya da tek çekim
const PURCHASE_KINDS = ["installment", "single", "repeat", "bnpl", "bonus"];
function purchaseKind(p, state) {
  if (T.repeats(p)) return "repeat";
  if (T.bnpl(p)) return "bnpl";
  if (T.bonus(p) && (!state || cardById(state, p.cardId))) return "bonus";
  return T.planLength(p) > 1 ? "installment" : "single";
}

// list_purchases sort: artan yönde karşılaştırma (order "desc" tersine çevirir). Sıradaki ödemesi olmayan (biten)
// harcama, artan sırada sona kalır; tarihsiz (Excel'den gelen) harcamanın alışveriş tarihi en eski sayılır.
const PURCHASE_SORTS = {
  next_payment: (a, b) => (a.nextPayment?.date ?? "9").localeCompare(b.nextPayment?.date ?? "9"),
  added: (a, b, added) => (added.get(a.id) ?? 0) - (added.get(b.id) ?? 0),
  date: (a, b) => (a.date ?? "").localeCompare(b.date ?? ""),
  amount: (a, b) => a.total - b.total,
};

function knownPurchases(state) {
  const known = new Set(state.people.map(p => p.id));
  return state.installments.filter(p => known.has(p.personId));
}

function paymentsOf(state, p, until) { return T.payments(p, cardById(state, p.cardId), until); }

// Son ödemenin ayı; süresiz tekrarlayan TL harcaması varsa en az bir yıl ileri (app.js ile aynı)
// Kart ve nakit ödemeleri aylara göre (borc.js cashflow; uygulamadaki gibi): hesaba katılmayan kartın (ör. eşinin kartı)
// ekstreleri toplamlara girmez (olay ignored), döner kredide devreden bakiye ve faiz ekstrelere eklenir.
function cashflow(state, from, to, today, people = state.people) {
  return B.cashflow(state, from, to, today, people);
}

function lastPaymentIndex(state, today) {
  let last = -Infinity;
  for (const p of knownPurchases(state)) {
    if (T.assetOf(p, homeOf(state)) !== homeOf(state)) continue;
    const card = cardById(state, p.cardId);
    if (card && !B.tracked(card)) continue;   // hesaba katılmayan kart ödeme penceresini uzatmaz
    const pays = paymentsOf(state, p, today);
    if (pays.length) last = Math.max(last, pays[pays.length - 1].idx);
    if (T.endless(p)) last = Math.max(last, T.parseDate(today).idx + 11);
  }
  return Math.max(last, B.carryIndex(state, today));   // döner kredide devreden bakiyenin ekstresi
}

// Varlık bakiyesinden today'e kadar düşülenler, varlık başına: kartsız harcamaların ödenen kısmı ve borç etkileri
// (borç / kredi akışları, takipteki kartların ödenen ekstreleri, kart payı ödemeleri; borc.js spent)
function cashSpent(state, today, personId = null) {
  return B.spent(state, today, personId ?? undefined);
}

const byName = (state, map, nameOf) =>
  Object.fromEntries(Object.entries(map).map(([id, v]) => [nameOf(state, id), round(v)]));
const cardKeyName = (state, key) => (key === T.CASH ? "Nakit" : cardName(state, key));

function purchaseView(state, p, today, { schedule = false } = {}) {
  const card = cardById(state, p.cardId);
  // Tekrarlayanda sıradaki tekrarın ödemeleri de kalan sayılır
  const pays = T.payments(p, card, T.repeats(p) ? R.nextDate(p, today) ?? today : today);
  const plan = T.planLength(p);
  const per = T.perInstallment(p);
  const left = pays.filter(x => x.key >= today);
  const v = {
    id: p.id,
    description: p.desc,
    person: personName(state, p.personId),
    personId: p.personId,
    card: card ? card.name : "Nakit",
    cardId: card ? card.id : null,
    date: p.date ?? null,
    total: round(p.total),
    installments: plan,
    perInstallment: round(per),
    paidInstallments: plan - left.length,
    remainingInstallments: left.length,
    remainingAmount: round(left.length * per),
    nextPayment: left[0] ? { date: left[0].key, amount: round(left[0].amount) } : null,
    lastPaymentDate: pays.length ? pays[pays.length - 1].key : null,
    status: left.length ? "active" : "done",
    category: K.valid(p.category) ? p.category : null,
    categoryName: K.category(p.category)?.name ?? null,
    asset: T.assetOf(p, homeOf(state)),
    tags: Tb.tags(p.tags) ?? [],
  };
  if (T.repeats(p)) v.repeat = repeatView(p, today);
  if (T.bnpl(p)) {
    // Şimdi al sonra öde: çekilen ödemeler (at bugün ya da önce), sağlayıcıya kalan ve sıradaki çekim
    const due = pays.filter(x => x.at > today).sort((a, b) => a.no - b.no);
    v.remainingAmount = round(left.reduce((t, x) => t + x.amount, 0));
    v.bnpl = {
      provider: p.bnpl, name: T.bnplName(p), payments: p.count, paid: p.count - due.length,
      firstPayment: round(T.bnplAmounts(p)[0]), perPayment: round(per), everyDays: T.bnplDays(p),
      owedToProvider: round(due.reduce((t, x) => t + x.amount, 0)),
      nextCharge: due[0] ? { date: due[0].at, amount: round(due[0].amount) } : null,
    };
  }
  if (T.bonus(p) && card) {
    // Bonus ödemesi (Japonya): bonus ayındaki son ödeme gününde tek seferde ya da iki bonusa yarı yarıya
    v.remainingAmount = round(left.reduce((t, x) => t + x.amount, 0));
    v.bonus = {
      payments: p.count, name: T.bonusName(p, card), months: T.bonusMonths(card),
      schedule: pays.map(x => ({ date: x.key, amount: round(x.amount), season: x.bonus, paid: x.key < today })),
    };
  }
  if (!p.date) {
    // Excel'den gelen tarihsiz kayıt: total/count kalan taksitlerdir
    v.firstDueMonth = p.firstDue;
    v.remainingTotalAtImport = v.total;
    v.total = round(T.originalTotal(p));
  }
  if (card && p.date) v.statementCutoff = T.statementOf(card, p.date).cut;
  if (schedule) v.payments = pays.map(x => ({ no: x.no, date: x.key, amount: round(x.amount), paid: x.key < today, ...(T.bnpl(p) && { chargeDate: x.at }), ...(x.bonus && { bonus: x.bonus }) }));
  return v;
}

// Kartın sıradaki ekstresi (borc.js cardDebt; takipte ödenmemiş kısmı): alreadyCut kesilmiş, son ödeme günü bekleniyor
function statementView(debt) {
  const n = debt.next;
  if (!n) return null;
  const v = { date: n.date, amount: round(n.amount), alreadyCut: n.cut };
  // Döner kredide: ekstre bakiyesi (devreden ve faiz dahil), asgari ödeme, faiz ve devreden
  if (n.minimum != null) Object.assign(v, { balance: round(n.balance), minimum: round(n.minimum), interest: round(n.interest), carriedIn: round(n.carried) });
  return v;
}

// Döner kredi (elle ödenen, APR'li kart): devreden bakiye, işlemiş faiz, sıradaki ekstrenin ödenmemiş asgarisi ve
// yalnızca asgari ödenirse geri ödeme (bugünkü borçla; months null: 50 yılda bitmez)
function revolvingView(debt) {
  if (!debt.revolving) return null;
  const v = { apr: debt.apr, carried: round(debt.carried), interestCharged: round(debt.interestCharged), minimumDue: round(debt.minimumDue) };
  if (debt.payoff) v.payoff = { monthsAtMinimum: debt.payoff.months, interestAtMinimum: debt.payoff.interest, monthlyToClearIn12: debt.payoff.in12 };
  return v;
}

// Elle mod başlamış mı (borc.js cardDebt manualFrom = max(manualSince, trackSince) bugün ya da önce). Kartta bugün ödeme
// varken elle moda geçilince ya da yeniden takibe alınınca elle mod yarın başlar; kart o gün otomatik gibidir (uygulamadaki
// manualCard): ödenecek elle ekstre yoktur
const manualNow = (debt, today) => debt.manual && debt.manualFrom <= today;

// Ekstre takibi ve ödeme modu (borc.js cardDebt): autoPay ekstreler son ödeme gününün ertesi günü ödenmiş sayılır; elle
// modda (manualSince'tan sonraki ekstreler) pay_debt card=… ile ödenir, unpaid ödemesi gelmiş (gecikmiş ya da bugün),
// overdue gecikmiş kısım. Otomatikte (ve elle mod henüz başlamamışken) ödenecek ekstre yoktur: 0
function trackingView(debt, today) {
  if (!debt.tracked) return null;
  const own = x => (manualNow(debt, today) ? round(x) : 0);
  const v = { since: debt.since, autoPay: !debt.manual, unpaid: own(debt.unpaid), overdue: own(debt.overdue) };
  if (debt.manual) Object.assign(v, { manualSince: debt.manualFrom, overdueSince: debt.overdueSince });
  if (manualNow(debt, today) && debt.revolving) v.revolving = revolvingView(debt);
  return v;
}

// Sıradaki ödemelerin ufku (get_overview'daki akışla aynı: bu aydan 24 ay sonrasının sonu)
const upcomingUntil = today => T.dateKey(T.parseDate(today).idx + 24, 31);

// Elle ödenen takipteki kartın ekstreleri (borc.js cardState; until'e kadar süresiz tekrarların ileriki tekrarları da):
// ödenecekler (kapanmamış kısmı olan), otomatik ödenmiş sayılanlar hariç. Elle değilse null.
function manualStatements(state, c, today, until = upcomingUntil(today)) {
  if (!B.tracked(c) || !B.manual(c)) return null;
  const cs = B.cardState(state, c, today, undefined, until);
  if (cs.manualFrom > today) return null;   // elle mod yarın başlıyor: bugün otomatik gibi
  return { manualFrom: cs.manualFrom, due: cs.statements.filter(x => !x.auto && x.key <= until && x.amount - x.covered > EPS) };
}

// Elle ödenen kartın ödenecek ekstresi (Sıradaki ödemeler'de): total kapanmamış kısmı, kişi payları orantılı; covered
// ödenen kısmı, late son ödeme günü geçmiş
function cardDueView(state, c, x) {
  const open = x.amount - x.covered, by = {};
  for (const l of x.lines) by[l.personId] = (by[l.personId] || 0) + l.amount * open / x.amount;
  return {
    date: x.key, card: c.name, total: round(open), byPerson: byName(state, by, personName),
    ...(x.covered > EPS && { covered: round(x.covered) }), ...(x.state === "late" && { late: true }),
  };
}

// Elle ödenen kartın ekstreleri (manualSince'tan sonrakiler; ödemeler en eskiden kapatır): ödenmemiş geçmiş ekstreler,
// bugüne kadarki sonuncusu ve ödenecek ilk ekstreye kadar ilerikiler (önceden ödenenler dahil). covered ödenen kısım.
function statementsView(debt, today) {
  const own = debt.statements.filter(x => !x.auto);
  const last = own.filter(x => x.key <= today).pop();
  const next = own.find(x => x.key > today && x.amount - x.covered > EPS);
  // Döner kredide devreden ekstreler (kalanı sonrakine geçti) sonuncusu dışında listelenmez; satırda ödenen, devreden, faiz
  // ve asgari de
  return own.filter(x => (x.key <= today ? (x.state !== "paid" && x.state !== "carried") || x === last : !next || x.key <= next.key))
    .map(x => ({
      date: x.key, amount: round(x.amount), covered: round(x.covered), state: x.state,
      ...(debt.revolving && { paid: round(x.paid), carriedIn: round(x.carryIn), interest: round(x.interest), carriedOut: round(x.carried), minimum: round(x.minimum) }),
    }));
}

// Kartın kaydedilen ödemeleri (pay_debt card): delete_debt_payment ile silinebilir
function cardPaysView(state, card) {
  return (B.known(state).cardPays.get(card.id) ?? []).map(x => paymentView(x, homeOf(state)));
}

function cardView(state, c, today) {
  const known = new Set(state.people.map(p => p.id));
  const mine = state.installments.filter(p => p.cardId === c.id && known.has(p.personId));
  const pays = mine.flatMap(p => T.payments(p, c, today));
  const upcoming = pays.filter(x => x.key >= today);
  const next = upcoming.reduce((min, x) => (!min || x.key < min ? x.key : min), null);
  // Limitten kullanılan: elle ödenen kartta ödenmemiş geçmiş ekstreler dahil, ön ödeme düşülmüş (borc.js cardUsed)
  const used = B.cardUsed(state, c, today);
  const s = T.statementOf(c, today);
  const debt = B.cardDebt(state, c, today);
  const payments = cardPaysView(state, c);
  // Elle ödenen kartta sıradaki ödeme borc.js'in ekstrelerinden: ödenmiş / önceden ödenmiş olan düşer, kapanmamış kısmı
  // (gecikmişler tracking.unpaid / overdue'da)
  const own = manualStatements(state, c, today);
  const first = own?.due.find(x => x.key >= today);
  return {
    id: c.id,
    name: c.name,
    last4: c.last4 ?? null,
    limit: round(c.limit),
    used: round(used),
    available: c.limit ? round(c.limit - used) : null,
    cutoffDay: c.cutoffDay,
    dueDay: c.dueDay,
    ...(B.revolving(c) && { apr: c.apr }),
    ...(T.validBonusMonths(c.bonusMonths) && { bonusMonths: T.validBonusMonths(c.bonusMonths) }),   // Japonya: bonus ayları (yoksa [8, 1])
    nextPayment: own ? (first ? { date: first.key, amount: round(first.amount - first.covered) } : null)
      : next ? { date: next, amount: round(upcoming.filter(x => x.key === next).reduce((t, x) => t + x.amount, 0)) } : null,
    purchaseCount: mine.length,
    purchaseToday: { statementCutoff: s.cut, dueDate: s.due },
    tracking: trackingView(debt, today),
    statement: statementView(debt),
    ...(payments.length && { payments }),
  };
}

// Kartın ekstre dönemleri, yeniden eskiye: { from, cut, due } — from önceki kesimin ertesi günü; kart günleri
// değiştiyse (history) dönem kendi günleriyle kesilir. Bugünün dönemi ilk sıradadır.
function cardPeriods(card, today, count) {
  const out = [];
  let s = T.statementOf(card, today);
  for (let i = 0; i < count; i++) {
    // Önceki ekstrenin kesimi: kesimden geriye, başka ekstreye düşen ilk gün (dönem bir aydan uzun olabilir)
    let d = T.addDays(s.cut, -1);
    for (let n = 0; n < 400 && T.statementOf(card, d).cut === s.cut; n++) d = T.addDays(d, -1);
    out.push({ from: T.addDays(d, 1), cut: s.cut, due: s.due });
    s = T.statementOf(card, d);
  }
  return out;
}

// Dönemde karta yapılan harcamalar (tarihine göre; tekrarlayanın o dönemdeki tekrarları, bugünden sonrakiler hariç) ve
// ekstreye düşen taksitler. Döviz / altın harcaması listelenir, toplamlara girmez (buildCashflow gibi).
function cardPeriodView(state, card, per, today) {
  const home = homeOf(state);
  const mine = knownPurchases(state).filter(p => p.cardId === card.id);
  const items = [];
  let spent = 0, statement = 0;
  for (const p of mine) {
    const homeAsset = T.assetOf(p, home) === home;
    for (const { date } of R.between(p, per.from, per.cut)) {
      if (T.repeats(p) && date > today) continue;
      const amount = T.originalTotal(p);
      items.push({ ...purchaseView(state, p, today), date, amount: round(amount) });
      if (homeAsset) spent += amount;
    }
    if (homeAsset) statement += T.payments(p, card, per.cut).filter(x => x.key === per.due).reduce((t, x) => t + x.amount, 0);
  }
  items.sort((a, b) => b.date.localeCompare(a.date) || a.description.localeCompare(b.description, "tr"));
  return {
    from: per.from, cut: per.cut, due: per.due,
    current: per.from <= today && today <= per.cut,
    spent: round(spent), statementAmount: round(statement), count: items.length, purchases: items,
  };
}

function eventView(state, ev, { items = true } = {}) {
  const v = {
    date: ev.date,
    card: ev.cardId ? cardName(state, ev.cardId) : "Nakit",
    total: round(ev.total),
    byPerson: byName(state, ev.byPerson, personName),
  };
  // Döner kredi: ekstreye devreden bakiye ve faizi eklendi, kalanı sonraki ekstreye devretti (borc.js cashflow)
  if (ev.carriedIn > EPS) v.carriedIn = round(ev.carriedIn);
  if (ev.interest > EPS) v.interest = round(ev.interest);
  if (ev.carriedOut > EPS) v.carriedOut = round(ev.carriedOut);
  if (items) {
    v.items = ev.items.map(x => ({
      purchaseId: x.purchase.id,
      description: x.purchase.desc,
      person: personName(state, x.purchase.personId),
      installment: `${x.no}/${T.planLength(x.purchase)}`,
      amount: round(x.amount),
      ...(x.bonus && { bonus: x.bonus }),   // bonus ödemesi (Japonya): summer | winter
    }));
  }
  return v;
}

// Kesim ve ödeme önizlemesi (formdaki önizlemeyle aynı bilgiler)
function preview(state, p) {
  const card = cardById(state, p.cardId);
  const pays = T.payments(p, card);
  const out = {
    perInstallment: round(T.perInstallment(p)),
    firstPayment: pays[0]?.key ?? null,
    lastPayment: pays.length ? pays[pays.length - 1].key : null,
  };
  if (card && p.date) out.statementCutoff = T.statementOf(card, p.date).cut;
  if (!card) {
    out.note = (p.count > 1 ? "Cash — paid each month on the purchase day" : "Cash — paid on the purchase day")
      + `, deducted from the ${T.assetOf(p, homeOf(state))} asset balance`;
  }
  if (T.repeats(p)) out.repeat = R.label(p) + (R.rule(p).n ? ` · ${R.rule(p).n} times` : " · no end");
  if (T.bnpl(p)) {
    const a = T.bnplAmounts(p);
    out.note = `${T.bnplName(p)} Pay in ${p.count}: ${round(a[0])} on ${p.date}, then ${round(a.at(-1))} every ${T.bnplDays(p)} days`
      + (card ? `, each on the ${card.name} statement of its date` : ", from cash");
  }
  if (T.bonus(p) && card) {
    const when = pays.map(x => `${round(x.amount)} on ${x.key} (${x.bonus} bonus)`).join(" and ");
    out.note = `Bonus payment (ボーナス払い) on ${card.name}: ${when}; bonus months ${T.bonusMonths(card).join(" and ")}`;
  }
  return out;
}

// ---------- Harcama / kart / kişi kuralları (app.js formlarıyla aynı) ----------
// base: düzenlenen harcama ya da e-postadan gelen taslak; verilmeyen alanlar ondan alınır
// ctx: hesabın ülkesi (featuresOf); şimdi al sonra öde sağlayıcıları ondan
function buildPurchase(state, args, today, base = null, ctx = { home: homeOf(state) }) {
  const desc = args.description !== undefined ? text(args.description, "description") : base?.desc;
  if (!desc) fail("description is required (what was bought).");

  // Bonus ödemesi (Japonya; taksit.js bonus): "once" tek bonus, "twice" iki bonusa bölünmüş; null kaldırır
  if (args.bonus !== undefined && args.bonus !== null && !["once", "twice"].includes(args.bonus)) fail('bonus must be "once", "twice" or null.');
  if (args.bonus != null && !featuresOf(ctx).bonus) fail(`Bonus payment (ボーナス払い) is not available for accounts in ${countryLabel(ctx)}; it is only offered in Japan.`);
  const bonus = args.bonus !== undefined ? args.bonus != null : base?.bonus === true && args.bnpl == null;
  if (bonus && args.bnpl != null) fail("A purchase can't be both bonus payment and buy now, pay later.");
  if (args.bonus != null && args.installments !== undefined) fail("Leave out installments with bonus: once is one payment, twice splits it across two bonuses.");

  // Şimdi al sonra öde (taksit.js bnpl): sağlayıcı; null kaldırır (aylık taksite döner). Yalnızca ülkenin
  // sağlayıcıları (para.js features); kayıttaki sağlayıcı ülkede olmasa da kalır (ülke değişmiş olabilir).
  const bnpl = args.bnpl !== undefined ? args.bnpl : bonus ? null : base?.bnpl ?? null;
  if (bnpl != null && bnpl !== base?.bnpl) {
    const offered = featuresOf(ctx).bnpl;
    if (!offered.length) fail(`Buy now, pay later (Pay in 4) is not available for accounts in ${countryLabel(ctx)}.`);
    if (!offered.includes(bnpl)) fail(`bnpl must be one of ${offered.join(", ")} (the providers offered in ${countryLabel(ctx)}), or null.`);
  }
  // Ödeme sayısı verilmezse sağlayıcının planı (taksit.js bnplPlan: Pay in 4; Hollanda'nın in3 / Riverty / Billink'i 3).
  // Sağlayıcısı değişen harcama, eski sağlayıcının planındaki sayıdaysa yeninin planına geçer; elle verilmiş sayı kalır.
  const planCount = bnpl ? T.bnplPlan(bnpl).count : 4;
  const keepCount = base?.bnpl && (base.bnpl === bnpl || base.count !== T.bnplPlan(base.bnpl).count);
  const count = args.bonus != null ? (args.bonus === "twice" ? 2 : 1)
    : intArg(args.installments, "installments", 1, MAX_COUNT, args.bnpl != null && args.installments === undefined && !keepCount ? planCount : base?.count ?? (bnpl ? planCount : 1));
  if (bonus && count > 2) fail("A bonus payment is paid with one bonus (installments 1) or split across two (2). Pass bonus null for regular installments.");
  if (bnpl && (count < 2 || count > 12)) fail("A buy now, pay later purchase has 2 to 12 payments (Pay in 4: 4).");
  // Döviz / altın harcaması o varlıktan ödenir: kartsız ve peşin
  const asset = args.asset !== undefined ? assetArg(args.asset) : T.assetOf(base, homeOf(state));
  const foreign = asset !== homeOf(state);
  if (foreign && count !== 1) fail("A USD / EUR / gold purchase is paid at once from that asset: installments must be 1.");

  let total = base?.total;
  if (args.amount !== undefined) {
    const amount = Number(args.amount);
    if (!(amount > 0)) fail("amount must be a positive number.");
    if (args.amount_type !== undefined && !["total", "per_installment"].includes(args.amount_type)) {
      fail('amount_type must be "total" or "per_installment".');
    }
    total = V.round(args.amount_type === "per_installment" ? amount * count : amount, asset);
  }
  if (!(total > 0)) fail("amount is required.");

  let date = args.date !== undefined ? args.date : base ? base.date : today;
  if (date === null || date === "") date = undefined;
  if (date !== undefined && (typeof date !== "string" || !validDate(date))) fail('date must be a valid date like "2026-10-18".');
  if (!date && !base?.firstDue) fail("date is required.");

  const person = args.person !== undefined ? findPerson(state, args.person)
    : (base?.personId && personById(state, base.personId)) || state.people[0];
  if (!person) fail("Add a person first (add_person).");

  const card = args.card !== undefined ? findCard(state, args.card)
    : foreign ? null
    : base ? cardById(state, base.cardId) ?? null
    : defaultCardFor(state);
  if (foreign && card) fail(`Only TRY purchases can go on a card; use card "nakit" for ${asset}.`);

  const rep = repeatArgs(args, base, date);
  if (rep.repeat != null && !date) fail("A repeating purchase needs a date.");
  if (bnpl && rep.repeat != null) fail("A buy now, pay later purchase doesn't repeat: leave out repeat (or pass bnpl null).");
  if (bnpl && !date) fail("A buy now, pay later purchase needs a date (the first payment is on that day).");
  if (bonus && !card) fail("A bonus payment goes on a credit card: pass card (not cash).");
  if (bonus && rep.repeat != null) fail("A bonus payment doesn't repeat: leave out repeat (or pass bonus null).");
  if (bonus && !date) fail("A bonus payment needs a purchase date (it decides which bonus it falls into).");
  const p = { desc, cardId: card ? card.id : null, count, total, ...(foreign && { asset }), ...rep, ...(bnpl && { bnpl }), ...(bonus && { bonus: true }) };
  // Kategori: verilirse kullanıcının seçimi sayılır (uygulama bundan öğrenir); verilmezse düzenlenen kayıttaki kalır,
  // yeni kayıtta kullanıcının aynı işyerine daha önce verdiği kategori önerilir
  // Açıklama değişince kullanıcının seçmediği (önerilmiş) kategori yeniden önerilir (app.js'teki gibi)
  const category = args.category !== undefined ? categoryArg(args.category) : undefined;
  const keep = K.valid(base?.category) && (base.categoryBy === "user" || base.desc === desc);
  if (category) Object.assign(p, { category, categoryBy: "user" });
  else if (category === undefined && keep) Object.assign(p, { category: base.category, ...(base.categoryBy && { categoryBy: base.categoryBy }) });
  else if (category === undefined) {
    const guess = K.remembered(desc, K.learned(state.installments));
    if (guess) Object.assign(p, { category: guess, categoryBy: "ai" });
  }
  // Etiketler: verilmezse düzenlenen kayıttakiler kalır
  const tags = args.tags !== undefined ? tagsArg(state, args.tags) : Tb.tags(base?.tags);
  if (tags) p.tags = tags;
  if (date) {
    p.date = date;
  } else {
    // Excel'den gelen tarihsiz kayıt: ödeme ayı ve plan korunur
    p.firstDue = base.firstDue;
    if (base.planCount) p.planCount = base.planCount;
  }
  return { personId: person.id, p };
}

function buildCard(state, args, base = null, ctx = { home: homeOf(state) }) {
  const v = {
    name: args.name !== undefined ? text(args.name, "name") : base?.name,
    limit: args.limit !== undefined ? Number(args.limit) : base?.limit ?? 0,
    cutoffDay: args.cutoff_day !== undefined ? T.validDay(args.cutoff_day) : base?.cutoffDay,
    dueDay: args.due_day !== undefined ? T.validDay(args.due_day) : base?.dueDay,
    last4: args.last4 !== undefined ? String(args.last4 ?? "").replace(/\D/g, "") : base?.last4 ?? "",
    apr: args.apr !== undefined ? args.apr : base?.apr ?? null,
  };
  if (!v.name) fail("name is required.");
  if (!(v.limit >= 0)) fail("limit must be zero or a positive number.");
  if (!v.cutoffDay) fail("cutoff_day (hesap kesim günü) must be a day between 1 and 31.");
  if (!v.dueDay) fail("due_day (son ödeme günü) must be a day between 1 and 31.");
  if (v.last4 && v.last4.length !== 4) fail("last4 must be exactly 4 digits.");
  if (v.last4 && state.cards.some(c => c.id !== base?.id && c.last4 === v.last4)) fail(`Another card already has last4 ${v.last4}.`);
  if (v.apr != null) {
    if (typeof v.apr !== "number" || !(v.apr >= 0 && v.apr <= 100)) fail("apr must be a number from 0 to 100 (annual %), or null.");
    if (args.apr !== undefined && args.apr !== base?.apr && !featuresOf(ctx).apr) fail(`Card APR (carrying a balance with interest) is not available for accounts in ${countryLabel(ctx)}.`);
  }
  // Bonus ayları (Japonya): [yaz, kış]; null varsayılana (Ağustos, Ocak) döner
  let bonusMonths = base?.bonusMonths ?? null;
  if (args.bonus_months !== undefined) {
    if (args.bonus_months !== null && !T.validBonusMonths(args.bonus_months)) fail("bonus_months must be two different months (1–12), [summer, winter], e.g. [8, 1]; or null.");
    if (args.bonus_months !== null && !featuresOf(ctx).bonus) fail(`Bonus payment months are not available for accounts in ${countryLabel(ctx)}; they are only offered in Japan.`);
    bonusMonths = args.bonus_months && T.validBonusMonths(args.bonus_months);
  }
  if (bonusMonths && bonusMonths[0] === T.BONUS_MONTHS[0] && bonusMonths[1] === T.BONUS_MONTHS[1]) bonusMonths = null;
  const { last4, apr, ...rest } = v;
  return { ...rest, ...(last4 && { last4 }), ...(apr != null && { apr: Math.round(apr * 100) / 100 }), ...(bonusMonths && { bonusMonths }) };
}

// Kesim / son ödeme günü değişirken kullanıcıya sorulacak seçenekler (app.js'teki kart formuyla aynı)
function transitionQuestion({ choices, open, next }, given, home = "TRY") {
  const text = {
    old: `"old": the open statement is still cut on the old days (cutoff ${open.cut}, paid ${open.due}); later statements use the new days.`,
    new: `"new": statements already cut stay as they are; the new days start today${open.count ? ` and the open statement's payments move to the statement cut on ${next.cut}, paid ${next.due}` : ""}.`,
    fix: `"fix": the current days were entered wrong; every payment computed with them, past ones too, is recomputed with the new days (earlier day changes stay).`,
  };
  const head = given !== undefined ? `transition must be ${choices.map(k => `"${k}"`).join(", ")}. ` : "";
  const intro = open.count
    ? `Changing the days affects purchases in between: ${open.count} payment(s) totalling ${round(open.total)} ${home} in the statement to be cut on ${open.cut} are not cut yet.`
    : "Changing the days changes payment dates of this card's purchases.";
  return `${head}${intro} Ask the user which one and pass it as transition: ${choices.map(k => text[k]).join(" ")}`;
}

function personNameArg(state, v, exceptId) {
  const name = text(v ?? "", "name");
  if (!name) fail("name is required.");
  if (state.people.some(p => p.id !== exceptId && T.normalize(p.name) === T.normalize(name))) fail(`A person named "${name}" already exists.`);
  return name;
}

// ---------- E-postadan harcama (app.js ile aynı eşleştirme) ----------
function emailCard(state, parsed) {
  if (parsed.last4) return state.cards.find(c => c.last4 === parsed.last4) ?? null;
  return state.cards.length === 1 ? state.cards[0] : null;
}

function emailPurchase(parsed, card) {
  return { desc: parsed.merchant || "Kart harcaması", cardId: card?.id ?? null, count: parsed.count, total: parsed.amount, date: parsed.date };
}

// Kullanıcının aynı işyerine daha önce verdiği kategori (app.js'teki gibi)
function withRemembered(state, p) {
  const guess = K.remembered(p.desc, K.learned(state.installments));
  return guess ? { ...p, category: guess, categoryBy: "ai" } : p;
}

// kind: purchase (harcama bildirimi), verification (Gmail yönlendirme onayı ya da bankanın adres doğrulaması: harcama
// eklenmez, kullanıcı bağlantıyla onaylar), test (uygulamadan gönderilen deneme: işlendi sayılır)
function emailItem(state, row) {
  if (row.source === "wallet") return walletItem(state, row);
  const mail = { body: row.body, subject: row.subject, sender: row.sender, receivedAt: row.received_at, home: homeOf(state) };
  const parsed = E.parse(mail);
  if (row.source === "sms") return smsItem(state, row, parsed);
  if (E.isTest(mail)) return { row, parsed, card: null, reason: "Test e-mail", kind: "test" };
  const verify = E.verification(mail);
  if (verify) return { row, parsed, card: null, reason: verify.gmail ? "Gmail forwarding confirmation" : "Address verification", kind: "verification", verify };
  const card = emailCard(state, parsed);
  const reason = parsed.reason
    || (card ? null : parsed.last4 ? `No card with last4 ${parsed.last4}` : "Card could not be read");
  return { row, parsed, card, reason, kind: "purchase" };
}

// Banka mesajı (SMS; iPhone'da Kısayollar otomasyonu verir, yalnızca telefonda durur: Mesajlar.swift). row.hint telefondaki
// modelin okuduğudur (eposta.js sms). Harcama olmayan mesaj (şifre, ekstre…) kuyruğa alınmaz; alındıysa kind "other" olur
// ve işlendi sayılır. Kuralla model anlaşamazsa, ya da aynı kartta aynı gün aynı tutarda bir harcama zaten varsa
// (e-postası da gelmiş olabilir) kendiliğinden eklenmez, onaya düşer.
function smsItem(state, row, parsed) {
  const s = E.sms(row.body, row.hint || null, parsed, homeOf(state));
  if (s.skip) return { row, parsed, card: null, reason: "Not a purchase", kind: "other" };
  const p = { ...parsed, merchant: s.merchant };
  const card = emailCard(state, p);
  const same = card && state.installments.some(x => x.cardId === card.id && x.date === p.date && Math.abs(x.total - p.amount) < 0.005);
  // Önce okumanın kendisi: tutarından ya da harcama olduğundan emin olunmayan mesajda kart sorulmaz
  const reason = p.reason
    || s.doubt
    || (card ? null : p.last4 ? `No card with last4 ${p.last4}` : "Card could not be read")
    || (same ? "Looks like a purchase already added" : null);
  return { row, parsed: p, card, reason, kind: "purchase" };
}

// Apple Pay işlemi (Cüzdan; iPhone'da Kısayollar'ın "İşlem" otomasyonu verir, yalnızca telefonda durur: Cuzdan.swift).
// row.wallet: { amount: "₺450,00" (Cüzdan'ın yazdığı gibi), merchant, card: kartın Cüzdan'daki adı, cardId: kullanıcının
// bu ada eşlediği kart (kimlik ya da "nakit": banka kartı), date: telefonun günü }. Kart eşlenmemişse ve adı bir kartın
// adıyla aynı değilse (ya da adında kartın son 4 hanesi geçmiyorsa) bir kez sorulur, cevap telefonda saklanır.
function walletItem(state, row) {
  const home = homeOf(state);
  const w = row.wallet || {};
  const r = E.wallet(w, home);
  const at = new Date(row.received_at);
  const date = /^\d{4}-\d{2}-\d{2}$/.test(w.date ?? "") ? w.date : isNaN(at) ? null : T.todayKey(at);
  const parsed = { amount: r.amount, currency: r.currency, date, count: 1, merchant: r.merchant, last4: null, refund: r.refund };
  const { card, cash } = walletCard(state, w);
  const same = (card || cash) && r.amount != null
    && state.installments.some(x => (x.cardId ?? null) === (card?.id ?? null) && x.date === date && Math.abs(x.total - r.amount) < 0.005);
  const reason = r.amount == null ? "Tutar okunamadı"
    : r.currency !== home ? `Yabancı para (${r.currency})`
    : r.refund ? "İade / iptal bildirimi"
    : !date ? "Tarih okunamadı"
    : !card && !cash ? "Wallet card not matched"
    : same ? "Looks like a purchase already added"
    : null;
  return { row, parsed, card, cash, reason, kind: "purchase" };
}

function walletCard(state, w) {
  if (w.cardId === "nakit") return { card: null, cash: true };
  const byId = w.cardId ? state.cards.find(c => c.id === w.cardId) : null;
  if (byId) return { card: byId, cash: false };
  const name = T.normalize(String(w.card ?? ""));
  if (!name) return { card: null, cash: false };
  const digits = String(w.card).match(/(\d{4})(?!.*\d{4})/)?.[1] ?? null;
  const hits = state.cards.filter(c => T.normalize(c.name) === name || (digits && c.last4 === digits));
  return { card: hits.length === 1 ? hits[0] : null, cash: false };
}

// Satırın kartı (check_inbox'ta güncel veriden): Apple Pay'de eşlenen kart ya da nakit, e-posta / mesajda son 4 hane
function itemCard(state, x) {
  if (x.cash) return null;
  if (x.row.source === "wallet") return walletCard(state, x.row.wallet || {}).card;
  return emailCard(state, x.parsed);
}

function emailView(x, { body = false } = {}) {
  const { row, parsed, card, reason, kind, verify } = x;
  const v = {
    emailId: row.id,
    receivedAt: row.received_at,
    sender: row.sender ?? null,
    subject: row.subject ?? null,
    ...(row.source === "sms" && { source: "sms" }),
    ...(row.source === "wallet" && { source: "wallet", walletCard: row.wallet?.card ?? null }),
    ...(x.cash && { cash: true }),
    kind,
    parsed: {
      amount: parsed.amount, currency: parsed.currency, date: parsed.date, installments: parsed.count,
      merchant: parsed.merchant, cardLast4: parsed.last4, refund: parsed.refund,
    },
    matchedCard: card ? card.name : null,
    needsReview: reason,
  };
  if (verify) v.verification = { gmail: verify.gmail, code: verify.code, link: verify.link, from: verify.from };
  if (body) {
    const plain = E.plainText(row.body);
    v.body = plain.length > BODY_LIMIT ? plain.slice(0, BODY_LIMIT) + "…" : plain;
  }
  return v;
}

// Kutuya gelen son e-posta (işlenmiş olsa da): kurulum çalışıyor mu. { receivedAt, sender, kind, processed } ya da null
async function lastEmail(ctx) {
  const row = await ctx.inbox.latest?.();
  if (!row) return null;
  return {
    receivedAt: row.received_at, sender: row.sender ?? null,
    kind: E.kind({ body: row.body, subject: row.subject, sender: row.sender, receivedAt: row.received_at }),
    processed: row.processed_at != null,
  };
}

// ---------- Varlıklar ----------
// Kurlar; state ya da codes verilirse içindeki fon ve hisselerin fiyatları da aynı tabloda (V.toTry):
// { rates: { TRY, USD, EUR, GAU, "BIST:THYAO": 246.7 }, updatedAt, source, market?: { "BIST:THYAO": { price, … } },
// marketMissing?, marketFailed? }. Kur alınamazsa yalnızca fiyatlarla; hiçbiri yoksa null.
async function ratesOrNull(ctx, state = null, codes = []) {
  const home = state ? homeOf(state) : P.isCurrency(ctx.home) ? ctx.home : "TRY";
  const want = [...new Set([...(state ? knownEntries(state).map(e => e.asset) : []), ...codes])].filter(c => V.market(c));
  const [kur, market] = await Promise.all([
    ctx.rates().catch(err => { console.warn("kur:", err.message); return null; }),
    want.length ? ctx.prices(want).catch(err => { console.warn("fiyat:", err.message); return { prices: {}, missing: [], failed: ["FON", "BIST"] }; }) : null,
  ]);
  // Kurlar ve fon / hisse fiyatları TL'dir; hesabın ana para birimine çevrilir (para.js homeRates)
  const lira = { TRY: 1, ...kur?.rates };
  for (const [c, x] of Object.entries(market?.prices ?? {})) lira[c] = x.price;
  const rates = P.homeRates(lira, home);
  if (!rates || (!kur && !Object.keys(market?.prices ?? {}).length)) return null;
  if (!market) return { ...kur, rates };
  return { ...(kur ?? { updatedAt: null, source: null }), rates, market: market.prices, marketMissing: market.missing, marketFailed: market.failed };
}

const marketType = code => (V.market(code)?.market === "FON" ? "fund" : "stock");

function entryView(state, e, rates, today) {
  const value = V.toTry(e.amount, e.asset, rates?.rates, homeOf(state));
  const n = V.repeatOf(e);
  const v = {
    id: e.id,
    date: e.date,
    description: e.desc,
    asset: e.asset,
    direction: e.amount > 0 ? "in" : "out",
    amount: Math.abs(e.amount),
    tryValueNow: value == null ? null : round(Math.abs(value)),
    person: personName(state, e.personId),
    personId: e.personId,
  };
  if (V.market(e.asset)) v.type = marketType(e.asset);
  if (V.tradable(e.asset, homeOf(state))) {
    v.price = e.price > 0 ? e.price : null;
    v.tradeValueTry = e.price > 0 ? Math.abs(V.tradeValue(e, homeOf(state))) : null;
    v.settledInTry = e.settle === true;
  }
  if (n != null) v.repeat = repeatView(e, today);
  return v;
}

// Tekrarlayan hareketin [from, to] aralığına düşen tekrarı var mı (tek seferlikte tarihi)
function entryInRange(e, from, to) {
  const last = V.lastDate(e);
  return (!to || e.date <= to) && (!from || last == null || last >= from);
}

function knownEntries(state) {
  const known = new Set(state.people.map(p => p.id));
  return state.entries.filter(e => known.has(e.personId));
}

// Yeni ya da düzenlenen hareket; base verilirse belirtilmeyen alanlar ondan gelir. Fon / hisse (market): tekrarlamaz,
// açıklama isteğe bağlı; price birim fiyat (verilmezse ve tarih bugünse güncel fiyat: quote), settle tutarın TL bakiyesine
// işlenmesi (fiyat varken varsayılan evet).
function buildEntry(state, args, today, base = null, quote = null) {
  const asset = args.asset !== undefined ? entryAssetArg(args.asset) : base?.asset ?? fail("asset is required.");
  const market = !!V.market(asset);
  const dir = args.direction ?? (base ? (base.amount > 0 ? "in" : "out") : fail('direction is required ("in" or "out").'));
  if (!["in", "out"].includes(dir)) fail('direction must be "in" or "out".');
  let amount = base ? Math.abs(base.amount) : null;
  if (args.amount !== undefined) {
    amount = V.round(Number(args.amount), asset);
    if (!(amount > 0)) fail("amount must be a positive number (use direction for outflows).");
  }
  if (amount == null) fail("amount is required.");
  // Açıklama fon / hisse hareketinde ve TL'ye işlenen alış / satışta isteğe bağlıdır (uygulamadaki gibi)
  const desc = args.description !== undefined ? text(args.description, "description") : base?.desc ?? "";
  const needDesc = () => { if (!desc) fail("description must not be empty."); };
  const date = args.date ?? base?.date ?? today;
  if (!validDate(date)) fail("date must be a valid date like 2026-10-19.");
  const personId = args.person !== undefined ? findPerson(state, args.person).id : base?.personId ?? state.people[0].id;
  const e = { personId, asset, amount: dir === "out" ? -amount : amount, desc, date };
  if (asset === homeOf(state)) {
    if (args.price !== undefined || args.settle !== undefined) fail("price and settle are for funds, stocks, USD, EUR and gold, not TRY.");
    needDesc();
    return { ...e, ...repeatArgs(args, base, date) };
  }
  if (market && ((args.repeat ?? 1) !== 1 || args.repeat_every !== undefined || args.repeat_unit !== undefined || args.repeat_until != null)) fail("Fund and stock trades do not repeat.");
  // Döviz / altın: tekrarlayan giriş gelirdir; kur ve TL'ye işleme yalnızca tek seferlikte
  const rep = market ? {} : repeatArgs(args, base, date);
  if (R.count(rep) != null) {
    if (args.price != null || args.settle === true) fail("A repeating entry cannot be bought / sold for TRY (price, settle).");
    needDesc();
    return { ...e, ...rep };
  }
  // Düzenlemede varlık aynıysa fiyat kayıttakidir (güncel fiyat kendiliğinden eklenmez). quote güncel fiyat (fon / hisse:
  // { price }) ya da kur (döviz / altın)
  const same = base?.asset === asset;
  let price = args.price === null ? null : args.price !== undefined ? Number(args.price) : same ? (base.price > 0 ? base.price : null)
    : market && date === today && quote?.price > 0 ? quote.price
    : !market && args.settle === true && date === today && quote > 0 ? quote : null;
  if (price != null && !(price > 0)) fail("price must be a positive number (TRY per unit), or null.");
  // Fon / hissede fiyat varken varsayılan TL'ye işlenir; dövizde yalnızca istenirse (işaretsiz giriş gelirdir)
  const settle = args.settle !== undefined ? args.settle === true : same && base ? base.settle === true : market && price != null;
  if (settle && price == null) fail("settle needs a price (TRY per unit, or the rate for USD / EUR / gold): pass price, or settle false.");
  if (!market && !settle) needDesc();
  return { ...e, ...(price != null && { price }), ...(settle && { settle: true }) };
}

// Fon ve hisse (TEFAS, Borsa İstanbul) şimdilik yalnızca Türkiye'deki hesaplarda (para.js features markets)
function checkMarketsAllowed(code, ctx) {
  if (V.market(code) && !featuresOf(ctx).markets) fail("Funds and stocks (TEFAS, Borsa İstanbul) are only available for accounts in Turkey for now.");
}
// Banka e-postaları Türk bankalarının bildirimlerini okur: yalnızca Türkiye'deki hesaplarda (features bankEmails)
// Banka e-postaları yalnızca Türkiye'de. iPhone'da (ctx.inbox.phone: ios/js/kopru.js) liste telefondaki banka mesajlarını
// (SMS) ve Apple Pay işlemlerini de taşır: onlar her ülkede.
function checkInboxAllowed(ctx) {
  if (!featuresOf(ctx).bankEmails && !ctx.inbox?.phone) fail("Bank e-mails (Turkish bank notifications) are only available for accounts in Turkey for now.");
}

// Fon / hisse kodu biliniyor mu (fiyat kaynağına göre); kaynak alınamadıysa doğrulanamaz, kabul edilir
function checkMarket(code, rates) {
  if (!V.market(code) || rates?.market?.[code]) return;
  if (rates?.marketMissing?.includes(code)) {
    fail(V.market(code).market === "FON" ? `No TEFAS fund with code ${V.market(code).ticker}; use search_market to find the fund's code.`
      : `No Borsa İstanbul stock with ticker ${V.market(code).ticker}.`);
  }
}

// Kişinin bir varlıktaki bugünkü bakiyesi (nakit harcamalar ve borç etkileri düşülmüş)
function balanceOf(state, personId, asset, today) {
  return V.balances(knownEntries(state).filter(e => e.personId === personId), today, cashSpent(state, today, personId))[asset] ?? 0;
}

// Elde tutulan fon ve hisseler (adet sıfır değil), TL karşılığına göre: güncel fiyat, ortalama maliyet ve kâr (alış
// fiyatları biliniyorsa, V.positions), hissede bugünkü değişim
function holdingsView(state, bals, rates, pid) {
  const pos = V.positions(knownEntries(state).filter(e => !pid || e.personId === pid));
  return Object.keys(bals).filter(c => V.market(c) && Math.abs(bals[c]) > 1e-9).map(code => {
    const x = rates?.market?.[code], p = pos[code];
    const value = V.toTry(bals[code], code, rates?.rates, homeOf(state));
    const h = { asset: code, type: marketType(code), ticker: V.market(code).ticker, units: bals[code] };
    if (x?.name) h.name = x.name;
    h.price = x?.price ?? null;
    if (x) h.priceDate = x.date ?? null;
    if (x?.at) h.priceTime = x.at;
    h.tryValue = value == null ? null : round(value);
    if (x?.prev > 0) h.dayChangePct = Math.round((x.price / x.prev - 1) * 10000) / 100;
    h.costTry = p?.cost ?? null;
    if (value != null && p?.cost > 0) {
      h.profitTry = round(value - p.cost);
      h.profitPct = Math.round((value / p.cost - 1) * 10000) / 100;
    }
    if (p?.realized) h.realizedProfitTry = p.realized;
    return h;
  }).sort((a, b) => (b.tryValue ?? -1) - (a.tryValue ?? -1));
}

// Varlık = Özvarlık + Borç (borc.js totals), TL. Özvarlık yuvarlanmış iki değerin farkıdır: eşitlik cevapta da tutar.
function worthView(t) {
  const assets = round(t.assets), debts = round(t.debt.total);
  return {
    cashTry: round(t.cash), receivablesTry: round(t.receivable.total), debtsTry: debts, totalAssetsTry: assets,
    netWorthTry: round(assets - debts), untrackedCardDebtTry: round(t.untracked),
  };
}

// ---------- Borçlar / alacaklar (borc.js) ----------
// Özet'teki ayrı satır: kullanıcının borç / kredi ödemeleri (kart / nakit tutarlarına girmez). idx ayı (yapılmışlar dahil) ve
// sonraki ay TL, upcoming bugünden itibaren henüz ödenmemiş sıradakiler (gecikmiş beklenen ödeme bugünde).
// unpaidCardStatements: elle ödenen kartlarda ödemesi gelmiş, ödenmemiş ekstreler (kart tutarları ekstreyi kendi gününde
// sayar; bunlar ayrıca Ödendi bekler). since ilk ödenmemiş ekstrenin son ödeme günü.
async function debtsDue(state, today, idx, ctx) {
  const due = (from, to) => B.paymentsDue(state, today, from, to);
  const month = i => due(T.dateKey(i, 1), T.dateKey(i, 31));
  const thisMonth = month(idx), nextMonth = month(idx + 1), upcoming = due(today, "9999-12-31").filter(f => !f.paid).slice(0, UPCOMING);
  const rates = [...thisMonth, ...nextMonth].some(f => f.asset !== homeOf(state)) ? (await ratesOrNull(ctx))?.rates : null;
  const missing = new Set();
  const tl = list => list.reduce((s, f) => {
    const v = V.toTry(-f.amount, f.asset, rates, homeOf(state));
    if (v == null) missing.add(f.asset);
    return s + (v ?? 0);
  }, 0);
  const out = {
    dueThisMonth: round(tl(thisMonth)),
    nextMonth: round(tl(nextMonth)),
    upcoming: upcoming.map(f => ({
      date: f.date, description: B.flowText(f, state), amount: V.round(-f.amount, f.asset), asset: f.asset, debtId: f.debt.id,
      ...(f.late && { late: true }),
    })),
  };
  if (missing.size) out.notIncludedInTotal = [...missing];
  const k = B.known(state);
  // Yalnızca elle ödenen kartlar (otomatikte bugün son ödeme günü olan ekstre yarın kendiliğinden ödenmiş sayılır)
  const unpaid = state.cards.map(c => B.cardDebt(state, c, today, k.cardPays.get(c.id) || [])).filter(c => manualNow(c, today) && c.unpaid > EPS).map(c => ({
    card: c.card.name, cardId: c.card.id, amount: round(c.unpaid),
    since: c.statements.find(x => x.state === "late" || x.state === "due").key, ...(c.overdue > EPS && { late: true }),
  }));
  if (unpaid.length) out.unpaidCardStatements = unpaid;
  return out;
}

// type ↔ kayıt: borrowed kişiden borç aldım (person, debt), lent kişiye borç verdim (person, receivable), loan kredi
const DEBT_TYPES = {
  borrowed: "borrowed", borrow: "borrowed", "borç aldım": "borrowed", "borc aldim": "borrowed", borç: "borrowed", borc: "borrowed",
  lent: "lent", lend: "lent", "borç verdim": "lent", "borc verdim": "lent", alacak: "lent",
  loan: "loan", "bank loan": "loan", kredi: "loan", "banka kredisi": "loan",
};
function typeArg(v) {
  return DEBT_TYPES[T.normalize(v)] ?? fail('type must be "borrowed" (borç aldım), "lent" (borç verdim) or "loan" (kredi).');
}
function typeOf(d) { return d.kind === "loan" ? "loan" : d.side === "debt" ? "borrowed" : "lent"; }

// Artı, sonlu tutar; varlığın hane sayısına yuvarlanır
function amountArg(v, asset) {
  const n = v == null || v === "" || typeof v === "boolean" ? NaN : Number(v);
  const amount = Number.isFinite(n) ? V.round(n, asset) : NaN;
  if (!(Number.isFinite(amount) && amount > 0)) fail("amount must be a positive number.");
  return amount;
}

// Sahibi bilinen geçerli borç / alacak / kredi kaydı (borc.js known; eski istemcilerin bıraktığı yetimler görünmez)
function findDebt(state, id) {
  return B.known(state).items.find(d => d.id === String(id ?? "")) ?? fail(`No debt with id "${id}". Use list_debts to find ids.`);
}

function findDebtPayment(state, id) {
  return state.debts.find(x => x?.kind === "payment" && x.id === String(id ?? ""))
    ?? fail(`No debt payment with id "${id}". Payment ids are in get_debt (payments), list_debts (shares and cards payments) and list_cards (payments).`);
}

const paymentsOfDebt = (state, d) => B.known(state).pays.get(d.id) ?? [];

function paymentView(x, asset) {
  return { id: x.id, date: x.date, amount: V.round(x.amount, asset), asset, ...(x.desc && { description: x.desc }) };
}

// Borcun görünümü; tutarlar borcun varlığında. status: open (başlamış, kalanı var), closed (ödendi ya da kapatıldı),
// not_started (ileri tarihli). schedule: taksitler ve ne kadarının ödendiği.
function debtView(state, d, today, rates, { schedule = false, pays = paymentsOfDebt(state, d) } = {}) {
  const st = B.status(d, pays, today);
  const r = x => V.round(x || 0, d.asset);
  const remainingTry = V.toTry(st.remaining, d.asset, rates, homeOf(state));
  const v = {
    id: d.id,
    type: typeOf(d),
    side: B.side(d),
    party: d.party ?? null,
    description: d.desc ?? "",
    person: personName(state, d.personId),
    personId: d.personId,
    asset: d.asset,
    total: r(d.amount),
    principal: d.principal > 0 ? r(d.principal) : 0,
    date: d.date,
    started: st.started,
    dueDate: d.due ?? null,
    installments: st.count || null,
    perInstallment: st.count ? r(d.amount / st.count) : null,
    autoPay: st.auto,
    paid: r(st.paid),
    remaining: r(st.remaining),
    remainingTry: remainingTry == null ? null : round(remainingTry),
    overdue: r(st.overdue),
    overdueSince: st.overdueSince,
    nextPayment: st.next ? { date: st.next.date, amount: r(st.next.amount), installment: `${st.next.no}/${st.count}` } : null,
    closed: d.closed ?? null,
    status: !st.started ? "not_started" : st.done ? "closed" : "open",
    cost: r(st.cost),
    payments: pays.map(x => paymentView(x, d.asset)),
  };
  if (schedule) {
    // Kendiliğinden ödenende covered true / false, elle ödenende ilk giren ilk çıkar kapanan tutar
    v.schedule = st.items.map(x => ({
      no: x.no, date: x.key, amount: r(x.amount),
      covered: r(typeof x.covered === "number" ? x.covered : x.covered ? x.amount : 0), state: x.state,
    }));
  }
  return v;
}

// Ödeme planı özeti (formdaki önizlemeyle aynı bilgiler)
function debtPreview(state, d) {
  const items = B.schedule(d);
  const asset = d.asset;
  const out = {
    installments: items.length || null,
    perInstallment: items.length ? V.round(d.amount / items.length, asset) : null,
    firstPayment: items[0]?.key ?? null,
    lastPayment: items.length ? items[items.length - 1].key : null,
    cost: d.principal > 0 ? V.round(d.amount - d.principal, asset) : 0,
  };
  const rate = B.loanRate(d);
  if (rate != null) out.monthlyInterestRate = Math.round(rate * 10000) / 100;   // yüzde
  // Takipten önce ödenmiş: kredide (otomatik ya da elle) ve kendiliğinden ödenen kişisel borçta date'ten önceki taksitler
  const before = d.kind === "loan" || B.auto(d) ? items.filter(x => x.key < d.date).length : 0;
  if (before) out.paidBeforeDate = before;
  const who = personName(state, d.personId);
  const notes = [];
  notes.push(!(d.principal > 0) ? `No money changed hands on ${d.date} (principal 0): ${who}'s ${asset} balance does not change now`
    : B.side(d) === "debt" ? `${V.round(d.principal, asset)} ${asset} enters ${who}'s ${asset} balance on ${d.date}`
    : `${V.round(d.principal, asset)} ${asset} leaves ${who}'s ${asset} balance on ${d.date}`);
  const pre = before ? `the ${before} installment(s) before ${d.date} count as paid before` : "";
  if (B.auto(d)) {
    notes.push(`automatic: each installment counts as paid the day after its date (no pay_debt needed)${pre && `; ${pre}`}`);
  } else if (d.kind === "loan") {
    notes.push(`paid by hand: each installment is paid only when recorded with pay_debt (Ödendi; payments cover the earliest unpaid installment first); unpaid installments past their date are overdue${pre && `; ${pre}`}`);
  } else {
    notes.push(`repaid only when recorded with pay_debt (in parts too)${items.length ? "; unpaid installments past their date are overdue" : ""}`);
  }
  out.note = notes.join("; ") + ".";
  return out;
}

// Yeni ya da düzenlenen borç kaydı (app.js'teki borç formuyla aynı kurallar); base verilirse belirtilmeyen alanlar ondan
function buildDebt(state, args, today, base = null) {
  const type = args.type !== undefined ? typeArg(args.type) : base ? typeOf(base) : fail('type is required: "borrowed", "lent" or "loan".');
  const loan = type === "loan";
  const asset = args.asset !== undefined ? assetArg(args.asset) : base?.asset ?? homeOf(state);

  const party = args.party !== undefined ? text(args.party ?? "", "party") : base?.party ?? "";
  if (!loan && !party) fail(`party is required: who the money was ${type === "borrowed" ? "borrowed from" : "lent to"}.`);
  const desc = args.description !== undefined ? text(args.description ?? "", "description") : base?.desc ?? "";

  const date = args.date !== undefined ? args.date : base?.date ?? today;
  if (typeof date !== "string" || !validDate(date)) fail('date must be a valid date like "2026-10-18".');

  // Vade ya da ilk taksit; taksitler sonraki ayların aynı gününe düşer (kredide şart)
  let due = args.due_date !== undefined ? args.due_date : base?.due;
  if (due === null || due === "") due = undefined;
  if (due !== undefined && (typeof due !== "string" || !validDate(due))) fail('due_date must be a valid date like "2026-11-18".');
  if (loan && !due) fail("due_date (the first installment's date) is required for a loan.");
  const count = intArg(args.installments, "installments", 1, MAX_DEBT_COUNT, base?.count ?? (loan ? undefined : 1));
  if (count == null) fail("installments (number of monthly installments) is required for a loan.");
  if (count > 1 && !due) fail("due_date (the first installment's date) is required with installments.");

  let total = base?.amount;
  if (args.amount !== undefined) {
    const kind = args.amount_type ?? (loan ? "per_installment" : "total");
    if (!["total", "per_installment"].includes(kind)) fail('amount_type must be "total" or "per_installment".');
    const amount = amountArg(args.amount, asset);
    total = kind === "per_installment" ? V.round(amount * count, asset) : amount;
  }
  if (!(total > 0)) fail("amount is required.");
  if (!Number.isFinite(total)) fail("amount is too large.");

  // Ana para: date günü el değiştiren (borçta varlığa girer, alacakta çıkar); 0 = para hareketi yok (eski borç).
  // Verilmezse kişisel borçta toplam, kredide yok; düzenlemede toplama eşitse yeni toplamı izler.
  let principal;
  if (args.principal !== undefined) {
    const n = args.principal == null || typeof args.principal === "boolean" ? NaN : Number(args.principal);
    if (!Number.isFinite(n) || n < 0) fail("principal must be zero or a positive number (0 = no money changed hands on date).");
    principal = V.round(n, asset);
  } else if (base) {
    principal = base.principal > 0 && base.principal === base.amount ? total : base.principal ?? 0;
  } else {
    principal = loan ? 0 : total;
  }
  if (principal > total) fail(`principal (${principal}) must not be more than amount, the total to repay (${total}).`);

  // Ödeme modu: verilmezse kayıttaki (tür değişmediyse), yoksa türün varsayılanı (kredi otomatik, kişisel borç elle)
  const same = base && (base.kind === "loan") === loan;
  const autoPay = args.auto_pay !== undefined ? args.auto_pay : same ? (loan ? base.autoPay !== false : base.autoPay === true) : loan;
  if (typeof autoPay !== "boolean") fail("auto_pay must be true or false.");
  if (!loan && autoPay && !due) fail("auto_pay needs due_date: installments count as paid the day after their dates.");

  const person = args.person !== undefined ? findPerson(state, args.person)
    : (base?.personId && personById(state, base.personId)) || state.people[0];

  // Kapatma: kalan artık beklenmez (kredide sonraki taksitler düşer); null / "" yeniden açar
  let closed = base?.closed;
  if (args.closed !== undefined) {
    closed = args.closed === null || args.closed === "" ? undefined : args.closed;
    if (closed !== undefined && (typeof closed !== "string" || !validDate(closed))) fail('closed must be a date like "2026-10-18", or null to reopen.');
    if (closed > today) fail("closed must not be after today.");
  }
  if (closed && closed < date) fail(`closed must not be before the debt's date (${date}).`);

  // Kredinin (otomatik ya da elle) ve kendiliğinden ödenen borcun date'ten önceki taksitleri takipten önce ödenmiş sayılır;
  // o günlerde çekilen para da varlığa çoktan girmiştir: ana para ancak ilk taksitten önceki bir tarihte girilir (yoksa
  // özvarlık yanlış artar)
  if (principal > 0 && (loan || autoPay) && due && due < date) {
    fail(`principal can only be given when date (${date}) is on or before the first installment (${due}): earlier installments count as paid before date. For an existing loan or debt, leave principal out (or 0).`);
  }

  const d = { kind: loan ? "loan" : "person", personId: person.id };
  if (!loan) d.side = type === "borrowed" ? "debt" : "receivable";
  if (party) d.party = party;
  if (desc) d.desc = desc;
  d.asset = asset;
  d.amount = total;
  if (principal > 0) d.principal = principal;
  d.date = date;
  if (due) { d.due = due; d.count = count; }
  if (loan && !autoPay) d.autoPay = false;
  if (!loan && autoPay) d.autoPay = true;
  if (closed) d.closed = closed;
  return d;
}

// Kart payı (borc.js shares): owed eksiyse fazla ödemiştir (kullanıcı ona borçlu); payments silinebilir ödemeleri
function shareView(state, pid, s, today) {
  const k = B.known(state);
  return {
    personId: pid,
    person: personName(state, pid),
    owed: round(s?.remaining),
    dueNow: round(s?.dueNow),
    settled: round(s?.settled),
    nextPayment: s?.next ? { date: s.next.date, amount: round(s.next.amount) } : null,
    payments: k.settlements.filter(x => x.personId === pid && x.date <= today).map(x => paymentView(x, homeOf(state))),
  };
}

// Kartın borcu (borc.js cardDebt): debt ödenmemiş taksitler (elle modda ödenmemiş geçmiş ekstreler dahil), statement
// sıradaki ekstre, byPerson kişi payları (kapanmamış ekstrelerden; toplamı borçtur); credit fazla ödenmiş kartta artı
// bakiye (alacak). Takipte autoPay ödeme modu; elle modda unpaid / overdue ve ekstreler; kaydedilen kart ödemeleri
// (silinebilir)
function cardDebtView(state, c, today) {
  const v = {
    cardId: c.card.id, card: c.card.name, tracked: c.tracked, since: c.since, debt: round(Math.max(0, c.total)),
    statement: statementView(c), byPerson: byName(state, c.byPerson, personName),
  };
  if (c.credit > EPS) v.credit = round(c.credit);
  if (c.tracked) v.autoPay = !c.manual;
  if (manualNow(c, today)) {
    Object.assign(v, {
      manualSince: c.manualFrom, unpaid: round(c.unpaid), overdue: round(c.overdue), overdueSince: c.overdueSince,
      statements: statementsView(c, today),
    });
    if (c.revolving) v.revolving = revolvingView(c);
  } else if (c.manual) v.manualSince = c.manualFrom;   // elle mod yarın başlıyor
  const payments = cardPaysView(state, c.card);
  if (payments.length) v.payments = payments;
  return v;
}

// Ekstre takibi: track_statements false → takip dışı; true ya da track_since → takipte, track_since'tan (verilmezse
// bugünden; zaten takipteyse başlangıcı korunur). İkisi de verilmezse karttaki değerler kalır (buildCard yeniden kurar).
// Takibe giren kartta bugün tarihli ödeme varsa (borc.js cardPaidToday) varsayılan başlangıç yarındır: bugünkü ödeme,
// ödediği ekstreyle birlikte takipten önce kalır (bugünden başlasa sonraki ekstreleri kapatırdı).
function trackingArgs(state, args, cur, today) {
  const on = args.track_statements, since = args.track_since;
  if (on !== undefined && typeof on !== "boolean") fail("track_statements must be true or false.");
  if (since !== undefined) {
    if (typeof since !== "string" || !validDate(since)) fail('track_since must be a valid date like "2026-10-01".');
    if (since > today) fail("track_since must not be after today.");
    if (on === false) fail("track_since needs tracking on: leave out track_statements or pass true.");
  }
  const keep = { ...(cur.trackSince && { trackSince: cur.trackSince }), ...(cur.trackOff === true && { trackOff: true }) };
  if (on === false) return { ...keep, trackOff: true };
  const start = B.cardPaidToday(state, cur, today) ? T.addDays(today, 1) : today;
  if (on === true || since !== undefined) return { trackSince: since ?? (B.tracked(cur) && cur.trackSince ? cur.trackSince : start) };
  return keep;
}

// Ödeme modu (auto_pay; verilmezse kartınki kalır). false → elle: manualSince bugün; aynı çağrıda takip açılıyor ya da
// track_since değişiyorsa takibin başladığı gün (o günden sonraki ekstreler Ödendi bekler). Kartta bugün tarihli ödeme
// varsa elle mod yarın başlar (borc.js cardPaidToday): bugünden başlasa o güne kadar ödenmiş sayılan ekstrelerde erimiş
// ödeme ikinci kez düşerdi; yarından başlayınca bugün otomatikteki hâliyle aynıdır. true → otomatik: manualSince silinir; kaydedilen ödemelerin bir kısmı sayılmaz olacaksa (önceki
// ekstrelerde eriyip bakiyeyi değiştirirdi; borc.js cardPrepaid, takibe girecek kartta) engellenir. Takip dışı kart elle
// modunu korur (uygulamadaki gibi): takip kapalıyken otomatiğe dönülmez, ön ödeme denetimi atlanmasın.
// v: diğer alanları işlenmiş yeni kart. → { trackSince?, manualSince? }
function payModeArgs(state, args, cur, v, today) {
  const auto = args.auto_pay;
  if (auto !== undefined && typeof auto !== "boolean") fail("auto_pay must be true or false.");
  const manual = B.manual(cur);
  if (auto === undefined || auto === !manual) return manual ? { manualSince: cur.manualSince } : {};
  if (auto === false) {
    if (!B.tracked(v)) fail("auto_pay false needs the card's statements tracked: leave out track_statements or pass true.");
    const restart = !B.tracked(cur) || v.trackSince !== cur.trackSince;
    const since = restart && v.trackSince ? v.trackSince : B.cardPaidToday(state, cur, today) ? T.addDays(today, 1) : today;
    return { ...(!v.trackSince && { trackSince: today }), manualSince: since };
  }
  if (!B.tracked(v)) {
    fail(`auto_pay true needs the card's statements tracked: ${cur.name} stays paid by hand while not tracked. Leave out auto_pay, or turn tracking on in the same call (track_statements true or track_since) to switch back to automatic.`);
  }
  const lost = B.cardPrepaid(state, { ...v, manualSince: cur.manualSince }, today);
  if (lost > EPS) {
    const payer = personName(state, state.people[0]?.id);
    // Erken ödenen (son ödeme günü gelmemiş ekstreler için) kısım; yoksa engel son ödeme günü bugün olan ekstreye yapılan
    // ödemeden: otomatikte o ekstre ancak yarın ödenmiş sayılır (uygulamadaki prepaidText gibi)
    const cs = B.cardState(state, { ...v, manualSince: cur.manualSince }, today);
    const ahead = cs.deduction - cs.statements.filter(x => x.key <= today).reduce((t, x) => t + x.amount - (x.carryIn || 0), 0);
    if (ahead <= EPS) {
      fail(`${cur.name} can't go back to automatic today: on automatic its statement due today counts as paid only tomorrow, so ${round(lost)} ${homeOf(state)} of the card payments recorded for it would not count today, raising ${payer}'s lira balance by that much for today. Switch tomorrow; don't delete the payment.`);
    }
    fail(`${cur.name} can't go back to automatic yet: ${round(ahead)} ${homeOf(state)} was paid ahead for statements not due yet, and on automatic ${round(lost)} ${homeOf(state)} of its recorded card payments would stop counting until those due days pass (statements count as paid on their own and payments only count beyond them), raising ${payer}'s lira balance by that much. Delete or reduce the payment made ahead by ${round(ahead)} ${homeOf(state)} (delete_debt_payment; ids in list_cards / list_debts cards payments), or switch the day after the due day of the last statement it pays.`);
  }
  return {};
}

// ---------- Şema yardımcıları ----------
const S = {
  str: description => ({ type: "string", description }),
  int: (description, minimum, maximum) => ({ type: "integer", description, minimum, maximum }),
  num: description => ({ type: "number", description }),
  bool: description => ({ type: "boolean", description }),
  month: description => ({ type: "string", pattern: "^\\d{4}-(0[1-9]|1[0-2])$", description }),
  date: description => ({ type: "string", pattern: "^\\d{4}-\\d{2}-\\d{2}$", description }),
};
const obj = (properties = {}, required = []) => ({ type: "object", properties, required, additionalProperties: false });

const REPEAT_FIELDS = {
  repeat: S.int("Repetition: 1 = once (default), N = N times, 0 = no end (e.g. rent, subscription, salary).", 0, 600),
  repeat_every: S.int("Repeat once every N units (default 1), e.g. 2 with repeat_unit week = every 2 weeks.", 1, 99),
  repeat_unit: { type: "string", enum: ["day", "week", "month"], description: 'Unit of repeat_every. Default "month" (same day of month as date; shorter months use their last day).' },
  repeat_until: { type: ["string", "null"], pattern: "^\\d{4}-\\d{2}(-\\d{2})?$", description: 'End of a repeating one: the last time is on or before this date (YYYY-MM-DD) or in this month (YYYY-MM). Stop it from now on: today\'s date (the times already passed stay). Stop after a month: that month.  A later month makes it go on until then. Nothing left by then: delete it instead.' },
};
const PURCHASE_FIELDS = {
  description: S.str("What was bought (shown as the purchase title)."),
  amount: S.num("Amount in the purchase's asset (TRY unless asset is given). The purchase total, unless amount_type is per_installment."),
  amount_type: { type: "string", enum: ["total", "per_installment"], description: 'How to read amount. Default "total".' },
  installments: S.int("Number of installments (taksit), 1 = single payment (peşin).", 1, MAX_COUNT),
  date: S.date("Purchase date, YYYY-MM-DD. Decides which statement (ekstre) it falls into."),
  card: { type: ["string", "null"], description: 'Card id, name or last 4 digits; "nakit" (or null) for cash / debit card.' },
  person: S.str("Person id or name the purchase belongs to."),
  category: {
    type: ["string", "null"], enum: [...K.CATEGORIES.map(c => c.id), null],
    description: `Spending category: ${K.CATEGORIES.map(c => `${c.id} = ${c.name} (${c.hint})`).join("; ")}. null removes it. Omit on add to reuse the category the user gave the same merchant before.`,
  },
  asset: { type: "string", description: 'What the purchase is paid in: the account currency (default; the currency field of the answers, TRY in Turkey), another currency code (USD, EUR, GBP…) or GAU (grams of gold). Purchases in another currency are paid at once in cash from that asset (card "nakit", installments 1).' },
  bnpl: { type: ["string", "null"], enum: [...T.BNPL, null], description: 'Buy now, pay later provider ("Pay in 4"), only the providers offered in the account\'s country (the enum; "other" for any other provider). installments payments (default: the provider\'s plan, Pay in 4 = 4; 2–12), the first on date, then at the provider\'s interval (Pay in 4: every 2 weeks), from the card (each payment goes on the statement of its own date) or cash. What is not paid yet is owed to the provider (list_debts bnpl). null turns it back into a regular purchase. Affirm\'s monthly plans are loans (add_debt) or regular card installments.' },
  bonus: { type: ["string", "null"], enum: ["once", "twice", null], description: 'Bonus payment (ボーナス払い; accounts in Japan only), on a credit card: "once" = the whole amount on the card\'s due day in its next bonus month (ボーナス一括払い; the summer bonus is paid in August, winter in January, unless the card\'s bonus_months differ), "twice" = half on each of the next two bonuses (ボーナス2回払い). The bonus is the first one whose month is at least 2 months after the purchase\'s statement cutoff (cutoff on the 15th: bought up to Jun 15 → August, Jun 16 – Nov 15 → January). Usually interest-free. Leave out installments. null turns it back into a regular payment.' },
  tags: { type: ["array", "null"], items: { type: "string", maxLength: Tb.TAG_LEN }, maxItems: Tb.MAX_TAGS, description: `Tags (etiketler): free names that group the purchases of one event or project across cards, people, categories and months, e.g. ["Maldivler"] for a trip or ["Düğün"] for a wedding (tag_summary). At most ${Tb.MAX_TAGS}, each up to ${Tb.TAG_LEN} characters, no commas. Case doesn't matter: an existing tag is reused with its spelling. On update the list replaces the old one (omit to keep it; null removes all; tag_purchases adds or removes one tag).` },
  ...REPEAT_FIELDS,
};
const CARD_FIELDS = {
  name: S.str("Card name, e.g. bank name."),
  limit: S.num("Credit limit in TRY (0 = unknown)."),
  cutoff_day: S.int("Statement cutoff day of month (hesap kesim günü).", 1, 31),
  due_day: S.int("Payment due day of month (son ödeme günü).", 1, 31),
  last4: S.str('Last 4 digits of the card (used to match bank e-mails). "" removes it.'),
  apr: { type: ["number", "null"], minimum: 0, maximum: 100, description: "Annual interest rate (APR, %), only in countries where card balances are carried with interest (revolving credit): on a card paid by hand (auto_pay false), what is left of a statement after its due day carries to the next statement with monthly interest (APR / 12), and is overdue only if less than the minimum payment was paid. On automatic cards (paid in full) it has no effect. null removes it. Changing it recomputes interest since paying by hand started." },
  bonus_months: { type: ["array", "null"], items: { type: "integer", minimum: 1, maximum: 12 }, minItems: 2, maxItems: 2, description: "Bonus payment months of the card (accounts in Japan only): [summer, winter], default [8, 1] (August and January). Purchases with bonus are paid on the card's due day in these months. null resets to the default." },
  auto_pay: S.bool("Payment mode of the tracked card's statements. true (default) = each statement counts as paid the day after its due day; false = paid by hand: a statement stays owed until marked paid with pay_debt card=… (Ödendi) and shows as overdue after its due day. Switching to false applies from today (from track_since when tracking starts or track_since changes in the same call: statements since then are unpaid until marked paid); on a day a card payment is dated it starts tomorrow instead (the card stays automatic today). Switching back to true counts unpaid past statements as paid; it fails while recorded card payments would stop counting (payments for statements not past their due day yet: on a statement's due day switch the next day; for payments made ahead, delete them or wait until the day after those due days) and while the card is not tracked (an untracked card keeps its mode)."),
};

const ASSET = { type: "string", description: "A currency code (TRY, USD, EUR, GBP…; the account currency is the default) or GAU (gold, in grams)." };
const ENTRY_ASSET = { type: "string", description: "TRY (Turkish lira), USD, EUR, GAU (gold, in grams), a TEFAS fund as FON:<code> (e.g. FON:AFT; search_market finds codes by name) or a Borsa İstanbul stock as BIST:<ticker> (e.g. BIST:THYAO)." };
const ENTRY_FIELDS = {
  asset: ENTRY_ASSET,
  direction: { type: "string", enum: ["in", "out"], description: '"in" = money / gold received or bought, fund / stock units bought (giriş, alış), "out" = spent, sold or given (çıkış, satış).' },
  amount: S.num("Positive amount in the asset's own unit (lira, dollars, euros, grams of gold; for a fund or stock the number of units)."),
  description: S.str("What it is, e.g. Maaş, altın alımı. Optional for a fund or stock trade."),
  price: { type: ["number", "null"], description: "Fund / stock: TRY per unit at the trade (for profit / loss); default the current price when date is today. USD / EUR / gold (one-off entries): the rate in TRY when bought or sold for TRY; default the current rate with settle true and date today. null removes it." },
  settle: { type: "boolean", description: "The trade amount (amount × price) leaves the person's TRY balance on a buy (in) and enters it on a sale (out): a transfer, not income or spending. Funds / stocks: default true when there is a price; false for units already held or paid from outside the app. USD / EUR / gold: default false (an inflow is income, e.g. a salary in dollars); true when the user bought them with lira (in) or sold them for lira (bozdurma, out)." },
  date: S.date("Date, YYYY-MM-DD. For a repeating entry, the date of the first time."),
  person: S.str("Person id or name."),
  ...REPEAT_FIELDS,
};
const DEBT_FIELDS = {
  type: { type: "string", description: '"borrowed" = the user borrowed money from someone (borç aldım), "lent" = the user lent money to someone (borç verdim; a receivable, alacak), "loan" = a bank loan (kredi). The Turkish names work too.' },
  party: S.str("Who: the one the money was borrowed from / lent to (free text, need not be one of the people); for a loan the bank (optional)."),
  amount: S.num("Amount in the debt's asset: the total to repay, unless amount_type is per_installment."),
  amount_type: { type: "string", enum: ["total", "per_installment"], description: 'How to read amount. Default "total", for a loan "per_installment" (the monthly installment).' },
  installments: S.int("Number of monthly installments, the first on due_date. Default 1 for borrowed / lent; required for a loan.", 1, MAX_DEBT_COUNT),
  due_date: S.date("Due date (vade) of a single repayment, or the first installment's date; later installments fall on the same day of the following months. Required for a loan and with installments; leave out for no due date."),
  auto_pay: S.bool("Payment mode. true = each installment counts as paid the day after its date (no pay_debt needed; borrowed / lent need due_date); false = paid only when recorded with pay_debt (Ödendi), unpaid installments past their date show as overdue. Default: true for a loan, false for borrowed / lent. It cannot change once a loan has an installment between its date and today, or a borrowed / lent debt has an installment before today."),
  principal: S.num("Money that changed hands on date, in the debt's asset: it enters the owner's balance (borrowed, loan) or leaves it (lent). 0 = no money moved now (an older debt already reflected in the balances). Default: amount for borrowed / lent; none for a loan — pass what the bank paid out for a new loan (amount minus principal is interest and fees)."),
  date: S.date("When the debt starts (money changed hands), YYYY-MM-DD. A later date than today = not started yet. Loan installments before it count as paid before."),
  asset: { ...ASSET, description: "What the debt is in: TRY (default), USD, EUR or GAU (grams of gold). Its payments are in the same asset." },
  person: S.str("Whose debt it is (person id or name): whose asset balance it affects."),
  description: S.str("Optional note, e.g. what the money was for."),
};

const READ = { readOnlyHint: true, openWorldHint: false };
const WRITE = { readOnlyHint: false, destructiveHint: false, openWorldHint: false };
const DESTROY = { readOnlyHint: false, destructiveHint: true, openWorldHint: false };

// ---------- Araçlar ----------
export const TOOLS = [
  // ── Özet / akış ──
  {
    name: "get_overview",
    title: "Overview (Özet)",
    description: "Dashboard summary like the app's Özet tab: amount due in the month, next month's total, remaining total, the next upcoming payments, per-person and per-card figures (card and cash purchases; in the month totals card statements count on their due day whatever the payment mode; cards not counted — track_statements false — are left out). upcomingPayments (the first 5, or upcoming): on a card paid by hand (auto_pay false) only what is not paid yet of each statement (covered = the part already paid; statements paid or paid ahead are left out; manual: true), and its unpaid statements past their due day come first with late: true; cash payments have cash: true; a card's nextPayment likewise. Debt and loan installments the user pays are separate, under debts (in TRY; upcoming in their own asset); debts.unpaidCardStatements lists cards paid by hand with statements past or at their due day not yet marked paid (pay_debt card=…). progress (current month only): paid and left of dueThisMonth and the next day something is due; lastInstallmentMonth: the month the last installment is paid, repeating purchases without an end (rent, subscriptions) left out.",
    inputSchema: obj({
      month: S.month("Month to summarize, YYYY-MM. Default: current month."),
      upcoming: { type: "integer", minimum: 1, maximum: 100, description: `How many upcoming payments to list (default ${UPCOMING}).` },
    }),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const today = ctx.today;
      const start = monthArg(args.month, "month", today);
      const limit = Number.isInteger(args.upcoming) ? Math.min(Math.max(args.upcoming, 1), 100) : UPCOMING;
      const last = lastPaymentIndex(state, today);
      const end = Math.min(last, start + MAX_MONTHS - 1);
      const months = end >= start ? cashflow(state, start, end, today) : [];
      const at = idx => months.find(m => m.idx === idx);
      const endless = knownPurchases(state).some(p => T.assetOf(p, homeOf(state)) === homeOf(state) && T.endless(p) && !(cardById(state, p.cardId) && !B.tracked(cardById(state, p.cardId))));
      const thisMonth = at(start);

      // Sıradaki ödemeler (app.js renderUpcoming gibi): elle ödenen kartın ekstreleri borc.js'ten (ödenmiş ya da önceden
      // ödenmiş olan düşer, kapanmamış kısmı; ödenmemiş geçmiş ekstre late ile en üstte), diğerleri akıştaki ödemeler
      const from = T.parseDate(today).idx, until = upcomingUntil(today);
      const events = last >= from
        ? cashflow(state, from, Math.min(last, from + 24), today).flatMap(m => m.events).filter(e => !e.ignored)   // hesaba katılmayan kart yok
        : [];
      const manual = new Map(state.cards.map(c => [c.id, manualStatements(state, c, today, until)]).filter(([, m]) => m));
      const upcoming = [
        ...events.filter(e => e.date >= today && !(manual.has(e.cardId) && e.date >= manual.get(e.cardId).manualFrom))
          .map(ev => ({ date: ev.date, view: { ...eventView(state, ev, { items: false }), ...(!ev.cardId && { cash: true }) } })),
        // manual: elle ödenen kartın ekstresi (günü geçince ödenmiş sayılmaz, gecikir)
        ...[...manual].flatMap(([id, m]) => m.due.map(x => ({ date: x.key, late: x.state === "late", view: { ...cardDueView(state, cardById(state, id), x), manual: true } }))),
      ].sort((a, b) => (b.late ? 1 : 0) - (a.late ? 1 : 0) || a.date.localeCompare(b.date)).slice(0, limit);
      return {
        today,
        month: T.monthKey(start),
        dueThisMonth: round(thisMonth?.total),
        dueThisMonthByPerson: byName(state, thisMonth?.byPerson ?? {}, personName),
        dueThisMonthByCard: byName(state, thisMonth?.byCard ?? {}, cardKeyName),
        nextMonth: { month: T.monthKey(start + 1), total: round(at(start + 1)?.total) },
        remainingTotal: round(months.reduce((s, m) => s + m.total, 0)),
        // Süresiz tekrarlayan (hesaba katılan) harcama varsa ödemeler bitmez: null, endless true
        lastPaymentMonth: endless ? null : (m => (m ? T.monthKey(m.idx) : null))([...months].reverse().find(m => m.total > EPS)),
        ...(endless && { endless: true }),
        // Taksitlerin bittiği ay: süresiz tekrarlar (kira, abonelik) sayılmadan (icgoru.js lastInstallment)
        lastInstallmentMonth: I.lastInstallment(state, today),
        // İçinde bulunulan ayda ödenenler ve kalan (Özet'teki ilerleme; icgoru.js progress)
        ...(start === from && (({ paid, left, next }) => ({ progress: { paid, left, next } }))(I.progress(state, today))),
        upcomingPayments: upcoming.map(x => x.view),
        people: state.people.map(p => ({
          name: p.name,
          dueThisMonth: round(thisMonth?.byPerson[p.id]),
          remaining: round(months.reduce((s, m) => s + (m.byPerson[p.id] || 0), 0)),
        })),
        cards: state.cards.map(c => {
          const v = cardView(state, c, today);
          const t = v.tracking;
          return {
            name: v.name, used: v.used, available: v.available, nextPayment: v.nextPayment,
            ...(t && { autoPay: t.autoPay }), ...(t && !t.autoPay && { unpaid: t.unpaid, overdue: t.overdue }),
          };
        }),
        debts: await debtsDue(state, today, start, ctx),
        currency: homeOf(state),
      };
    },
  },
  {
    name: "get_cashflow",
    title: "Cash flow (Akış)",
    description: "Month-by-month payment plan like the app's Akış tab: for each month the total, totals per person and per card, and each payment (date + card) with the installments in it. Statements of a card not counted (track_statements false, e.g. a spouse's card) are listed with notCounted: true and left out of the totals.",
    inputSchema: obj({
      from_month: S.month("First month, YYYY-MM. Default: current month."),
      months: S.int("How many months to return (default 12).", 1, MAX_MONTHS),
      person: S.str("Only this person's payments (id or name)."),
      include_items: S.bool("Include the installments inside each payment (default true)."),
    }),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const start = monthArg(args.from_month, "from_month", ctx.today);
      const count = intArg(args.months, "months", 1, MAX_MONTHS, 12);
      const people = args.person !== undefined ? [findPerson(state, args.person)] : state.people;
      const months = cashflow(state, start, start + count - 1, ctx.today, people);
      const items = args.include_items !== false;
      return {
        months: months.map(m => ({
          month: T.monthKey(m.idx),
          total: round(m.total),
          byPerson: byName(state, m.byPerson, personName),
          byCard: byName(state, m.byCard, cardKeyName),
          payments: m.events.map(ev => ({ ...eventView(state, ev, { items }), ...(ev.ignored && { notCounted: true }) })),
        })),
        currency: homeOf(state),
      };
    },
  },

  // ── Harcamalar ──
  {
    name: "list_purchases",
    title: "List purchases (Harcamalar)",
    description: "Purchases with installment progress, remaining amount and next payment. Defaults to active (still being paid) purchases.",
    inputSchema: obj({
      status: { type: "string", enum: ["active", "done", "all"], description: 'Default "active".' },
      person: S.str("Only this person's purchases (id or name)."),
      card: { type: ["string", "null"], description: 'Only this card (id, name or last 4); "nakit" for cash.' },
      search: S.str("Case-insensitive text to look for in the description."),
      category: { ...PURCHASE_FIELDS.category, description: 'Only this category (id); null = purchases without a category.' },
      tag: S.str("Only purchases with this tag (case doesn't matter)."),
      from: S.date("Only purchases made on or after this date, YYYY-MM-DD (purchase date; undated imported records are left out)."),
      to: S.date("Only purchases made on or before this date, YYYY-MM-DD."),
      kind: { type: "string", enum: PURCHASE_KINDS, description: 'Only this kind: "installment" (2+ monthly installments), "single" (one payment), "repeat" (recurring), "bnpl" (Pay in 4) or "bonus" (bonus payment, Japan).' },
      sort: { type: "string", enum: Object.keys(PURCHASE_SORTS), description: 'Order: "next_payment" (default; soonest first), "added" (when it was entered; newest first), "date" (purchase date; newest first) or "amount" (largest first).' },
      order: { type: "string", enum: ["asc", "desc"], description: 'Reverse the default direction of sort: "asc" = oldest / smallest / soonest first, "desc" = newest / largest / latest first.' },
      limit: S.int("Maximum number of purchases (default 100).", 1, 1000),
    }),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const status = args.status ?? "active";
      if (!["active", "done", "all"].includes(status)) fail('status must be "active", "done" or "all".');
      const kind = args.kind ?? null;
      if (kind !== null && !PURCHASE_KINDS.includes(kind)) fail(`kind must be one of ${PURCHASE_KINDS.join(", ")}.`);
      const sort = args.sort ?? "next_payment";
      if (!PURCHASE_SORTS[sort]) fail(`sort must be one of ${Object.keys(PURCHASE_SORTS).join(", ")}.`);
      const order = args.order ?? (sort === "next_payment" ? "asc" : "desc");
      if (order !== "asc" && order !== "desc") fail('order must be "asc" or "desc".');
      const person = args.person !== undefined ? findPerson(state, args.person) : null;
      const card = args.card !== undefined ? findCard(state, args.card) : undefined;
      const q = args.search ? T.normalize(args.search) : "";
      const category = args.category !== undefined ? categoryArg(args.category) : undefined;
      const tag = args.tag !== undefined && args.tag !== null ? Tb.tagKey(args.tag) : null;
      for (const k of ["from", "to"]) if (args[k] != null && !validDate(args[k])) fail(`${k} must be a date like "2026-03-10".`);
      const from = args.from ?? null, to = args.to ?? null;
      // Eklenme sırası: veri dizisindeki yer (yeni harcama sona eklenir; eşitlemede tablolar oluşturulma sırasıyla gelir)
      const added = new Map(state.installments.map((p, i) => [p.id, i]));
      const dir = order === "asc" ? 1 : -1;
      const all = knownPurchases(state)
        .filter(p => category === undefined || (category ? p.category === category : !K.valid(p.category)))
        .filter(p => !person || p.personId === person.id)
        .filter(p => card === undefined || (card ? p.cardId === card.id : !cardById(state, p.cardId)))
        .filter(p => !q || T.normalize(p.desc).includes(q))
        .filter(p => !kind || purchaseKind(p, state) === kind)
        .filter(p => !tag || (Tb.tags(p.tags) || []).some(t => Tb.tagKey(t) === tag))
        .filter(p => (!from && !to) || (p.date && (!from || p.date >= from) && (!to || p.date <= to)))
        .map(p => purchaseView(state, p, ctx.today))
        .filter(v => status === "all" || v.status === status)
        .sort((a, b) => dir * PURCHASE_SORTS[sort](a, b, added)
          || (b.lastPaymentDate ?? "").localeCompare(a.lastPaymentDate ?? "")
          || a.description.localeCompare(b.description, "tr"));
      const limit = intArg(args.limit, "limit", 1, 1000, 100);
      return { count: all.length, purchases: all.slice(0, limit), currency: homeOf(state) };
    },
  },
  {
    name: "get_purchase",
    title: "Get purchase",
    description: "One purchase with its full payment schedule (every installment's date and amount).",
    inputSchema: obj({ id: S.str("Purchase id.") }, ["id"]),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      return purchaseView(state, findPurchase(state, args.id), ctx.today, { schedule: true });
    },
  },
  {
    name: "add_purchase",
    title: "Add purchase",
    description: "Add a single or installment purchase — also any spending paid in cash from the user's assets (lira, dollars, euros or gold). In Japan a card purchase can also be a bonus payment (bonus: ボーナス払い, paid with the summer / winter bonus). Payment dates are computed from the card's cutoff and due days: a purchase up to and including the cutoff day goes into that month's statement, installments fall into following statements one month apart; cash is paid on the purchase day and deducted from that asset's balance. With repeat it recurs (every N days / weeks / months), each time as its own purchase on that card. Use dry_run to preview the schedule first.",
    inputSchema: obj({
      ...PURCHASE_FIELDS,
      date: S.date("Purchase date, YYYY-MM-DD. Default: today."),
      card: { ...PURCHASE_FIELDS.card, description: PURCHASE_FIELDS.card.description + " Default: the only card if there is exactly one, cash if there is none; required when there are several." },
      person: S.str("Person id or name. Default: the first person."),
      dry_run: S.bool("Only compute and return the payment preview, do not save."),
    }, ["description", "amount"]),
    annotations: WRITE,
    async run(args, ctx) {
      const make = state => {
        const { personId, p } = buildPurchase(state, args, ctx.today, null, ctx);
        return { id: uid(), personId, ...p };
      };
      if (args.dry_run) {
        const state = await ctx.load();
        const p = make(state);
        return { saved: false, purchase: purchaseView(state, p, ctx.today, { schedule: true }), preview: preview(state, p) };
      }
      return ctx.mutate(state => {
        const p = make(state);
        state.installments.push(p);
        return { saved: true, purchase: purchaseView(state, p, ctx.today), preview: preview(state, p) };
      });
    },
  },
  {
    name: "update_purchase",
    title: "Update purchase",
    description: "Change fields of a purchase; omitted fields stay as they are. Changing installments keeps the total unless amount is given too. To stop a repeating purchase (rent, subscription) from now on or after a month, pass repeat_until (today's date, or the month YYYY-MM); to change it only from a date on (rent raised from January) pass from_date: the answer's purchase is the new one from that date, previous the old one up to then. To skip just one time use skip_repeat. In Japan, bonus switches a card purchase to bonus payment (once / twice) or back (null).",
    inputSchema: obj({ id: S.str("Purchase id."), from_date: S.date("Change only from this date on (bu tarihten itibaren), for a repeating one: the times before it keep the old values, a new repeating one with the changes starts at its first time on or after this date (the rest of the times, skipped ones too). E.g. a raise: amount and from_date. Without it a change applies to every time, past ones too."), ...PURCHASE_FIELDS }, ["id"]),
    annotations: { ...WRITE, idempotentHint: true },
    async run(args, ctx) {
      return ctx.mutate(state => {
        const cur = findPurchase(state, args.id);
        const sp = args.from_date !== undefined ? splitArgs(cur, args) : null;
        if (sp?.old) {
          const { personId, p } = buildPurchase(state, args, ctx.today, sp.base, ctx);
          const next = { id: uid(), personId, ...p };
          const i = state.installments.findIndex(x => x.id === cur.id);
          state.installments.splice(i, 1, sp.old, next);
          return { saved: true, purchase: purchaseView(state, next, ctx.today), previous: purchaseView(state, sp.old, ctx.today), preview: preview(state, next) };
        }
        const { personId, p } = buildPurchase(state, args, ctx.today, sp?.base ?? cur, ctx);
        const next = { id: cur.id, personId, ...p };
        state.installments = state.installments.map(x => (x.id === cur.id ? next : x));
        return { saved: true, purchase: purchaseView(state, next, ctx.today), preview: preview(state, next) };
      });
    },
  },
  {
    name: "delete_purchase",
    title: "Delete purchase",
    description: "Permanently delete a purchase and all of its installments.",
    inputSchema: obj({ id: S.str("Purchase id.") }, ["id"]),
    annotations: { ...DESTROY, idempotentHint: true },
    async run(args, ctx) {
      return ctx.mutate(state => {
        const p = findPurchase(state, args.id);
        state.installments = state.installments.filter(x => x.id !== p.id);
        return { deleted: { id: p.id, description: p.desc } };
      });
    },
  },

  // ── Etiketler (icgoru.js tagList, tagSummary; tablo.js tagPurchases, renameTag) ──
  {
    name: "tag_summary",
    title: "Tags (Etiketler)",
    description: "What a tag (e.g. a trip) cost in total: every installment of its purchases (future ones included; a recurring purchase's occurrences up to today), how much is paid and left and the last payment date, the purchase dates, amounts per currency (foreign currency at today's rate), the split by category and person, payments month by month (paid / left), and its purchases. Without tag: every tag with its number of purchases, total and dates, most recently used first.",
    inputSchema: obj({ tag: S.str("The tag (case doesn't matter). Omit to list all tags.") }),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const home = homeOf(state);
      const key = args.tag != null && args.tag !== "" ? Tb.tagKey(args.tag) : null;
      const foreign = state.installments.some(p => (Tb.tags(p.tags) || []).some(t => !key || Tb.tagKey(t) === key) && T.assetOf(p, home) !== home);
      const rates = foreign ? (await ratesOrNull(ctx))?.rates : null;
      if (!key) {
        const tags = I.tagList(state, ctx.today, rates).map(t => ({
          tag: t.name, purchases: t.count, total: t.total, firstPurchase: t.first, lastPurchase: t.last, ...(t.missing && { missingRates: true }),
        }));
        return { count: tags.length, tags, currency: home };
      }
      const s = I.tagSummary(state, args.tag, ctx.today, rates);
      // Etiketli harcama kalmadıysa boş rapor (iPhone'da açık rapor kapanır; asistan purchases 0'dan anlar)
      if (!s) {
        return { tag: Tb.tagName(args.tag), purchases: 0, total: 0, paid: 0, left: 0, lastPayment: null, firstPurchase: null, lastPurchase: null,
          byCurrency: [], byCategory: [], byPerson: [], byMonth: [], list: [], currency: home };
      }
      const split = rows => rows.map(r => ({ id: r.id, name: r.name, amount: r.value, share: Math.round(r.share * 1000) / 1000 }));
      return {
        tag: s.name, purchases: s.count, total: s.total, paid: s.paid, left: s.left, lastPayment: s.lastPayment,
        firstPurchase: s.first, lastPurchase: s.last, byCurrency: s.assets, byCategory: split(s.categories), byPerson: split(s.people),
        byMonth: s.months,
        list: s.purchases.map(p => ({
          id: p.id, description: p.desc, date: p.date, asset: p.asset, amount: p.amount, value: p.value, left: p.left,
          category: p.category, person: personName(state, p.personId), card: cardById(state, p.cardId)?.name ?? "Nakit",
        })),
        ...(s.missing && { missingRates: s.missing }),
        currency: home,
      };
    },
  },
  {
    name: "tag_purchases",
    title: "Tag purchases",
    description: `Add a tag to purchases or take it off — by id, or every purchase made in a date range (e.g. a trip's days, tagged after it). Other tags on the purchases stay; a purchase has at most ${Tb.MAX_TAGS} tags. Case doesn't matter: an existing tag is reused with its spelling.`,
    inputSchema: obj({
      tag: S.str("The tag."),
      add: { type: "array", items: { type: "string" }, description: "Ids of purchases to tag (list_purchases finds them)." },
      remove: { type: "array", items: { type: "string" }, description: "Ids of purchases to take the tag off." },
      from: S.date("Also tag every purchase made from this date, YYYY-MM-DD (with to)."),
      to: S.date("…up to and including this date."),
    }, ["tag"]),
    annotations: { ...WRITE, idempotentHint: true },
    async run(args, ctx) {
      const ids = args.add ?? [], remove = args.remove ?? [];
      if (!Array.isArray(ids) || !Array.isArray(remove)) fail("add and remove must be lists of purchase ids.");
      const range = args.from != null || args.to != null;
      if (range && !(validDate(args.from) && validDate(args.to) && args.from <= args.to)) fail('from and to must be dates like "2026-03-03" and "2026-03-10", from not after to.');
      if (!ids.length && !remove.length && !range) fail("Pass purchase ids in add or remove, or a date range (from, to).");
      return ctx.mutate(state => {
        for (const id of [...ids, ...remove]) findPurchase(state, id);
        const add = [...ids, ...(range ? state.installments.filter(p => p.date && p.date >= args.from && p.date <= args.to).map(p => p.id) : [])];
        const r = Tb.tagPurchases(state.installments, args.tag ?? "", add) ?? fail("tag is required.");
        const key = Tb.tagKey(r.name), removed = [];
        state.installments = r.installments.map(p => {
          const cur = Tb.tags(p.tags);
          if (!remove.includes(p.id) || !cur || !cur.some(t => Tb.tagKey(t) === key)) return p;
          removed.push(p.id);
          const { tags: _, ...rest } = p;
          const next = cur.filter(t => Tb.tagKey(t) !== key);
          return next.length ? { ...rest, tags: next } : rest;
        });
        const view = id => { const p = state.installments.find(x => x.id === id); return { id, description: p.desc, tags: Tb.tags(p.tags) ?? [] }; };
        return {
          saved: r.added.length + removed.length > 0, tag: r.name, added: r.added.map(view), removed: removed.map(view),
          ...(r.full.length && { full: r.full.map(view) }),
        };
      });
    },
  },
  {
    name: "rename_tag",
    title: "Rename, merge or delete a tag",
    description: "Rename a tag on every purchase that has it. If the new name is another existing tag (case doesn't matter), the two are merged into it (e.g. \"maldiv\" into \"Maldivler\"). An empty new_name deletes the tag from every purchase (the purchases stay).",
    inputSchema: obj({ tag: S.str("The tag."), new_name: S.str("The new name, an existing tag to merge into, or \"\" to delete the tag.") }, ["tag", "new_name"]),
    annotations: { ...WRITE, idempotentHint: true },
    async run(args, ctx) {
      return ctx.mutate(state => {
        const r = Tb.renameTag(state.installments, args.tag ?? "", args.new_name ?? "");
        if (!r.changed) fail(`No purchase has the tag "${Tb.tagName(args.tag ?? "")}". Call tag_summary without tag to list the tags.`);
        state.installments = r.installments;
        return r.name ? { saved: true, tag: r.name, merged: r.merged, purchases: r.changed } : { deleted: true, tag: Tb.tagName(args.tag), purchases: r.changed };
      });
    },
  },

  // ── Kartlar ──
  {
    name: "list_cards",
    title: "List cards (Kartlar)",
    description: "Credit cards with limit, used limit (installments still to be paid, plus unpaid past statements on a card paid by hand), available limit, cutoff and due days, next payment (on a card paid by hand, what is not paid yet of the next statement due today or later) and where a purchase made today would fall. tracking (null = not tracked): since — statements due from that date leave the first person's lira balance; autoPay true — the day after the due day, false — when marked paid with pay_debt card=… (from manualSince; unpaid = statements due and not paid yet, overdue = the part past the due day, since overdueSince). statement: the next statement to pay, what is not paid of it (alreadyCut = cut, waiting for the due day). payments: recorded statement payments (delete_debt_payment).",
    inputSchema: obj(),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      return { cards: state.cards.map(c => cardView(state, c, ctx.today)), currency: homeOf(state) };
    },
  },
  {
    name: "card_statements",
    title: "Card spending by statement period",
    description: "A card's spending period by period (dönem dönem), newest first: the current statement period (from the day after the last cutoff to the next cutoff) and past ones. Each period: from, cut (cutoff), due (due date), current, spent (purchases made in the period, in the home currency; a recurring purchase counts each repeat up to today), statementAmount (installments falling on that statement, from all purchases), purchases (each with date = when it was made in the period and amount = its full price).",
    inputSchema: obj({
      card: S.str("Card (id, name or last 4)."),
      periods: S.int("How many periods, current included (default 6).", 1, 36),
    }, ["card"]),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const card = findCard(state, args.card) ?? fail('card_statements needs a credit card, not "nakit".');
      const count = intArg(args.periods, "periods", 1, 36, 6);
      return {
        card: card.name, cardId: card.id, currency: homeOf(state),
        periods: cardPeriods(card, ctx.today, count).map(per => cardPeriodView(state, card, per, ctx.today)),
      };
    },
  },
  {
    name: "add_card",
    title: "Add card",
    description: "Add a credit card. cutoff_day and due_day are on the card statement (ekstre). The card's statements are tracked from today (see update_card track_statements) and count as paid the day after the due day, unless auto_pay is false (then each is marked paid with pay_debt card=…).",
    inputSchema: obj(CARD_FIELDS, ["name", "cutoff_day", "due_day"]),
    annotations: WRITE,
    async run(args, ctx) {
      if (args.auto_pay !== undefined && typeof args.auto_pay !== "boolean") fail("auto_pay must be true or false.");
      return ctx.mutate(state => {
        // Yeni kart bugünden takipte (app.js kart formu gibi); elle ödenecekse ekstreleri de bugünden
        const c = { id: uid(), ...buildCard(state, args, null, ctx), color: T.nextColor(state.cards), trackSince: ctx.today,
          ...(args.auto_pay === false && { manualSince: ctx.today }) };
        state.cards.push(c);
        return { saved: true, card: cardView(state, c, ctx.today) };
      });
    },
  },
  {
    name: "update_card",
    title: "Update card",
    description: "Change a card's name, limit, cutoff / due day, last 4 digits, statement tracking or payment mode (auto_pay); omitted fields stay as they are. When the cutoff or due day changes and it matters for the card's purchases, the call fails listing the options for the purchases in between (transition); ask the user which one and call again with it. balanceChangeTry: how much the first person's lira balance changes because statements are deducted from another date (or no longer, or as paid now); note explains a payment mode change.",
    inputSchema: obj({
      card: S.str("Card id, name or last 4 digits."),
      ...CARD_FIELDS,
      track_statements: S.bool("Only when the user asks. true = the card's statements leave the first person's lira balance the day after the due day (or when marked paid, with auto_pay false), from track_since (other people's purchases on it are owed to the user); false = not tracked (e.g. someone else pays this card): its statements return to the balance and its debt is not counted."),
      track_since: S.date("Date tracking starts, YYYY-MM-DD, not after today. Default when turning tracking on: today, or tomorrow if a card payment is dated today (then track_since today is refused). Statements due from this date on are deducted."),
      transition: {
        type: "string", enum: ["old", "new", "fix"],
        description: 'Only when cutoff_day / due_day change, chosen by the user: "old" = the open statement is still cut on the old days, new days start from the next one; "new" = statements already cut stay, new days apply from today; "fix" = the current days were entered wrong, recompute every payment that used them, past ones too (earlier day changes stay).',
      },
    }, ["card"]),
    annotations: { ...WRITE, idempotentHint: true },
    async run(args, ctx) {
      return ctx.mutate(state => {
        const cur = findCard(state, args.card) ?? fail("Cash is not a card.");
        // buildCard kartı yeniden kurar: takip alanları verilmezse karttan taşınır
        const v = { id: cur.id, ...buildCard(state, args, cur, ctx), color: cur.color, ...trackingArgs(state, args, cur, ctx.today) };
        const change = T.termChoices(cur, { cutoffDay: v.cutoffDay, dueDay: v.dueDay }, state.installments, ctx.today);
        const transition = typeof args.transition === "string" && change.cards && Object.hasOwn(change.cards, args.transition) ? args.transition : undefined;
        if (change.choices.length && !transition) fail(transitionQuestion(change, args.transition, homeOf(state)));
        const chosen = transition ? change.cards[transition] : change.card;
        const built = chosen.history ? { ...v, history: chosen.history } : v;
        const was = B.cardDebt(state, cur, ctx.today);
        // Döner kredi (borc.js): elle moddan çıkarken (otomatiğe dönüş ya da APR'nin silinmesi) işlemiş faiz harcama olarak
        // yazılır, özvarlık değişmez; otomatiğe dönüşün ön ödeme denetimi bu harcamalarla yapılır
        const revolvingNow = c => B.tracked(c) && B.manual(c) && B.revolving(c);
        const leaving = revolvingNow(cur) && B.tracked(built) && (args.auto_pay === true || !B.revolving(built));
        const charges = leaving ? B.interestCharges(state, cur, ctx.today) : [];
        for (const x of charges) state.installments.push({ id: uid(), ...x });
        const next = { ...built, ...payModeArgs(state, args, cur, built, ctx.today) };
        // Açıkça bugünden takibe alınan (track_since bugün) kartta bugün tarihli ödeme, ödediği ekstre takipten önce kaldığı
        // için sonraki ekstreleri kapatırdı (borc.js cardPaidToday); varsayılan başlangıç bu durumda zaten yarındır
        if (B.tracked(next) && next.trackSince === ctx.today && (!B.tracked(cur) || cur.trackSince !== ctx.today)
          && B.cardPaidToday(state, cur, ctx.today)) {
          fail(`A payment on ${cur.name} is dated today: tracking from today would apply it to later statements (the statement it paid falls before tracking). Turn tracking on tomorrow, or pass an earlier track_since.`);
        }
        // Bu kartın düşülen ekstreleri (borc.js cardPaid): takip, günler ya da ödeme modu değişince bakiye değişir
        const deducted = c => B.cardPaid({ ...state, cards: [c] }, ctx.today);
        const before = deducted(cur);
        state.cards = state.cards.map(c => (c.id === cur.id ? next : c));
        const balanceChange = round(before - deducted(next));
        const out = { saved: true, card: cardView(state, next, ctx.today) };
        if (balanceChange || args.track_statements !== undefined || args.track_since !== undefined || args.auto_pay !== undefined) {
          out.balanceChangeTry = balanceChange;
        }
        const payer = personName(state, state.people[0]?.id);
        if (B.manual(next) && !B.manual(cur)) {
          // Takibin başından elle moda geçince (takip açılıyor ya da track_since değişiyor) o günden beri ödenmiş sayılan
          // ekstreler ödenmemiş olur; yalnızca bugünden geçişte önceki ekstreler ödenmiş kalır
          const fresh = !B.tracked(cur) || next.trackSince !== cur.trackSince;
          const nd = B.cardDebt(state, next, ctx.today);
          const owed = nd.statements.filter(x => x.state === "late" || x.state === "due");
          const tail = !fresh ? " Earlier statements stay paid."
            : owed.length ? ` ${owed.length} statement(s) due since ${next.manualSince} (${round(nd.unpaid)} ${homeOf(state)}) are now unpaid: they stay owed until marked paid${owed.some(x => x.state === "late") ? ` (overdue since ${nd.overdueSince})` : ""}.`
            : "";
          out.note = `From ${next.manualSince} ${next.name}'s statements stay owed until marked paid with pay_debt card="${next.name}" (amount defaults to what is due); unpaid ones past their due day show as overdue.${tail}`;
        } else if (B.manual(cur) && !B.manual(next)) {
          const late = was.statements.filter(x => x.state === "late");
          out.note = (late.length ? `${late.length} overdue statement(s) (${round(was.overdue)} ${homeOf(state)}) now count as paid, deducted from ${payer}'s lira balance. ` : "")
            + `${next.name}'s statements count as paid the day after their due day again.`;
        }
        if (charges.length) {
          const total = round(charges.reduce((t, x) => t + x.total, 0));
          out.interestSavedAsPurchases = { count: charges.length, total };
          out.note = `${out.note ? out.note + " " : ""}Interest charged so far (${total} ${homeOf(state)}) was saved as ${charges.length} purchase(s) on ${next.name}, so net worth doesn't change.`;
        } else if (revolvingNow(cur) || revolvingNow(next)) {
          // APR değişti (ya da elle moda geçildi): faiz elle modun başından yeniden hesaplandı
          const change = round((B.cardDebt(state, next, ctx.today).interestCharged ?? 0) - (was.interestCharged ?? 0));
          if (change) {
            out.interestChangeTry = change;
            out.note = `${out.note ? out.note + " " : ""}Interest since ${next.manualSince} was recomputed${B.revolving(next) ? ` at ${next.apr}% APR` : ""}: ${change > 0 ? "+" : ""}${change} ${homeOf(state)} (net worth changes by the opposite).`;
          }
        }
        return out;
      });
    },
  },
  {
    name: "delete_card",
    title: "Delete card",
    description: "Permanently delete a card AND every purchase on it and every statement payment recorded for it (pay_debt card; as the app does). The card's statements already deducted from the first person's lira balance since tracking began (or paid with those payments) return to the balance (balanceChangeTry). Tell the user how many purchases and payments will go before calling.",
    inputSchema: obj({ card: S.str("Card id, name or last 4 digits.") }, ["card"]),
    annotations: DESTROY,
    async run(args, ctx) {
      return ctx.mutate(state => {
        const c = findCard(state, args.card) ?? fail("Cash is not a card.");
        const n = state.installments.filter(p => p.cardId === c.id).length;
        // Kartın ödemeleri de gider (kartı olmayan kart ödemesi kalmaz)
        const ofCard = x => x?.kind === "payment" && !x.debtId && x.cardId === c.id;
        const m = state.debts.filter(ofCard).length;
        const back = B.cardPaid({ ...state, cards: [c] }, ctx.today);
        state.cards = state.cards.filter(x => x.id !== c.id);
        state.installments = state.installments.filter(p => p.cardId !== c.id);
        state.debts = state.debts.filter(x => !ofCard(x));
        return { deleted: { id: c.id, name: c.name }, deletedPurchases: n, deletedPayments: m, ...(back ? { balanceChangeTry: round(back) } : {}) };
      });
    },
  },

  // ── Kişiler ──
  {
    name: "list_people",
    title: "List people (Kişiler)",
    description: "People purchases are tracked for, with their purchase count, amount due this month and remaining amount. For everyone but the first person, owesUser: what they owe the first person (the user, who pays the cards) for their purchases on tracked cards, minus what they paid back (pay_debt person); negative = paid too much.",
    inputSchema: obj(),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const start = T.parseDate(ctx.today).idx;
      const end = Math.min(lastPaymentIndex(state, ctx.today), start + MAX_MONTHS - 1);
      const months = end >= start ? cashflow(state, start, end, ctx.today) : [];
      const shares = B.shares(state, ctx.today);
      return {
        people: state.people.map(p => ({
          id: p.id,
          name: p.name,
          purchaseCount: state.installments.filter(i => i.personId === p.id).length,
          dueThisMonth: round(months[0]?.idx === start ? months[0].byPerson[p.id] : 0),
          remaining: round(months.reduce((s, m) => s + (m.byPerson[p.id] || 0), 0)),
          ...(p.id !== state.people[0].id && { owesUser: round(shares.get(p.id)?.remaining) }),
        })),
        currency: homeOf(state),
      };
    },
  },
  {
    name: "add_person",
    title: "Add person",
    description: "Add a person (e.g. a family member whose purchases go on the user's cards).",
    inputSchema: obj({ name: S.str("Name.") }, ["name"]),
    annotations: WRITE,
    async run(args, ctx) {
      return ctx.mutate(state => {
        const p = { id: uid(), name: personNameArg(state, args.name), color: T.nextColor(state.people) };
        state.people.push(p);
        return { saved: true, person: { id: p.id, name: p.name } };
      });
    },
  },
  {
    name: "rename_person",
    title: "Rename person",
    description: "Rename a person.",
    inputSchema: obj({ person: S.str("Person id or current name."), name: S.str("New name.") }, ["person", "name"]),
    annotations: { ...WRITE, idempotentHint: true },
    async run(args, ctx) {
      return ctx.mutate(state => {
        const p = findPerson(state, args.person);
        p.name = personNameArg(state, args.name, p.id);
        return { saved: true, person: { id: p.id, name: p.name } };
      });
    },
  },
  {
    name: "delete_person",
    title: "Delete person",
    description: "Permanently delete a person AND all of their purchases, asset entries and debts (with their payments) and their card share payments; deleting the first person also removes the card share payments made to them and the card statement payments they made (on a card paid by hand those statements are owed again). The result counts each: deletedPurchases, deletedEntries, deletedDebts, deletedCardPayments, deletedSharePayments. At least one person must remain.",
    inputSchema: obj({ person: S.str("Person id or name.") }, ["person"]),
    annotations: DESTROY,
    async run(args, ctx) {
      return ctx.mutate(state => {
        const p = findPerson(state, args.person);
        if (state.people.length === 1) fail("At least one person must remain.");
        const n = state.installments.filter(i => i.personId === p.id).length;
        const m = state.entries.filter(e => e.personId === p.id).length;
        // Borçları ve onların ödemeleri; ilk kişi (kartları ödeyen) silinirse ona yapılan kart payı ödemeleri de (kart
        // ödemeleri onundur, kişisiyle gider; debtId'siz ve kartsız ödeme kart payıdır)
        const payer = state.people[0].id === p.id;
        const gone = new Set(state.debts.filter(d => d?.kind !== "payment" && d?.personId === p.id).map(d => d.id));
        const keep = d => d && d.personId !== p.id
          && !(d.kind === "payment" && (gone.has(d.debtId) || (payer && !d.debtId && !d.cardId)));
        // Silinen kart ekstresi ödemeleri (elle ödenen kartta o ekstreler yeniden borç olur) ve kart payı ödemeleri
        const removed = state.debts.filter(d => d?.kind === "payment" && !d.debtId && !keep(d));
        state.people = state.people.filter(x => x.id !== p.id);
        state.installments = state.installments.filter(i => i.personId !== p.id);
        state.entries = state.entries.filter(e => e.personId !== p.id);
        state.debts = state.debts.filter(keep);
        return {
          deleted: { id: p.id, name: p.name }, deletedPurchases: n, deletedEntries: m, deletedDebts: gone.size,
          deletedCardPayments: removed.filter(d => d.cardId).length, deletedSharePayments: removed.filter(d => !d.cardId).length,
        };
      });
    },
  },

  // ── Varlıklar (TL, döviz, altın) ──
  {
    name: "get_assets",
    title: "Assets (Varlıklar)",
    description: "Balances of Turkish lira, US dollars, euros and grams of gold (sum of all entries minus cash purchases paid from them, plus borrowed / loan principal and collections on money lent, minus money lent, repayments and loan installments, minus tracked cards' statements paid since tracking began (the day after the due day, or when marked paid with pay_debt card=… on a card paid by hand), plus card share payments, minus fund / stock buys and plus sales settled in TRY; repeating ones only up to today), each with its value in TRY at the current market rate. holdings: TEFAS funds and BIST stocks held (units, current price — funds are priced once a day, stocks about 15 minutes delayed — value in TRY, average cost and profit when buy prices are known, today's change for stocks). totalTry is the TRY value of all of them, holdingsTry the funds' and stocks' part. Also, as in list_debts: receivablesTry (owed to the user), debtsTry, totalAssetsTry (= totalTry + receivablesTry = netWorthTry + debtsTry), netWorthTry, untrackedCardDebtTry (debt of cards whose statements are not tracked, not in debtsTry) and which cards are tracked since when.",
    inputSchema: obj({ person: S.str("Only this person's assets (id or name).") }),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const person = args.person !== undefined ? findPerson(state, args.person) : null;
      const rates = await ratesOrNull(ctx, state);
      // Bakiyeler borç etkileriyle (cashSpent → borc.js spent); Varlık = Özvarlık + Borç aynı hesaptan
      const t = B.totals(state, ctx.today, rates?.rates, person?.id);
      const bals = t.balances;
      const { cashTry, ...worth } = worthView(t);
      const holdings = holdingsView(state, bals, rates, person?.id);
      const kur = rates?.updatedAt ? rates : null;   // fon / hisse fiyatları geldi ama kurlar alınamadıysa yok
      const home = homeOf(state);
      // Ana para birimi, sık kullanılan yabancılar, altın ve elde olan diğer para birimleri
      const list = [...new Set([...V.assetsFor(home).map(a => a.code), ...Object.keys(bals).filter(c => V.money(c))])].map(V.asset);
      return {
        person: person?.name ?? "all",
        currency: home,
        assets: list.map(a => {
          const value = V.toTry(bals[a.code] ?? 0, a.code, rates?.rates, homeOf(state));
          return { asset: a.code, name: a.name, balance: bals[a.code] ?? 0, unit: a.code === "GAU" ? "gram" : a.code, tryValue: value == null ? null : round(value) };
        }),
        holdings,
        totalTry: cashTry,
        holdingsTry: round(holdings.reduce((sum, h) => sum + (h.tryValue ?? 0), 0)),
        ...worth,
        cardTracking: state.cards.map(c => ({ card: c.name, cardId: c.id, since: B.tracked(c) ? B.since(c, ctx.today) : null })),
        ...(t.missing.length ? { notIncludedInTotal: t.missing } : {}),
        rates: kur ? { ...Object.fromEntries(list.map(a => [a.code, kur.rates[a.code]])), updatedAt: kur.updatedAt, source: kur.source } : null,
        ...(kur ? {} : { ratesError: `Current rates are unavailable; only ${home} balances are counted in the total.` }),
        ...(rates?.marketFailed?.length ? { pricesError: "Some fund / stock prices are unavailable right now; those holdings are not counted in the total." } : {}),
      };
    },
  },
  {
    name: "search_market",
    title: "Funds and stocks (TEFAS, Borsa İstanbul)",
    description: "Find TEFAS funds (investment, pension and exchange-traded funds) by name or code, and get current prices of funds and Borsa İstanbul stocks. Fund prices are published once a day (price date); stock prices are about 15 minutes delayed, with the previous close. Use the codes (FON:AFT, BIST:THYAO) as asset in add_entry.",
    inputSchema: obj({
      query: S.str("Words from a fund's name or its code, e.g. \"ak portföy teknoloji\" or \"AFT\"."),
      codes: { type: "array", items: { type: "string" }, maxItems: 50, description: "Codes to price: FON:<code> or BIST:<ticker>." },
      limit: S.int("Maximum number of funds found (default 10).", 1, 50),
    }),
    annotations: READ,
    async run(args, ctx) {
      if (!args.query && !args.codes?.length) fail("Pass query (to find funds) or codes (to price funds / stocks).");
      checkMarketsAllowed("FON:AAA", ctx);
      const out = {};
      if (args.query) {
        try {
          out.funds = (await ctx.searchFunds(text(args.query, "query"), intArg(args.limit, "limit", 1, 50, 10)))
            .map(x => ({ asset: x.code, name: x.name, type: x.kind === "EMK" ? "pension fund" : x.kind === "BYF" ? "exchange-traded fund" : "investment fund", price: x.price, priceDate: x.date }));
        } catch (err) {
          console.warn("fon:", err.message);
          fail("TEFAS fund list is unavailable right now; try again later.");
        }
      }
      if (args.codes?.length) {
        const codes = [...new Set(args.codes.map(c => entryAssetArg(c, "codes")))].filter(c => V.market(c) || fail(`codes must be fund or stock codes (FON:…, BIST:…), not ${c}.`));
        let p;
        try { p = await ctx.prices(codes); } catch (err) { console.warn("fiyat:", err.message); fail("Prices are unavailable right now; try again later."); }
        out.prices = codes.filter(c => p.prices[c]).map(c => {
          const x = p.prices[c];
          return { asset: c, type: marketType(c), ...(x.name && { name: x.name }), price: x.price, priceDate: x.date ?? null,
            ...(x.at && { priceTime: x.at }), ...(x.prev > 0 && { previousClose: x.prev, dayChangePct: Math.round((x.price / x.prev - 1) * 10000) / 100 }) };
        });
        if (p.missing.length) out.notFound = p.missing;
        if (p.failed.length) out.unavailable = p.failed.map(m => (m === "FON" ? "TEFAS funds" : "BIST stocks"));
      }
      return out;
    },
  },
  {
    name: "list_entries",
    title: "List asset entries",
    description: "Lira / foreign currency / gold inflows and outflows and fund / stock buys and sales, newest first. A repeating entry is one item (amount each time) with its repeat details (label, times, processed, nextDate, lastDate = when it ends, null if never); with occurrences each time it happened is its own item (one that hasn't started yet: once, on its first date). Fund / stock trades have type, price (TRY per unit at the trade), tradeValueTry and settledInTry (the amount left / entered the TRY balance).",
    inputSchema: obj({
      person: S.str("Only this person's entries (id or name)."),
      asset: ENTRY_ASSET,
      from: S.date("Only entries on or after this date (repeating ones: still repeating on or after it)."),
      to: S.date("Only entries on or before this date (repeating ones: starting on or before it)."),
      search: S.str("Case-insensitive text to look for in the description."),
      repeating: S.bool("true: only repeating entries (with their repeat: next time, last time); false: only one-off ones."),
      occurrences: S.bool("List each time a repeating entry happened (up to today and to) as its own item, on its own date, with occurrence (1 = the first time); times still to come are left out (a repeating one that hasn't started yet is listed once, as itself, on its first date). One-off entries as they are. Like a statement, newest first."),
      limit: S.int("Maximum number of entries (default 100).", 1, 1000),
    }),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const person = args.person !== undefined ? findPerson(state, args.person) : null;
      const asset = args.asset !== undefined ? entryAssetArg(args.asset) : null;
      for (const k of ["from", "to"]) if (args[k] !== undefined && !validDate(args[k])) fail(`${k} must be a date like 2026-10-19.`);
      const q = args.search ? T.normalize(args.search) : "";
      const order = new Map(state.entries.map((e, i) => [e.id, i]));
      const found = knownEntries(state)
        .filter(e => (!person || e.personId === person.id) && (!asset || e.asset === asset))
        .filter(e => args.repeating == null || (V.repeatOf(e) != null) === args.repeating)
        .filter(e => entryInRange(e, args.from, args.to))
        .filter(e => !q || T.normalize(e.desc).includes(q));
      // Tekrarlar: her biri kendi gününde (bugüne ve to'ya kadar)
      const upTo = args.to && args.to < ctx.today ? args.to : ctx.today;
      const all = !args.occurrences ? found.map(e => ({ e, date: e.date }))
        : found.flatMap(e => V.repeatOf(e) == null || e.date > upTo ? [{ e, date: e.date }]   // başlamamış tekrar: bir kez, ilk gününde
          : R.between(e, args.from && args.from > e.date ? args.from : e.date, upTo).map(x => ({ e, date: x.date, k: x.k })));
      all.sort((a, b) => b.date.localeCompare(a.date) || order.get(b.e.id) - order.get(a.e.id) || (b.k ?? 0) - (a.k ?? 0));
      const limit = intArg(args.limit, "limit", 1, 1000, 100);
      const shown = all.slice(0, limit);
      const rates = shown.some(x => x.e.asset !== homeOf(state)) ? await ratesOrNull(ctx, null, shown.map(x => x.e.asset)) : null;
      return {
        count: all.length,
        entries: shown.map(x => x.k == null ? entryView(state, x.e, rates, ctx.today)
          : { ...entryView(state, x.e, rates, ctx.today), date: x.date, firstDate: x.e.date, occurrence: x.k + 1 }),
      };
    },
  },
  {
    name: "add_entry",
    title: "Add asset entry",
    description: "Record lira, dollars, euros or grams of gold coming in (salary, a gift), once or repeating every N days / weeks / months. Buying dollars / euros / gold with lira: direction in with settle true (price = the rate; default today's rate) — the lira leaves the TRY balance and it is not income; selling them for lira (bozdurma): direction out with settle true. Spending (çıkış) — in cash from an asset or on a card — goes to add_purchase (with asset and card \"nakit\"); direction \"out\" without settle is kept for giving away. Also buys (in) and sales (out) of TEFAS funds (asset FON:<code>; search_market finds a fund's code by name) and Borsa İstanbul stocks (BIST:<ticker>), in units: the code is checked against current prices, price defaults to the current one for today's trades, and with a price the amount leaves / enters the person's TRY balance unless settle is false (use false for units the user already had).",
    inputSchema: obj({
      ...ENTRY_FIELDS,
      date: S.date("Date, YYYY-MM-DD. Default: today."),
      person: S.str("Person id or name. Default: the first person."),
    }, ["asset", "direction", "amount", "description"]),
    annotations: WRITE,
    async run(args, ctx) {
      const code = args.asset !== undefined ? entryAssetArg(args.asset) : null;
      checkMarketsAllowed(code, ctx);
      const rates = await ratesOrNull(ctx, null, code ? [code] : []);
      checkMarket(code, rates);
      return ctx.mutate(state => {
        const e = { id: uid(), ...buildEntry(state, args, ctx.today, null, V.market(code) ? rates?.market?.[code] : rates?.rates?.[code]) };
        const tl = balanceOf(state, e.personId, homeOf(state), ctx.today);
        state.entries.push(e);
        const balance = balanceOf(state, e.personId, e.asset, ctx.today);
        const out = { saved: true, entry: entryView(state, e, rates, ctx.today), balance };
        if (V.settled(e, homeOf(state))) out.tryBalance = { before: tl, after: balanceOf(state, e.personId, homeOf(state), ctx.today) };
        if (V.market(e.asset) && balance < 0) out.warning = `More units sold than held: the ${e.asset} balance is ${balance}.`;
        return out;
      });
    },
  },
  {
    name: "update_entry",
    title: "Update asset entry",
    description: "Change fields of an asset entry; omitted fields stay as they are. To stop a repeating entry from now on or after a month, pass repeat_until (today's date, or the month YYYY-MM); if it has not happened yet, delete it instead. repeat 0 makes it repeat with no end again. Changing a repeating entry changes the times already passed too, unless from_date is given (a raise from January: amount and from_date); then the answer has entry (the new one, from that date) and previous (the old one, up to then). To skip just one time use skip_repeat.",
    inputSchema: obj({ id: S.str("Entry id."), from_date: S.date("Change only from this date on (bu tarihten itibaren), for a repeating one: the times before it keep the old values, a new repeating one with the changes starts at its first time on or after this date (the rest of the times, skipped ones too). E.g. a raise: amount and from_date. Without it a change applies to every time, past ones too."), ...ENTRY_FIELDS }, ["id"]),
    annotations: { ...WRITE, idempotentHint: true },
    async run(args, ctx) {
      return ctx.mutate(async state => {
        const cur = findEntry(state, args.id);
        const code = args.asset !== undefined ? entryAssetArg(args.asset) : cur.asset;
        if (code !== cur.asset) checkMarketsAllowed(code, ctx);
        const rates = await ratesOrNull(ctx, state, [code]);
        if (code !== cur.asset) checkMarket(code, rates);
        const quote = V.market(code) ? rates?.market?.[code] : rates?.rates?.[code];
        // Bu tarihten itibaren: eski kayıt öncesiyle kalır, değişiklik yeni kayda (hemen arkasına)
        const sp = args.from_date !== undefined ? splitArgs(cur, args) : null;
        if (sp?.old) {
          const next = { id: uid(), ...buildEntry(state, args, ctx.today, sp.base, quote) };
          const i = state.entries.findIndex(x => x.id === cur.id);
          state.entries.splice(i, 1, sp.old, next);
          return { saved: true, entry: entryView(state, next, rates, ctx.today), previous: entryView(state, sp.old, rates, ctx.today) };
        }
        const next = { id: cur.id, ...buildEntry(state, args, ctx.today, sp?.base ?? cur, quote) };
        state.entries = state.entries.map(x => (x.id === cur.id ? next : x));
        return { saved: true, entry: entryView(state, next, rates, ctx.today) };
      });
    },
  },
  {
    name: "skip_repeat",
    title: "Skip one time of a repeating entry or purchase",
    description: "Skip just one time of a repeating entry or purchase (yalnızca bu ay): the salary didn't come this month, the rent was paid another way, a subscription paused for a month. That day no longer counts in balances, card statements, cash flow or lists; the times before and after stay. date: the day of that time (default the next one after today; a past one works too). undo true brings a skipped time back. Answers with the entry or purchase (repeat.skipped lists the skipped days).",
    inputSchema: obj({
      id: S.str("Entry or purchase id (list_recurring, list_entries, list_purchases)."),
      date: S.date("The day of the time to skip, YYYY-MM-DD. Default: the next time after today."),
      undo: S.bool("true: bring back a skipped time (date required)."),
    }, ["id"]),
    annotations: { ...WRITE, idempotentHint: true },
    async run(args, ctx) {
      return ctx.mutate(async state => {
        const id = String(args.id ?? "");
        const e = state.entries.find(x => x.id === id), p = e ? null : state.installments.find(x => x.id === id);
        const x = e ?? p ?? fail(`No entry or purchase with id "${id}". Use list_recurring to find ids.`);
        if (!R.rule(x) || !T.parseDate(x.date)) fail("It doesn't repeat: only a repeating entry or purchase has times to skip.");
        if (args.date !== undefined && !validDate(args.date)) fail('date must be a date like "2026-12-15".');
        if (args.undo === true && args.date === undefined) fail("Pass date: the skipped day to bring back.");
        const date = args.date ?? R.nextDate(x, ctx.today) ?? fail("It has no more times to skip.");
        const list = R.withSkip(x, date, args.undo === true);
        if (!list) {
          const near = R.rawBetween(x, T.addDays(date, -40), T.addDays(date, 40)).map(o => o.date);
          fail(`${date} is not one of its days${near.length ? ` (near it: ${near.join(", ")})` : ""}.`);
        }
        if (args.undo !== true && list.length > R.MAX_SKIP) fail(`At most ${R.MAX_SKIP} skipped times.`);
        const next = list.length ? { ...x, skip: list } : withoutSkip(x);
        if (e) {
          state.entries = state.entries.map(y => (y.id === id ? next : y));
          const rates = e.asset !== homeOf(state) ? await ratesOrNull(ctx, null, [e.asset]) : null;
          return { saved: true, skipped: args.undo === true ? null : date, restored: args.undo === true ? date : null, entry: entryView(state, next, rates, ctx.today) };
        }
        state.installments = state.installments.map(y => (y.id === id ? next : y));
        return { saved: true, skipped: args.undo === true ? null : date, restored: args.undo === true ? date : null, purchase: purchaseView(state, next, ctx.today) };
      });
    },
  },
  {
    name: "list_recurring",
    title: "Recurring income and spending (Düzenli)",
    description: "Everything that repeats and is still going on — salary and other income, rent, bills, subscriptions, on a card or in cash — soonest next time first. Each: kind (entry = asset entry, purchase = card / cash purchase; use update_entry / update_purchase / skip_repeat with its id), id, description, direction (in / out), amount (each time, in its asset), asset, card (purchases), person, nextDate, repeat (label, times, lastDate = when it ends or null, processed, skipped) and monthlyTry (per month in the account's currency at today's rates; weekly ≈ 4.35 times). Totals per month: incomeTry, spendingTry, netTry; one that starts later in place of a running one with the same name (startsLater: a raise from January, from_date) is left out of them until the old one ends.",
    inputSchema: obj({ person: S.str("Only this person's (id or name).") }),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const person = args.person !== undefined ? findPerson(state, args.person) : null;
      const home = homeOf(state);
      const codes = [...new Set([...state.entries.map(e => e.asset), ...state.installments.map(p => T.assetOf(p, home))])].filter(c => c !== home && !V.market(c));
      const rates = codes.length ? await ratesOrNull(ctx, null, codes) : null;
      const r = I.regulars(state, ctx.today, rates?.rates, person?.id ?? null);
      return {
        currency: home,
        count: r.items.length,
        incomeTry: round(r.totals.income), spendingTry: round(r.totals.spending), netTry: round(r.totals.net),
        items: r.items.map(x => ({
          kind: x.kind, id: x.item.id, description: x.item.desc, direction: x.in ? "in" : "out", amount: x.amount, asset: x.asset,
          ...(x.kind === "purchase" && { card: cardById(state, x.item.cardId)?.name ?? "Nakit" }),
          person: personName(state, x.item.personId), nextDate: x.next, repeat: repeatView(x.item, ctx.today),
          monthlyTry: x.monthly == null ? null : round(x.monthly), ...(x.later && { startsLater: true }),
        })),
      };
    },
  },
  {
    name: "delete_entry",
    title: "Delete asset entry",
    description: "Permanently delete an asset entry.",
    inputSchema: obj({ id: S.str("Entry id.") }, ["id"]),
    annotations: { ...DESTROY, idempotentHint: true },
    async run(args, ctx) {
      return ctx.mutate(state => {
        const e = findEntry(state, args.id);
        state.entries = state.entries.filter(x => x.id !== e.id);
        return { deleted: { id: e.id, description: e.desc } };
      });
    },
  },

  // ── Borçlar / alacaklar ──
  {
    name: "list_debts",
    title: "Debts and receivables (Borçlar)",
    description: "Like the app's Borçlar tab. totals (TRY at the current rate): cash on hand (asset balances), receivables (owed to the user; cardCredit = paid more than a card's debt), debts, total assets = cash + receivables = net worth + debts. cards: each card's debt (unpaid installments), its next statement and each person's part of that debt; autoPay is the tracked card's payment mode — for a card paid by hand also unpaid / overdue (since overdueSince), its statements (date, amount, covered = paid part, state paid / due (today) / late / open) and payments (pay_debt card=… marks a statement paid). cashInstallments: unpaid installments of cash purchases. shares: what other people owe the first person for their purchases on tracked cards (pay_debt person=… records their payment). cardCredit: tracked cards paid more than their debt (a credit on the card, part of receivables; with side receivable or all). debts: money borrowed or lent and bank loans recorded with add_debt, with what is paid and what is left (autoPay false = installments are paid by hand, overdue past their date).",
    inputSchema: obj({
      side: { type: "string", enum: ["debt", "receivable", "all"], description: '"debt" = what the user owes (borçlarım: cards, cash installments, borrowed, loans), "receivable" = what others owe the user (alacaklarım: card shares, lent, cardCredit). Default "all".' },
      status: { type: "string", enum: ["open", "closed", "all"], description: 'Which debts and card shares: "open" (default; also debts not started yet), "closed" (paid off or closed) or "all".' },
      person: S.str("Only this person's records (id or name): their debts, and for the first person the cards too. This person's card share is listed as well."),
      search: S.str("Case-insensitive text to look for in the other party, description, card or person name."),
    }),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const today = ctx.today;
      const side = args.side ?? "all";
      if (!["debt", "receivable", "all"].includes(side)) fail('side must be "debt", "receivable" or "all".');
      const status = args.status ?? "open";
      if (!["open", "closed", "all"].includes(status)) fail('status must be "open", "closed" or "all".');
      const person = args.person !== undefined ? findPerson(state, args.person) : null;
      const q = args.search ? T.normalize(args.search) : "";
      const has = (...texts) => !q || texts.some(x => T.normalize(x).includes(q));
      const wants = st => status === "all" || (status === "closed") === (st === "closed");
      const rates = (await ratesOrNull(ctx, state))?.rates;
      const t = B.totals(state, today, rates, person?.id);
      const payer = state.people[0].id;
      const debts = t.list
        .filter(x => (side === "all" || B.side(x.debt) === side) && has(x.debt.party, x.debt.desc))
        .map(x => debtView(state, x.debt, today, rates, { pays: x.pays }))
        .filter(v => wants(v.status))
        .sort((a, b) => (a.status === "closed") - (b.status === "closed")
          || (a.nextPayment?.date ?? "9").localeCompare(b.nextPayment?.date ?? "9")
          || b.date.localeCompare(a.date));
      const shares = [...B.shares(state, today)]
        .filter(([pid]) => !person || person.id === payer || person.id === pid)
        .map(([pid, s]) => shareView(state, pid, s, today))
        .filter(v => has(v.person) && wants(v.owed ? "open" : "closed"));
      // Kartlar ve nakit taksitler kapanmaz: yalnızca açıklarla (ya da hepsiyle) listelenir. Fazla ödenmiş kart (kartta artı
      // bakiye) alacaktır: alacaklarla da listelenir (uygulamadaki Alacaklarım → Kartlar gibi; receivablesTry'ye girer)
      const owes = side !== "receivable" && status !== "closed";
      const cardCredit = side !== "debt" && status !== "closed"
        ? t.cards.filter(c => c.tracked && c.credit > EPS && has(c.card.name)).map(c => ({ cardId: c.card.id, card: c.card.name, credit: round(c.credit) }))
        : [];
      const cash = B.cashDebt(state, today, person?.id);
      return {
        today,
        totals: {
          ...worthView(t),
          debtsByKind: {
            cards: round(t.debt.cards), cashInstallments: round(t.debt.cash), loans: round(t.debt.loans),
            people: round(t.debt.people), overpaidCardShares: round(t.debt.overpaid), bnpl: round(t.debt.bnpl),
          },
          receivablesByKind: { cardShares: round(t.receivable.cards), people: round(t.receivable.people), cardCredit: round(t.receivable.cardCredit) },
          ...(t.missing.length ? { notIncluded: t.missing } : {}),
        },
        cards: owes ? t.cards.filter(c => has(c.card.name)).map(c => cardDebtView(state, c, today)) : [],
        cashInstallments: owes && !q
          ? { totalTry: round(t.debt.cash), byAsset: Object.fromEntries(Object.entries(cash).map(([code, v]) => [code, V.round(v, code)])) }
          : null,
        // Şimdi al sonra öde: sağlayıcıya kalan (henüz çekilmemiş ödemeler)
        bnpl: owes ? B.bnplDebt(state, today, person?.id).items.filter(x => has(x.purchase.desc, T.bnplName(x.purchase))).map(x => ({
          purchaseId: x.purchase.id, description: x.purchase.desc, provider: x.provider, name: T.bnplName(x.purchase),
          card: x.cardId ? cardName(state, x.cardId) : "Nakit", remaining: round(x.remaining), paid: x.paid, payments: x.count,
          nextCharge: { date: x.next.date, amount: round(x.next.amount) },
        })) : [],
        // Pay ödenmemişse alacak, fazla ödenmişse kullanıcının borcu (Borçlar'daki gibi)
        shares: shares.filter(v => side === "all" || (side === "debt" ? v.owed < 0 : v.owed >= 0)),
        cardCredit,
        debts,
        currency: homeOf(state),
      };
    },
  },
  {
    name: "get_debt",
    title: "Get debt",
    description: "One debt, receivable or loan with its payments and installment schedule (each installment's date, amount, how much of it is covered and its state: paid, due today, late or open).",
    inputSchema: obj({ id: S.str("Debt id.") }, ["id"]),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const d = findDebt(state, args.id);
      const rates = d.asset !== homeOf(state) ? (await ratesOrNull(ctx))?.rates : null;
      return { ...debtView(state, d, ctx.today, rates, { schedule: true }), preview: debtPreview(state, d) };
    },
  },
  {
    name: "add_debt",
    title: "Add debt / receivable / loan",
    description: "Record money the user borrowed from someone (borrowed), lent to someone (lent, a receivable) or a bank loan (loan), in TRY, USD, EUR or gold; repaid at once (optional due date) or in monthly installments from due_date. Payment mode (auto_pay): loan installments count as paid the day after their dates unless auto_pay is false; borrowed / lent are repaid when recorded with pay_debt (in parts too) unless auto_pay is true. Paid by hand, unpaid installments past their date show as overdue. By default the borrowed / lent money enters / leaves the owner's asset balance on date (principal; 0 for an older debt). Card and cash purchases are not added here (add_purchase). Use dry_run to preview first.",
    inputSchema: obj({
      ...DEBT_FIELDS,
      date: S.date("When the debt starts (money changed hands), YYYY-MM-DD. Default: today. A later date = not started yet; loan installments before it count as paid before."),
      person: S.str("Whose debt it is (person id or name): whose asset balance it affects. Default: the first person."),
      dry_run: S.bool("Only compute and return the preview, do not save."),
    }, ["type", "amount"]),
    annotations: WRITE,
    async run(args, ctx) {
      const today = ctx.today;
      const rates = (await ratesOrNull(ctx))?.rates;
      const make = state => {
        const d = { id: uid(), ...buildDebt(state, args, today) };
        return { d, before: balanceOf(state, d.personId, d.asset, today) };
      };
      const result = (state, d, before) => ({
        debt: debtView(state, d, today, rates, { schedule: true }),
        preview: debtPreview(state, d),
        balance: { person: personName(state, d.personId), asset: d.asset, before, after: balanceOf(state, d.personId, d.asset, today) },
      });
      if (args.dry_run) {
        const state = await ctx.load();
        const { d, before } = make(state);
        return { saved: false, ...result({ ...state, debts: [...state.debts, d] }, d, before) };
      }
      return ctx.mutate(state => {
        const { d, before } = make(state);
        state.debts.push(d);
        return { saved: true, ...result(state, d, before) };
      });
    },
  },
  {
    name: "update_debt",
    title: "Update debt",
    description: "Change fields of a debt, receivable or loan; omitted fields stay as they are (changing installments keeps the total unless amount is given too). closed: a date closes it (what is left is no longer owed or expected; a loan's later installments are dropped), null reopens it. Changing person moves its payments too. The payment mode (auto_pay) cannot change once a loan has an installment between its date and today, or a borrowed / lent debt has an installment before today.",
    inputSchema: obj({
      id: S.str("Debt id."),
      ...DEBT_FIELDS,
      due_date: { ...DEBT_FIELDS.due_date, type: ["string", "null"], description: DEBT_FIELDS.due_date.description + " null removes it." },
      closed: { type: ["string", "null"], description: 'Close date, YYYY-MM-DD, not after today; null or "" reopens it.' },
    }, ["id"]),
    annotations: { ...WRITE, idempotentHint: true },
    async run(args, ctx) {
      const rates = (await ratesOrNull(ctx))?.rates;
      return ctx.mutate(state => {
        const cur = findDebt(state, args.id);
        const next = { id: cur.id, ...buildDebt(state, args, ctx.today, cur) };
        // Ödeme modu geçmiş taksitler varken değişmez: ödenmiş sayılanlar gecikmiş olur ya da kaydedilen ödemeler ikinci
        // kez düşer (borc.js modeLocked)
        if (B.auto(next) !== B.auto(cur) && B.modeLocked(cur, ctx.today)) {
          // Kredide date'ten önceki taksitler takipten önce ödenmiştir (kilitlemez); kişisel borçta bugünden önceki her taksit
          const loan = cur.kind === "loan";
          const span = loan ? `installments between its date (${cur.date}) and today` : `an installment due before today (on ${B.schedule(cur)[0].key})`;
          const fresh = loan ? "a new one from today (date today: earlier installments count as paid before)" : "a new one for what is left, with its due date today or later";
          fail(`The payment mode can't change: this ${loan ? "loan" : "debt"} has ${span}, and switching would reinterpret them (paid ones turning overdue, or recorded payments counting twice). It stays ${B.auto(cur) ? "automatic" : "paid by hand"}${args.auto_pay === undefined ? `; pass auto_pay: ${B.auto(cur)} to keep it` : ""}. To start over, close it (closed) and add ${fresh}.`);
        }
        // Ödemeler borcun sahibinindir: sahibi değişince aynı kayıtta onlar da taşınır
        state.debts = state.debts.map(x => (x?.id === cur.id ? next
          : x?.kind === "payment" && x.debtId === cur.id && x.personId !== next.personId ? { ...x, personId: next.personId }
          : x));
        return { saved: true, debt: debtView(state, next, ctx.today, rates) };
      });
    },
  },
  {
    name: "delete_debt",
    title: "Delete debt",
    description: "Permanently delete a debt, receivable or loan AND its payments; its effect on the asset balances is undone. To record that it is paid off, use pay_debt (close) or update_debt (closed) instead.",
    inputSchema: obj({ id: S.str("Debt id.") }, ["id"]),
    annotations: { ...DESTROY, idempotentHint: true },
    async run(args, ctx) {
      return ctx.mutate(state => {
        const d = findDebt(state, args.id);
        const ofDebt = x => x?.kind === "payment" && x.debtId === d.id;
        const n = state.debts.filter(ofDebt).length;
        state.debts = state.debts.filter(x => x?.id !== d.id && !ofDebt(x));
        return { deleted: { id: d.id, type: typeOf(d), party: d.party ?? null, description: d.desc ?? "" }, deletedPayments: n };
      });
    },
  },
  {
    name: "pay_debt",
    title: "Record debt payment",
    description: "Record a payment on a debt (the user paid back: Ödedim), a collection on a receivable (the user was paid back: Ödedi), an installment of a loan paid by hand (Ödendi; it covers the earliest unpaid installment) or an extra / early payment on an automatic loan (it comes off the last installments), partial or full; the money leaves / enters the owner's asset balance on date. With person instead of debt: that person paid the user (the first person) back for their purchases on tracked cards (card share, TRY). With card instead: a statement of a card paid by hand (auto_pay false) was paid (Ödendi) from the first person's lira balance; it covers the oldest unpaid statement first, a partial payment leaves the rest owed (overdue past the due day), more than is due covers the next statements. Pass exactly one of debt, person or card. close: true also closes the debt (e.g. a loan paid off early).",
    inputSchema: obj({
      debt: S.str("Debt id (from list_debts)."),
      person: S.str("Instead of debt: who paid their card share (person id or name; not the first person)."),
      card: S.str("Instead of debt: the card (id, name or last 4 digits) whose statement was paid; only for a tracked card paid by hand (update_card auto_pay false)."),
      amount: S.num("Amount paid, in the debt's asset (TRY for a card share or card). Required, except for a card: default the statements due (late or due today), otherwise the statement already cut."),
      date: S.date("Payment date, YYYY-MM-DD, not after today (for a card not before it was switched to paying by hand). Default: today."),
      description: S.str("Optional note."),
      close: S.bool("Also close the debt on date: what is left is no longer owed or expected (a loan's later installments are dropped)."),
    }),
    annotations: WRITE,
    async run(args, ctx) {
      const today = ctx.today;
      const given = ["debt", "person", "card"].filter(k => args[k] !== undefined);
      if (!given.length) fail("Pass debt (a debt id from list_debts), person to record a card share payment, or card to mark a card statement paid.");
      if (given.length > 1) fail(`Pass only one of debt, person or card (got ${given.join(" and ")}).`);
      const date = args.date ?? today;
      if (typeof date !== "string" || !validDate(date)) fail('date must be a valid date like "2026-10-18".');
      if (date > today) fail("date must not be after today: record a payment once it is made.");
      const desc = args.description !== undefined ? text(args.description ?? "", "description") : "";
      if (args.close !== undefined && typeof args.close !== "boolean") fail("close must be true or false.");
      const rates = (await ratesOrNull(ctx))?.rates;
      return ctx.mutate(state => {
        if (args.card !== undefined) {
          // Kart ekstresi ödemesi (Ödendi): ilk kişinin TL varlığından; ödemeler en eski ödenmemiş ekstreden kapatır
          if (args.close !== undefined) fail("close is only for a debt; a card has nothing to close.");
          const card = findCard(state, args.card) ?? fail("Cash is not a card: pass a card id, name or last 4 digits.");
          if (!B.tracked(card)) fail(`${card.name}'s statements are not tracked, so they are not paid from the balances. Ask the user; update_card track_statements turns tracking on.`);
          if (!B.manual(card)) fail(`${card.name}'s statements are paid automatically (the day after the due day); there is nothing to mark paid. To mark them paid by hand, update_card auto_pay false first (ask the user).`);
          const cd = B.cardDebt(state, card, today);
          if (cd.since > today) fail(`${card.name} is counted from ${cd.since} (tracking was turned back on today, a day a card payment is dated, so it starts tomorrow): statements due before then don't affect the balances; there is nothing to mark paid today.`);
          if (cd.manualFrom > today) fail(`${card.name}'s statements are paid automatically until ${cd.manualFrom}, when paying by hand starts (a card payment was dated the day it switched); there is nothing to mark paid today.`);
          if (date < cd.manualFrom) fail(`date must not be before ${cd.manualFrom}: ${card.name}'s statements are paid by hand from then on (earlier ones counted as paid automatically).`);
          // Ödemesi gelen (gecikmiş ya da bugün) ekstreler, yoksa kesilmiş ekstre; fazlası ileriki ekstreleri önceden kapatır
          const cut = cd.next?.cut && cd.next.date > today ? cd.next.amount : 0;
          let amount;
          if (args.amount !== undefined) amount = amountArg(args.amount, homeOf(state));
          else if (cd.unpaid > EPS) amount = round(cd.unpaid);
          else if (cut > EPS) amount = round(cut);
          else fail(`amount is required: no statement of ${card.name} is due or cut yet${cd.next ? ` (next: ${round(cd.next.amount)} ${homeOf(state)} so far, due ${cd.next.date})` : ""}.`);
          const payer = state.people[0];
          const x = { id: uid(), kind: "payment", personId: payer.id, cardId: card.id, amount, date, ...(desc && { desc }) };
          state.debts.push(x);
          const after = B.cardDebt(state, card, today);
          const out = { saved: true, payment: paymentView(x, homeOf(state)), card: cardDebtView(state, after, today) };
          // Döner kredi: asgarinin kalanı; son ödeme gününe kadar ödenmeyen kalan faiziyle sonraki ekstreye devreder
          if (after.revolving) {
            out.minimumDue = round(after.minimumDue);
            if (after.minimumDue > EPS && after.next) {
              out.note = `Pay at least ${round(after.minimumDue)} ${homeOf(state)} more by ${after.next.date} (the minimum payment) to avoid a late payment; whatever is left after the due day carries to the next statement with interest.`;
            }
          }
          if (amount > cd.unpaid + cut + EPS) {
            out.warning = `This payment is ${round(amount - cd.unpaid - cut)} ${homeOf(state)} more than the statements due or already cut (${round(cd.unpaid + cut)} ${homeOf(state)}); the rest covers later statements`
              + (after.credit > EPS ? `, and ${round(after.credit)} ${homeOf(state)} is more than the card's whole debt (a credit on the card).` : ".");
          }
          return out;
        }
        if (args.person !== undefined) {
          // Kart payı: debtId'siz ödeme, ilk kişinin TL varlığına girer
          if (args.close !== undefined) fail("close is only for a debt; a card share has nothing to close.");
          const p = findPerson(state, args.person);
          const payer = state.people[0];
          if (p.id === payer.id) fail(`${p.name} pays the cards: card shares are what other people owe ${p.name}. Pass someone else, or a debt.`);
          if (!state.cards.some(c => B.tracked(c))) fail("No card's statements are tracked, so nobody owes a card share. Ask the user; update_card track_statements turns tracking on.");
          if (args.amount === undefined) fail("amount is required.");
          // Takip tarihi henüz yazılmamış kartlar bugünden takipte (uygulamadaki gibi); pay her gün kaymasın
          const cards = B.ensureTracking(state, today);
          if (cards) state.cards = cards;
          const x = { id: uid(), kind: "payment", personId: p.id, amount: amountArg(args.amount, homeOf(state)), date, ...(desc && { desc }) };
          state.debts.push(x);
          const s = B.shares(state, today).get(p.id);
          const out = { saved: true, payment: paymentView(x, homeOf(state)), share: shareView(state, p.id, s, today) };
          if (s.remaining < 0) out.warning = `${p.name} has now paid ${round(-s.remaining)} ${homeOf(state)} more than their card share; it counts as owed back to them.`;
          return out;
        }
        const d = findDebt(state, args.debt);
        if (args.amount === undefined) fail("amount is required.");
        if (date < d.date) fail(`date must not be before the debt's date (${d.date}).`);
        const st = B.status(d, paymentsOfDebt(state, d), today);
        if (st.closed) fail(`This debt was closed on ${d.closed}; reopen it with update_debt (closed: null) first.`);
        const x = { id: uid(), kind: "payment", personId: d.personId, debtId: d.id, amount: amountArg(args.amount, d.asset), date, ...(desc && { desc }) };
        state.debts.push(x);
        // Kendiliğinden ödenen borç bugünle kapanır: geçmiş tarihli kapatma, o günden beri ödenmiş taksitleri silerdi
        if (args.close === true) d.closed = B.auto(d) ? today : date;
        const out = { saved: true, payment: paymentView(x, d.asset), debt: debtView(state, d, today, rates) };
        if (x.amount > st.remaining + 0.005) out.warning = `This payment is more than the ${V.round(st.remaining, d.asset)} ${d.asset} left on the debt.`;
        return out;
      });
    },
  },
  {
    name: "delete_debt_payment",
    title: "Delete debt payment",
    description: "Permanently delete a payment recorded with pay_debt (on a debt, a card share payment or a card statement payment); the debt, share or statement is owed again and the asset balance changes back. A closed debt is reopened (reopened: true), so what the payment covered is not silently written off.",
    inputSchema: obj({ id: S.str("Payment id (debt payments in get_debt / list_debts, card share payments in list_debts shares, card statement payments in list_cards / list_debts cards payments).") }, ["id"]),
    annotations: { ...DESTROY, idempotentHint: true },
    async run(args, ctx) {
      const rates = (await ratesOrNull(ctx))?.rates;
      return ctx.mutate(state => {
        const x = findDebtPayment(state, args.id);
        const d = x.debtId ? B.known(state).items.find(y => y.id === x.debtId) : null;
        state.debts = state.debts.filter(y => y?.id !== x.id);
        // Kapanmış borcun ödemesi silinince borç yeniden açılır (kapatan ödeme silinince kalan sessizce silinmesin)
        const reopened = !!d?.closed;
        if (reopened) delete d.closed;
        const asset = d?.asset ?? homeOf(state);
        const out = { deleted: { id: x.id, date: x.date, amount: V.round(x.amount, asset), asset }, ...(reopened && { reopened: true }) };
        const card = !x.debtId && x.cardId ? cardById(state, x.cardId) : null;
        if (d) out.debt = debtView(state, d, ctx.today, rates);
        else if (card) out.card = cardDebtView(state, B.cardDebt(state, card, ctx.today), ctx.today);
        else if (!x.debtId && !x.cardId) out.share = shareView(state, x.personId, B.shares(state, ctx.today).get(x.personId), ctx.today);
        return out;
      });
    },
  },

  // ── Banka e-postaları ──
  {
    name: "get_inbox_address",
    title: "Bank e-mail address",
    description: `The user's personal address for bank spending notifications. Spending e-mails sent to it are turned into purchases on the card with the matching last 4 digits. Supported banks for now (amount, date, last 4 digits and merchant are read): ${E.BANKS.join(", ")}. Other banks' e-mails are still tried; what cannot be read waits for review (list_inbox), and try_bank_email tests one. Setup: the user can give the address to the bank, or (to keep getting the bank's mails themselves) forward the bank's mails to it from their own mailbox with a rule (Gmail: Settings → Forwarding, add the address, then a filter "from: the bank" → forward; Gmail sends a confirmation code to the address, which list_inbox shows as a verification e-mail with the code and the confirm link). lastEmail is the last e-mail that arrived (kind purchase, verification, test or other): null means nothing has arrived yet. A test e-mail is one the user sends to the address with the subject "${E.TEST_SUBJECT}".`,
    inputSchema: obj(),
    annotations: { ...READ, readOnlyHint: false, idempotentHint: true },
    async run(args, ctx) {
      checkInboxAllowed(ctx);
      const [address, last] = await Promise.all([ctx.inbox.address(false), lastEmail(ctx)]);
      return { address, lastEmail: last };
    },
  },
  {
    name: "renew_inbox_address",
    title: "Renew bank e-mail address",
    description: "Replace the bank e-mail address with a new one. Mail to the old address is rejected from now on, so the user must update it at their bank.",
    inputSchema: obj(),
    annotations: DESTROY,
    async run(args, ctx) {
      checkInboxAllowed(ctx);
      return { address: await ctx.inbox.address(true), note: "Update the notification address at the bank." };
    },
  },
  {
    name: "list_inbox",
    title: "Pending bank e-mails",
    description: "Bank e-mails that have not been processed yet, with what was read from them (amount, date, installments, merchant, card). needsReview explains why one cannot be added automatically. kind verification: a Gmail forwarding confirmation or a bank's address check, not a purchase: give the user verification.link to open (and verification.code for Gmail), then dismiss it. When needsReview says no card has the last 4 digits, ask the user which card it is and set the card's last4 with update_card: check_inbox then adds it (and later ones) automatically. lastEmail: the last e-mail that arrived, processed or not (null: none yet).",
    inputSchema: obj({ include_body: S.bool("Include the e-mail text (e.g. to show a bank verification link).") }),
    annotations: READ,
    async run(args, ctx) {
      checkInboxAllowed(ctx);
      const [state, rows, last] = await Promise.all([ctx.load(), ctx.inbox.pending(), lastEmail(ctx)]);
      return { emails: rows.map(row => emailView(emailItem(state, row), { body: !!args.include_body })), lastEmail: last };
    },
  },
  {
    name: "check_inbox",
    title: "Process bank e-mails",
    description: "Like the app's 'Şimdi kontrol et': adds every pending e-mail that could be fully read and matched to a card as a purchase (for the first person), marks test e-mails processed (tests: how many arrived), and lists the ones that need review.",
    inputSchema: obj(),
    annotations: WRITE,
    async run(args, ctx) {
      checkInboxAllowed(ctx);
      const [state, rows] = await Promise.all([ctx.load(), ctx.inbox.pending()]);
      const items = rows.map(row => emailItem(state, row));
      const ready = items.filter(x => !x.reason);
      const tests = items.filter(x => x.kind === "test");
      // Önce işaretlenir: başka bir cihaz aynı anda okuduysa harcama iki kez eklenmez. Deneme e-postası yalnızca işlendi olur.
      const claim = [...ready, ...tests].map(x => x.row.id);
      const claimed = new Set(claim.length ? await ctx.inbox.claim(claim) : []);
      const toAdd = ready.filter(x => claimed.has(x.row.id));
      let added = [];
      if (toAdd.length) {
        try {
          added = await ctx.mutate(fresh => {
            const personId = fresh.people[0].id;
            return toAdd.map(x => {
              const card = itemCard(fresh, x);
              const p = withRemembered(fresh, { id: uid(), personId, ...emailPurchase(x.parsed, card) });
              fresh.installments.push(p);
              return purchaseView(fresh, p, ctx.today);
            });
          });
        } catch (err) {
          await ctx.inbox.release(toAdd.map(x => x.row.id));
          throw err;
        }
      }
      return {
        added,
        tests: tests.filter(x => claimed.has(x.row.id)).length,
        needsReview: items.filter(x => x.reason && x.kind !== "test").map(x => emailView(x)),
      };
    },
  },
  {
    name: "add_inbox_purchase",
    title: "Add purchase from bank e-mail",
    description: "Add a pending bank e-mail as a purchase and mark it processed. Fields read from the e-mail are used unless overridden (e.g. pass card when it could not be matched, or amount for a foreign-currency charge).",
    inputSchema: obj({ email_id: S.int("emailId from list_inbox."), ...PURCHASE_FIELDS }, ["email_id"]),
    annotations: WRITE,
    async run(args, ctx) {
      checkInboxAllowed(ctx);
      const { email_id: emailId, ...fields } = args;
      const [state, rows] = await Promise.all([ctx.load(), ctx.inbox.pending()]);
      const row = rows.find(r => r.id === Number(emailId)) ?? fail(`No pending e-mail with id ${emailId}.`);
      const x = emailItem(state, row);
      if (!x.card && !x.cash && fields.card === undefined) {
        fail(`${x.reason || "Card could not be matched"}. Pass card (${state.cards.length ? list(state.cards) : "no cards yet"}) or "nakit".`);
      }
      const base = { ...emailPurchase(x.parsed, x.card), personId: undefined };
      if (base.count == null) base.count = 1;
      buildPurchase(state, fields, ctx.today, base, ctx);   // kaydetmeden önce doğrula

      const claimed = await ctx.inbox.claim([row.id]);
      if (!claimed.includes(row.id)) fail("This e-mail was already processed (maybe on another device).");
      try {
        return await ctx.mutate(fresh => {
          const { personId, p } = buildPurchase(fresh, fields, ctx.today, base, ctx);
          const purchase = { id: uid(), personId, ...p };
          fresh.installments.push(purchase);
          return { saved: true, purchase: purchaseView(fresh, purchase, ctx.today), preview: preview(fresh, purchase) };
        });
      } catch (err) {
        await ctx.inbox.release([row.id]);
        throw err;
      }
    },
  },
  {
    name: "dismiss_inbox_email",
    title: "Dismiss bank e-mail",
    description: "Mark a pending bank e-mail as processed without adding a purchase (the app's 'Yok say').",
    inputSchema: obj({ email_id: S.int("emailId from list_inbox.") }, ["email_id"]),
    annotations: { ...WRITE, idempotentHint: true },
    async run(args, ctx) {
      checkInboxAllowed(ctx);
      const id = Number(args.email_id);
      const claimed = await ctx.inbox.claim([id]);
      return { dismissed: claimed.includes(id), emailId: id };
    },
  },
  {
    name: "try_bank_email",
    title: "Test a bank e-mail",
    description: "Read a pasted bank spending notification without saving anything: shows the amount, date, installments, merchant and card that would be used.",
    inputSchema: obj({
      text: S.str("The e-mail text (or the text message, with sms)."),
      sms: S.bool("Read it as a bank text message (SMS) instead of an e-mail, like the iPhone app's Shortcuts action: one-time passwords, statements and other messages that are not purchases are skipped (skipped: true)."),
      hint: {
        type: "object", additionalProperties: false,
        description: "Used by the iPhone app with sms: what its on-device model read from the message. A purchase is not added automatically when this disagrees with what the rules read.",
        properties: { purchase: S.bool("The message reports a completed card purchase."), merchant: S.str("Merchant as written in the message."), amount: S.str('Amount as written in the message, e.g. "1.250,00".') },
      },
    }, ["text"]),
    annotations: READ,
    async run(args, ctx) {
      checkInboxAllowed(ctx);
      const state = await ctx.load();
      const x = emailItem(state, {
        id: null, body: text(args.text, "text"), received_at: new Date().toISOString(),
        ...(args.sms && { source: "sms", hint: args.hint ?? null }),
      });
      const v = emailView(x);
      return {
        kind: v.kind, parsed: v.parsed, ...(v.verification && { verification: v.verification }), matchedCard: v.matchedCard, needsReview: v.needsReview,
        wouldAutoAdd: !x.reason, ...(x.kind === "other" && { skipped: true }),
      };
    },
  },

  // ── İçgörüler ──
  {
    name: "get_insights",
    title: "Insights (İçgörüler)",
    description: "The app's insight cards, most important first: free cash this month (cash coming in — lira and money market funds: income, collections — minus card and cash installments, spending, debt payments and investments; a buy / sale for lira is a transfer, not income; borrowed money and expected collections not counted) or the first month that runs short (spending and payments over cash coming in), installment-to-income ratio for the next months, cards close to their limit, an upcoming jump in payments, a category spending more than usual, which card gives the latest first payment for a purchase made today, recurring payments (subscriptions, rent), debt and loan payments that are late or due within 7 days and statements of cards paid by hand that are past their due day unpaid (borc-vade), money owed to the user that is due — card shares and late receivables (alacak), other people's share this month (only when no card is tracked), the month installments end. Warnings come first, then good news, then the rest. free: shown in the app without Premium (free cash, last installment, today's card); headline: the one-line version the app shows on top of the summary (free cash left at the end of the month, else today's card), or null. Texts are Turkish; data has the numbers.",
    inputSchema: obj(),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const rates = await ratesOrNull(ctx, state);
      // Nakit: uygulamanın varsayılan tanımı (TL ve TL para piyasası fonları; fon bilgisi fiyatla gelir)
      const cash = code => V.isCash(code, V.cashDefault(homeOf(state)), rates?.market?.[code]);
      const insights = I.insights(state, { today: ctx.today, rates: rates?.rates, cash });
      return { today: ctx.today, insights, headline: I.headline(insights), currency: homeOf(state) };
    },
  },
  {
    name: "spending_by_category",
    title: "Spending by category",
    description: "What was bought each month by category (by purchase date; an installment purchase counts fully in the month it was bought), with each category's share and its average over the previous 3 months. Purchases without a category are listed as category null.",
    inputSchema: obj({
      month: S.month("Last month, YYYY-MM. Default: current month."),
      months: S.int("How many months back to include (default 1).", 1, 24),
      person: S.str("Only this person's purchases (id or name)."),
    }),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const last = monthArg(args.month, "month", ctx.today);
      const count = intArg(args.months, "months", 1, 24, 1);
      const person = args.person !== undefined ? findPerson(state, args.person) : null;
      const scoped = person ? { ...state, people: [person] } : state;
      const rates = state.installments.some(p => T.assetOf(p, homeOf(state)) !== homeOf(state)) ? (await ratesOrNull(ctx))?.rates : null;
      const months = [];
      for (let idx = last - count + 1; idx <= last; idx++) {
        const b = I.categoryBreakdown(scoped, idx, rates);
        months.push({
          month: T.monthKey(idx),
          total: round(b.total),
          categories: b.rows.map(r => ({
            category: r.id || null, name: r.name, amount: round(r.value), share: Math.round(r.share * 1000) / 1000,
            previous3MonthAverage: r.average == null ? null : round(r.average),
          })),
        });
      }
      return { months, currency: homeOf(state) };
    },
  },
  {
    name: "get_month_summary",
    title: "Month summary (Ay kapanışı)",
    description: "One month in review, like the app's month summary: what was paid that month (card statements and cash installments, on their due days), the month before and the month after, installment purchases whose last installment was paid that month (finished; freed = the monthly amount they free up from then on), what was spent in the month by purchase date, how many purchases were added, the biggest category and the one that rose most against its average of the previous 3 months. Default: the month before the current one.",
    inputSchema: obj({ month: S.month("Month to review, YYYY-MM. Default: the month before the current one.") }),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const idx = args.month !== undefined ? monthArg(args.month, "month", ctx.today) : T.parseDate(ctx.today).idx - 1;
      const rates = state.installments.some(p => T.assetOf(p, homeOf(state)) !== homeOf(state)) ? (await ratesOrNull(ctx))?.rates : null;
      return { ...I.monthSummary(state, idx, ctx.today, rates), currency: homeOf(state) };
    },
  },
  {
    name: "simulate_purchase",
    title: "Simulate purchase",
    description: "What a purchase would change, without saving it: its payment schedule, each affected month's total payments and free cash before and after (free cash = income minus card payments and outflows, from asset entries), and the card's used limit after. Also compares every card for a purchase on that date (first payment date). Use it to answer \"can I afford this?\" or \"which card should I use?\".",
    inputSchema: obj({
      ...PURCHASE_FIELDS,
      date: S.date("Purchase date, YYYY-MM-DD. Default: today."),
      card: { ...PURCHASE_FIELDS.card, description: PURCHASE_FIELDS.card.description + " Default: the card whose first payment comes latest." },
      person: S.str("Person id or name. Default: the first person."),
    }, ["amount"]),
    annotations: READ,
    async run(args, ctx) {
      const state = await ctx.load();
      const rates = (await ratesOrNull(ctx))?.rates;
      const date = args.date ?? ctx.today;
      if (!validDate(date)) fail('date must be a valid date like "2026-10-18".');
      // Hesaba katılmayan kart (ör. eşinin kartı) önerilmez
      const timing = I.cardTiming(state, date, ctx.today).filter(x => !x.full && B.tracked(x.card));
      const fields = { description: "Simülasyon", ...args, date };
      if (args.card === undefined) fields.card = args.asset === undefined || assetArg(args.asset) === homeOf(state) ? timing[0]?.card.id ?? null : null;
      const { personId, p } = buildPurchase(state, fields, ctx.today, null, ctx);
      const purchase = { id: "simulasyon", personId, ...p };
      const after = { ...state, installments: [...state.installments, purchase] };
      const pays = T.payments(purchase, cardById(state, purchase.cardId), ctx.today);
      const from = pays[0].idx, to = pays[pays.length - 1].idx;
      const flowsOf = s => cashflow(s, from, to, ctx.today);
      const before = flowsOf(state), next = flowsOf(after);
      const card = cardById(state, purchase.cardId);
      return {
        purchase: purchaseView(after, purchase, ctx.today, { schedule: true }),
        months: next.map((m, i) => {
          const a = I.monthFlows(state, m.idx, rates, before, ctx.today), b = I.monthFlows(after, m.idx, rates, next, ctx.today);
          return {
            month: T.monthKey(m.idx),
            paymentsBefore: round(before[i].total), paymentsAfter: round(m.total),
            freeCashBefore: round(a.net), freeCashAfter: round(b.net),
          };
        }),
        card: card ? { name: card.name, limit: round(card.limit), usedAfter: cardView(after, card, ctx.today).used, availableAfter: cardView(after, card, ctx.today).available } : null,
        cardsCompared: timing.map(x => ({ card: x.card.name, firstPayment: x.due, daysUntilFirstPayment: x.days, available: x.available == null ? null : round(x.available) })),
        currency: homeOf(state),
      };
    },
  },

  // ── Yedek ──
  {
    name: "export_data",
    title: "Export data",
    description: "The user's complete data as JSON (people, cards with their statement tracking, purchases, asset entries, debts with their payments) — the same backup as Ayarlar → Dışa aktar.",
    inputSchema: obj(),
    annotations: READ,
    async run(args, ctx) {
      return ctx.load();
    },
  },
  {
    name: "import_data",
    title: "Import data",
    description: "Replace ALL of the user's data with a JSON backup produced by export_data or the app (Ayarlar → İçe aktar). Everything not in the backup is lost; confirm with the user first.",
    inputSchema: obj({ data: { type: "object", description: "Backup object with people, cards and installments arrays (entries and debts too, if any)." } }, ["data"]),
    annotations: DESTROY,
    async run(args, ctx) {
      const data = args.data;
      if (!data || typeof data !== "object" || Array.isArray(data)) fail("data must be a backup object.");
      if (!Array.isArray(data.people) || !Array.isArray(data.installments)) fail("data must contain people and installments arrays.");
      return ctx.mutate(state => {
        const next = T.hydrate(data);
        const home = state.home;   // ana para birimi hesabın (ülkesinin), yedekten gelmez
        for (const k of Object.keys(state)) delete state[k];
        Object.assign(state, next, home ? { home } : {});
        return {
          imported: true, people: next.people.length, cards: next.cards.length, purchases: next.installments.length,
          entries: next.entries.length, debts: next.debts.length,
        };
      });
    },
  },
];

// Sunucunun initialize cevabında LLM'e verilen genel bilgi
export const INSTRUCTIONS = `CashFollow tracks credit card and cash purchases (single or in installments / taksit) for one or more people, and shows when each installment is paid.
- Amounts are in the account's currency (the currency field of the answers; TRY for accounts in Turkey, EUR, USD, GBP… elsewhere — the user picks their country at sign-up), unless an asset says otherwise. Field names ending in Try (tryValue, totalTry…) are in the account's currency. Dates are YYYY-MM-DD, months YYYY-MM, in the user's time zone.
- A card has a statement cutoff day (hesap kesim günü) and a due day (son ödeme günü). A purchase on or before the cutoff day goes into that month's statement; the statement is paid on the due day (same month if the due day is after the cutoff, otherwise the next month). Installments fall into the following statements one month apart. Cash purchases are paid on the purchase day.
- When a card's cutoff / due day changes, statements already cut keep their dates; update_card asks (transition) what happens to the purchases in between — ask the user, don't pick yourself.
- A card's used limit is the sum of installments still to be paid (on a card paid by hand, also its unpaid past statements).
- Cards and people can be referred to by id or name, cards also by their last 4 digits. "nakit" means cash / debit card.
- Asset entries track the account's currency, foreign currencies (USD, EUR, GBP…) and gold in grams (GAU) coming in or going out, once or repeating; balances are their sums of entries dated up to today (repeating ones: the times up to today). A repeating entry or purchase (salary, rent, subscription) is stopped from now on or after a month with repeat_until (update_entry / update_purchase); the times already passed stay. get_assets values them in the account's currency at current exchange rates. Buying foreign currency / gold with the account's currency or selling it back (settle true, price = the rate) is a transfer, not income or spending.
- Funds and stocks (only for accounts in Turkey for now) are asset entries too, in units: TEFAS funds as FON:<code> (search_market finds a fund's code by name) and Borsa İstanbul stocks as BIST:<ticker>. A buy is direction in, a sale out; with a price (TRY per unit; default the current price for today's trades) the amount leaves / enters the TRY balance unless settle is false (units the user already had). get_assets lists holdings with current prices and profit.
- Deleting a card or a person also deletes their purchases (a card also its statement payments, a person also their asset entries and debts); confirm destructive actions with the user.
- Purchases can have a spending category (market, yeme, ulasim, alisveris, elektronik, ev, fatura, saglik, egitim, eglence, seyahat, diger). Set one when you add a purchase if it is clear; the app learns from it. The app also suggests categories with an on-device model.
- Tags (etiketler) group the purchases of one event or project — a trip ("Maldivler"), a wedding, a renovation — across cards, people, categories and months; a purchase can have several. Add them with add_purchase / update_purchase tags or tag_purchases (tagging many at once, e.g. a trip's dates found with list_purchases). "What did the trip cost?" is tag_summary: the whole cost (every installment), paid and left, by category and person; without a tag it lists them. list_purchases tag filters. rename_tag renames, merges or (with an empty name) deletes one.
- get_insights gives the app's insight cards; simulate_purchase answers "can I afford it / which card" without saving; get_month_summary reviews a month (paid, installments that finished, next month, categories).
- Debts and receivables (Borçlar): list_debts shows card debt per card (unpaid installments; the next statement and each person's part), unpaid cash installments, bank loans (each installment counts as paid the day after its date, unless paid by hand) and money borrowed from or lent to someone (add_debt; repaid when recorded with pay_debt, in parts too, or on the installment dates with auto_pay), in TRY/USD/EUR/GAU. Each card's statements are tracked from its trackSince (set automatically; update_card track_statements only when the user asks): from that date a statement leaves the first person's lira balance the day after its due day (on a card paid by hand, when marked paid), and other people's purchases on the card are owed to the user until recorded with pay_debt person=…. get_assets gives totalAssetsTry = netWorthTry + debtsTry.
- Payment mode (auto_pay), per card and per debt: automatic is the default for cards and loans — a statement counts as paid the day after its due day, a loan installment the day after its date. Paid by hand (update_card / add_card auto_pay false; add_debt / update_debt auto_pay false, the default for borrowed / lent) — a statement or installment stays owed until marked paid (Ödendi) with pay_debt (card=… for a card statement: amount defaults to what is due, a partial payment leaves the rest owed; debt=… for a loan or debt) and shows as overdue after its date (list_debts, get_overview debts.unpaidCardStatements, get_insights borc-vade). A loan's mode cannot change once it has an installment between its date and today, a borrowed / lent debt's once it has an installment before today; a card switched back to automatic counts its unpaid past statements as paid, and cannot switch while card payments would stop counting (on a statement's due day, switch the next day; for payments made ahead, delete or reduce them, or wait until the day after those due days); on a day a card payment is dated, switching a card to paid by hand (or turning its tracking back on) starts tomorrow and the card stays automatic today. Don't change a mode unless the user asks.
- Revolving credit (only in countries where card balances carry interest; see "This account" below): a card may have an APR (add_card / update_card apr). On a card paid by hand (auto_pay false) with an APR, what is left of a statement after its due day carries to the next statement, with interest (APR / 12) charged on the next cutoff day; a statement is overdue only if less than its minimum payment (the greater of 40 or 1% of the balance + interest, plus any past-due minimum) was paid. list_cards / list_debts show carried, interestCharged, minimumDue and payoff (months and interest if only the minimum is paid, monthly payment to clear in 12 months); statements show balance, minimum and interest. These are estimates: the bank's own figures (daily balance, fees) can differ a little. Automatic cards are paid in full each month, so no interest.
- Buy now, pay later (only in countries where it is offered, with that country's providers; see "This account" below): add_purchase bnpl = "Pay in 4": the first payment on the purchase date, then every 2 weeks (providers with another plan are named with it under "This account"), from a card (each on the statement of its own date) or cash; what is not charged yet is owed to the provider (list_debts bnpl, debtsByKind.bnpl). Affirm's monthly plans are not Pay in 4: record them as a loan or regular installments.
- Bonus payment (only in Japan, ボーナス払い; see "This account" below): add_purchase / update_purchase bonus "once" puts the whole card purchase on the due day of the card's next bonus month (default August for the summer bonus, January for winter; add_card / update_card bonus_months changes them), "twice" splits it across the next two bonuses (ボーナス2回払い). The bonus is the first whose month is at least 2 months after the purchase's statement cutoff. It counts in the card's statements, limit and cash flow like any payment.
- Bank e-mails (the *_inbox* tools and try_bank_email: Turkish bank notifications turned into purchases) are only available for accounts in Turkey for now.
- Without CashFollow Premium (a subscription in the iPhone app) only get_overview works (due this month, upcoming payments); every other tool, and all writing, needs Premium. If a tool answers that Premium is needed, tell the user how to subscribe instead of retrying.
- Statements: when the user gives a card statement (PDF, photo, pasted text) and asks to add it, the app points them here for that. Read the purchases yourself; for installment lines ("3/6", "6 taksidin 3.'sü") add the whole purchase once with its original total, installment count and purchase date, not each installment. First call list_cards and list_purchases, skip what is already recorded (same card, amount and close date), show the user the list you are about to add and add only after they confirm. Leave out payments, fees, interest and refunds unless asked.
- Reply to the user in their language (the app is in Turkish and English).`;

// ---------- Ülkeye göre araçlar (para.js features) ----------
// Banka e-postası araçları yalnızca Türkiye'de, fon / hisse araması fon ve hisse olan ülkede
const INBOX_TOOLS = ["get_inbox_address", "renew_inbox_address", "list_inbox", "check_inbox", "add_inbox_purchase", "dismiss_inbox_email", "try_bank_email"];
const MARKET_TOOLS = ["search_market"];

// Hesabın ülkesine göre araç listesi (tools/list): ülkede olmayan araçlar ve alanlar çıkar, şimdi al sonra öde
// sağlayıcıları ülkeninkiler. Araçlar yine de kendi doğrulamasını yapar (listede olmayanı çağıran asistana hata döner).
export function toolsFor(ctx) {
  const f = featuresOf(ctx);
  const out = [];
  for (const t of TOOLS) {
    if (!f.bankEmails && INBOX_TOOLS.includes(t.name)) continue;
    if (!f.markets && MARKET_TOOLS.includes(t.name)) continue;
    const props = t.inputSchema?.properties;
    if (!props || !(props.bnpl || props.apr)) { out.push(t); continue; }
    const next = { ...props };
    if (next.bnpl && !f.bnpl.length) delete next.bnpl;
    else if (next.bnpl) {
      const names = bnplNames(f.bnpl);
      next.bnpl = { ...next.bnpl, enum: [...f.bnpl, null], description: next.bnpl.description.replace('only the providers offered in the account\'s country (the enum; "other" for any other provider)', `offered in ${countryLabel(ctx)}: ${names}`) };
    }
    if (next.apr && !f.apr) delete next.apr;
    if (!f.bonus) { delete next.bonus; delete next.bonus_months; }   // bonus ödemesi yalnızca Japonya'da
    out.push({ ...t, inputSchema: { ...t.inputSchema, properties: next } });
  }
  return out;
}

// Ülkenin sağlayıcıları, Pay in 4'ten farklı planı olanlar planıyla: "Klarna, in3 (3 payments, every 30 days), other"
function bnplNames(ids) {
  return ids.map(id => {
    if (id === "other") return "other";
    const p = T.bnplPlan(id), d = T.bnplPlan();
    return p.count === d.count && p.days === d.days ? T.BNPL_NAMES[id] : `${T.BNPL_NAMES[id]} (${p.count} payments, every ${p.days} days)`;
  }).join(", ");
}

// initialize'da verilen bilgi: genel bilgi ve hesabın ülkesinde olanlar
export function instructionsFor(ctx) {
  const f = featuresOf(ctx);
  const names = bnplNames(f.bnpl);
  const has = [
    f.installments === "primary" ? "card installments are common (the app offers them first)" : "most purchases are single payments (installments stay available)",
    f.bnpl.length ? `buy now, pay later with ${names}` : "no buy now, pay later",
    f.apr ? "card APR / revolving credit" : "no card APR (cards are paid in full)",
    f.markets ? "TEFAS funds and Borsa İstanbul stocks" : null,
    f.bankEmails ? "bank e-mails" : null,
    f.bonus ? "bonus payment (ボーナス払い: card purchases paid with the summer / winter bonus)" : null,
  ].filter(Boolean);
  return `${INSTRUCTIONS}\n- This account is in ${countryLabel(ctx)}: ${has.join("; ")}.`;
}

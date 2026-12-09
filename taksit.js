// ---------- Taksit / nakit akışı hesapları (DOM'dan bağımsız) ----------
// Kartlı harcama: harcama tarihi kartın kesim gününe göre bir ekstreye girer, ekstre
// kartın son ödeme gününde ödenir; taksitler sonraki ekstrelere birer ay kayarak düşer.
// Nakit harcama: harcama gününde ödenir (taksitliyse sonraki aylarda aynı gün).
(function (root) {
  const R = typeof module === "object" && module.exports ? require("./tekrar.js") : root.Tekrar;
  const P = typeof module === "object" && module.exports ? require("./para.js") : root.Para;
  const D = typeof module === "object" && module.exports ? require("./dil.js") : root.Dil;   // ay adlarının dili
  const MONTHS = ["Ocak", "Şubat", "Mart", "Nisan", "Mayıs", "Haziran", "Temmuz", "Ağustos", "Eylül", "Ekim", "Kasım", "Aralık"];
  const MONTHS_SHORT = ["Oca", "Şub", "Mar", "Nis", "May", "Haz", "Tem", "Ağu", "Eyl", "Eki", "Kas", "Ara"];
  const CASH = "nakit";   // kartsız harcamaların seri / grup anahtarı

  // Ay aritmetiği tek bir tamsayı üzerinden: "2026-09" ↔ 2026 * 12 + 8
  function monthIndex(ym) {
    const [y, m] = String(ym).split("-").map(Number);
    return y * 12 + m - 1;
  }
  function monthKey(idx) {
    return `${Math.floor(idx / 12)}-${String(idx % 12 + 1).padStart(2, "0")}`;
  }
  const MONTHS_EN = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
  // Diğer dillerde ay adları yerel ayardan (Intl): de "November" / "Nov.", ja "11月"
  const intlMonths = new Map();
  function months(width) {
    const k = `${D.lang}|${width}`;
    if (!intlMonths.has(k)) {
      const f = new Intl.DateTimeFormat(D.locale(), { month: width, timeZone: "UTC" });
      intlMonths.set(k, Array.from({ length: 12 }, (_, m) => f.format(new Date(Date.UTC(2026, m, 15)))));
    }
    return intlMonths.get(k);
  }
  function monthName(idx) { return (D.lang === "tr" ? MONTHS : D.lang === "en" ? MONTHS_EN : months("long"))[idx % 12]; }
  function monthShort(idx) {
    return D.lang === "tr" ? MONTHS_SHORT[idx % 12] : D.lang === "en" ? MONTHS_EN[idx % 12].slice(0, 3) : months("short")[idx % 12];
  }
  function yearOf(idx) { return Math.floor(idx / 12); }
  function daysInMonth(idx) { return new Date(yearOf(idx), idx % 12 + 1, 0).getDate(); }

  // Ayın verilen günü; ay kısaysa son güne çekilir (31 → 28 Şubat)
  function dayOf(idx, day) { return Math.min(day, daysInMonth(idx)); }

  function dateKey(idx, day) {
    return `${monthKey(idx)}-${String(dayOf(idx, day)).padStart(2, "0")}`;
  }

  // "YYYY-MM-DD" → { idx, day }
  function parseDate(s) {
    const m = String(s ?? "").match(/^(\d{4})-(\d{1,2})-(\d{1,2})$/);
    if (!m) return null;
    return { idx: Number(m[1]) * 12 + Number(m[2]) - 1, day: Number(m[3]) };
  }

  function toDate(key) {
    const d = parseDate(key);
    return new Date(yearOf(d.idx), d.idx % 12, d.day);
  }

  function todayKey(now = new Date()) {
    return dateKey(now.getFullYear() * 12 + now.getMonth(), now.getDate());
  }

  function addDays(key, n) {
    const d = toDate(key);
    d.setDate(d.getDate() + n);
    return dateKey(d.getFullYear() * 12 + d.getMonth(), d.getDate());
  }

  // ---------- Kart ----------
  // { id, name, limit, cutoffDay, dueDay, color, last4?, history?, trackSince?, trackOff?, bonusMonths? }
  // bonusMonths: Japonya'da bonus ödemesinin ayları ([yaz, kış]; yoksa [8, 1]; aşağıda bonus).
  // trackSince / trackOff: ekstre takibi (borc.js) — trackSince'tan sonra ödenen ekstreler ilk kişinin TL varlığından düşer.
  // history: kesim / son ödeme günü değişmeden önceki günler, [{ until: "YYYY-MM-DD", cutoffDay, dueDay }] until'e göre
  // sıralı. Kesimi until'e kadar olan ekstreler o günlerle kesilmiştir; sonrakiler bir sonraki günlerle (en son kartın).

  // Tek bir gün düzeninde harcamanın girdiği ekstrenin kesim ayı (kesim günü dahil)
  function statementIndex(terms, date) {
    const d = parseDate(date);
    return d.day <= dayOf(d.idx, terms.cutoffDay) ? d.idx : d.idx + 1;
  }

  // Kesim ayındaki ekstrenin ödendiği ay: son ödeme günü kesimden sonraysa aynı ay
  function dueIndex(terms, statementIdx) {
    return statementIdx + (terms.dueDay > terms.cutoffDay ? 0 : 1);
  }

  // Kartın dönemleri: her gün düzeninin ilk ekstresinin kesim ayı (from) ve son kesim sınırı (until; bugünkünde null)
  function periods(card) {
    let prev = null;
    return [...(card.history || []), { cutoffDay: card.cutoffDay, dueDay: card.dueDay, until: null }].map(t => {
      const from = prev == null ? -Infinity : firstAfter(t, prev);
      prev = t.until;
      return { cutoffDay: t.cutoffDay, dueDay: t.dueDay, until: t.until, from };
    });
  }

  // Kesimi until gününden sonra olan ilk ekstrenin kesim ayı
  function firstAfter(terms, until) {
    const u = parseDate(until);
    return dateKey(u.idx, terms.cutoffDay) > until ? u.idx : u.idx + 1;
  }

  const inPeriod = (t, idx) => t.until == null || dateKey(idx, t.cutoffDay) <= t.until;

  function statementAt(ps, period, idx) {
    const t = ps[period], due = dueIndex(t, idx);
    return { idx, period, cut: dateKey(idx, t.cutoffDay), dueIdx: due, due: dateKey(due, t.dueDay) };
  }

  // Harcamanın girdiği ekstre: { idx (kesim ayı), period, cut, dueIdx (ödeme ayı), due } — cut / due "YYYY-MM-DD"
  function statementOf(card, date, ps = periods(card)) {
    for (let i = 0; i < ps.length; i++) {
      const idx = Math.max(statementIndex(ps[i], date), ps[i].from);
      if (inPeriod(ps[i], idx)) return statementAt(ps, i, idx);
    }
  }

  // Bir sonraki ekstre; dönem bitince sonraki dönemin ilk ekstresi (hiç ekstresi olmayan dönem atlanır)
  function nextStatement(ps, s) {
    if (inPeriod(ps[s.period], s.idx + 1)) return statementAt(ps, s.period, s.idx + 1);
    for (let i = s.period + 1; ; i++) {
      if (inPeriod(ps[i], ps[i].from)) return statementAt(ps, i, ps[i].from);
    }
  }

  const sameTerms = (a, b) => a.cutoffDay === b.cutoffDay && a.dueDay === b.dueDay;

  // Art arda aynı günler tek dönemdir (ekstreler aylık sürer); boş history yazılmaz
  function withHistory(card, list) {
    const history = [];
    for (const h of list) {
      if (history.length && sameTerms(history[history.length - 1], h)) history[history.length - 1] = h;
      else history.push(h);
    }
    if (history.length && sameTerms(history[history.length - 1], card)) history.pop();
    const { history: _, ...rest } = card;
    return history.length ? { ...rest, history } : rest;
  }

  // Kesimi until'e kadar olan ekstreler bugünkü düzende kalır, sonrakiler yeni günlerle kesilir
  function retermCard(card, terms, until) {
    const history = [];
    for (const t of periods(card)) {
      const end = t.until == null || t.until > until ? until : t.until;
      history.push({ until: end, cutoffDay: t.cutoffDay, dueDay: t.dueDay });
      if (end === until) break;
    }
    return withHistory({ ...card, ...terms }, history);
  }

  // Kesim / son ödeme günü değişirken arada kalan harcamalar için seçenekler:
  //   old: açık ekstre (bugünkü harcamanın girdiği) eski günlerle kesilir, sonrakiler yeni günlerle
  //   new: kesilmiş ekstreler kalır, yeni günler bugünden başlar; açık ekstredekiler yeni günlere göre bir ekstreye girer
  //   fix: günler yanlış girilmişti; geçmiş ekstreler dahil bütün ödemeler yeni günlerle hesaplanır
  // cards: her seçenekte kart. choices: bu karttaki harcamalarda farklı sonuç veren seçenekler; birden azsa sormaya gerek
  // yoktur, card kullanılır. open: açık ekstre ve ona düşen ödemeler, next: "new" seçilirse bugünkü harcamanın girdiği ekstre.
  function termChoices(card, terms, purchases, today) {
    const fix = withHistory({ ...card, ...terms }, card.history || []);
    if (sameTerms(card, terms)) return { choices: [], card: fix };
    const open = statementOf(card, today);
    const cards = {
      old: retermCard(card, terms, open.cut),
      new: retermCard(card, terms, addDays(today, -1)),
      fix,
    };
    const mine = purchases.filter(p => p.cardId === card.id && parseDate(p.date));   // tarihsizler ödeme ayında kalır
    const plan = c => JSON.stringify(mine.map(p => payments(p, c).map(x => x.key)));
    const plans = { old: plan(cards.old), new: plan(cards.new), fix: plan(fix) };
    const choices = ["old", "new", "fix"].filter(k => k === "new" || plans[k] !== plans.new);
    if (choices.length < 2) return { choices: [], card: fix, cards };

    const due = mine.flatMap(p => payments(p, card)).filter(x => x.idx === open.dueIdx && x.key === open.due);
    return {
      choices, cards,
      open: { cut: open.cut, due: open.due, count: due.length, total: due.reduce((s, x) => s + x.amount, 0) },
      next: statementOf(cards.new, today),
    };
  }

  // ---------- Harcama ----------
  // { id, personId, cardId, desc, total, count, date?: "YYYY-MM-DD", firstDue?: "YYYY-MM", planCount?, asset?,
  //   repeat?, every?, unit?, bnpl?, bonus? }
  // date: harcama tarihi. Tarihi bilinmeyen (Excel'den gelen) kayıtlarda firstDue kalan ilk taksitin
  // ödendiği ay, count/total kalan taksitler, planCount alışverişin asıl taksit sayısıdır.
  // asset: harcamanın varlığı (USD, EUR, GAU); yoksa TL. Döviz ve altın harcaması kartsız, peşindir; TL nakit akışına
  // girmez, yalnızca o varlığın bakiyesinden düşer. Kartsız (nakit) harcamalar ödendikçe varlığın bakiyesinden düşer.
  // repeat / every / unit: harcama date'ten başlayıp her N gün / hafta / ayda bir yinelenir (tekrar.js); her tekrar
  // kendi tarihiyle aynı karta, aynı taksitle ayrı bir alışveriştir.
  // Harcamanın para birimi: asset yoksa ana para birimi (home, para.js; verilmezse TL)
  const FOREIGN = ["USD", "EUR", "GAU"];
  function assetOf(p, home = "TRY") { return (P.isCurrency(p?.asset) || p?.asset === "GAU") && p.asset !== home ? p.asset : home; }

  // ---------- Şimdi al sonra öde (BNPL, "Pay in 4") ----------
  // bnpl sağlayıcıyla (klarna, afterpay, …) tarihli, tekrarlamayan harcama: count ödeme, ilki date günü, sonrakiler
  // sağlayıcının gün aralığıyla (bnplPlan: Pay in 4 iki haftada bir; Hollanda'nın in3, Riverty ve Billink'i 3 ödeme,
  // 30 günde bir). Kartla ödenen her ödeme kendi gününün ekstresine girer (at: çekim günü; at bugünden sonraysa
  // henüz karta yansımadı, sağlayıcıya borçtur: borc.js bnplDebt). Kuruşlar tam bölünür, artığı ilk ödeme alır
  // (99,99 → 25,02 + 3 × 24,99). Bütün sağlayıcılar; bir ülkede sunulanlar para.js features(ülke).bnpl. Başka ülkenin
  // sağlayıcısıyla kayıtlı harcama da geçerlidir (ülke değişse de kayıt bozulmaz).
  const BNPL = ["klarna", "afterpay", "affirm", "paypal", "zip", "sezzle", "clearpay", "alma", "scalapay", "tabby", "tamara",
    "riverty", "in3", "billink", "other"];
  const BNPL_NAMES = {
    klarna: "Klarna", afterpay: "Afterpay", affirm: "Affirm", paypal: "PayPal", zip: "Zip", sezzle: "Sezzle",
    clearpay: "Clearpay", alma: "Alma", scalapay: "Scalapay", tabby: "Tabby", tamara: "Tamara",
    riverty: "Riverty", in3: "in3", billink: "Billink", other: "Diğer",
  };
  const BNPL_DAYS = 14;   // Pay in 4: iki haftada bir
  // Sağlayıcının planı: { count (formdaki ödeme sayısı), days (ödemeler arası gün) }. Listede olmayan Pay in 4'tür.
  // Hollanda: in3 "nu, over 30 en over 60 dagen"; Riverty ve Billink "in 3 termijnen", ayda bir.
  const BNPL_PLANS = { in3: { count: 3, days: 30 }, riverty: { count: 3, days: 30 }, billink: { count: 3, days: 30 } };
  function bnplPlan(id) { return { count: 4, days: BNPL_DAYS, ...BNPL_PLANS[id] }; }
  // Harcamanın ödemeleri arası gün
  function bnplDays(p) { return bnplPlan(p?.bnpl).days; }
  function bnpl(p) {
    return BNPL.includes(p?.bnpl) && !!parseDate(p.date) && p.count >= 2 && R.rule(p) == null;
  }
  function bnplName(p) { return p?.bnpl === "other" ? D.t("Diğer") : BNPL_NAMES[p?.bnpl] ?? ""; }
  // Ödeme tutarları (kuruşla): [ilk, …düzenli]
  function bnplAmounts(p) {
    const cents = Math.round(p.total * 100), base = Math.floor(cents / p.count);
    return Array.from({ length: p.count }, (_, k) => (k ? base : cents - base * (p.count - 1)) / 100);
  }

  // ---------- Bonus ödemesi (Japonya, ボーナス払い) ----------
  // bonus: true, kartlı, tarihli, tekrarlamayan harcama: tutar kartın bonus ayındaki son ödeme gününde tek seferde
  // ödenir (count 1, ボーナス一括払い) ya da art arda iki bonus ayına yarı yarıya bölünür (count 2, ボーナス2回払い).
  // Çoğu Japon kartında faizsizdir. Bonus ayları kartta (bonusMonths: [yaz, kış], ay numarası); yoksa Ağustos ve Ocak
  // (yaz bonusu Temmuz / Ağustos, kış bonusu Aralık / Ocak ekstresiyle ödenir). Harcama, ekstresi bonus ayından en az
  // BONUS_LEAD ay önce kesilen ilk bonusa girer: kesim 15 / ödeme ertesi ay 10 olan kartta 15 Haziran'a kadar
  // alınan Ağustos'ta, 16 Haziran – 15 Kasım arası Ocak'ta ödenir (kartların "16 Haz – 15 Tem gibi bonus
  // kullanılamayan" aralıkları ayrıca tutulmaz: o aralıkta alınan bir sonraki bonusa girer). Kart yoksa bonus yok
  // sayılır (normal ödeme planı).
  const BONUS_MONTHS = [8, 1];
  const BONUS_LEAD = 2;
  // Kartın bonus ayları: iki farklı ay (1–12), [yaz, kış]; geçersizse null
  function validBonusMonths(list) {
    if (!Array.isArray(list) || list.length !== 2) return null;
    const [a, b] = list.map(Number);
    return Number.isInteger(a) && Number.isInteger(b) && a >= 1 && a <= 12 && b >= 1 && b <= 12 && a !== b ? [a, b] : null;
  }
  function bonusMonths(card) { return validBonusMonths(card?.bonusMonths) ?? BONUS_MONTHS; }
  function bonus(p) {
    return p?.bonus === true && !!parseDate(p.date) && (p.count === 1 || p.count === 2) && R.rule(p) == null;
  }
  // Tutarlar: tek bonus tamamı; iki bonusta yarısı (tam sayı tutar tam sayı bölünür — yen —, değilse kuruşla), artığı ilk
  function bonusAmounts(p) {
    if (p.count !== 2) return [p.total];
    const unit = Number.isInteger(p.total) ? 1 : 100;
    const all = Math.round(p.total * unit), half = Math.floor(all / 2);
    return [(all - half) / unit, half / unit];
  }
  // from ayı ve sonrasındaki ilk bonus ayı
  function nextBonusIdx(months, from) {
    for (let i = from; i < from + 12; i++) if (months.includes(i % 12 + 1)) return i;
    return from;
  }
  // Bonus ödemeleri: [{ idx (ödeme ayı), key (o ayın son ödeme günü), season: "summer" | "winter" }]. Ödeme günü bonus ayında
  // ödenen ekstrenin günüdür (kart günleri değiştiyse o dönemin günleri)
  function bonusSchedule(card, date, count = 1) {
    const ps = periods(card), months = bonusMonths(card);
    let s = statementOf(card, date, ps), b = nextBonusIdx(months, s.idx + BONUS_LEAD);
    const out = [];
    for (let k = 0; k < count; k++) {
      while (s.dueIdx < b) s = nextStatement(ps, s);
      out.push({ idx: b, key: s.dueIdx === b ? s.due : dateKey(b, card.dueDay), season: b % 12 + 1 === months[0] ? "summer" : "winter" });
      b = nextBonusIdx(months, b + 1);
    }
    return out;
  }
  // Görünen ad: "Yaz bonusu" / "Kış bonusu" (tek bonus, hangisi olduğu tarihten ve karttan) ya da "2 bonus"
  function bonusName(p, card) {
    if (p?.count === 2) return D.t("2 bonus");
    const s = card && parseDate(p?.date) ? bonusSchedule(card, p.date, 1)[0].season : null;
    return s === "summer" ? D.t("Yaz bonusu") : s === "winter" ? D.t("Kış bonusu") : D.t("Bonus");
  }

  function perInstallment(p) { return bnpl(p) ? bnplAmounts(p).at(-1) : bonus(p) ? bonusAmounts(p).at(-1) : p.total / p.count; }
  function planLength(p)     { return Math.max(p.planCount || 0, p.count); }
  function originalTotal(p)  { return bnpl(p) || bonus(p) ? p.total : perInstallment(p) * planLength(p); }

  // Tekrarlayan harcama (tarihi olan)
  function repeats(p) { return R.rule(p) != null && !!parseDate(p.date); }

  // Ödemeler: [{ idx (ödeme ayı), key ("YYYY-MM-DD"), no (1 tabanlı), amount, bonus? ("summer" | "winter") }], tarihe göre sıralı.
  // Tekrarlayan harcamada her tekrarın ödemeleri; at: tekrarın tarihi, occ: kaçıncı tekrar (0 tabanlı). N kez
  // tekrarlayanın bütün tekrarları, süresizin until gününe (varsayılan bugün) kadar gelenleri.
  function payments(p, card, until) {
    if (!repeats(p)) return paymentsOnce(p, card);
    const end = R.rule(p).n ? R.lastDate(p) : until ?? todayKey();
    const out = [];
    for (const { k, date } of R.between(p, p.date, end)) {
      for (const x of paymentsOnce({ ...p, date }, card)) out.push({ ...x, at: date, occ: k });
    }
    return out.sort((a, b) => (a.key < b.key ? -1 : a.key > b.key ? 1 : a.occ - b.occ));
  }

  function paymentsOnce(p, card) {
    if (bnpl(p)) {
      return bnplAmounts(p).map((amount, k) => {
        const at = addDays(p.date, bnplDays(p) * k);
        const s = card ? statementOf(card, at) : null;
        return { idx: s ? s.dueIdx : parseDate(at).idx, key: s ? s.due : at, no: k + 1, amount, at };
      }).sort((a, b) => (a.key < b.key ? -1 : a.key > b.key ? 1 : a.no - b.no));
    }
    if (bonus(p) && card) {
      const when = bonusSchedule(card, p.date, p.count);
      return bonusAmounts(p).map((amount, k) => ({ idx: when[k].idx, key: when[k].key, no: k + 1, amount, bonus: when[k].season }));
    }
    const amount = perInstallment(p);
    const d = parseDate(p.date);
    const paid = planLength(p) - p.count;
    const out = [];
    if (card && d) {
      // Her taksit bir sonraki ekstreye düşer; kart günleri değiştiyse ekstre kendi günleriyle kesilip ödenir
      const ps = periods(card);
      for (let k = 0, s = statementOf(card, p.date, ps); k < p.count; k++, s = nextStatement(ps, s)) {
        out.push({ idx: s.dueIdx, key: s.due, no: paid + k + 1, amount });
      }
      return out;
    }
    let first, day;
    if (card) {
      first = monthIndex(p.firstDue);
      day = card.dueDay;
    } else {
      first = d ? d.idx : monthIndex(p.firstDue);
      day = d ? d.day : 1;
    }
    for (let k = 0; k < p.count; k++) {
      out.push({ idx: first + k, key: dateKey(first + k, day), no: paid + k + 1, amount });
    }
    return out;
  }

  // Süresiz tekrarlayan harcama: ödemeleri bitmez (akış ve özet ileriye bakarken hesaba katılır)
  function endless(p) { return repeats(p) && R.rule(p).n === 0; }

  // fromIdx ayı ve sonrasında ödenecek taksit sayısı
  function remainingFrom(list, fromIdx) {
    return list.filter(x => x.idx >= fromIdx).length;
  }

  // Bugün ve sonrasında ödenecek tutar — kart limitinden düşen kısım. Tekrarlayan harcamanın tarihi gelmemiş
  // tekrarları henüz karttan çekilmemiştir, sayılmaz.
  function outstanding(list, today) {
    return list.filter(x => x.key >= today && !(x.at > today)).reduce((s, x) => s + x.amount, 0);
  }

  // Kartsız (nakit) harcamaların today'e kadar (dahil) ödenen kısmı, varlık başına: { TRY: 1250, USD: 40 }.
  // Varlık bakiyesinden düşer (varlik.js balances). Kartı silinmiş harcama da nakit sayılır (buildCashflow gibi).
  function cashSpent(purchases, cards, today, home = "TRY") {
    const ids = new Set(cards.map(c => c.id));
    const out = {};
    for (const p of purchases) {
      if (ids.has(p.cardId)) continue;
      const paid = payments(p, null, today).filter(x => x.key <= today).reduce((s, x) => s + x.amount, 0);
      if (paid) out[assetOf(p, home)] = (out[assetOf(p, home)] || 0) + paid;
    }
    return out;
  }

  // Ay ay nakit akışı: her ay kişi / kart toplamları ve tarih + kart bazında ödemeler
  function buildCashflow(people, cards, purchases, fromIdx, toIdx, home = "TRY") {
    const known = new Set(people.map(p => p.id));
    const cardById = new Map(cards.map(c => [c.id, c]));
    const cardOrder = new Map(cards.map((c, i) => [c.id, i]));
    const months = new Map();
    for (let idx = fromIdx; idx <= toIdx; idx++) {
      months.set(idx, { idx, total: 0, byPerson: {}, byCard: {}, events: new Map() });
    }

    const until = dateKey(toIdx, 31);
    for (const p of purchases) {
      if (!known.has(p.personId) || assetOf(p, home) !== home) continue;   // döviz / altın harcaması TL akışına girmez
      const card = cardById.get(p.cardId);
      const cardKey = card ? card.id : CASH;
      for (const pay of payments(p, card, until)) {
        const m = months.get(pay.idx);
        if (!m) continue;
        const key = `${pay.key}|${cardKey}`;
        let ev = m.events.get(key);
        if (!ev) {
          ev = { key, date: pay.key, cardId: card ? card.id : null, total: 0, byPerson: {}, items: [] };
          m.events.set(key, ev);
        }
        ev.total += pay.amount;
        ev.byPerson[p.personId] = (ev.byPerson[p.personId] || 0) + pay.amount;
        ev.items.push({ purchase: p, no: pay.no, amount: pay.amount, at: pay.at, ...(pay.bonus && { bonus: pay.bonus }) });
        m.total += pay.amount;
        m.byPerson[p.personId] = (m.byPerson[p.personId] || 0) + pay.amount;
        m.byCard[cardKey] = (m.byCard[cardKey] || 0) + pay.amount;
      }
    }

    const rank = id => (id == null ? Infinity : cardOrder.get(id));
    return [...months.values()].map(m => ({
      ...m,
      events: [...m.events.values()].sort((a, b) => a.date.localeCompare(b.date) || rank(a.cardId) - rank(b.cardId)),
    }));
  }

  // ---------- Kayıtlı veri ----------
  // { people: [{ id, name, color }], cards: [kart], installments: [harcama], entries: [varlık hareketi (varlik.js)],
  //   debts: [borç / alacak / kredi / ödeme (borc.js)] }
  const SERIES_COUNT = 8;   // styles.css'teki --s1…--s8

  function defaultState() {
    return {
      people: [{ id: "ben", name: D.t("Ben"), color: 0 }],   // İngilizcede "Me" (dil.js)
      cards: [],              // { id, name, limit, cutoffDay, dueDay, color, last4?, history?, trackSince?, trackOff? }
      installments: [],       // harcamalar
      entries: [],            // TL / döviz / altın giriş ve çıkışları
      debts: [],              // borçlar, alacaklar, krediler ve ödemeleri
    };
  }

  function validDay(v) {
    const d = Math.round(Number(v));
    return d >= 1 && d <= 31 ? d : null;
  }

  // Kartın eski günleri: geçersiz kayıtlar atılır, until'e göre sıralanır; boşsa null
  function validHistory(list) {
    if (!Array.isArray(list)) return null;
    const out = [];
    for (const h of list) {
      const m = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(String(h?.until ?? ""));
      const cutoffDay = validDay(h?.cutoffDay), dueDay = validDay(h?.dueDay);
      if (!m || m[2] < 1 || m[2] > 12 || m[3] < 1 || m[3] > 31 || !cutoffDay || !dueDay) continue;
      out.push({ until: dateKey(Number(m[1]) * 12 + Number(m[2]) - 1, Number(m[3])), cutoffDay, dueDay });
    }
    out.sort((a, b) => a.until.localeCompare(b.until));
    return out.length ? out : null;
  }

  // Son ödeme günü bilinen ama kesimi bilinmeyen kart: kesim, yasal 10 günlük aralıkla tahmin edilir
  function defaultCard(dueDay, id, color) {
    const due = validDay(dueDay) || 22;
    return { id, name: "Kredi kartı", limit: 0, cutoffDay: ((due - 11 + 31) % 31) + 1, dueDay: due, color };
  }

  // Renk kişiye / karta bağlıdır, sırasına değil: yeni kayıt boştaki ilk rengi alır
  function nextColor(list) {
    const used = new Set(list.map(x => x.color));
    for (let c = 0; c < SERIES_COUNT; c++) if (!used.has(c)) return c;
    return list.length % SERIES_COUNT;
  }

  // Eski sürümlerden gelen veriyi bugünkü biçime taşır. Nakit akışı sürümünden kalan alanlar
  // (entriesByDate, recurring…) olduğu gibi kalır; buluta yazılmazlar (cashflow_data'da dururlar).
  function hydrate(data) {
    const s = { ...defaultState(), ...data };
    if (!Array.isArray(s.people)) s.people = defaultState().people;
    if (!Array.isArray(s.cards)) s.cards = [];
    if (!Array.isArray(s.installments)) s.installments = [];
    if (!Array.isArray(s.entries)) s.entries = [];
    if (!Array.isArray(s.debts)) s.debts = [];
    s.cards = s.cards.map(c => {
      if (!c || typeof c !== "object" || !("history" in c)) return c;
      const { history, ...rest } = c;
      const h = validHistory(history);
      return h ? { ...rest, history: h } : rest;
    });

    // İlk taksit sürümü: tek kart (dueDay) ve "Ekstre" ayı → varsayılan kart + ilk ödeme ayı
    if (s.installments.some(i => i.statement)) {
      let card = s.cards[0];
      if (!card) { card = defaultCard(s.dueDay, "kart", 0); s.cards = [card]; }
      s.installments = s.installments.map(i => {
        if (!i.statement) return i;
        const { statement, planCount, ...rest } = i;
        return { ...rest, cardId: i.cardId || card.id, ...fromStatement({ statement, count: i.count, total: i.total, planCount }) };
      });
    }
    delete s.dueDay;
    return s;
  }

  // ---------- Excel içe aktarma ----------
  function normalize(s) {
    return String(s ?? "").trim().toLocaleLowerCase("tr-TR").replace(/\s+/g, " ");
  }

  function titleCase(s) {
    return String(s).trim().split(/\s+/)
      .map(w => w.charAt(0).toLocaleUpperCase("tr-TR") + w.slice(1)).join(" ");
  }

  // Sayı ya da "4.821,12" / "4821.12" gibi metin
  function toNumber(v) {
    if (typeof v === "number") return v;
    const s = String(v ?? "").trim().replace(/[₺\s]/g, "");
    if (!s) return NaN;
    return Number(s.includes(",") ? s.replace(/\./g, "").replace(",", ".") : s);
  }

  function monthFromName(s) {
    return MONTHS_SHORT.findIndex(n => s.startsWith(normalize(n)));
  }

  // "Eylül", "Eylül 2026", "2026-09" ya da Date → "YYYY-MM".
  // Yılsız ay adı içinde bulunulan yıla oturtulur; bir sonraki aydan ilerideyse geçen yıla.
  function parseStatement(value, today = new Date()) {
    if (value instanceof Date && !isNaN(value)) return monthKey(value.getFullYear() * 12 + value.getMonth());
    const s = normalize(value);
    const iso = s.match(/^(\d{4})-(\d{1,2})/);
    if (iso) return monthKey(Number(iso[1]) * 12 + Number(iso[2]) - 1);
    const mi = monthFromName(s);
    if (mi < 0) return null;
    const y = s.match(/\d{4}/);
    let year = y ? Number(y[0]) : today.getFullYear();
    if (!y && mi > today.getMonth() + 1) year -= 1;
    return monthKey(year * 12 + mi);
  }

  // Excel'deki satır: "Ekstre" ayından itibaren kalan "Taksit" sayısı; ekstre bir sonraki ay ödenir.
  // Önceden ödenmiş taksitlerin tarihi bilinmediği için yalnızca planCount olarak saklanır.
  function fromStatement({ statement, count, total, planCount }) {
    const item = { firstDue: monthKey(monthIndex(statement) + 1), count, total };
    if (planCount > count) item.planCount = planCount;
    return item;
  }

  // Bir sayfanın satırları → harcamalar. Başlığında "Ürün" olmayan sayfa (ör. özet) null döner.
  function parseSheetRows(rows, today) {
    const hi = rows.findIndex(r => Array.isArray(r) && r.some(c => normalize(c) === "ürün"));
    if (hi < 0) return null;
    const col = {};
    rows[hi].forEach((c, i) => { const k = normalize(c); if (k && !(k in col)) col[k] = i; });
    const cell = (r, name) => (name in col ? r[col[name]] : undefined);

    const items = [];
    let skipped = 0;
    for (const r of rows.slice(hi + 1)) {
      if (!Array.isArray(r)) continue;
      const desc = String(cell(r, "ürün") ?? "").trim();
      if (!desc) continue;
      const count = Math.round(toNumber(cell(r, "taksit")));
      const statement = parseStatement(cell(r, "ekstre"), today);
      const per = toNumber(cell(r, "taksit tutarı"));
      let total = toNumber(cell(r, "toplam"));
      if (!(total > 0) && per > 0) total = per * count;
      if (!statement || !(count > 0) || !(total > 0)) { skipped++; continue; }
      const original = toNumber(cell(r, "orijinal tutar"));
      const planCount = original > 0 ? Math.round(original / (total / count)) : 0;
      items.push({ desc, ...fromStatement({ statement, count, total, planCount }) });
    }
    return { items, skipped };
  }

  // Sayfalar → kişiler. Özet sayfasındaki "22 Ekim" gibi başlıklardan son ödeme günü okunur.
  function parseWorkbook(sheets, today = new Date()) {
    const people = [];
    let dueDay = null, skipped = 0;
    for (const { name, rows } of sheets) {
      const parsed = parseSheetRows(rows, today);
      if (parsed) {
        people.push({ name: titleCase(name), installments: parsed.items });
        skipped += parsed.skipped;
        continue;
      }
      for (const r of rows) {
        for (const c of Array.isArray(r) ? r : []) {
          const m = normalize(c).match(/^(\d{1,2}) (\S+)$/);
          if (dueDay == null && m && monthFromName(m[2]) >= 0 && Number(m[1]) <= 31) dueDay = Number(m[1]);
        }
      }
    }
    return { people, dueDay, skipped };
  }

  // ---------- Tek satırla kayıt ----------
  // Harcama formunda "Ne alındı?" alanına yazılan tek satırdan tutar, taksit, kart ve ad:
  //   "buzdolabı 36000 bonus 6 taksit" → { desc: "buzdolabı", amount: 36000, count: 6, cardId: <Bonus>, sure: true }
  // Tutar: satırdaki sayılardan para işareti / birimi olan, yoksa en büyüğü ("iphone 15 64000" → 64000); "36 bin", "36k".
  // Taksit: "6 taksit", "6 ay", "x6", "6x", "6 installments"; "peşin" / "tek çekim" 1. Kart: kartın adı (ek alabilir:
  // "bonusla", "Bonus'a") ya da "nakit" / "cash". decimal: ondalık ayracı ("," ise nokta binliktir). Tutar yoksa null.
  // sure: yanlışlıkla ad içindeki sayıyı tutar sanmamak için ("iPhone 15") — taksit ya da kart da bulunduysa ya da
  // tutar 100 ve üstüyse true; formlar yalnızca o zaman doldurur.
  const fold = s => String(s ?? "").toLocaleLowerCase("tr-TR").normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/ı/g, "i");
  const QUICK_SUFFIX = /^['’]?(l[ae]|yl[ae]|[ae]|y[ae]|[dt][ae]n)?$/;
  const QUICK_AFTER = new Set(["ile", "kartiyla", "kartina", "karta", "karti", "kart", "kartindan", "card"]);
  const QUICK_BEFORE = new Set(["with", "on", "by"]);
  function quickNumber(t, decimal) {
    const m = /^(\p{Sc}?)(\d[\d.,]*)(k|bin|tl|try|lira|usd|eur)?(\p{Sc}?)$/iu.exec(t);   // "s24" gibi model adları sayı değildir
    if (!m) return null;
    let n = m[2].replace(/[.,]+$/, "");
    const dot = decimal !== ",";
    const [thousand, dec] = dot ? [",", "."] : [".", ","];
    if (n.includes(dec) && !new RegExp(`^\\d{1,3}(\\${dec}\\d{3})+$`).test(n) || n.includes(thousand)) {
      n = n.split(thousand).join("").replace(dec, ".");
    } else if (n.includes(dec)) {
      n = n.split(dec).join("");   // "36.000" ondalık ayracı nokta olan yerde de binliktir (üçer hane)
    }
    let v = Number(n);
    if (!Number.isFinite(v)) return null;
    const unit = (m[3] || "").toLowerCase();
    if (unit === "k" || unit === "bin") v *= 1000;
    return { value: v, marked: !!(m[1] || m[4] || (unit && unit !== "k" && unit !== "bin")), mult: unit === "k" || unit === "bin" };
  }
  function parseLine(text, { cards = [], decimal = "," } = {}) {
    let words = String(text ?? "").trim().split(/\s+/).filter(Boolean).map(w => ({ w, f: fold(w), used: false }));
    if (words.length < 2) return null;
    let count = null, cardId = null;

    // Taksit
    for (let i = 0; i < words.length && count == null; i++) {
      const f = words[i].f, next = words[i + 1];
      let m;
      if ((m = /^(\d{1,2})(taksit\w*|ay|aylik|x|t|installments?|months?|mo)$/.exec(f)) || (m = /^x(\d{1,2})$/.exec(f))) {
        count = Number(m[1]); words[i].used = true;
      } else if (/^\d{1,2}$/.test(f) && next && /^(taksit\w*|ay|aylik|installments?|months?)$/.test(next.f)) {
        count = Number(f); words[i].used = next.used = true;
      } else if (f === "pesin" || (f === "tek" && next && /^cekim/.test(next.f))) {
        count = 1; words[i].used = true; if (f === "tek") next.used = true;
      }
    }
    if (count != null && !(count >= 1 && count <= 60)) count = null;

    // Kart: en uzun addan başlanır; ad birden çok sözcük olabilir
    const names = cards.map(c => ({ id: c.id, parts: fold(c.name).split(/\s+/).filter(Boolean) })).filter(c => c.parts.length)
      .sort((a, b) => b.parts.join(" ").length - a.parts.join(" ").length);
    const mark = (from, n) => {
      for (let k = from; k < from + n; k++) words[k].used = true;
      const after = words[from + n], before = words[from - 1];
      if (after && !after.used && QUICK_AFTER.has(after.f)) after.used = true;
      if (before && !before.used && QUICK_BEFORE.has(before.f)) before.used = true;
    };
    outer: for (const c of names) {
      for (let i = 0; i + c.parts.length <= words.length; i++) {
        const ok = c.parts.every((part, k) => {
          const x = words[i + k];
          if (x.used) return false;
          return k < c.parts.length - 1 ? x.f === part : x.f.startsWith(part) && QUICK_SUFFIX.test(x.f.slice(part.length));
        });
        if (ok) { cardId = c.id; mark(i, c.parts.length); break outer; }
      }
    }
    if (cardId == null) {
      const i = words.findIndex(x => !x.used && /^(nakit|nakitle|cash)$/.test(x.f));
      if (i >= 0) { cardId = CASH; mark(i, 1); }
    }

    // Tutar
    let best = null;
    words.forEach((x, i) => {
      if (x.used) return;
      const n = quickNumber(x.f, decimal);
      if (!n) return;
      const next = words[i + 1];
      const unit = next && !next.used ? next.f : "";
      const bin = unit === "bin" || unit === "k";
      const money = /^(tl|try|lira|usd|eur|dolar|euro)$/.test(unit) || /^\p{Sc}$/u.test(next?.w ?? "");
      const cand = { i, extra: bin || money ? 1 : 0, value: bin ? n.value * 1000 : n.value, marked: n.marked || money };
      if (!(cand.value > 0)) return;
      if (!best || (cand.marked && !best.marked) || (cand.marked === best.marked && cand.value > best.value)) best = cand;
    });
    if (!best) return null;
    for (let k = best.i; k <= best.i + best.extra; k++) words[k].used = true;

    const desc = words.filter(x => !x.used).map(x => x.w).join(" ").replace(/^[\s,;:–-]+|[\s,;:–-]+$/g, "");
    const amount = Math.round(best.value * 100) / 100;
    return { desc, amount, count, cardId, sure: count != null || cardId != null || amount >= 100 };
  }

  const api = {
    MONTHS, MONTHS_SHORT, CASH, SERIES_COUNT,
    monthIndex, monthKey, monthName, monthShort, yearOf, daysInMonth, dayOf, dateKey, parseDate, toDate, todayKey,
    addDays, statementIndex, dueIndex, periods, statementOf, nextStatement, retermCard, termChoices,
    FOREIGN, assetOf, perInstallment, planLength, originalTotal, repeats, payments, endless, remainingFrom, outstanding, cashSpent,
    BNPL, BNPL_NAMES, BNPL_DAYS, BNPL_PLANS, bnplPlan, bnplDays, bnpl, bnplName, bnplAmounts,
    BONUS_MONTHS, BONUS_LEAD, validBonusMonths, bonusMonths, bonus, bonusAmounts, bonusSchedule, bonusName,
    buildCashflow,
    defaultState, validDay, validHistory, defaultCard, nextColor, hydrate,
    normalize, titleCase, parseStatement, fromStatement, parseSheetRows, parseWorkbook,
    parseLine,
  };
  if (typeof module === "object" && module.exports) module.exports = api;
  else root.Taksit = api;
})(this);

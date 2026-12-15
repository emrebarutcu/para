// ---------- Tekrar: her N gün / hafta / ayda bir (DOM'dan bağımsız) ----------
// Varlık hareketi (varlik.js) ve harcama (taksit.js) aynı alanlarla tekrarlar: { date: "YYYY-MM-DD", repeat?, every?, unit? }
//   repeat: N ≥ 2 → N kez, 0 → süresiz; yoksa (ya da 1) tek seferlik
//   every:  kaç birimde bir (varsayılan 1), unit: "day" | "week" | "month" (varsayılan "month")
// Aylık tekrar date'in gününde yinelenir; ay kısaysa son güne çekilir (31 → 28 Şubat), sonraki ay yine 31'idir.
//   skip:   atlanan tekrarların tarihleri ["YYYY-MM-DD", …] ("yalnızca bu ay olmadı"): o günler sayılmaz, listelenmez.
//           Tekrar sırası (k, "3. kez") atlananlarla birlikte sayılır; repeat N de atlananları içerir.
(function (root) {
  const D = typeof module === "object" && module.exports ? require("./dil.js") : root.Dil;   // görünen metinler
  const MAX_REPEAT = 600;   // en fazla tekrar
  const MAX_EVERY = 99;     // en fazla "99 günde / haftada / ayda bir"
  const MAX_SKIP = 120;     // en fazla atlanan tekrar
  const UNITS = ["day", "week", "month"];
  const UNIT_NAMES = { day: "gün", week: "hafta", month: "ay" };
  const UNIT_IN = { day: "günde", week: "haftada", month: "ayda" };   // "2 haftada bir"

  // Geçerli repeat değeri: 0 (süresiz) ya da 2…MAX_REPEAT; tek seferlik için null
  function count(x) {
    const n = x?.repeat;
    return Number.isInteger(n) && (n === 0 || (n >= 2 && n <= MAX_REPEAT)) ? n : null;
  }
  function every(x) {
    const n = x?.every;
    return Number.isInteger(n) && n >= 1 && n <= MAX_EVERY ? n : 1;
  }
  function unit(x) { return UNITS.includes(x?.unit) ? x.unit : "month"; }

  // Tekrar kuralı: { n (0 süresiz / N kez), every, unit }; tek seferlikse null
  function rule(x) {
    const n = count(x);
    return n == null ? null : { n, every: every(x), unit: unit(x) };
  }

  // Atlanan tarihler: geçerli, sıralı, tekrarsız (en çok MAX_SKIP); yoksa boş dizi. Tekrarın günü olmayanlar da
  // durabilir (tarih ya da sıklık sonradan değiştiyse): hiçbir tekrara denk gelmez, etkisi yoktur.
  function skips(x) {
    if (!Array.isArray(x?.skip)) return [];
    return [...new Set(x.skip.filter(d => typeof d === "string" && d.length === 10 && parse(d)))].sort().slice(-MAX_SKIP);
  }

  // Kayda yazılacak alanlar: varsayılanlar (1, "month") yazılmaz; tek seferlikte hiçbiri. Atlananlardan yalnızca bu
  // tekrarın günlerine denk gelenler kalır (date verilmişse; yoksa olduğu gibi).
  function fields(r) {
    const n = count(r);
    if (n == null) return {};
    const out = { repeat: n };
    if (every(r) !== 1) out.every = every(r);
    if (unit(r) !== "month") out.unit = unit(r);
    const skip = parse(r.date) ? skips(r).filter(d => rawBetween({ date: r.date, ...out }, d, d).length) : skips(r);
    if (skip.length) out.skip = skip;
    return out;
  }

  // "YYYY-MM-DD" → { y, m (0 tabanlı), d }; gün sırası (UTC, yaz saatinden bağımsız) ve geri
  function parse(key) {
    const m = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(String(key ?? ""));
    return m ? { y: Number(m[1]), m: Number(m[2]) - 1, d: Number(m[3]) } : null;
  }
  const pad = n => String(n).padStart(2, "0");
  function dayNum(key) {
    const p = parse(key);
    return p ? Math.round(Date.UTC(p.y, p.m, p.d) / 864e5) : null;
  }
  function fromDayNum(n) {
    const d = new Date(n * 864e5);
    return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}`;
  }
  // Ay sırası (yıl × 12 + ay) ve gün → tarih; ay kısaysa son güne çekilir
  function monthDate(idx, day) {
    const y = Math.floor(idx / 12), m = idx % 12;
    return `${y}-${pad(m + 1)}-${pad(Math.min(day, new Date(Date.UTC(y, m + 1, 0)).getUTCDate()))}`;
  }
  const stepDays = r => (r.unit === "week" ? 7 : 1) * r.every;

  // k. tekrarın tarihi (0 tabanlı); tek seferlikte k = 0 kaydın tarihidir
  function dateAt(x, k) {
    const r = rule(x) ?? { every: 1, unit: "month" };
    const p = parse(x.date);
    if (!p) return x.date;
    if (r.unit === "month") return monthDate(p.y * 12 + p.m + k * r.every, p.d);
    return fromDayNum(dayNum(x.date) + k * stepDays(r));
  }

  // day'e kadar (dahil) sırası gelen tekrar sayısı, atlananlar dahil (N kezde en çok N). Tek seferlikte tarihi geldiyse 1.
  function reached(x, day) {
    const p = parse(x.date), t = parse(day);
    if (!p || !t) return 0;
    const r = rule(x);
    if (!r) return x.date <= day ? 1 : 0;
    if (day < x.date) return 0;
    let k;
    if (r.unit === "month") {
      const months = (t.y * 12 + t.m) - (p.y * 12 + p.m);
      k = Math.floor(months / r.every);
      if (dateAt(x, k) <= day) k++;   // o ayınki geldiyse
    } else {
      k = Math.floor((dayNum(day) - dayNum(x.date)) / stepDays(r)) + 1;
    }
    return r.n ? Math.min(k, r.n) : k;
  }

  // from…to (dahil) arasındaki tekrarlar, atlananlar dahil: [{ k, date }]
  function rawBetween(x, from, to) {
    const r = rule(x), out = [];
    if (!parse(x.date) || from > to) return out;
    if (!r) return x.date >= from && x.date <= to ? [{ k: 0, date: x.date }] : out;
    const start = from > x.date ? reached(x, fromDayNum(dayNum(from) - 1)) : 0;
    for (let k = start; !r.n || k < r.n; k++) {
      const date = dateAt(x, k);
      if (date > to) break;
      if (date >= from) out.push({ k, date });
    }
    return out;
  }

  // Atlanan tarihler kümesi (yalnızca tekrarlayanda)
  const skipSet = x => new Set(rule(x) ? skips(x) : []);

  // day'e kadar (dahil) gerçekleşen tekrar sayısı (atlananlar düşülür). Tek seferlikte tarihi geldiyse 1.
  function countUntil(x, day) {
    const k = reached(x, day);
    const set = skipSet(x);
    if (!k || !set.size) return k;
    let skipped = 0;
    for (const d of set) if (d <= day && rawBetween(x, d, d).length) skipped++;
    return k - skipped;
  }

  // from…to (dahil) arasındaki tekrarlar (atlananlar hariç): [{ k, date }]
  function between(x, from, to) {
    const set = skipSet(x);
    const all = rawBetween(x, from, to);
    return set.size ? all.filter(o => !set.has(o.date)) : all;
  }

  // date tekrarın günü ve atlanmış mı
  function isSkipped(x, date) { return skipSet(x).has(date) && rawBetween(x, date, date).length > 0; }

  // Son tekrarın tarihi (atlananlar hariç); süresizse null
  function lastDate(x) {
    const r = rule(x);
    if (r && r.n === 0) return null;
    const set = skipSet(x);
    for (let k = (r?.n ?? 1) - 1; k > 0; k--) if (!set.has(dateAt(x, k))) return dateAt(x, k);
    return dateAt(x, 0);
  }

  // today'den sonraki ilk tekrarın tarihi (atlananlar hariç); kalmadıysa (ya da tek seferlikse) null
  function nextDate(x, today) {
    const r = rule(x);
    if (!r) return null;
    const set = skipSet(x);
    for (let k = reached(x, today), i = 0; (r.n === 0 || k < r.n) && i <= MAX_SKIP; k++, i++) {
      const d = dateAt(x, k);
      if (!set.has(d)) return d;
    }
    return null;
  }

  // Tekrarın day'de (dahil) bitmesi: son tekrar day ya da öncesi. → { n: o güne kadarki tekrar sayısı (atlananlar
  // dahil), fields: kayda yazılacak alanlar ({} tek seferlik; n MAX_REPEAT'i aşarsa null) }. n 0 ise kalan tekrar yoktur:
  // kayıt silinmeli (o güne kadarkilerin hepsi atlanmışsa da: tek seferliğe dönen kayıt atlananı tutamaz, geri gelirdi).
  // Zaten daha önce bitiyorsa alanlar değişmez. Atlananlar korunur.
  function endBy(x, day) {
    const r = rule(x);
    const n = reached(x, day);
    if (!r || !n) return { n, fields: n ? fields(x) : null };
    if (!countUntil(x, day)) return { n: 0, fields: null };
    if (n > MAX_REPEAT) return { n, fields: null };
    return { n, fields: n === 1 ? {} : fields({ date: x.date, repeat: n, every: r.every, unit: r.unit, skip: skips(x) }) };
  }

  // "Bu tarihten itibaren": from'dan önceki tekrarlar eski kayıtta kalır; from'da ya da sonra gelen ilk tekrardan
  // başlayan yeni kayıt kalanları alır (N kezde kalan sayı, süresizde süresiz; atlananlar ikisine bölünür).
  // → { before: eski kaydın alanları ({} tek seferlik; null: from'dan önce tekrar yok, kaydın tamamı değişir),
  //     after: { date, …alanlar } (null: from'da ya da sonra tekrar kalmadı), fazla: true (from'dan önce MAX_REPEAT'ten
  //     çok tekrar var: bölünemez, ikisi de null) }
  // Bir parçanın bütün tekrarları atlanmışsa o parça yoktur (tek seferliğe dönen parça atlananı tutamaz, geri gelirdi).
  function split(x, from) {
    const r = rule(x);
    if (!r || !parse(from)) return { before: null, after: null };
    const prev = fromDayNum(dayNum(from) - 1);
    const k = reached(x, prev);
    if (r.n && k >= r.n) return { before: fields(x), after: null };
    // Eski parça MAX_REPEAT'ten çok tekrar tutamaz (ör. 2 yıldır günlük): bölünmez (yoksa tek seferliğe döner, geçmiş silinirdi)
    if (k > MAX_REPEAT) return { before: null, after: null, fazla: true };
    const date = dateAt(x, k), skip = skips(x);
    const kalan = r.n ? r.n - k - skip.filter(d => d >= date && rawBetween(x, d, d).length).length : 1;
    // Yeni kaydın günü kısa ayda son güne çekilmiş olabilir (31 → 30 Nisan; sonrakiler 30'unda): atlananlar aynı sıradaki
    // tekrarın gününe taşınır (yoksa 31 Temmuz'daki atlama yeni kayıtta 30 Temmuz'a denk gelmez, ay geri gelirdi)
    const yeni = { date, repeat: 0, every: r.every, unit: r.unit };
    const tasi = d => { const o = rawBetween(x, d, d)[0]; return o ? dateAt(yeni, o.k - k) : d; };
    const after = kalan <= 0 ? null
      : { date, ...fields({ date, repeat: r.n ? (r.n - k === 1 ? 1 : r.n - k) : 0, every: r.every, unit: r.unit, skip: skip.filter(d => d >= date).map(tasi) }) };
    if (!k || !countUntil(x, prev)) return { before: null, after };
    const before = k === 1 ? {} : fields({ date: x.date, repeat: k, every: r.every, unit: r.unit, skip: skip.filter(d => d < date) });
    return { before, after };
  }

  // N kezlik tekrarın gerçekten olacak tekrar sayısı (atlananlar hariç; ilerlemede countUntil'in karşılığı); süresizse null
  function times(x) {
    const r = rule(x);
    if (!r || !r.n) return null;
    return r.n - skips(x).filter(d => isSkipped(x, d)).length;
  }

  // Atlananlara date eklenir (undo: çıkarılır) → yeni liste; date bu tekrarın günü değilse null. Liste kesilmez:
  // MAX_SKIP'i aşıyorsa çağıran reddeder (kesilse en eski atlanan sessizce geri gelirdi).
  function withSkip(x, date, undo = false) {
    if (!rule(x) || !rawBetween(x, date, date).length) return null;
    const set = new Set(skips(x));
    if (undo) set.delete(date); else set.add(date);
    return [...set].sort();
  }

  // "YYYY-MM" ya da "YYYY-MM-DD" → o ayın son günü ya da o gün; geçersizse null
  function endOf(v) {
    const s = String(v ?? "");
    const m = /^(\d{4})-(\d{2})$/.exec(s);
    if (m) return Number(m[2]) >= 1 && Number(m[2]) <= 12 ? monthDate(Number(m[1]) * 12 + Number(m[2]) - 1, 31) : null;
    const p = parse(s);
    return p && s.length === 10 && fromDayNum(dayNum(s)) === s ? s : null;
  }

  // Ayda ortalama kaç kez (ör. haftada bir ≈ 4,35); aylık karşılık için
  function perMonth(x) {
    const r = rule(x);
    if (!r) return 0;
    return r.unit === "month" ? 1 / r.every : 30.4375 / stepDays(r);
  }

  // "Ayda bir", "Haftada bir", "Günde bir", "2 ayda bir", "3 haftada bir"; tek seferlikse ""
  function label(x) {
    const r = rule(x);
    if (!r) return "";
    const s = `${r.every === 1 ? "" : r.every + " "}${UNIT_IN[r.unit]} bir`;
    const tr = s.charAt(0).toLocaleUpperCase("tr-TR") + s.slice(1);
    // Görünen metin uygulamanın dilinde (dil.js): "Ayda bir" → "Monthly", "2 haftada bir" → "Every 2 weeks"
    return r.every === 1 ? D.t(tr) : D.t(`{0} ${UNIT_IN[r.unit]} bir`, r.every);
  }

  // Tekrarın kısa birimi: "/ay", "/hafta", "/gün" (her N'de birse "/2 ay")
  function per(x) {
    const r = rule(x);
    return r ? (r.every === 1 ? D.t(`/${UNIT_NAMES[r.unit]}`) : D.t(`/{0} ${UNIT_NAMES[r.unit]}`, r.every)) : "";
  }

  const api = { MAX_REPEAT, MAX_EVERY, MAX_SKIP, UNITS, UNIT_NAMES, UNIT_IN, count, every, unit, rule, skips, fields, dateAt, reached, countUntil, rawBetween, between, isSkipped, lastDate, nextDate, endBy, split, times, withSkip, endOf, perMonth, label, per };
  if (typeof module === "object" && module.exports) module.exports = api;
  else root.Tekrar = api;
})(this);

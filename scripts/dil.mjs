// Çeviri denetimi: iPhone'da (L("…")), paylaşılan modüllerde (L("…"), D.t("…")) ve web'de (app.js, sync.js, index.html)
// görünen her Türkçe metnin dil/en.json'da İngilizcesi var mı; diğer dillerin sözlüklerinde (dil/de.json…, dil.js → LANGS)
// İngilizcedeki her anahtar dolu mu ve yer tutucuları ({0}, {1}…) aynı mı. Eksik varsa listeler ve hata verir
// (CI: ios.yml → kopru).
//   node scripts/dil.mjs              denetle
//   node scripts/dil.mjs --eksik      İngilizcesi eksikleri JSON olarak yaz (sözlüğe eklemek için)
//   node scripts/dil.mjs --eksik de   Almancası eksikleri İngilizceleriyle JSON olarak yaz (çevirip dil/de.json'a eklemek için)
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const require = createRequire(import.meta.url);
const dict = JSON.parse(fs.readFileSync(path.join(ROOT, "dil/en.json"), "utf8"));

const keys = new Map();   // anahtar → ilk geçtiği yer
const add = (k, where) => { if (!keys.has(k)) keys.set(k, where); };

// Swift ve JS dizgesindeki kaçışları çöz (\" → ", \\ → \)
const unescape = s => s.replace(/\\(["\\'])/g, "$1");

function scan(file, re) {
  const src = fs.readFileSync(file, "utf8");
  for (const m of src.matchAll(re)) {
    const line = src.slice(0, m.index).split("\n").length;
    add(unescape(m[1]), `${path.relative(ROOT, file)}:${line}`);
  }
}

// iPhone: L("…")
function walk(dir, ext, out = []) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) walk(p, ext, out);
    else if (p.endsWith(ext)) out.push(p);
  }
  return out;
}
for (const f of walk(path.join(ROOT, "ios/CashFollow"), ".swift")) {
  if (f.endsWith("Dil.swift")) continue;
  scan(f, /(?<![A-Za-z0-9_])L\("((?:[^"\\]|\\.)*)"/g);
}

// Paylaşılan modüller: L("…") ve D.t("…")
for (const f of ["icgoru.js", "nakit.js", "borc.js", "tekrar.js", "taksit.js", "kategori.js", "varlik.js"]) {
  scan(path.join(ROOT, f), /(?<![A-Za-z0-9_.$])(?:L|D\.t)\("((?:[^"\\]|\\.)*)"/g);
}

// Web: app.js ve sync.js'te L("…") / L('…'), index.html'in sabit metinleri (dil-sayfa.js'in gezdiği gibi)
for (const f of ["app.js", "sync.js"]) {
  scan(path.join(ROOT, f), /(?<![A-Za-z0-9_.$])(?:L|D\.t)\("((?:[^"\\]|\\.)*)"/g);
  scan(path.join(ROOT, f), /(?<![A-Za-z0-9_.$])(?:L|D\.t)\('((?:[^'\\]|\\.)*)'/g);
}
{
  const file = path.join(ROOT, "index.html");
  const S = require(path.join(ROOT, "dil-sayfa.js"));
  const html = fs.readFileSync(file, "utf8");
  S.texts(parseHTML(html), k => add(k, "index.html"));
  // <title>'ı da dil-sayfa.js çevirir
  const title = html.match(/<title>([^<]*)<\/title>/);
  if (title) add(title[1].replace(/\s+/g, " ").trim(), "index.html");
}

// index.html için küçük ayrıştırıcı: dil-sayfa.js'in kullandığı kadar DOM (nodeType, nodeName, nodeValue, childNodes,
// getAttribute). Yalnızca <body>; yorumlar atlanır, script / style içeriği metin sayılmaz.
function parseHTML(src) {
  const VOID = new Set(["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]);
  const RAW = new Set(["script", "style"]);
  const ent = s => s.replace(/&(lt|gt|amp|quot|nbsp|#\d+);/g, (m, e) => ({ lt: "<", gt: ">", amp: "&", quot: '"', nbsp: " " })[e] ?? String.fromCharCode(Number(e.slice(1))));
  const elem = (name, attrs) => ({ nodeType: 1, nodeName: name, attrs, childNodes: [], getAttribute: a => (a in attrs ? attrs[a] : null) });
  const body = src.slice(src.search(/<body[\s>]/i));
  const top = elem("ROOT", {});
  const stack = [top];
  const re = /<!--[\s\S]*?-->|<\/([a-zA-Z0-9-]+)\s*>|<([a-zA-Z0-9-]+)((?:\s+[^\s=>/]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+))?)*)\s*(\/?)>|[^<]+|</g;
  for (let m; (m = re.exec(body));) {
    const cur = stack[stack.length - 1];
    if (m[0].startsWith("<!--")) continue;
    if (m[1]) {   // kapanış
      const name = m[1].toLowerCase();
      const at = stack.map(n => n.nodeName.toLowerCase()).lastIndexOf(name);
      if (at > 0) stack.length = at;
    } else if (m[2]) {
      const name = m[2].toLowerCase();
      const attrs = {};
      for (const a of m[3].matchAll(/([^\s=>/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/g)) attrs[a[1].toLowerCase()] = ent(a[2] ?? a[3] ?? a[4] ?? "");
      const node = elem(name, attrs);
      cur.childNodes.push(node);
      if (RAW.has(name)) {   // içeriği kapanışa kadar atla
        const end = new RegExp(`</${name}`, "ig");
        end.lastIndex = re.lastIndex;
        re.lastIndex = end.exec(body)?.index ?? body.length;
        continue;
      }
      if (!m[4] && !VOID.has(name)) stack.push(node);
    } else {
      cur.childNodes.push({ nodeType: 3, nodeName: "#text", nodeValue: ent(m[0]) });
    }
  }
  return top.childNodes.find(n => n.nodeName === "body") ?? top;
}

// Kodda kurulan anahtarlar: kategoriler, tekrar etiketleri, varlık adları
const K = require(path.join(ROOT, "kategori.js"));
for (const c of K.CATEGORIES) { add(c.name, "kategori.js"); add(c.hint, "kategori.js"); }
const R = require(path.join(ROOT, "tekrar.js"));
for (const u of Object.keys(R.UNIT_IN)) {
  const s = `${R.UNIT_IN[u]} bir`;
  add(s.charAt(0).toLocaleUpperCase("tr-TR") + s.slice(1), "tekrar.js");
  add(`{0} ${R.UNIT_IN[u]} bir`, "tekrar.js");
  add(`/${R.UNIT_NAMES[u]}`, "tekrar.js");
  add(`/{0} ${R.UNIT_NAMES[u]}`, "tekrar.js");
}
const V = require(path.join(ROOT, "varlik.js"));
// Her ana para biriminin varlıkları (web, ana para birimi TL değilken diğer para birimlerini de adıyla gösterir)
const Pa = require(path.join(ROOT, "para.js"));
for (const c of ["TRY", ...Pa.CURRENCIES.map(c => c.code)]) for (const a of V.assetsFor(c)) add(a.name, "varlik.js");
// Ülkelerin hazır düzenli gelir / giderleri (para.js presets): açıklama ve ipucu
for (const f of Object.values(Pa.FEATURES)) for (const x of f.presets ?? []) { add(x.desc, "para.js"); add(x.hint, "para.js"); }
// "Ayını kur"un maaşı ve temel giderleri (para.js planItems)
for (const x of [Pa.PLAN_SALARY, ...Pa.PLAN_BASICS]) { add(x.desc, "para.js"); add(x.hint, "para.js"); }

const missing = [...keys].filter(([k]) => typeof dict[k] !== "string" || !dict[k]);
// Yer tutucular aynı mı ({0}, {1}…)
const holes = s => [...s.matchAll(/\{(\d+)\}/g)].map(m => m[1]).sort().join(",");
const badHoles = [...keys.keys()].filter(k => typeof dict[k] === "string" && holes(k) !== holes(dict[k]));
const unused = Object.keys(dict).filter(k => !keys.has(k));

// Diğer diller: İngilizcedeki her anahtar dolu ve yer tutucuları aynı; İngilizcede olmayan anahtar fazladır (uyarı)
const { LANGS } = require(path.join(ROOT, "dil.js"));
const others = LANGS.filter(l => l !== "tr" && l !== "en").map(lang => {
  const file = path.join(ROOT, `dil/${lang}.json`);
  const d = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, "utf8")) : {};
  return {
    lang, d,
    missing: Object.keys(dict).filter(k => typeof d[k] !== "string" || (!d[k] && dict[k])),
    badHoles: Object.keys(dict).filter(k => typeof d[k] === "string" && d[k] && holes(d[k]) !== holes(dict[k])),
    extra: Object.keys(d).filter(k => !(k in dict)),
  };
});

if (process.argv.includes("--eksik")) {
  const o = others.find(x => x.lang === process.argv[process.argv.indexOf("--eksik") + 1]);
  const out = o ? o.missing.map(k => [k, dict[k]]) : missing.map(([k]) => [k, ""]);
  console.log(JSON.stringify(Object.fromEntries(out), null, 2));
  process.exit(0);
}
console.log(`${keys.size} metin, ${Object.keys(dict).length} çeviri`);
if (unused.length) console.log(`Kullanılmayan çeviri (${unused.length}): ${unused.slice(0, 10).map(k => JSON.stringify(k)).join(", ")}${unused.length > 10 ? " …" : ""}`);
if (badHoles.length) console.log(`Yer tutucusu uymayan (${badHoles.length}):\n` + badHoles.map(k => `  ${JSON.stringify(k)} → ${JSON.stringify(dict[k])}`).join("\n"));
if (missing.length) console.log(`Çevirisi olmayan (${missing.length}):\n` + missing.map(([k, w]) => `  ${w}  ${JSON.stringify(k)}`).join("\n"));
let fail = missing.length > 0 || badHoles.length > 0;
const list = (ks, f) => ks.slice(0, 20).map(f).join("\n") + (ks.length > 20 ? "\n    …" : "");
for (const o of others) {
  const ok = !o.missing.length && !o.badHoles.length;
  console.log(`${o.lang}: ${Object.keys(dict).length - o.missing.length}/${Object.keys(dict).length}${ok ? " ✓" : ""}`);
  if (o.extra.length) console.log(`  İngilizcede olmayan (${o.extra.length}): ${o.extra.slice(0, 10).map(k => JSON.stringify(k)).join(", ")}${o.extra.length > 10 ? " …" : ""}`);
  if (o.badHoles.length) console.log(`  Yer tutucusu uymayan (${o.badHoles.length}):\n` + list(o.badHoles, k => `    ${JSON.stringify(dict[k])} → ${JSON.stringify(o.d[k])}`));
  if (o.missing.length) console.log(`  Çevirisi olmayan (${o.missing.length}; node scripts/dil.mjs --eksik ${o.lang}):\n` + list(o.missing, k => `    ${JSON.stringify(k)}`));
  if (!ok) fail = true;
}
process.exit(fail ? 1 : 0);

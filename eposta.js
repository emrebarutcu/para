// ---------- Banka e-postasından harcama okuma (DOM'dan bağımsız) ----------
// Kredi kartı harcama bildiriminden tutar, kartın son 4 hanesi, tarih, taksit sayısı ve işyeri çıkarılır.
// Bankaların metinleri farklı olduğu için kalıplar geniş tutulur; okunamayan alan null döner.
(function (root) {
  const FOLD = { "ı": "i", "ş": "s", "ğ": "g", "ü": "u", "ö": "o", "ç": "c" };
  const MONTHS = ["ocak", "subat", "mart", "nisan", "mayis", "haziran", "temmuz", "agustos", "eylul", "ekim", "kasim", "aralik"];

  // Küçük harf + Türkçe harfler ASCII'ye ("İŞYERİ" → "isyeri"); uzunluk korunur, indeksler asıl metinle örtüşür
  function fold(s) {
    return s.toLocaleLowerCase("tr-TR").replace(/[ışğüöç]/g, ch => FOLD[ch]);
  }

  // Adlı HTML varlıkları (Yapı Kredi "ger&ccedil;ekleştirilmiştir" yazar); &amp; &lt; &gt; ayrıca, en sonda çözülür
  const ENTITY = {
    ccedil: "ç", Ccedil: "Ç", uuml: "ü", Uuml: "Ü", ouml: "ö", Ouml: "Ö", quot: '"', apos: "'",
    rsquo: "’", lsquo: "‘", rdquo: "”", ldquo: "“", ndash: "–", mdash: "—", euro: "€", pound: "£",
  };

  // <a href="https://…">Doğrula</a> → "Doğrula (https://…)": bağlantı metinde kalır, uygulamada tıklanabilir
  const LINK = /<a\b[^>]*?\bhref\s*=\s*["']?(https?:[^"'\s>]+)["']?[^>]*>([\s\S]*?)<\/a>/gi;
  function linkText(_, url, label) {
    return label.includes(url) ? label : `${label} (${url})`;
  }

  // HTML e-postayı düz metne çevirir
  function plainText(s) {
    return String(s ?? "")
      .replace(/<(style|script|head)\b[\s\S]*?<\/\1>/gi, " ")
      .replace(LINK, linkText)
      .replace(/<br\s*\/?>|<\/(p|div|tr|li|h\d|table)>/gi, "\n")
      .replace(/<[^>]+>/g, " ")
      .replace(/&nbsp;/gi, " ")
      .replace(/&([a-z]+);/gi, (m, ad) => ENTITY[ad] ?? m)
      .replace(/&amp;/gi, "&")
      .replace(/&lt;/gi, "<")
      .replace(/&gt;/gi, ">")
      .replace(/&#(\d+);/g, (_, n) => String.fromCharCode(Number(n)))
      .replace(/&#x([0-9a-f]+);/gi, (_, n) => String.fromCharCode(parseInt(n, 16)))
      .replace(/[ \t ]+/g, " ")
      .replace(/ *\n[\s\n]*/g, "\n")
      .trim();
  }

  // "1.250,00" / "1250,5" / "1,250.00" / "1.250" / "1 250,00" / "1'250.00" → sayı; son ayraçtan sonra 1–2 hane varsa kuruştur
  function toAmount(s) {
    const m = s.replace(/[\s'’]/g, "").match(/^(.*?)(?:[.,](\d{1,2}))?$/);
    return Number(m[1].replace(/[.,]/g, "") + (m[2] ? "." + m[2] : ""));
  }

  // Para birimi sözcükleri (katlanmış metinde, küçük harf). "$", "¥" ve "kr" birden çok paranın: hesabın para birimine
  // göre çözülür (curCode). Banka mesajları her ülkeden gelebilir (Kısayollar otomasyonu; Mesajlar.swift).
  const CURRENCY = {
    tl: "TRY", try: "TRY", "₺": "TRY", usd: "USD", "us$": "USD", $: "$", eur: "EUR", "€": "EUR", gbp: "GBP", "£": "GBP",
    chf: "CHF", cad: "CAD", "ca$": "CAD", "c$": "CAD", aud: "AUD", "au$": "AUD", "a$": "AUD", nzd: "NZD", "nz$": "NZD",
    jpy: "JPY", "円": "JPY", "¥": "¥", "￥": "¥", cny: "CNY", rmb: "CNY", "元": "CNY", "cn¥": "CNY", krw: "KRW", "₩": "KRW", "원": "KRW",
    sek: "SEK", nok: "NOK", dkk: "DKK", kr: "kr", pln: "PLN", "zł": "PLN", czk: "CZK", "kč": "CZK", huf: "HUF", ft: "HUF",
    ron: "RON", lei: "RON", aed: "AED", sar: "SAR", qar: "QAR", kwd: "KWD", azn: "AZN", "₼": "AZN", gel: "GEL", "₾": "GEL",
    kzt: "KZT", "₸": "KZT", rub: "RUB", "₽": "RUB", "руб": "RUB", uah: "UAH", "₴": "UAH", "грн": "UAH", brl: "BRL", "r$": "BRL",
    inr: "INR", "₹": "INR",
  };
  function curCode(word, home) {
    const c = CURRENCY[word];
    if (c === "$") return ["USD", "CAD", "AUD", "NZD"].includes(home) ? home : "USD";
    if (c === "¥") return home === "CNY" ? "CNY" : "JPY";
    if (c === "kr") return ["SEK", "NOK", "DKK"].includes(home) ? home : "SEK";
    return c ?? null;
  }
  const esc = s => s.replace(/[$.*+?^()[\]{}|\\]/g, "\\$&");
  const CUR = Object.keys(CURRENCY).sort((a, b) => b.length - a.length).map(esc).join("|");

  // Binlik ayracı nokta / virgül; Türkiye dışında boşluk ve kesme de ("1 250,00 €", "CHF 1'250.00"). Boşluklu sayı saatin
  // ya da tarihin ardından başlamaz ("14:32 250,00 €" → 250,00).
  const NUM = String.raw`\d{1,3}(?:[.,]\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?`;
  const NUM_SPACE = String.raw`(?<![:/\d])\d{1,3}(?:[   '’]\d{3})+(?:[.,]\d{1,2})?|${NUM}`;
  const amountRe = num => new RegExp(String.raw`(?<![a-z])(${CUR})\s*(${num})(?![\d])|(?<![\d.,*x•])(${num})\s*(${CUR})(?![a-z\d])`, "g");
  const AMOUNT = amountRe(NUM), AMOUNT_SPACE = amountRe(NUM_SPACE);

  // Harcama tutarı olmayan sayılar: limit, borç, puan, bakiye, kullanılabilir limit, ayın toplamı (누적)…
  const NOT_SPEND_BEFORE = /(limit|bakiye|borc|asgari|puan|bonus|chip|odul|mil |kazan|indirim|balance|available|credit line|points|reward|cashback|saldo|solde|disponible|kontostand|verf[uü]gbar|disponibil|beschikbaar|残高|利用可能|ポイント|잔액|누적|포인트)[^\n]{0,30}$/;
  const NOT_SPEND_AFTER = /^[^\n]{0,15}(puan|bonus|chip|odul|mil\b|kazan|indirim|limit|points?\b|punkte|cashback|ポイント|포인트)/;
  const SPEND_NEAR = /(tutar|harcama|alisveris|islem|odeme yap|amount|purchase|transaction|spent|charge|betrag|montant|importe|importo|bedrag|valor|compra|achat|acquisto|aankoop|einkauf|umsatz|zahlung|paiement|pagamento|betaling|ご利用|金額|결제|승인|금액)/;
  const PER_INSTALLMENT = /(taksit tutari|aylik taksit|taksit basi|per month|monthly installment|monatliche rate|mensualit[eé]|cuota de|parcela de|rata di)[^\n]{0,20}$/;

  function findAmount(f, home = "TRY") {
    const found = [];
    for (const m of f.matchAll(home === "TRY" ? AMOUNT : AMOUNT_SPACE)) {
      const before = f.slice(Math.max(0, m.index - 40), m.index);
      const after = f.slice(m.index + m[0].length, m.index + m[0].length + 30);
      if (NOT_SPEND_BEFORE.test(before) || NOT_SPEND_AFTER.test(after)) continue;
      const amount = toAmount(m[2] ?? m[3]);
      if (!(amount > 0)) continue;
      found.push({
        amount,
        currency: curCode(m[1] ?? m[4], home),
        per: PER_INSTALLMENT.test(before),
        near: SPEND_NEAR.test(before) || SPEND_NEAR.test(after),
      });
    }
    return found.find(x => x.near && !x.per) || found.find(x => !x.per) || found[0] || null;
  }

  // Kartın son 4 hanesi: Türkçe kalıplar, maskeli numara (***1234), sonra başka dillerdeki "… ile biten" ve "kart 1234"
  const LAST4_ENDING = /(?:ending|ends)\s*(?:in|with)?\s*[:#]?\s*(\d{4})(?!\d)|(?:endet auf|endend auf|endend mit|terminant par|termin[eé]e? par|terminada en|que termina en|che termina (?:con|in)|eindigend op|eindigt op|terminado em|final|末尾|下4桁|끝자리)\s*[:：]?\s*(\d{4})(?!\d)/;
  const LAST4_CARD = /(?:card|carte|karte|tarjeta|carta|kaart|cartao|cart[aã]o|カード|카드)[^\d\n]{0,15}?(\d{4})(?!\d)/;
  function findLast4(f) {
    const m = f.match(/(\d{4})\s*(?:ile|ıle)\s*(?:biten|sonlanan)/)
      || f.match(/(?:(?:[*x•]{2,}|\.{2,}[*x•]*)[\s-]*)+(\d{4})(?!\d)/)
      || f.match(/son\s*(?:4|dort)\s*hane(?:si)?\s*:?\s*(\d{4})(?!\d)/)
      || f.match(LAST4_ENDING)
      || f.match(LAST4_CARD);
    return m ? m[1] ?? m[2] : null;
  }

  function validDate(y, mo, d) {
    const dt = new Date(y, mo - 1, d);
    return dt.getFullYear() === y && dt.getMonth() === mo - 1 && dt.getDate() === d;
  }
  function key(y, mo, d) {
    return `${y}-${String(mo).padStart(2, "0")}-${String(d).padStart(2, "0")}`;
  }

  // Metindeki ilk geçerli tarih; e-postanın geliş gününden sonraki tarihler (son ödeme vb.) atlanır
  function findDate(f, received) {
    const re = new RegExp(String.raw`(?<!\d)(\d{1,2})(?:[./-](\d{1,2})[./-]|\s+(${MONTHS.join("|")})\s+)(\d{4})(?!\d)`, "g");
    for (const m of f.matchAll(re)) {
      const d = Number(m[1]), mo = m[2] ? Number(m[2]) : MONTHS.indexOf(m[3]) + 1, y = Number(m[4]);
      if (!validDate(y, mo, d)) continue;
      const k = key(y, mo, d);
      if (!received || k <= received) return k;
    }
    return null;
  }

  // Taksit sayısı: Türkçe, sonra başka dillerde ("3 installments", "em 3 parcelas", "3回払い", "할부 3개월")
  const SINGLE = /\bpesin\b|일시불|一括払い|1回払い|[aà] vista\b/;
  const COUNT_AFTER = /(?<![\d.,])(\d{1,2})\s*(?:installments?|instalments?|parcelas?|cuotas?|rate\b|raten\b|termijnen|mensualit[eé]s|versements|presta[cç][oõ]es|回払い|回分割|개월)/;
  const COUNT_BEFORE = /(?:installments?|instalments?|parcelas?|cuotas?|할부|分割)\s*[:：]?\s*(\d{1,2})(?![\d.,])/;
  function findCount(f) {
    if (SINGLE.test(f)) return 1;
    const m = f.match(/(?<![\d.,])(\d{1,2})\s*(?:ay(?:lik)?\s*)?taksit/) || f.match(/taksit(?: sayisi)?\s*:?\s*(\d{1,2})(?![\d.,])/)
      || f.match(COUNT_AFTER) || f.match(COUNT_BEFORE);
    const n = m ? Number(m[1]) : null;
    return n >= 1 && n <= 60 ? n : null;
  }

  // İşyeri adından önce gelen tarih, tutar ve kart ifadeleri atılır: "… tarihinde 25,00 TL tutarında NETFLIX.COM" → "NETFLIX.COM"
  const MERCHANT_CUT = /^.*\b(?:tarihinde|saatinde|tarihli|kartinizla|kartinizdan|kartiniz ile|tutarinda|tutarindaki|taksitli|harcama|tl|try|usd|eur|gbp)\s+/;
  function cleanMerchant(s) {
    const out = s.replace(/^[\s\d:./-]+/, "").replace(/[\s'’"“”(),.:;-]+$/, "").replace(/\s+/g, " ").trim();
    return out.length >= 2 ? out.slice(0, 40) : null;
  }

  function findMerchant(f, text, home = "TRY") {
    const label = /(?:uye )?isyeri(?: adi)?\s*:\s*([^\n]+?)(?=\s{2,}|\n|$|\s(?:tarih|tutar|islem))/.exec(f);
    if (label) return cleanMerchant(text.substr(label.index + label[0].length - label[1].length, label[1].length));
    // "… X işyerinde" ya da Yapı Kredi: "… kartınız ile X firmasından 28.10.2026 tarihinde …"
    const before = /([^\n:;]{2,60}?)\s+(?:(?:uye\s+)?isyerinde(?:n)?|firmasinda(?:n)?)\b/.exec(f);
    if (before) {
      const start = before.index;
      let part = text.substr(start, before[1].length);
      const cut = fold(part).match(MERCHANT_CUT);
      if (cut) part = part.slice(cut[0].length);
      return cleanMerchant(part);
    }
    // Banka mesajlarında (SMS) işyeri çoğu kez büyük harfle, tutardan önce yazılır: "… tarihinde A101 den 125,50 TL lik …",
    // "… 14:32'de TRENDYOL'dan 1.299,90 TL tutarında …"
    const from = /((?:[A-ZÇĞİÖŞÜ0-9][A-ZÇĞİÖŞÜ0-9&.*\/-]*\s?){1,5}?)\s*['’]?\s*(?:[dt][ae]n|[DT][AE]N)\s+(?:[\d.,]+\s*(?:TL|TRY|₺)|(?:TL|TRY|₺)\s*[\d.,]+)/.exec(text);
    if (from) {
      let part = from[1];
      const cut = fold(part).match(MERCHANT_CUT);
      if (cut) part = part.slice(cut[0].length);
      return cleanMerchant(part);
    }
    // Başka dillerde: etiketli ("Merchant: X", "ご利用先：X", "가맹점: X") ya da büyük harfle başlayan ad bir ilgeçten sonra
    // ("… at STARBUCKS on …", "chez CARREFOUR", "bei REWE", "en AMAZON", "presso ESSELUNGA", "bij ALBERT HEIJN")
    const tag = MERCHANT_LABEL.exec(f);
    if (tag) {
      const m = cleanMerchant(text.substr(tag.index + tag[0].length - tag[1].length, tag[1].length));
      if (m) return m;
    }
    // (ilgeçli kalıp Türkiye dışında: Türkçe metinde "en" gibi sözcükler ilgeç değildir)
    for (const m of home === "TRY" ? [] : text.matchAll(MERCHANT_AFTER)) {
      const name = cleanMerchant(m[1].replace(/\s+(?:ON|FOR|WAS|HAS|WITH|USING|AM|LE|EL|IL|DEL|OP)$/i, ""));
      if (name && /[A-Za-zÀ-ÿ]{2}/.test(name) && !CURRENCY[fold(name)] && !NOT_MERCHANT.test(fold(name))) return name;
    }
    return null;
  }
  const MERCHANT_LABEL = /(?:merchant|h[aä]ndler|commer[cç]ant|comercio|esercente|winkel|estabelecimento|lojista|ご利用先|ご利用店|加盟店|가맹점)(?:\s*name)?\s*[:：]\s*([^\n]+?)(?=\s{2,}|\n|$|\s[^\s:：]{1,12}[:：]|\s(?:on|am|le|el|il|op|date|datum|amount|betrag|montant)\b)/;
  const MERCHANT_AFTER = /(?:^|[\s(])(?:at|with|@|chez|bei|presso|bij|en|em|in)\s+((?:[A-Z0-9][A-Za-z0-9À-ÖØ-Þ&.'’*\/#-]*(?![:\d]))(?:\s+[A-Z0-9][A-Za-z0-9À-ÖØ-Þ&.'’*\/#-]*(?![:\d])){0,4})/g;
  const NOT_MERCHANT = /^(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|usd|eur|gbp|card|visa|mastercard|amex|apple pay|google pay|your|the)\b/;
  // İade / iptal bildirimi (harcama değil): onaya düşer
  const REFUND = /\b(?:iade|iptal|refund(?:ed)?|reversal|storno|rimborso|reembolso|estorno|terugbetaling)\b|\b(?:rembours|r[uü]ckerstattung|erstattung|devoluci[oó]n)|返金|取消|취소|환불/;

  // { body, subject, receivedAt, home } → { amount, currency, last4, date, count, merchant, refund, ok, reason }
  // home: hesabın para birimi (varsayılan TL); başka para birimindeki tutar "Yabancı para" olur. Türkiye dışında metindeki
  // tarih okunmaz (gün / ay sırası ülkeye göre değişir: 03/12 Mart mı Aralık mı?): banka mesajı harcama anında gelir,
  // gelişinin günü kullanılır.
  function parse({ body, subject, receivedAt, home = "TRY" } = {}) {
    // Bağlantılar atılır: içlerindeki sayılar tutar, tarih ya da kart hanesi sanılmasın
    let text = plainText([subject, body].filter(Boolean).join("\n")).replace(/https?:\/\/\S+/gi, " ");
    let f = fold(text);
    if (f.length !== text.length) text = f;   // nadir Unicode harfler: indeksler kaymasın diye katlanmış metin kullanılır

    const rd = receivedAt ? new Date(receivedAt) : null;
    const received = rd && !isNaN(rd) ? key(rd.getFullYear(), rd.getMonth() + 1, rd.getDate()) : null;

    const found = findAmount(f, home);
    const count = findCount(f);
    const r = {
      amount: found ? found.amount : null,
      currency: found ? found.currency : null,
      last4: findLast4(f),
      date: (home === "TRY" && findDate(f, received)) || received,
      count: count || 1,
      merchant: findMerchant(f, text, home),
      refund: REFUND.test(f),
    };
    // Yalnızca taksit tutarı yazıyorsa toplam taksit sayısıyla bulunur
    if (found?.per && count) r.amount = Math.round(found.amount * count * 100) / 100;

    r.reason = r.amount == null ? "Tutar okunamadı"
      : r.currency !== home ? `Yabancı para (${r.currency})`
      : r.refund ? "İade / iptal bildirimi"
      : !r.date ? "Tarih okunamadı"
      : null;
    r.ok = !r.reason;
    return r;
  }

  // ── Banka mesajı (SMS) ──
  // iPhone'da Kısayollar otomasyonu gelen mesajın metnini uygulamaya verir (Mesajlar.swift); metin telefonda okunur.
  // Mesaj kutusuna harcama bildiriminden başkası da düşer: tek kullanımlık şifre (tutarı ve işyerini de yazar, harcamadan
  // ÖNCE gelir: eklenirse harcama iki kez sayılır), ekstre ve borç bildirimi, karta ödeme, havale, kampanya.
  // Kurallar önce Türkçe, sonra başka dillerdeki karşılıkları (katlanmış metinde: Türkçe harfler ASCII, diğer aksanlar
  // kalır). Telefondaki model (MesajZekasi) her dili okur; kurallar emin olamazsa harcama onaya düşer.
  const SMS_OTP = /(\bsifre|dogrulama kodu|onay kodu|guvenlik kodu|tek kullanimlik|\botp\b|paylasmayin|verification code|security code|one[- ]time (?:pass|code|pin)|passcode|is your code|your code is|do not share|never share|code de (?:v[eé]rification|s[eé]curit[eé]|confirmation)|ne (?:le )?partagez|best[aä]tigungscode|sicherheitscode|\b(?:m|push|sms-?|photo|chip)tan\b|\btan (?:lautet|ist|f[uü]r)|nicht weiter|c[oó]digo de (?:verificaci[oó]n|seguridad|seguranca|verificacao|confirmaci[oó]n)|no (?:lo )?compartas|nao compartilhe|não compartilhe|codice (?:di verifica|otp|di sicurezza)|non condividere|verificatiecode|beveiligingscode|deel deze code|認証(?:コード|番号)|確認コード|ワンタイム|인증\s?번호|3-?d ?secure)/;
  const SMS_SPEND = /(harcama|alisveris|islem(iniz|i)?\s+(gerceklesti|yapil)|lik islem|provizyon|\bpesin\b|taksit|purchase|transaction (?:of|at|for|with|on)|you (?:spent|made|paid)|card (?:was )?(?:used|charged)|charged|charge of|\bauthori[sz](?:ed|ation)|\bachat|d[eé]pense|paiement (?:de|par carte|chez|accept)|kartenzahlung|zahlung (?:bei|an|von|uber)|einkauf|umsatz|belastung|acquisto|pagamento (?:di|presso|con|effettuato)|\bspesa\b|aankoop|betaling (?:bij|aan|van)|transactie|transacci[oó]n|\bcompra|transacao|transação|ご利用|お支払い|승인|결제|일시불|할부)/;
  const SMS_OTHER = /(ekstre|son odeme|asgari|hesap ozeti|borcunuz|donem borcu|havale|\beft\b|\bfast\b|yatiril|cekil|\bmaas|kampanya|basvuru|(kartiniza|hesabiniza)[^\n]{0,40}odeme|statement|payment (?:received|posted|due)|thank you for your payment|minimum (?:payment|due)|due date|deposit|credited|\btransfer|direct debit|withdrawal|\batm\b|relev[eé]|virement|pr[eé]l[eè]vement|kontoauszug|uberweisung|gutschrift|lastschrift|estratto conto|bonifico|accredit|afschrift|overboeking|extracto|transferencia|\bfatura|transfer[eê]ncia|ご請求|振込|입금|출금|이체|명세서)/;
  // Reddedilen işlem harcama değildir ("transaction declined"): harcama sözü geçse de alınmaz
  const SMS_DECLINED = /(reddedil|onaylanmad|basarisiz|declined|was not approved|refus[eé]|abgelehnt|rechazad|rifiutat|geweigerd|recusad|拒否|承認されませんでした|거절)/;

  const SMS_CARD = /(kart|[*x•]{2,}\s*\d{4}|\d{4}\s*ile\s*biten|\bpos\b|isyeri|card|carte|karte|tarjeta|carta|kaart|cartao|cart[aã]o|カード|카드|ending|\bvisa\b|mastercard|\bamex\b|apple pay|google pay)/;

  // Kuralların gördüğü: "otp" (şifre mesajı), "spend" (harcama bildirimi), "other" (harcama değil: tutar yok ya da
  // ekstre, ödeme, havale, reddedilen işlem…), "unsure" (tutar var ama harcama olduğunu söyleyen bir söz yok).
  // home: hesabın para birimi (tutarın yazılışı: "1 250,00 €"; "$" hangi dolar)
  function smsKind(body, home = "TRY") {
    const f = fold(plainText(body));
    if (SMS_OTP.test(f)) return "otp";
    if (!findAmount(f, home)) return "other";
    if (SMS_DECLINED.test(f)) return "other";
    const spend = SMS_SPEND.test(f);
    if (SMS_OTHER.test(f) && !spend) return "other";
    return spend ? "spend" : "unsure";
  }

  // Mesajla ne yapılacağı. hint: telefondaki modelin (Apple Intelligence, MesajZekasi.swift) okuduğu
  // { purchase: bool, merchant, amount: "1.250,00" (mesajda yazdığı gibi) }; model yoksa null: yalnızca kurallar.
  // → { skip: true }: harcama değil, hiçbir yere yazılmaz.
  // → { merchant, doubt }: harcama sayılır. merchant: işyeri (modelinki, mesajda gerçekten geçiyorsa; yoksa kuralınki).
  //   doubt: kendiliğinden eklenmemesinin nedeni (onaya düşer) ya da null. Model sayıları da okur: tutarı kuralın
  //   okuduğuyla uyuşmazsa ya da ikisi harcama olup olmadığında anlaşamazsa harcama eklenmez, kullanıcıya sorulur.
  function sms(body, hint, parsed, home = "TRY") {
    const rule = smsKind(body, home);
    const says = hint ? !!hint.purchase : null;
    if (rule === "otp" || (rule === "other" && says !== true) || (rule === "unsure" && says === false)) return { skip: true };
    const f = fold(plainText(body));
    // Otomasyon, içinde para biriminin sözcüğü ("TL", "$", "€"…) geçen her mesajı verir (tek otomasyon bütün bankaları
    // yakalasın diye): kişisel mesajlar da gelir. Model yokken, harcama olduğunu söyleyen bir söz de karttan söz eden bir
    // şey de yoksa mesaj alınmaz.
    if (rule === "unsure" && says === null && !SMS_CARD.test(f)) return { skip: true };
    const p = parsed || parse({ body, home });
    const m = hint && typeof hint.merchant === "string" ? cleanMerchant(hint.merchant) : null;
    const merchant = m && f.includes(fold(m)) ? m : p.merchant;
    let doubt = null;
    if (says === false || (says === null && rule === "unsure") || rule === "other") doubt = "Not sure this is a purchase";
    else if (hint && hint.amount != null && p.amount != null) {
      const a = toAmount(String(hint.amount).replace(/[^\d.,]/g, "") || "0");
      // Taksitli mesajda model taksit tutarını, kural toplamı okumuş olabilir (ikisi de mesajda yazar)
      const same = x => Math.abs(x - a) < 0.005;
      if (!(same(p.amount) || (p.count > 1 && same(Math.round(p.amount / p.count * 100) / 100)))) doubt = "Amount could not be confirmed";
    }
    return { merchant, doubt };
  }

  // ── Apple Pay işlemi (Cüzdan) ──
  // iPhone'da Kısayollar'ın "İşlem" otomasyonu (Cüzdan'daki bir kartla Apple Pay ödemesi) tutarı, işyerini ve kartın
  // Cüzdan'daki adını verir (Cuzdan.swift). Metin değil hazır alanlardır: bankaya, dile ve ülkeye göre değişmez.
  // { amount: "₺450,00" | "$45.00" | "45,00 €" | "450", merchant } → { amount, currency, merchant, refund }; para birimi
  // yazmıyorsa hesabınki sayılır, okunamayan null.
  function wallet({ amount, merchant } = {}, home = "TRY") {
    const s = String(amount ?? "").trim();
    const f = fold(s);
    const found = findAmount(f, home);
    let value = found?.amount ?? null, currency = found?.currency ?? null;
    if (value == null) {
      const m = f.match(new RegExp(home === "TRY" ? NUM : NUM_SPACE));
      if (m) { value = toAmount(m[0]); currency = home; }
    }
    const name = String(merchant ?? "").replace(/\s+/g, " ").trim().slice(0, 40);
    return { amount: value > 0 ? value : null, currency, merchant: name.length >= 2 ? name : null, refund: /^[-−–(]/.test(s) };
  }

  // Kısayollar otomasyonunun "Mesaj şunu içerir" sözcükleri: hesabın para birimi bankaların mesajlarında nasıl yazılıyorsa.
  // Tek sözcük bütün bankaları yakalar (harcama olmayanları uygulama eler); ikincisi varsa bazı bankalar tutarı öyle yazar,
  // onun için ikinci bir otomasyon kurulur (Ayarlar → Banka mesajları).
  const SMS_WORDS = {
    TRY: ["TL"], USD: ["$"], CAD: ["$"], AUD: ["$"], NZD: ["$"], EUR: ["€", "EUR"], GBP: ["£"], CHF: ["CHF"], JPY: ["円"],
    SEK: ["kr"], NOK: ["kr"], DKK: ["kr"], PLN: ["zł", "PLN"], CZK: ["Kč", "CZK"], HUF: ["Ft"], RON: ["RON", "lei"], CNY: ["元"],
  };
  const smsWords = home => SMS_WORDS[home] ?? [home];

  // ── Kurulum e-postaları (harcama değildir) ──

  const LINKS = /https?:\/\/[^\s<>"')\]]+/g;
  const EMAIL = /[\w.+-]+@[\w-]+(?:\.[\w-]+)+/;
  const VERIFY_WORD = /(dogrula|onayla|teyit|aktiflestir|etkinlestir|verify|confirm|activate)/;

  // Adres doğrulama: Gmail'in yönlendirme onayı ("(#123456789) Gmail Forwarding Confirmation - Receive Mail from
  // ali@gmail.com", Türkçesi "Gmail Yönlendirme Onayı") ya da bankanın "adresini doğrula" e-postası. Uygulama bunları
  // harcama gibi değil, "Onayla" düğmesiyle gösterir.
  // { body, subject, sender } → { gmail, code, link, from } ya da null (code: Gmail'in onay kodu; from: yönlendiren adres)
  function verification({ body, subject, sender } = {}) {
    const text = plainText([subject, body].filter(Boolean).join("\n"));
    const f = fold(text);
    const links = [...text.matchAll(LINKS)].map(m => ({ url: m[0], at: m.index }));
    const gmail = /forwarding-noreply@google\.com/.test(fold(String(sender ?? ""))) || /gmail (forwarding confirmation|yonlendirme onayi)/.test(f);
    if (gmail) {
      const code = (String(subject ?? "").match(/\(#\s*(\d{5,12})\)/) || f.match(/(?:confirmation code|onay kodu)\s*:?\s*(\d{5,12})/))?.[1] ?? null;
      const link = (links.find(l => /mail-settings\.google\.com|mail\.google\.com\/mail\/(?:u\/\d+\/)?vf/.test(l.url)) ?? links[0])?.url ?? null;
      // Yönlendiren adres: konudaki adres; yoksa metindeki ilk adres ("ali@gmail.com has requested to …")
      const from = (String(subject ?? "").match(EMAIL) || text.match(EMAIL))?.[0] ?? null;
      return { gmail: true, code, link, from };
    }
    if (!links.length || !VERIFY_WORD.test(f)) return null;
    if (findAmount(f.replace(LINKS, m => " ".repeat(m.length)))) return null;   // tutarı olan e-posta harcama bildirimidir
    // Doğrulama sözcüğüne yakın bağlantı (bağlantı metni "Doğrula (https://…)" biçimindedir); yoksa ilki
    const near = links.find(l => VERIFY_WORD.test(f.slice(Math.max(0, l.at - 80), l.at)));
    return { gmail: false, code: null, link: (near ?? links[0]).url, from: null };
  }

  // Uygulamadaki "Deneme e-postası gönder": konu TEST_SUBJECT. Adresin çalıştığını gösterir, harcama eklenmez.
  const TEST_SUBJECT = "CashFollow deneme";
  function isTest({ subject } = {}) {
    return /cashfollow (deneme|test)\b/.test(fold(String(subject ?? "")));
  }

  // E-postanın türü: test (deneme), verification (adres doğrulama), purchase (tutarı okunan bildirim), other
  function kind(mail = {}) {
    if (isTest(mail)) return "test";
    if (verification(mail)) return "verification";
    return parse(mail).amount != null ? "purchase" : "other";
  }

  // Gerçek harcama bildirimleriyle denenmiş, tutar, tarih, kartın son 4 hanesi ve işyeri okunan bankalar. Diğer bankaların
  // e-postaları da okunmaya çalışılır; okunamayan onaya düşer. Web'deki Banka e-postaları penceresi ve asistan buradan okur.
  const BANKS = ["Yapı Kredi"];

  const api = { parse, plainText, fold, toAmount, verification, isTest, kind, sms, smsKind, smsWords, wallet, TEST_SUBJECT, BANKS };
  if (typeof module === "object" && module.exports) module.exports = api;
  else root.Eposta = api;
})(this);

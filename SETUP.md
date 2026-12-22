# CashFollow — Kurulum

## 1. Supabase (cloud sync)

1. [supabase.com](https://supabase.com) → New project oluştur
2. **SQL Editor** → `supabase/tablolar.sql` dosyasını çalıştır. Kişiler (`people`), kartlar (`cards`),
   harcamalar (`purchases`), varlık hareketleri (`entries`; fon ve hisse alış / satışları dahil) ve borçlar (`debts`: kişiyle borç / alacak, banka kredisi
   ve bunların ödemeleri, kart ekstresi ödemeleri `card_id` ile; `kind` ile ayrılır) ayrı tablolardır; her kullanıcı
   yalnızca kendi satırlarını görür (RLS). Kartın ekstre takibi `cards.track_since` / `cards.track_off`, ödeme modu
   `cards.manual_since` sütunlarındadır (bölüm 4 → Borçlar ve alacaklar).
   Dosya daha önce çalıştırıldıysa yeniden çalıştırmak eksik tabloyu ve sütunları ekler.

   **Eski kurulumdan geçiş** (veri `cashflow_data`'da tek JSON olarak duruyorsa): aynı dosya, yeni sürüm yayınlanmadan
   **önce** bir kez çalıştırılır. Herkesin JSON'unu tablolara taşır (`cashflow_data` silinmez) ve geçiş döneminde
   önbellekteki eski sürümün yazdıklarını tablolara aktaran bir tetikleyici kurar. Sonuç dosyanın sonundaki kontrol
   sorgusu (yorum içinde) ayrıca çalıştırılarak görülür; bütün cihazlar yeni sürüme geçince tetikleyici kaldırılabilir (dosyadaki açıklamaya bak).

3. **Settings → API** sayfasından al:
   - Project URL
   - anon/public key

4. `config.js` dosyasını aç, değerleri yapıştır:

```js
window.SUPABASE_URL      = 'https://xyzxyz.supabase.co';
window.SUPABASE_ANON_KEY = 'eyJhbGci...';
```

### Giriş e-postaları (Brevo SMTP)

Kayıt doğrulama ve şifre sıfırlama e-postalarını Supabase gönderir. Hazır e-posta servisi yalnızca Supabase
organizasyonundaki ekip üyelerine ve saatte birkaç e-posta gönderdiği için kendi SMTP'miz tanımlıdır: **Brevo**
(ücretsiz planda günde 300 e-posta). Gönderen `noreply@cashfollow.app`; Brevo kök alan adında doğrulanır (DKIM `brevo1/brevo2._domainkey`,
DMARC `_dmarc`). Geri dönen e-postalar `mail.cashfollow.app`'e (Brevo'ya CNAME) gider; kök alan adındaki Cloudflare Email
Routing MX'i (banka e-postaları, bölüm 6) ve SPF'i olduğu gibi kalır.

1. **Brevo → Senders, Domains & Dedicated IPs → Domains → Add a domain** → `cashfollow.app`. Brevo'nun verdiği
   doğrulama, DKIM ve DMARC kayıtları Cloudflare DNS'e eklenir (CNAME'ler proxy'siz, gri bulut) → **Authenticate**.
2. **Senders → Add a sender**: `CashFollow`, `noreply@cashfollow.app`.
3. **Ayarlar → SMTP & API → SMTP**: **Generate SMTP key** (API key değil). Aynı sayfadaki **Login** kullanıcı adıdır.
4. **Supabase → Authentication → Emails → SMTP Settings** → Enable custom SMTP:
   sender `noreply@cashfollow.app` / `CashFollow`, host `smtp-relay.brevo.com`, port `587`,
   username Brevo'daki Login, password SMTP key.
5. **Authentication → Rate Limits**: özel SMTP'de e-posta sınırı saatte 30'dur, gerekirse artırılır.
6. **E-posta şablonları** `supabase/eposta-sablonlari/`'ndadır. `sh supabase/sablonlar.sh` (SUPABASE_ACCESS_TOKEN ile) hepsini
   konularıyla Supabase'e yükler; elle de Authentication → Emails → Templates'te **Message body**'ye (Source) ve **Subject**'e
   yapıştırılabilir:

   | Supabase şablonu | Dosya | Konu |
   | --- | --- | --- |
   | Confirm signup | `hesap-dogrulama.html` | Confirm your CashFollow account · CashFollow hesabını doğrula |
   | Reset password | `sifre-sifirlama.html` | Reset your CashFollow password · CashFollow şifreni sıfırla |
   | Change email address | `eposta-degisikligi.html` | Change your CashFollow email · CashFollow e-posta adresini değiştir |

   Gövde kullanıcının diline göre: `user_metadata.lang` `tr` değilse İngilizce. Dil kayıtta yazılır (iPhone: uygulamanın
   dili, Ayarlar → CashFollow → Dil ile değişebilir; web: tarayıcının dili) ve iPhone dil değişince günceller. Dili
   yazılmamış hesapta ülkeye bakılır (`user_metadata.country` Türkiye dışındaysa İngilizce); ikisi de yoksa (eski hesap)
   Türkçe (şablonun başındaki `$en`). Konu tek metin olduğu için iki dillidir.

   Bağlantılar Supabase'in adresine değil uygulamaya gider: `{{ .SiteURL }}/?token_hash={{ .TokenHash }}&type=…`. Uygulama
   (`sync.js` → `handleEmailLink`) bağlantıyı `verifyOtp` ile doğrular; şifre sıfırlamada yeni şifre formunu açar. Gönderenle
   bağlantının alan adı aynı olduğu için spam filtrelerine daha az takılır, bağlantıya önceden tıklayan e-posta tarayıcıları
   da tek kullanımlık bağlantıyı tüketemez. **Site URL** `https://cashfollow.app` olmalı (bölüm 2); logo
   `{{ .SiteURL }}/icon-192.png`'den gelir. Şablonlardaki "1 saat geçerlidir" Supabase'in varsayılan süresidir
   (Authentication → Providers → Email → Email OTP Expiration).

E-posta gelmezse önce **Brevo → Transactional → Email logs**'a bakılır. Uygulama kayıttan sonra ve doğrulanmamış hesapla
girişte "Doğrulama e-postasını yeniden gönder" gösterir; adres zaten kayıtlıysa (Supabase bu durumda başarılı döner ama
e-posta göndermez) kayıt yerine girişe yönlendirir.

## 2. Yayın (Cloudflare Workers → cashfollow.app)

Site, `para` adlı bir Cloudflare Worker'dır (Workers Builds, ayarları `wrangler.jsonc`): statik dosyalar kök dizinden sunulur
(`.assetsignore`'dakiler hariç), yalnızca MCP adresleri ve `/api/*` (kurlar, fon ve hisse fiyatları, kategori) Worker
kodundan geçer (`mcp/worker.js`).

1. Cloudflare → **Workers & Pages** → Create → **Import a repository** → `emrebarutcu/para`, Worker adı `para`
   (adı `wrangler.jsonc`'teki `name` ile aynı olmalı), build komutu boş, deploy komutu `npx wrangler deploy`
2. Worker → Settings → **Domains & Routes** → `cashfollow.app` (ve istersen `www.cashfollow.app`)
3. Supabase → Authentication → **URL Configuration**: Site URL `https://cashfollow.app`, Redirect URLs'e `https://cashfollow.app/**`

`main`'e her birleştirmede site kendiliğinden yayınlanır. Güvenlik ve önbellek başlıkları `_headers` dosyasında.
Netlify'da da çalışır (`netlify.toml`); yeni adres yerleştikten sonra eski site kapatılabilir.

### Arama ve yapay zekâ görünürlüğü (Google, ChatGPT, Gemini)

Kök adres (`/`) uygulamanın kendisidir ve metni JS ile çizilir; ChatGPT'nin botları (OAI-SearchBot, GPTBot) ve çoğu
yapay zekâ botu JS çalıştırmaz. Okunacak metin bu yüzden JS'siz, düz HTML sayfalardadır:

| Sayfa | Hedef soru |
| --- | --- |
| `tr/` · `en/` | "En iyi kredi kartı taksit takip uygulaması", "credit card / BNPL payment tracker app" |
| `tr/hesap-kesim-tarihi/` · `en/statement-closing-date/` | "Hesap kesim tarihi nedir, harcama hangi ekstreye düşer", "closing date vs due date" |
| `tr/yapay-zeka-asistani/` · `en/ai-assistant/` | "ChatGPT ile taksit / harcama takibi", "track credit card with ChatGPT" |
| `en/pay-in-4-tracker/` | "How to track Klarna / Afterpay / Affirm payments" |

- Her sayfa ilk paragrafta soruyu doğrudan cevaplar ("Kısa cevap"), sonra örnek tablo ve SSS verir; yapay zekâ
  cevapları bu tür, alıntılanabilir paragrafları seçer. Yapılandırılmış veri (JSON-LD): `SoftwareApplication`,
  `Organization`, `FAQPage`, `Article` / `HowTo`, `BreadcrumbList`. SSS metni JSON-LD'de ve sayfada aynı olmalı.
- Yalnızca gerçek bilgi yazılır: fiyat (App Store Connect'te), puan, kullanıcı sayısı bilinmeden yazılmaz;
  `aggregateRating` eklenmez. Özellik metinleri `magaza/<dil>.md` ile tutarlı kalır.
- Birbirinin çevirisi olan sayfalar `hreflang` ile bağlanır (sayfanın `<head>`'i ve `sitemap.xml`).
- `index.html`'in `<head>`'inde açıklama, kanonik adres, paylaşım kartı (`og.png`, 1200×630) ve `WebApplication`
  JSON-LD; `<noscript>` JS'siz botlara kısa tanıtım ve bağlantılar verir. Ayarlar'ın altındaki "Hakkında" tanıtım
  sayfasına gider (Türkçe `tr/`, diğer diller `en/`; `dil-sayfa.js`). Sekme başlığını da `dil-sayfa.js` çevirir.
- `robots.txt` her botu kabul eder (yalnızca `/mcp`, `/api/`, `/oauth/` dışarıda), `sitemap.xml` sayfaları,
  `llms.txt` yapay zekâ için özet ve bağlantıları listeler. Service worker bu sayfaları önbelleğe almaz (`sw.js`).
- **Yeni sayfa:** `tr/<ad>/index.html` ya da `en/<ad>/index.html` (Cloudflare `/<dil>/<ad>/` adresinden sunar), mevcut bir
  sayfadan kopyalanır; `sitemap.xml`, `llms.txt` ve ilgili sayfaların "Rehberler / Related" listesine eklenir. İçerik
  değişince sayfadaki "Güncelleme" tarihi, JSON-LD `dateModified` ve sitemap `lastmod` birlikte güncellenir.
- **IndexNow** (`.github/workflows/indexnow.yml`): bu sayfalar `main`'de değişince Bing ve Yandex'e haber verir. ChatGPT
  araması büyük ölçüde Bing dizinini kullanır. Anahtar kök dizindeki `<32 hex>.txt` dosyasıdır; herkese açık olması
  gerekir, gizli değildir.

Bir kez yapılacaklar (panellerde, koddan yapılamaz):

1. **Cloudflare → AI Crawl Control** (eski adı Bots → "Block AI bots") ve **Managed robots.txt**: arama botları
   (OAI-SearchBot, ChatGPT-User, Claude-SearchBot, PerplexityBot, Googlebot, Bingbot) **engellenmemeli**. Açıksa Cloudflare
   bizim `robots.txt`'nin önüne kendi `Disallow` kurallarını koyar ya da bu botlara 403 döner. Eğitim botları (GPTBot,
   Google-Extended, ClaudeBot) isteğe bağlıdır; açık olmaları modellerin uygulamayı tanımasına yardım eder.
2. **Google Search Console**: `cashfollow.app` alan adı mülkü (DNS TXT ile doğrulama) → Sitemaps → `sitemap.xml`.
   AI Overviews ve AI Mode, Google'ın normal dizinini kullanır; ayrıca bir kayıt yok.
3. **Bing Webmaster Tools**: Search Console'dan içe aktar → Sitemaps → `sitemap.xml`. ChatGPT araması ve Copilot buradan beslenir.
4. Sonuç: Search Console → Performance (sorgular), Cloudflare → AI Crawl Control (hangi bot ne kadar geldi),
   PostHog'da `$referrer` içinde `chatgpt.com`, `gemini.google.com`, `perplexity.ai` (ChatGPT bağlantılara
   `utm_source=chatgpt.com` da ekler).

### Sürüm

İki numara var, ikisi de `version.js`'te ve Ayarlar'ın altında görünür ("CashFollow v1.4.0 (57)"):

- **Sürüm** (`APP_VERSION`, `MAJOR.MINOR.PATCH`): App Store'daki numara (iOS `MARKETING_VERSION`). Yalnızca son yayından
  sonra **gerektiği kadar** artar: 1.3.4 yayındayken gelen ilk düzeltme 1.3.5 yapar, sonraki düzeltmeler 1.3.5'te
  kalır; araya bir MINOR girerse 1.4.0 olur ve yayına kadar orada kalır. Böylece mağazada sayı atlanmaz, TestFlight'a
  aynı sürümle istenildiği kadar build yüklenir (build numarası iş akışının çalışma sayısıdır).
- **Yapı** (`APP_BUILD`): her PR'da 1 artar. Web her `main` birleştirmesinde yayına çıktığı için service worker önbelleği
  bundan yenilenir.

`main`'e açılan her PR:

```sh
scripts/surum.sh          # PATCH (yayında 1.4.2 → 1.4.3; zaten 1.4.3 ya da 1.5.0 ise kalır)
scripts/surum.sh minor    # MINOR (yayında 1.4.2 → 1.5.0)
scripts/surum.sh major    # MAJOR (yayında 1.4.2 → 2.0.0)
```

**Yayındaki sürüm** en yüksek `yayin-X.Y.Z` git etiketidir. `magaza.yml` **incele** sürümü App Review'a gönderince
etiketi kendisi koyar; App Store Connect'ten elle gönderilen sürüm için `scripts/surum.sh yayin [X.Y.Z]` (varsayılan
`version.js`'teki). İnceleme reddedilir de aynı numarayla düzeltilip yeniden gönderilecekse etiket silinir
(`git push origin :yayin-X.Y.Z && git tag -d yayin-X.Y.Z`), yoksa sonraki PR numarayı bir ileri götürür.

Hangisinin artacağı, değişikliğin kodun dışında kalan ve bizim yönetmediğimiz şeyleri bozup bozmadığına göre seçilir:
cihazlarda önbellekte kalan eski sürümler (aynı tablolara yazmayı sürdürürler), Supabase şeması, asistanların çağırdığı
MCP araçları ve kullanıcının mevcut verisinin anlamı.

| | Ne zaman | Örnek |
| --- | --- | --- |
| **MAJOR** | Eski sürümü bozan ya da yayından önce elle SQL gerektiren şema değişikliği; MCP aracının kaldırılması, adının ya da parametre / cevap biçiminin uyumsuz değişmesi; mevcut verideki tutarları ya da ödeme tarihlerini değiştiren hesaplama kuralı (kesim / son ödeme, taksitin düştüğü ay); bir özelliğin ya da içe aktarma biçiminin kaldırılması | JSON'dan ayrı tablolara geçiş |
| **MINOR** | Geriye uyumlu yeni yetenek: yeni sekme ya da özellik, yeni MCP aracı ya da isteğe bağlı parametre, eklemeli şema değişikliği (yeni tablo, varsayılanı olan sütun), veri ve davranışı aynı bırakan büyük arayüz değişikliği | Varlıklar sekmesi, banka e-postaları, giriş penceresi |
| **PATCH** | Yeni yetenek yok: hata düzeltmesi, metin, stil, performans, belgeler, yalnızca altyapı (Worker paketleme, önbellek başlıkları) | Çıkışta verinin temizlenmesi |

Bir PR'da birden fazla değişiklik varsa en yükseği belirler; kararsız kalınırsa yükseği seçilir. MAJOR'da bu dosyaya
yükseltme notu (çalıştırılacak SQL, MCP kullananların dikkat edeceği) yazılır. Yükseltme notu yayına çıkacak sürümün
numarasıyla yazılır (arada aynı numarada kalan PR'lar notu genişletir). Google Play `versionCode`'u sürümden üretilir:
`MAJOR × 1000000 + MINOR × 1000 + PATCH` (ör. `1.4.2` → `1004002`).

`.github/workflows/surum.yml` ("Sürüm" denetimi) şu durumlarda PR'ı kırmızıya çeker: yapı `main`'dekinden büyük değil;
sürüm geri gitmiş; sürüm yayındakinden büyük değil (o numaraya yeni build yüklenemez); sürüm yayındakinin bir sonraki
patch / minor / major'ı değil (sayı atlanmış); `sw.js` satırı ya da `MARKETING_VERSION` `version.js`'le aynı değil.
Bilinçli sıfırlamada (8.15.1 → 1.0.0, Kasım 2026: App Store'da ilk yayın) PR'a **`surum-sifirla`** etiketi konur. 27 Kasım 2026'da kurala
geçilirken de kondu: 1.4.0–1.5.4 yalnızca TestFlight'a yüklenmişti, mağazada 1.3.4 vardı; sürüm 1.4.0'a çekildi ve
yapı 1'den başladı. `yayin-1.3.4` etiketi yok (bu oturumdan etiket itilemiyordu): ilk `incele` `yayin-1.4.0`'ı koyana
kadar Sürüm denetimi "bir adım ileri" kuralını atlar.
GitHub → Settings → Branches → `main` kuralında şu ikisi açılmalı: **Require status checks to pass** (altında **Sürüm**)
ve **Require branches to be up to date before merging**. İkincisi olmazsa paralel iki PR aynı yapıyı yazıp ikisi de
birleşebilir (aynı satırdaki aynı değişiklik git'te çakışma sayılmaz); PR main'i alınca denetim yeniden çalışır,
aynı yapı yakalanır ve `scripts/surum.sh` yeniden çalıştırılır.

Service worker önbelleğinin adı sürüm ve yapıdan gelir; her birleştirmede cihazlardaki eski dosyalar kendiliğinden
yenilenir. `scripts/surum.sh` ikisini `sw.js`'in ilk satırına da yazar ("// Sürüm 1.4.0 (yapı 57) …"; Sürüm denetimi
aynı olduklarına bakar): dosyanın kendisi her sürümde değişir, tarayıcılar (Safari dahil) yeni service worker'ı içe aktarılan `version.js`'e
bakmadan da fark eder. Yeni service worker denetimi alınca açık sayfa bir kez yenilenir (açık form varsa kapanınca).

### Yerelde çalıştırma ve tutarlılık denetimi

`node scripts/yerel.mjs` siteyi Worker'ın `/api` uçlarıyla (gerçek kur, fon, hisse ve geçmiş fiyatlar) http://localhost:3100'de
açar. `node scripts/tutarlilik.cjs` (Playwright gerekir) aynı veriden hesaplanan görünümlerin birbirini tuttuğunu
senaryolar ve 300 rastgele veriyle denetler: Varlık = Varlığın seyri'nin bugünü, Nakit grafiğinin bugünü = nakit sayılan
bakiyeler, serbest nakit (+ borç alınan para + beklenen tahsilat) = Nakit grafiğinin dönem net'i, Girdi ve çıktılar'ın
Girdi'si = içgörülerdeki gelir, alış / satış (aktarım) gelir ya da Varlık değişimi değildir, kişilerin toplamı = hepsi.
Varlık, nakit ya da içgörü hesabına dokunan değişiklikten sonra çalıştırılır; tutarsızlık varsa çıkış kodu 1'dir.

### Yükseltme notları

- **1.6.0** — **Düzenli gelir ve giderler** Özet'te (web ve iPhone; Varlıklar'ın altından taşındı): maaş, kira, fatura,
  abonelik (kartlı ve nakit) sıradaki önce, aylık gelir / gider / net. Tekrarda: **tekrarı bitir** (bundan sonra yok ya da
  bir ayın sonunda; geçmiş tekrarlar kalır), **bu seferlik atla** (ve geri al) ve **bu tarihten itibaren değiştir** (kayıt
  ikiye bölünür: öncesi eski değerlerle, sonrası yenisiyle; zam, kira artışı). Varlıklar → Hareketler ay ay, her tekrar
  kendi gününde. Atlananlar `tekrar.js`'te (`skip`, `isSkipped`, `split`, `withSkip`): bakiye, ekstre, nakit akışı ve
  listeler onları saymaz. **Yayından önce** (`sql.yml` birleşmede kendisi çalıştırır) `supabase/gecis/1.6.0.sql`:
  `entries.repeat_skip`, `purchases.repeat_skip` (boş olabilen `date[]`); yeni istemci bu sütunu yazdığı için çalışmazsa
  eşitleme durur. Eşitleme biçimi `SCHEMA = 11`; eski istemciler atlananları bilmez ama silmez. MCP: `update_entry` /
  `update_purchase` `repeat_until` ve `from_date` (yanıtta `previous`), yeni `skip_repeat` ve `list_recurring`;
  `list_entries` `occurrences` / `repeating`; tekrar görünümünde `skipped`.
- **1.5.0** — **Apple Pay harcamaları** (iPhone, her ülkede; Kısayollar'ın Cüzdan otomasyonu, bölüm 6 → Apple Pay
  harcamaları) ve **banka mesajları her ülkede** (otomasyonun sözcüğü hesabın para birimine göre: TL, $, €…; kurallar
  ve telefondaki model her dilde okur). Geçiş yok. İsteğe bağlı: `app_config`'e `wallet_shortcut_url` (hazır kısayol;
  boşken kurulum eylem seçilerek anlatılır). MCP: `list_inbox` satırlarında `source: "wallet"`, `walletCard`, `cash`
  (yalnızca iPhone'un kendi listesinde; sunucudaki asistan görmez).
  **Hollanda:** Şimdi al sonra öde'de Riverty, in3 ve Billink (3 ödeme, 30 günde bir; `taksit.js` `bnplPlan`;
  formun adı sağlayıcıların hepsi Pay in 4 değilse "Şimdi al sonra öde"). Gelir / gider formunda Hollanda'nın hazır
  kalemleri (`para.js` `presets`: vakantiegeld, huur, zorgverzekering…). Kategori modeline birkaç Hollandaca anlam kelimesi;
  iPhone örnek verisinde Hollanda (`-ulke NL`). Şema değişmedi (`purchases.bnpl` her küçük harfli sağlayıcıyı alır; eski
  istemciler in3'ü silmez, aylık taksit gibi gösterir). MCP: `add_purchase` `bnpl` sağlayıcıya göre varsayılan ödeme sayısı
  (in3 / Riverty / Billink 3), `everyDays` sağlayıcıdan.
  **Almanya:** hazır gelir / giderler (`para.js` `presets`: Miete, Strom, Rundfunkbeitrag üç ayda bir, Deutschlandticket,
  Kfz-Versicherung, Urlaubs- / Weihnachtsgeld, Kindergeld; giderin kategorisi de dolar), kategori modeline Almanca anlam
  kelimeleri, iPhone örnek verisinde Almanya (`-ulke DE`). **"Ayını kendin kur"** (iPhone karşılaması, harcamadan sonra):
  kullanıcı maaşını ve düzenli giderlerini parça parça ekler, ay çubuğu ve "ay sonunda kalan" canlı değişir; kayıtlar
  gerçek (gelir `add_entry`, gider nakit ve tekrarlayan `add_purchase`). Kartı olmayan da akışı bitirir (önceden harcamayı
  atlayınca akış kapanıyordu). Şema ve MCP değişmedi.
- **1.4.0** — **Etiketler** (yukarıda 4 → Etiketler; `ETIKETLER.md`): harcamaya birden fazla etiket ve etiketin raporu
  (gezinin toplam maliyeti, ödenen / kalan, dağılım), eski harcamaları etiketleme, yeniden adlandırma / birleştirme,
  silme. **Yayından önce** (web `main`'e birleşince yayına çıkar; `sql.yml` geçiş dosyasını birleşmede kendisi
  çalıştırır) `supabase/gecis/1.4.0.sql`: `purchases.tags` (boş olabilen sütun, `etiketler_gecerli` kısıtı). Yeni istemci
  bu sütunu yazdığı için çalışmazsa harcama eşitlemesi durur. Eşitleme biçimi `SCHEMA = 10`; eski istemciler etiketi
  bilmez ama silmez. MCP: `add_purchase` / `update_purchase` `tags`, `list_purchases` `tag` / `from` / `to`, yeni
  `tag_summary`, `tag_purchases`, `rename_tag`; harcama görünümünde `tags`. Ücretsiz sürümde 2 etiket, raporun ayrıntısı
  Premium.
- **1.3.0** — **Banka mesajından harcama** (iPhone, Türkiye; Kısayollar otomasyonu, bölüm 6 → Banka mesajları) ve
  **bildirim seçimi** (Ayarlar → Bildirimler: her tür ayrı). **Yayından önce** `supabase/gecis/1.3.0.sql` çalıştırılır (18 Kasım 2026'da
  çalıştırıldı): `app_config` tablosu (herkes okur, yalnızca panelden yazılır; `sms_shortcut_url`). Tablo yoksa uygulama çalışır, yalnızca
  "Kısayolu ekle" düğmesi görünmez. MCP: `try_bank_email` aracına `sms` ve `hint`.
- **8.10.0** — **Japonya: bonus ödemesi** (ボーナス払い; yalnızca ülkesi Japonya olan hesapta, `para.js features` `bonus`). Kartlı
  harcama yaz ya da kış bonusu ayında, kartın son ödeme gününde tek seferde (`purchases.bonus`, `count` 1) ya da art arda
  iki bonusa yarı yarıya (`count` 2, ボーナス2回払い) ödenir. Bonus ayları kartta (`cards.bonus_months` [yaz, kış]; boşsa
  Ağustos ve Ocak). Harcama, ekstresi bonus ayından en az 2 ay önce kesilen ilk bonusa girer (aşağıda Kartlar). Ekstre,
  limit, nakit akışı ve içgörüler (`bonus`: yaklaşan bonus ödemesi) aynı ödeme planından. **Yayından önce**
  `supabase/gecis/8.10.0.sql` çalıştırılır (boş olabilen iki sütun; yeni istemci bunları yazar). Eşitleme biçimi
  `SCHEMA = 9` (boş `bnpl` artık null yazılır: kaldırılan sağlayıcı tabloda da silinir). MCP: `add_purchase` /
  `update_purchase` / `simulate_purchase` `bonus` ("once" | "twice" | null), `add_card` / `update_card` `bonus_months`;
  Japonya dışında hata verir. Mağaza metinleri `magaza/` klasöründe.
- **8.2.0** — **CashFollow Premium** (haftalık / aylık / yıllık App Store aboneliği; yıllıkta 1 hafta ücretsiz).
  Ücretsiz sürüm 2 kart ve 1 kişi; Akış, "Alabilir miyim?", içgörüler, Varlığın seyri, geri ödeme planı ve asistan
  bağlantısı Premium. **Yayından önce** `supabase/gecis/8.2.0.sql` çalıştırılır: `subscriptions` tablosu (kullanıcı
  yalnızca okur) ve o ana kadar açılmış bütün hesaplara ömür boyu Premium. Çalışmazsa asistan herkese "Premium gerekli"
  der. Worker'a gizli anahtarlar ve App Store Connect kurulumu: yukarıda "Abonelik". MCP: araç çağrısı Premium ister
  (`initialize` ve `tools/list` çalışır); yönergelerde satır var.
- **8.1.0** — **ABD uyumu.** **Döner kredi**: kartın yıllık faizi (`cards.apr`, yalnızca ABD hesabında girilir). Elle
  ödenen ("Ben işaretlerim") APR'li kartta ekstrenin son ödeme gününe kadar ödenmeyen kalanı sonraki ekstreye devreder,
  sonraki kesimde aylık faiz (APR / 12) işler; asgari ödeme (40 $ ya da bakiyenin %1'i + faiz) ödendiyse gecikme sayılmaz
  (`borc.js revolve`). Faiz özvarlığı düşürür; elle moddan çıkarken ya da APR silinince işlemiş faiz "Faiz" harcaması olarak
  yazılır. Otomatik kartlarda ve APR'siz kartlarda hiçbir hesap değişmedi. Aylık ödemeler tek yerde: `borc.js cashflow`.
  **Pay in 4** (şimdi al sonra öde, `purchases.bnpl`: klarna, afterpay, affirm, paypal, zip, sezzle, other): ilk ödeme
  alışveriş günü, sonrakiler 14 günde bir; kartta her ödeme kendi gününün ekstresine girer, henüz çekilmeyen kısım
  sağlayıcıya borçtur (`borc.js bnplDebt`, Borçlar'da). **Türkiye'ye özel olanlar** (fon / hisse, para piyasası fonları,
  banka e-postaları, Excel içe aktarma) yalnızca TL hesapta (`para.js marketsFor`); ABD'ye özeller dolarda (`aprFor`,
  `bnplFor`). **Giriş e-postaları** hesabın ülkesine göre İngilizce ya da Türkçe; şablonlar `sh supabase/sablonlar.sh` ile
  yüklenir. **Yayından önce** `supabase/gecis/8.1.0.sql` çalıştırılır (`cards.apr`, `purchases.bnpl`; boş olabilen sütunlar;
  yeni istemci bunları yazar). Eşitleme biçimi `SCHEMA = 8`; eski istemciler bu sütunları bilmez ama silmez.
  MCP: `add_card` / `update_card` `apr`; `add_purchase` / `update_purchase` `bnpl`; `list_cards` / `list_debts` döner
  krediyi (`revolving`: devreden, faiz, asgari, geri ödeme) ve `bnpl` listesini verir; banka e-postası araçları Türkiye
  dışında hata verir.
- **8.0.0** — **ABD'ye hazırlık.** **Hesap silme**: iPhone Ayarlar → Hesabı sil, web hesap penceresi → Hesabı sil
  (App Store kuralı). **Yayından önce** `supabase/gecis/8.0.0.sql` çalıştırılır (1 Kasım 2026'da çalıştırıldı; aynısı
  `tablolar.sql`'in son bölümünde): `delete_my_account()` (security definer; yalnızca oturumdaki kullanıcının hesabını
  siler, tablolar `on delete cascade` ile verisini de). **Saat dilimi**: "bugün" artık İstanbul'a sabit değil — iPhone
  cihazınkini kullanır; iPhone ve web cihazın saat dilimini hesaba yazar (`user_metadata.tz`), asistan (MCP) onu, yoksa
  ülkenin başlıca saat dilimini kullanır (`para.js zoneOfCountry`). Türkiye'deki kullanıcılar için hiçbir şey değişmedi.
  **İngilizce** (iPhone): telefon Türkçe değilse uygulama İngilizce (`dil.js`, `dil/en.json`, Swift `L("…")`); yeni metin
  eklenince `node scripts/dil.mjs` eksik çeviriyi gösterir (CI'da da). Web ve asistan şimdilik Türkçe. **Gizlilik
  politikası ve kullanım koşulları**: `privacy.html`, `terms.html` (İngilizce). **Analitik** (PostHog): anahtar boşken
  kapalı; açmak için `config.js` `POSTHOG_KEY` ve `Yapilandirma.swift` `posthogKey` (aynı proje anahtarı, `phc_…`).
- **7.0.0** — **Ülke ve ana para birimi** (`para.js`). Kayıtta ülke sorulur (Supabase `user_metadata.country`; girişsizken
  cihazda), hesabın ana para birimi ondan gelir (Türkiye TL, Almanya euro, ABD dolar, Birleşik Krallık sterlin…, 45 ülke,
  26 para birimi). Kartlar, nakit harcamalar, ekstreler, kişilerin payları, bütün toplamlar ve "TL" yazan metinler ana para
  birimindedir; diğer para birimleri ve altın ona güncel kurla çevrilir (`/api/kur` artık bütün para birimlerinin TL
  karşılığını verir, `para.js homeRates`). Veride `state.home`; harcamada boş varlık ana para birimidir. Fon ve hisse şimdilik
  yalnızca Türkiye'de. Ülke Ayarlar'dan değişir; tutarlar çevrilmez. Ülkesi olmayan (eski) hesaplar Türkiye sayılır: TL
  kullanıcıları için hiçbir hesap değişmedi (tutarlılık denetimi aynı).
  **Yayından önce** `supabase/gecis/7.0.0.sql` çalıştırılır (1 Kasım 2026'da çalıştırıldı; aynısı `tablolar.sql`'in son
  bölümünde): `entries`, `purchases` ve
  `debts`'te `asset` kısıtı her üç harfli para birimi kodunu kabul eder; yoksa TL / dolar / euro / altın dışındaki kayıtlar
  yazılamaz. Eski sürümler yeni para birimli satırları "kullanamayacağı satır" sayıp atlar, silmez.
  MCP: araçların cevaplarında `currency` hesabın para birimidir; `*Try` adlı alanlar (`tryValue`, `totalTry`…) o para
  birimindedir. `asset` argümanları her para birimi kodunu (GBP, CHF…) kabul eder; fon / hisse Türkiye dışında reddedilir.
- **6.0.0** — Varlıklar'da fon ve hisse ve geçmiş fiyatlarla **Varlığın seyri** grafiği (`/api/gecmis`): TEFAS fonları (`FON:AFT`) ve Borsa İstanbul hisseleri (`BIST:THYAO`) adetle
  alınır / satılır, güncel fiyatla TL'ye çevrilir (bölüm 4 → Fon ve hisse). `entries.asset` kısıtı fon ve hisse kodlarını
  da kabul eder; yeni sütunlar `entries.price` (alış / satış günündeki birim fiyat) ve `entries.settle` (tutar TL
  bakiyesine işlenir). Yayından **önce** `supabase/tablolar.sql` yeniden çalıştırılır (`sh supabase/sql.sh
  supabase/tablolar.sql`; kısıtı yeniler, eksik sütunları ekler); yoksa yeni sürüm fon ve hisse hareketini eşitleyemez.
  6.0'a geçen cihaz ilk eşitlemede bütün satırları yeniden çeker (SCHEMA 7). Önbellekteki 5.x sürümleri fon ve hisse
  hareketlerini eşitlemede atlar (satır biçimleri geçersiz sayılır; silmezler, üstlerine yazmazlar), ilk kez bütün satırları
  çeken 5.x'in Varlıklar sekmesi bu hareketlerde açılmayabilir; service worker ana sürüm değişince açık sekmeleri yeniden
  yükler. **Mevcut verinin anlamı değişir:** tarihi gelmemiş tek seferlik hareket artık bakiyeye tarihinde girer (önceden
  hemen giriyordu); serbest nakit içgörüsü nakit tanımına göredir ("Girdi" yerine "Nakde giren"; tahsilatlar dahil, alış /
  satış yatırım). Döviz ve altında da kurla alış ve bozdurma (`entries.price`, `entries.settle`). Özet'teki Nakit grafiği artık yalnızca nakit sayılanları gösterir (Ayarlar →
  Nakit sayılanlar; varsayılan TL ve TL para piyasası fonları): dolar, euro ve altın varsayılan olarak grafikte yok,
  "Varlık" görünümünün adı "Bakiye" oldu. MCP: yeni araç `search_market` (fon arama, fon ve hisse fiyatları); `add_entry`,
  `update_entry`, `list_entries`'te `asset` artık `FON:…` / `BIST:…` de alır (enum kalktı), isteğe bağlı `price` ve
  `settle`; cevaplara eklenenler: `get_assets` → `holdings`, `holdingsTry`, `pricesError`; `list_entries` /
  `add_entry` → fon ve hissede `type`, `price`, `tradeValueTry`, `settledInTry` (dövizde de `price`, `tradeValueTry`,
  `settledInTry`); `add_entry` → `tryBalance`, `warning`; `add_entry` / `update_entry` dolar, euro ve altında da `price`,
  `settle` (TL'yle alış ya da bozdurma; açıklama isteğe bağlı). `get_insights` → `serbest` / `acik` verisinde `income`
  artık nakde giren, `payments` / `outflow` nakit; yeni `invest`, `borrowed`; nakit tanımı varsayılandır (TL ve para
  piyasası fonları). **Uyumsuz:** `get_assets` ileri tarihli tek seferlik girişleri saymaz.
  **Uyumsuz:** `get_assets` `totalTry` (ve `totalAssetsTry`, `netWorthTry`, `list_debts` toplamları) fon ve hisselerin
  güncel değerini içerir; TL bakiyesi TL'den ödenen alışlar kadar düşer, satışlar kadar artar.
- **5.0.0** — Borçlar sekmesi: kişilerle borç / alacak, banka kredisi, kart borcu ve kartta diğer kişilerin payları
  (alacak); "Varlık = Özvarlık + Borç"; kart ve borçta ödeme modu (otomatik ya da elle **Ödendi**). Yeni tablo `debts`
  (kart ekstresi ödemeleri `debts.card_id` ile) ve yeni sütunlar `cards.track_since`, `cards.track_off`,
  `cards.manual_since`. Yayından **önce** `supabase/tablolar.sql` yeniden çalıştırılır (`sh supabase/sql.sh
  supabase/tablolar.sql`; yalnızca eksik tabloyu, sütunları ve kısıtları ekler; 5.0 önizlemesi için çalıştırıldıysa
  yeniden çalıştırılır); tablo ve sütunlar yoksa yeni sürüm eşitleyemez. 5.0'a geçen cihaz ilk eşitlemede bütün
  satırları yeniden çeker (SCHEMA 6; 5.0 önizlemesiyle eşitlemiş cihaz da bir kez). Mevcut verinin anlamı değişir:
  5.0'ın ilk açıldığı gün bütün kartlar o günden takibe girer; bundan sonra son ödeme günü geçen ekstreler, son ödeme
  gününün ertesi günü ilk kişinin TL varlık bakiyesinden düşer (otomatik mod, varsayılan); kullanıcının kartlarında
  diğer kişilerin sonraki taksitleri onlardan alacak olur. Kart ödemesini elle nakit harcama (ya da tekrarlayan çıkış)
  olarak girenlerde bundan sonraki ekstreler iki kez düşer: bu kayıtlar (tekrarlayansa sonraki tekrarları) silinmeli ya
  da o kartın takibi kart formunda kapatılmalı. Takip başlamadan ödenmiş ekstreler düşülmez; ilk açılışta bakiye
  değişmez. Önbellekteki 4.x sürümleri borçları görmez ve takip sütunlarına dokunmaz (upsert yalnızca gönderilen
  sütunları değiştirir): bakiyeleri borç hareketleri ve düşülen ekstreler olmadan gösterir, kişi ya da kart silerken
  borçlarını / kart ödemelerini silmez (5.0 sahibi olmayan kaydı göstermez); 4.x'te eklenen kart, 5.0'ın onu ilk
  gördüğü günden takiptedir. Yeni sürüm etkinleşince aynı cihazda açık kalan 4.x sekmeleri yeniden yüklenir (service
  worker, yalnızca ana sürüm değişince); eski kod yeni verinin üstüne yazmaz. Takip tarihi yalnızca uzak veri gerçekten
  çekildikten sonra yazılır, başka cihazın önceki tarihi ezilmez. Özet'te "Kalan borç" artık "Kalan ödeme" (tutar aynı). MCP: yeni araçlar `list_debts`,
  `get_debt`, `add_debt`, `update_debt`, `delete_debt`, `pay_debt`, `delete_debt_payment`; `update_card`'a isteğe bağlı
  `track_statements`, `track_since`, `auto_pay`, `add_card`'a `auto_pay`; cevaplara eklenenler: `get_assets` →
  `receivablesTry`, `debtsTry`, `totalAssetsTry`, `netWorthTry`, `untrackedCardDebtTry`, `cardTracking`; `list_cards` →
  `tracking` (`autoPay`, `unpaid`, `overdue`), `statement`, `payments`; `update_card` / `delete_card` →
  `balanceChangeTry`; `delete_card` → `deletedPayments`; `get_overview` → `debts` (`unpaidCardStatements`), kartlarda
  `autoPay`; `list_debts` → `cardCredit`; `list_people` → `owesUser`; `delete_person` → `deletedDebts`,
  `deletedCardPayments`, `deletedSharePayments`; `import_data` → `debts`; `export_data`
  borçları da verir. **Uyumsuz:** `get_assets` TL bakiyesi artık takipteki kartların ödenen ekstrelerini düşer ve borç
  hareketlerini içerir; takipte kart varken `paylar` içgörüsü yerine `alacak` gelir.
- **4.0.0** — Tek çıkış formu ve her N gün / hafta / ayda bir tekrar. Yeni sütunlar: `purchases.asset`,
  `purchases.repeat_count`, `purchases.repeat_every`, `purchases.repeat_unit`, `entries.repeat_every`,
  `entries.repeat_unit`. Yayından **önce** `supabase/tablolar.sql` yeniden çalıştırılır (`sh supabase/sql.sh
  supabase/tablolar.sql`; yalnızca eksik sütunları ekler); sütunlar yoksa yeni sürüm eşitleyemez. Mevcut verinin anlamı
  değişir: kartsız (nakit) harcamalar artık TL varlık bakiyesinden düşer. Önbellekteki 3.x sürümleri yeni sütunları
  yazmaz, olduğu gibi bırakır; tekrarlayan harcamayı tek seferlik, döviz harcamasını TL gösterir. 4.0'a geçen cihaz ilk
  eşitlemede bütün satırları yeniden çeker. MCP: harcama araçlarına isteğe bağlı `asset`, `repeat`, `repeat_every`,
  `repeat_unit`; varlık araçlarına `repeat_every`, `repeat_unit`. **Uyumsuz:** cevaplardaki `repeat.every` artık sayı
  (`"month"` yerine; birim `repeat.unit`'te); `get_assets` nakit harcamaları düşer.
- **3.0.0** — Harcama kategorisi (`purchases.category`, `purchases.category_by`). Yayından **önce**
  `supabase/tablolar.sql` yeniden çalıştırılır (`sh supabase/sql.sh supabase/tablolar.sql`; yalnızca eksik sütunları
  ekler); sütunlar yoksa yeni sürüm eşitleyemez. Önbellekteki 2.x sürümleri kategoriyi yazmaz, olduğu gibi bırakır
  (upsert yalnızca gönderilen sütunları değiştirir). 3.0'a geçen cihaz ilk eşitlemede bütün satırları yeniden çeker.
  MCP: harcama araçlarına isteğe bağlı `category`, cevaplara `category` / `categoryName`; yeni araçlar `get_insights`,
  `spending_by_category`, `simulate_purchase`. Kaldırılan ya da uyumsuz değişen araç yok.
- **2.0.0** — Kartın eski kesim / son ödeme günleri (`cards.history`) ve tekrarlayan varlık hareketleri
  (`entries.repeat_count`). Yayından **önce** `supabase/tablolar.sql` yeniden çalıştırılır
  (`sh supabase/sql.sh supabase/tablolar.sql`; zararsızdır, yalnızca eksik sütunları ekler); sütunlar yoksa yeni sürüm
  eşitleyemez. Önbellekteki 1.x sürümleri yeni sütunları yazmaz, olduğu gibi bırakır: kartın bütün ödemelerini bugünkü
  günlerle, tekrarlayan hareketi tek seferlik gösterir. 2.0'a geçen cihaz ilk eşitlemede bütün satırları yeniden çeker
  (eşitleme tabanı yeni satır biçimine çevrilir), 1.x'in görmediği eski günler ve tekrarlar böylece cihaza gelir.
  MCP: `update_card` günler değişince, karttaki harcamaları etkiliyorsa `transition` ister (araç seçenekleri hata olarak
  döndürür, asistan kullanıcıya sorup yeniden çağırır); varlık araçlarına isteğe bağlı `repeat` parametresi, cevaplara
  `repeat` alanı eklendi; `get_assets` tekrarlayan hareketin yalnızca tarihi gelmiş tekrarlarını sayar.

## 3. Mobil (iPhone / Android)

**iPhone (Safari):**  
Paylaş butonu → "Ana Ekrana Ekle"

**Android (Chrome):**  
Menü → "Uygulamayı yükle" ya da adres çubuğundaki install simgesi

### Ülke ve para birimi

Veritabanı geçişleri `supabase/gecis/`'tedir; `sh supabase/sql.sh supabase/gecis/<sürüm>.sql` (SUPABASE_ACCESS_TOKEN ile)
ya da GitHub'da "Supabase SQL" iş akışı (secret tanımlıysa yeni geçiş dosyası itilince kendiliğinden) çalıştırır.

Kayıtta (web ve iPhone) ülke seçilir; hesabın bilgisi olarak saklanır (`user_metadata.country`), web, iPhone ve asistan aynı
para birimini kullanır. Girişsiz kullanımda ülke cihazdadır (web: `para.ulke`, iPhone: Ayarlar). Ülkeler ve para birimleri
`para.js`'te; yeni ülke eklemek için oraya bir satır yeter (para birimi kur kaynağında olmalı: `mcp/kur.js`). Ülke Ayarlar'dan
değişir; kayıtlı tutarlar çevrilmez.

**Ülkeye göre özellikler.** Bir ülkede kullanılmayan özellik orada görünmez. Tablo `para.js`'te (`FEATURES`,
`features(ülke)`), hesabın ülkesine göre (para birimi yetmez: euro birçok ülkenin); listede olmayan ülke `DEFAULT_FEATURES`'ı
alır. Web (`app.js` `FEAT`), iPhone (`kopru.js` `setCountry` → `constants()` → `Sabitler`, `Model.installmentsPrimary`,
`bnplAllowed`, `aprAllowed`…) ve asistan (`mcp/tools.js` `featuresOf(ctx)`; `toolsFor` / `instructionsFor` araç listesini ve
bilgiyi ülkeye göre verir, doğrulama da ona göre) aynı tabloya bakar.

| Özellik | Nerede | Başka yerde |
|---|---|---|
| `installments` "primary": taksit seçenekleri formda hep açık | TR, JP, KR, AE, SA, QA, KW (ve listeye eklenince IL, Latin Amerika) | "secondary": form peşin başlar, taksit "Taksitli"nin arkasında; taksit hiçbir yerde gizlenmez |
| `bnpl` (Pay in 4) sağlayıcıları, sonda hep Diğer | US: Klarna, Afterpay, Affirm, PayPal, Zip, Sezzle · CA: Klarna, Afterpay, Affirm, PayPal · GB: Klarna, Clearpay, PayPal · AU: Afterpay, Zip, Klarna, PayPal · NZ: Afterpay, Zip, Klarna · NL: Klarna, Riverty, in3, Billink, PayPal · DE AT BE SE NO DK FI ES: Klarna, PayPal · FR: + Alma · IT: + Scalapay · AE SA QA KW: Tabby, Tamara. Plan `taksit.js` `bnplPlan`: Pay in 4 (4 ödeme, 14 günde bir); in3, Riverty, Billink 3 ödeme, 30 günde bir | yok |
| `apr` (kartın faizi, döner kredi) | US, CA, GB, AU, NZ, JP | yok |
| `markets` (fon / hisse, para piyasası fonları), `bankEmails`, `excelImport` | TR | yok |
| `bonus` (bonus ödemesi, ボーナス払い; kartta bonus ayları) | JP | yok |
| `presets` (hazır düzenli gelir / giderler: dokununca açıklama, ilk tarih ve tekrar dolar; gelirler gelir formunda, giderler harcama formunda nakit — web'de gelir formundaki gider harcama formuna geçer) | NL: vakantiegeld (yılda bir, Mayıs), dertiende maand, toeslagen, huur, zorgverzekering, energie, gemeentebelastingen (10 taksit), motorrijtuigenbelasting (3 ayda bir). DE: Urlaubsgeld (Haziran), Weihnachtsgeld (Kasım), Kindergeld, Warmmiete, Strom, Rundfunkbeitrag (üç ayda bir; Şubat, Mayıs, Ağustos, Kasım 15), Deutschlandticket, Handy und Internet, Kfz-Versicherung (1 Ocak), Kfz-Steuer. Giderin kategorisi de dolar (`category`) | yok |

Kayıtlı veri bozulmaz: ülkede olmayan bir sağlayıcıyla (ya da APR'yle) kaydedilmiş harcama / kart görünür, düzenlenir, o değer
kalır; yalnızca yeni bir yabancı değer seçilemez. Sağlayıcıların adları `taksit.js` `BNPL_NAMES`'te. Yeni bir özellik:
`DEFAULT_FEATURES`'a varsayılanı, ülkelere kendi değeri.

### Diller

Türkçe (kaynak), İngilizce, Almanca, Fransızca, İspanyolca, İtalyanca, Felemenkçe, Japonca, Korece, Portekizce (Brezilya
yazımı), Arapça. Metinler kodda Türkçe yazılır (`L("…")`, `D.t("…")`); sözlükler `dil/<kod>.json`, anahtar Türkçe metin. Dil
telefonun (iPhone: `Dil.swift`; Ayarlar → CashFollow → Dil ile değişir) ya da tarayıcının tercih ettiği dillerden ilk
desteklenenidir, hiçbiri değilse İngilizce (`dil.js` → `LANGS`, `choose`). Sözlükte olmayan anahtar İngilizceden, o da
yoksa Türkçe gösterilir. Tarih, sayı ve ay adları seçilen dilin yerel ayarıyla (`dil.js` → `locale`; iPhone'da dil +
telefonun bölgesi). Web sözlüğü `dil-sayfa.js` eşzamanlı yükler ve `<html lang>`'ı yazar; service worker İngilizceyi ve
cihazın dilini önbelleğe alır. iPhone'da sözlükleri Xcode'un "Web modülleri" adımı (`ios/scripts/js-kopyala.sh`) pakete
kopyalar; App Store'da dillerin görünmesi için `knownRegions` ve `ios/CashFollow/Uygulama/<dil>.lproj`.

**Arapça** (`ar`; Körfez: BAE, Suudi Arabistan, Katar, Kuveyt) sağdan soladır. Web: `dil-sayfa.js` `<html dir="rtl">`
yazar; `styles.css` mantıksal özelliklerle (`margin-inline`, `inset-inline`, `text-align: start`) kendiliğinden döner,
sonundaki `[dir="rtl"]` kuralları dönmeyenleri düzeltir (önceki / sonraki okları, açılır liste oku, tutarlar
`unicode-bidi: isolate`, e-posta / kod alanları soldan sağa, Arapçada harf aralığı 0). Web grafikleri (SVG) soldan sağa
kalır; iPhone'da Swift Charts yerleşimle döner. Sayılar Batı rakamıyla ve Miladi takvimle (`ar-AE-u-ca-gregory-nu-latn`,
Swift `@numbers=latn;calendar=gregorian`): 1,234.50 د.إ.‏. Swift: `chevron.backward` / `forward`, "önce → sonra" için
`Dil.ok`, tutarın başındaki "+" / "−" için `Bicim.isaret`; büyük tutar (`BuyukTutar`) soldan sağa dizilir. Örnek veriyle:
`-ornek -ulke AE -AppleLanguages "(ar)" -AppleLocale ar_AE`.

Yeni metin: Türkçesini koda yaz, `node scripts/dil.mjs` her sözlükte eksikleri ve yer tutucusu (`{0}`…) uymayanları
listeler (CI'da da, eksik varsa hata). `node scripts/dil.mjs --eksik` İngilizcesi, `--eksik de` Almancası eksikleri
JSON olarak verir. Yeni dil: `dil.js` `LANGS` / `LOCALES`, `Dil.swift` `diller`, `js-kopyala.sh` ve Xcode adımının
girdi / çıktı listesi, `knownRegions`, `.lproj`. Şimdilik yalnızca Türkçe / İngilizce olanlar: giriş e-postaları
(`tr` dışı İngilizce), asistan (MCP, Türkçe), gizlilik / koşullar / destek sayfaları (İngilizce).

### iOS uygulaması (`ios/`, Swift)

Yerel SwiftUI uygulaması aynı depodadır: aynı Supabase tablolarını kullanır ve hesap kurallarını yeniden yazmaz. Web'in
DOM'dan bağımsız modülleri (`tekrar`, `taksit`, `varlik`, `borc`, `kategori`, `eposta`, `icgoru`, `nakit`, `tablo`) ve asistan
araçları (`mcp/tools.js`) JavaScriptCore'da çalışır (`ios/js/kopru.js`); ekranlar araçları çağırır (`get_overview`,
`list_cards`, `add_purchase`…). Kesim / son ödeme, taksit, bakiye ve borç hesabı web, asistan ve iPhone'da tek koddan
gelir; bir kural değişince iOS bir sonraki derlemede onu kullanır (Xcode'un "Web modülleri" adımı, `ios/scripts/js-kopyala.sh`,
dosyaları pakete kopyalar). Bu yüzden ayrı depo değil: şema, araçlar ve iOS aynı PR'da değişir.

- **Açmak:** Xcode 27+ ile (App Store Connect eski SDK ile yapılmış build'i kabul etmez; Nisan 2027'den iOS 27 SDK şart) `ios/CashFollow.xcodeproj` → hedef CashFollow → Signing & Capabilities'te kendi ekibini seç
  (bundle id `app.cashfollow.ios`) → çalıştır. iOS 17+, yalnızca iPhone.
- **Veri:** Girişsiz kullanımın verisi `veri.json`'da, hesabınki `veri.<kullanıcı id>.json`'da (Application Support), biçim
  web'deki localStorage ile aynıdır. Oturum Anahtar Zinciri'ndedir. Eşitleme `sync.js`'in Swift karşılığıdır
  (`Cekirdek/Senkron.swift`, PostgREST): yalnızca değişen satırlar yazılır, uygulama açılınca / öne gelince / aşağı çekince
  ve her kayıttan 1.5 sn sonra. Realtime yok. Girişsiz girilen veri girişte hesaba taşınabilir (`Tablo.combine`).
- **Kurlar ve fiyatlar** `cashfollow.app/api/kur` ve `/api/fiyat`'tan gelir, çevrimdışı için saklanır.
- **Ekranlar:** Özet (içgörüler, Nakit grafiği, sıradaki ödemeler, aylık ödemeler grafiği, kategoriler, kartlar, kişiler),
  Akış (ay ay ödeme günleri ve taksitler), Harcamalar (ekleme önizlemeli, taksit planı, silme), Borçlar (kartlar ve ekstre
  ödemesi, kart payları, kişilerle borç / alacak, krediler; ödeme kaydı), Varlıklar (Varlığın seyri grafiği, bakiyeler,
  fon / hisse, hareketler), Ayarlar (Özet'teki dişli: hesap, kişiler). Grafikler Swift Charts'la çizilir; Nakit ve Varlığın
  seyri web'le aynı modülden hesaplanır (`nakit.js`, geçmiş fiyatlar `/api/gecmis`). Kart günlerinin değişmesi
  (`transition`), içe aktarma ve banka e-postaları web'de. Araçların doğrulama hataları asistanlar için İngilizcedir; formlar
  çoğunu önceden engeller.
- **Bildirimler** (yerel; sunucu yok): Ayarlar → **Bildirimler** (`Ekranlar/BildirimAyarlari.swift`,
  `Uygulama/Bildirimler.swift`). Kullanıcı her türü ayrı açıp kapatır: ödeme günü (ne zaman: aynı gün, 1, 2, 3, 7 gün
  kala), hesap kesiminden bir gün önce, taksit bitince, ay özeti — dördü seçilen saatte (`Uygulama/Hatirlatma.swift`) —
  ve Türkiye'de bankadan gelenler: harcama eklenince, onay bekleyen olunca (`Uygulama/EpostaBildirim.swift`; e-posta ve
  SMS). Bir tür ilk açılınca iOS izin sorar; izin kaldırıldıysa ekranın üstünde iPhone Ayarları'na düğme çıkar.
  İlk açılış akışındaki ve Özet'teki "Hatırlat" dört zamanlanmış türü birlikte açar. 1.3.0'dan önce kesim, taksit bitişi
  ve ay özeti ödeme hatırlatmasına bağlıydı; `Hatirlatma.gecis()` bir kez çalışıp hatırlatması kapalı olanlarda üçünü
  kapalı başlatır (kimseye yeni bildirim kendiliğinden açılmaz). Banka bildirimleri tek ayardı (`eposta.bildirim`);
  "onay bekleyen olunca" ilk okunuşta onun değerini alır.
- **Widget'lar** (WidgetKit, hedef `CashFollowWidget`, klasör `ios/CashFollowWidget/`): "Bu ay ödenecek" (küçük, orta;
  kilit ekranında dikdörtgen, yuvarlak, satır içi) ve "Sıradaki ödemeler" (küçük: yalnızca tarih ve tutar; orta, büyük;
  kilit ekranında dikdörtgen); iOS 18'de "Harcama ekle" denetimi (Denetim Merkezi, kilit ekranı, Eylem düğmesi →
  harcama formu; `ios/Ortak/HarcamaFormunuAc.swift`). Eklenti hesap yapmaz: uygulama
  veri değişince (2 sn içindeki değişiklikler bir kez), arka plana geçerken, banka e-postası / SMS'i eklenince ve kilit
  açılıp kapanınca `get_overview` (ay, kalan; `upcoming: 100` ile üç ayın sıradaki ödemeleri, elle ödenen kartın ekstresi `manual`)
  ile bir anlık görüntü yazar
  (`Uygulama/WidgetGuncelle.swift`), widget onu okur (`ios/Ortak/WidgetVerisi.swift`, iki hedefte de derlenir). Uygulama
  açılmadan günler geçerse widget Özet'in kuralını yürütür: otomatik ödenen kartın ve nakdin günü geçen ödemesi ödenmiş
  sayılır (kalan azalır, listeden düşer), elle ödenen kartınki gecikmiş görünür; ay dönünce gelecek ay görünür, ondan
  sonrası için uygulama açılmalı. Anahtar Zinciri okunamazsa (yeniden başlatma sonrası ilk kilit açılmadan) 15 dakikada
  bir yeniden dener; çıkışta ve hesap silinince veri silinir. Ödeme günü Akıllı Yığın'da öne çıkar. Paylaşım App
  Group değil, paylaşılan Anahtar Zinciri grubu `TEAMID.app.cashfollow.ortak`: her profilde zaten izinli
  (`keychain-access-groups: TEAMID.*`), App Group ise developer.apple.com'da elle kayıt ister. Grup adı Info.plist'te
  (`CFOrtakAnahtarGrubu = $(DEVELOPMENT_TEAM).app.cashfollow.ortak`); takımsız derlemede (simülatör, CI) boştur ve widget
  "CashFollow'u aç" der. Uygulama kilidi açıksa tutar yazılmaz; tutarlar `privacySensitive` (kilit ekranında telefon
  kilitliyken gizli). Dokununca `cashfollow://ozet`, + düğmesi `cashfollow://harcama` (harcama formu; `AnaEkran.onOpenURL`).
  Görünümler `ios/Ortak/WidgetGorunumleri.swift`'te (uygulama da derler: ekran görüntüsü turunda `galeri30`–`galeri32`
  widget'ları gerçek boyutlarında çizer, `Uygulama/WidgetGalerisi.swift`); metinler `ios/Ortak/<dil>.lproj/Widget.strings`
  (eklentinin geliştirme dili İngilizce: desteklenmeyen dilde İngilizce). Xcode'da kendi ekibinle çalıştırırken iki hedefte de ekibi seç (`app.cashfollow.ios.widget`).
- **Sürüm:** mağaza sürümü `version.js`'teki `APP_VERSION`'dır ve yalnızca yayından sonra artar (yukarıda Sürüm);
  `scripts/surum.sh` `MARKETING_VERSION`'ı da yazar, Sürüm denetimi ikisinin aynı olduğuna bakar. Build numarası
  (`CURRENT_PROJECT_VERSION`) TestFlight iş akışının çalışma sayısıdır: aynı sürüme birçok build yüklenebilir.
- **Denetim** (`.github/workflows/ios.yml`, iOS): `node --test ios/test/*.test.mjs` köprüyü JavaScriptCore'a benzer ortamda
  dener; macOS'ta uygulama simülatör için derlenir ve `-oz-denetim` ile açılır (`Uygulama/OzDenetim.swift`: modüller
  yüklenir, araçlar çağrılır, cevaplar Swift görünümlerine çözülür). Web modülleri ya da `mcp/tools.js` değişince de çalışır;
  araç cevabının alanı değişirse `Cekirdek/Gorunumler.swift` de güncellenir.

#### Apple ile giriş (Sign in with Apple)

iPhone'da giriş ekranında ve yapay zekâ asistanı ekranında "Apple ile devam et" (`Ekranlar/AppleIleGiris.swift`): Apple'ın
kimlik belirteci Supabase'e verilir (`Auth.signInWithApple`, `grant_type=id_token`). E-posta doğrulaması yoktur; yeni hesabın
ülkesi seçili ülkeden yazılır. Web'de sitenin giriş penceresinde ve yapay zekâ izin sayfasında (`oauth/consent`; MCP bağlarken açılır)
(`apple-giris.js`): Apple'ın yetkilendirme sayfasına aynı sekmede gidilir, belirteç adresin `#` kısmıyla döner (kapsam
istenmez, böylece sunucu gerekmez; hesap Apple kimliğiyle bulunur), Supabase'e `signInWithIdToken` ile verilir. Apple'ın
dönüş adresi her ikisinde de `/oauth/consent`'tir (Services ID'de tek kayıtlı adres); siteden başlayan giriş oturum açılınca
siteye döner, yeni hesabın ülkesi sitede seçili ülkeden yazılır.
Ayarlananlar:

1. **App ID:** Sign In with Apple yeteneği. TestFlight iş akışı (`ios/scripts/asc_imza.py`) API ile açar; açamazsa uyarı
   yazar ve uygulama bu yetki olmadan imzalanır (developer.apple.com → Identifiers → `app.cashfollow.ios` → Sign In with
   Apple elle açılır). Yetki: `ios/CashFollow.entitlements` (Xcode) ve `testflight.yml`'deki `yetkiler.plist` (`SIWA=1`).
2. **Supabase:** Auth → Providers → Apple açık, Client IDs'te `app.cashfollow.ios` ve `app.cashfollow.web` (gizli
   anahtar gerekmez). Betik: `supabase/apple.sh` (Actions → Supabase SQL → dosya `supabase/apple.sh`).
3. **Web (Services ID):** developer.apple.com → Certificates, IDs & Profiles → Identifiers → + → **Services IDs** →
   açıklama "CashFollow Web", identifier `app.cashfollow.web` (`config.js` → `APPLE_WEB_CLIENT_ID`; boşsa düğme görünmez)
   → Register. Sonra listeden açıp **Sign In with Apple** işaretle → Configure: Primary App ID `app.cashfollow.ios` (aynı
   gruptaki uygulama ile aynı Apple kullanıcı kimliği gelir, hesap bulunur), Domains `cashfollow.app`, Return URLs
   `https://cashfollow.app/oauth/consent` → Next → Done → Continue → Save.
4. **Hesap silinirken Apple belirtecinin iptali** (App Store kuralı 5.1.1(v), incelemede istenir): Apple ile açılan hesapta
   "Hesabı sil" önce Apple'a bir kez daha onaylatır (`AppleYenidenOnay`), yeni authorization code'u `POST /api/apple-iptal`'e
   gönderir (`mcp/apple.js`: code → refresh token → `appleid.apple.com/auth/revoke`), sonra hesabı siler. Belirteç
   saklanmaz. Vazgeçerse hesap silinmez; sunucu hazır değilse ya da Apple reddederse hesap yine silinir. Bir kez:
   - developer.apple.com → Certificates, IDs & Profiles → **Keys** → + → ad "CashFollow SIWA", **Sign in with Apple**
     işaretli → Configure → Primary App ID `app.cashfollow.ios` → Save → Continue → Register → **.p8'i indir** (bir kez
     indirilebilir) ve **Key ID**'yi not et.
   - Cloudflare → Workers & Pages → `para` → Settings → Variables and Secrets: `APPLE_SIWA_KEY_P8` (Secret; .p8'in bütün
     metni, BEGIN/END satırlarıyla), `APPLE_SIWA_KEY_ID` (Key ID), `APPLE_TEAM_ID` (Team ID: developer.apple.com →
     Membership). Biri eksikse uç 503 verir (`apple_revoke_failed`, `status: 503`).
   - **Denetim:** `https://cashfollow.app/api/apple-iptal` adresini tarayıcıda açın (GET, giriş gerekmez, gizli bilgi
     dönmez). `{"ready":true,"apple":"ok"}`: anahtar, Key ID ve Team ID doğru (Apple'a geçersiz bir code gider; yalnızca
     code'u reddeder). `"ready":false` ve `missing`: eksik değişkenler. `"apple":"invalid_client"`: anahtar / Key ID /
     Team ID yanlış ya da anahtar `app.cashfollow.ios`'a bağlı değil. `"bad_key_format"`: .p8 metni bozuk. Sonuç 10
     dakika saklanır.

#### TestFlight (Mac gerekmez)

`.github/workflows/testflight.yml` uygulamayı GitHub'ın Xcode 27 makinesinde (`xcode-27`: macOS 27, Apple Silicon; `macos-26`
makinesinde Xcode 27 yok), kurulu en yeni (beta olmayan) Xcode ile arşivler ve
App Store Connect'e yükler. İmza için her çalışmada API ile bir dağıtım sertifikası ve App Store profili oluşturulur, arşiv
imzasız alınıp `codesign` ile elle imzalanır (`ios/scripts/asc_imza.py`). Paket iki parçalı: uygulama ve widget eklentisi
(`app.cashfollow.ios.widget`; App ID'si yoksa betik oluşturur, olmazsa developer.apple.com → Identifiers'ta elle kaydedilir,
yetenek gerekmez); ikisine de profil üretilir, önce eklenti imzalanır. Dağıtım sertifikasının adı hesap sahibinin adıdır;
Xcode'un imzasında addaki "ç" imzayı geçersiz kılıyordu (ITMS-90035), elle imzada imza gereksinimi takım kimliğinden kurulur.
- **Sertifika yüklemeden sonra silinmez:** build incelemeye gönderilince imzası yeniden denetlenir; imzalayan sertifika
  iptal edilmişse TestFlight'ta geçerli görünen build inceleme ITMS-90035 (Invalid Signature) ile reddedilir (8.15.0, build
  29: sertifika yüklemenin hemen ardından siliniyordu). Önceki çalışmaların sertifikaları ("CashFollow CI" profillerinden
  bulunur) sonraki çalışmanın başında hepsi iptal edilir; incelemede / yayın bekleyen sürüm varken hiçbiri. İncelemeye
  gönderilecek build en son yüklenen olmalı (çalışma yüklemeden önce durursa yeniden çalıştırılır). Takımın dağıtım
  sertifikası sınırı 2: biri CashFollow'un, biri Nabız'ın (gelir paneli, ayrı gizli repo) iş akışının. Özel anahtar hiçbir yere yazılmaz.
- **Sertifika sınırı** dolarsa iş akışı durur: developer.apple.com → Certificates'ta incelemede ya da yayın bekleyen
  build'i imzalamamış eski bir Apple Distribution sertifikası iptal edilir. Yayındaki sürümü etkilemez.

Bir kez yapılacaklar (Apple Developer Program üyeliği gerekir):

1. **Team ID:** [developer.apple.com/account](https://developer.apple.com/account) → Membership details → Team ID (10 karakter).
2. **Uygulama kaydı:** [App Store Connect](https://appstoreconnect.apple.com) → Uygulamalar → **+** → Yeni Uygulama: platform iOS,
   ad CashFollow (alınmışsa ör. "CashFollow – Taksit Takibi"), birincil dil Türkçe, bundle ID **`app.cashfollow.ios`**
   (listede yoksa önce [Identifiers](https://developer.apple.com/account/resources/identifiers/list)'ta **+** → App IDs →
   Explicit `app.cashfollow.ios` ile kaydedilir), SKU `cashfollow-ios`.
3. **API anahtarı:** App Store Connect → Kullanıcılar ve Erişim → Entegrasyonlar → App Store Connect API → Takım Anahtarları →
   **+**, erişim **Admin** (geçici sertifika ve profil oluşturmak için gerekli). Issuer ID ve Key ID'yi not et, `.p8` dosyasını indir
   (yalnızca bir kez indirilebilir).
4. **GitHub → Settings → Secrets and variables → Actions → New repository secret:** `APPLE_TEAM_ID`, `ASC_ISSUER_ID`,
   `ASC_KEY_ID`, `ASC_KEY_P8` (`.p8` dosyasının bütün içeriği, `-----BEGIN PRIVATE KEY-----` satırları dahil).

`main`'e iPhone uygulamasını değiştiren her birleşmede kendiliğinden çalışır: `ios/` (testler ve notlar hariç) ya da
pakete kopyalanan web modülleri, `mcp/tools.js`, `dil/*.json` (`ios/scripts/js-kopyala.sh`; yeni modül eklenirse
`testflight.yml`'deki `paths` listesine de). Birleşmeler üst üste gelirse yalnızca en sonuncusu yüklenir. Elle
yüklemek için: Actions → **TestFlight** → Run workflow ya da herhangi bir dalda
`git tag testflight-6.1.0-1 && git push origin testflight-6.1.0-1`. Build birkaç dakika işlenir, sonra App Store Connect →
uygulama → TestFlight'ta görünür. **Dahili test** grubuna kendini ekle (Apple incelemesi gerekmez), iPhone'a **TestFlight**
uygulamasını kur, davetle yükle. Build 90 gün geçerlidir. Şifreleme sorusu sorulmaz (`ITSAppUsesNonExemptEncryption = NO`:
yalnızca HTTPS). Build numarası iş akışının çalışma sayısıdır; aynı sürümle yeniden yüklemek için yeniden çalıştırmak yeter.

#### App Store sayfası

Sayfa depodan yönetilir, App Store Connect'e API ile yazılır (`.github/workflows/magaza.yml`,
`ios/scripts/asc_magaza.py`; TestFlight'la aynı `ASC_*` anahtarı, App Manager ya da Admin olmalı). Elle değiştirilen alan
bir sonraki gönderimde depodakiyle ezilir; değişiklik `magaza/`'da yapılır.

- **İşlemler:** `oku` (App Store Connect'teki durum), `kuru` (neyin değişeceği), `gonder` (yazar). Actions → **App Store
  sayfası** → Run workflow (dosya `main`'de olmalı) ya da her dalda etiketle: `git tag magaza-gonder-2 && git push origin
  magaza-gonder-2` (`magaza-oku-*`, `magaza-kuru-*`). `claude/magaza*` dalına `magaza/` değişikliği itilince kendiliğinden
  `kuru` çalışır. **`incele`**: `gonder`'i yapar, ardından `version.js` sürümünü App Review'a gönderir (o sürümün
  TestFlight build'i işlenmiş, VALID olmalı; inceleme iletişim / demo hesap bilgisi yeni sürümde yoksa önceki sürümden
  kopyalanır). Kullanıcının onayıyla çalıştırılır; `gonder` incelemeye göndermez.
- **Metinler:** `magaza/<dil>.md` (ad, alt başlık, anahtar kelimeler, tanıtım metni, açıklama, yenilikler; başlıklar
  sabit, karakter sınırları denetlenir: `python3 ios/scripts/asc_magaza.py denetle`): `tr.md` Türkçe (uygulamanın ana
  dili), `en.md` İngilizce (ABD), `en-gb.md` İngilizce (Birleşik Krallık), `ja.md` Japonca, `de.md`, `fr.md`, `es.md`
  (İspanya), `it.md`, `nl.md`, `ar.md` (Körfez). Yalnızca uygulamanın ülke olarak desteklediği pazarların dilleri var
  (`para.js` → `COUNTRIES`): Kore ve Brezilya ülke listesine girince `ko` ve `pt-BR` eklenir. Yeni dil: `magaza/<kod>.md`
  ve `ayarlar.json → diller`'e App Store Connect'in dil kodu; aynı yerde o dilin ekran görüntüleri ve abonelik adları.
- **Aramada bulunma (ASO) kuralları** — metinler bunlara göre yazıldı, değiştirirken korunur:
  - Ad en ağır alandır: marka ve o pazarın en güçlü terimi ("Taksit Takibi", "BNPL Bill Tracker", "Raten & Zahlungen").
    Alt başlık sıradaki terimleri taşır ve okunur bir cümle parçasıdır.
  - Anahtar kelimeler tek tek sözcüktür, virgülden sonra boşluk yoktur; adda ya da alt başlıkta geçen sözcük
    yinelenmez (App Store alanları birleştirir), başka markaların adı yazılmaz (yönerge 2.3.7), 100 karakter doldurulur.
  - Açıklama aramada sayılmaz, ikna içindir: ilk iki satır "devamı"ndan önce görünür ve uygulamanın ne yaptığını söyler.
    Ücretsiz olmayan özellik ücretsizmiş gibi yazılmaz (son paragraf Premium'da olanı söyler).
  - Ad ve alt başlık yalnızca yeni sürümle değişir; anahtar kelimeler, açıklama ve yenilikler de sürüme bağlıdır.
    Tanıtım metni her zaman değiştirilebilir (duyuru için).
  - Arama hacmi ölçülmedi: terimler o dilde bu tür uygulamaların aranma biçimine göre seçildi. Yayından sonra App Store
    Connect → Analytics → Sources'ta arama gösterimi ve dönüşüm izlenir; tutmayan terim değiştirilir.
- **Mağaza kimliği:** `6829311425` (`https://apps.apple.com/app/id6829311425`). Web'de `config.js` → `APP_STORE_URL`
  (Premium kilitlerindeki "App Store'da aç") ve `index.html`'deki `apple-itunes-app` (iPhone'da Safari'nin uygulama bandı).
- **`magaza/ayarlar.json`:** adresler, kategori (`FINANCE`, ikincil `PRODUCTIVITY`), telif, fiyat (ücretsiz; yalnızca hiç ayarlanmamışsa yazılır),
  yaş sınırı bildirimi (`yas`: hepsi yok), satılan ülkeler (`ulkeler.haric`: Çin, ICP lisansı gerektiği için), her dilin
  ekran görüntüleri (`ekran-goruntuleri` dalındaki dosya adları, sırayla; aynıysa yeniden yüklenmez), abonelik grubu ve
  ürünlerinin dil metinleri (`abonelik`; ad ≤30, açıklama ≤55) ve abonelik ülkeleri. Abonelik fiyatı ve ücretsiz deneme
  App Store Connect'te kalır.
- **Sürüm:** düzenlenebilir mağaza sürümünün numarası `version.js`'teki sürüme çekilir (yoksa açılır), o sürümün en yeni
  geçerli build'i seçilir. O sürümün build'i yoksa numara değişmez (uyarı yazılır): önce TestFlight, sonra yeniden
  `gonder`. Sürüm incelemedeyken `gonder` çalıştırılmaz (yeni sürüm açmaya çalışır). Uygulama yayındayken ad, alt
  başlık, kategori ve yeni diller yayındaki uygulama bilgisine yazılamaz: `gonder` önce yeni sürümü açar, sonra uygulama
  bilgisini yazar (App Store Connect yeni sürümle düzenlenebilir bir kopya oluşturur). Bu sıra 1.1.0'la ilk kez
  denenecek: ilk `gonder`'in çıktısında "Uygulama bilgisi" bölümüne bakılır.
- **Elle kalanlar** (API'de yok ya da kişisel bilgi; depo herkese açık, günlükte yalnızca "dolu / boş" yazılır): App
  Privacy, inceleme iletişim bilgileri (ad, telefon, e-posta) ve notları, anlaşmalar / vergi / banka. İçerik hakları
  beyanı `ayarlar.json → icerikHaklari`'nda (kur, altın, fon ve hisse fiyatları dışarıdan: `USES_THIRD_PARTY_CONTENT`).
- **Adresler:** destek `https://cashfollow.app/support`, gizlilik `https://cashfollow.app/privacy` (ikisi de İngilizce;
  `support.html`, `privacy.html`). Destek e-postası `support@cashfollow.app` (Cloudflare yönlendirmesi).
- **Ekran görüntüleri:** Actions → **Ekran görüntüleri** → Run workflow; `ekran-goruntuleri` dalına iPhone Pro Max'te
  6,9 inç (1320 × 2868) çıkar, App Store'un istediği boyut (küçükleri kendisi üretir; API'de `APP_IPHONE_67`). Mağazaya
  gidenler **vitrin** görüntüleridir (`-vitrin`, `Ornek.swift` → `Vitrin`): marka yeşili zeminde üstte tek cümlelik
  başlık, altında ekran bir telefonun içinde (alttan taşar). Her görselde okunacak tek şey vardır: ekran bulanık ve soluk
  kalır, adımın kartı (`VitrinOdagi`: "Bu ay ödenecek", "Alabilir miyim?", 12 ayın grafiği, ilk üç harcama, Kartlar,
  Apple Pay bildirimi) görüntüden kesilip büyütülerek öne konur. Kartın yerini ilk geçişte uygulama ölçer
  (`.vitrinOdagi("…")`, `Documents/vitrin/<adım>.json`), her dilde doğru kesilir. İki geçişte çekilir: önce ekranın
  kendisi, sonra o görüntü başlıklı çerçeveye yerleştirilir (ekran
  canlı küçültülmez; küçültülen gezinme çubuğu kenar boşluklarını kaybediyor). Her mağaza dilinin kendi takımı vardır, uygulamanın o dildeki hâli ve o ülkenin para birimiyle:
  `vitrin-*` Türkçe, `en-vitrin-*` ABD, `gb-`, `de-`, `fr-`, `es-`, `it-`, `nl-`, `ar-`, `ja-vitrin-*`. Başlıklar
  `Ornek.vitrinBasligi`'nda, çevirileri `dil/<kod>.json`'da (başlıktaki `|` satırın bölüneceği yerdir, her dil kendi
  yerini verir; bir satır 22 harfi geçmezse yazı küçülmez); arama sonucunda yalnızca ilk üç görüntü göründüğü için sıra
  (`ayarlar.json`) Özet, "Alabilir miyim?" formu, Apple Pay ile kendiliğinden ekleme, sonra Akış, Harcamalar, Kartlar
  (altı görsel; az ve sade görsel daha iyi dönüştürür). Başlık bir faydayı söyler
  ("Bu ay ne ödeyeceğini bil"), ekranın adını değil. Başlıksız `sekme*` / `en-*` görüntüleri belgeler ve inceleme içindir.
  Mağaza metni ya da ekranlar değişince: önce bu iş akışı (dal varsayılan), sonra `magaza` → `kuru`.
- **App Privacy** (`ios/CashFollow/PrivacyInfo.xcprivacy` ile aynı olmalı; hepsi kullanıcıya bağlı, takip yok):
  - Contact Info → E-posta adresi: App Functionality.
  - Financial Info → Other Financial Info: App Functionality.
  - Purchases → Purchase History (Premium aboneliği): App Functionality, Analytics.
  - Usage Data → Product Interaction (PostHog olayları): Analytics.
  - Identifiers → User ID (hesabın kimliği): App Functionality, Analytics.
  - Diagnostics → Crash Data (MetricKit çökme ve takılma raporları, `Cokme.swift`; "Kullanım verisi gönder" kapalıysa
    gitmez): App Functionality.
  Konum toplanmaz: PostHog'a IP'den konum çıkarmaması söylenir (`$geoip_disable`).

#### Analitik

İki kaynak birlikte: **App Store Connect** (kurulum yok) mağaza sayfası, indirme, dönüşüm, kaynak (Analytics) ve deneme,
yenileme, iptal, gelir (Sales and Trends → Subscriptions); **PostHog** uygulama içi olaylar, dönüşüm hunisi, A/B.

- PostHog (ABD bölgesi) projesinin herkese açık anahtarı (`phc_…`) üç yere yazılır: `config.js` `POSTHOG_KEY` (web),
  `ios/CashFollow/Cekirdek/Yapilandirma.swift` `posthogKey` (iPhone), `mcp/server.js` `DEFAULTS.POSTHOG_KEY` (sunucu: abonelik
  olayları). Boşken hiçbir şey gönderilmez; kullanıcı Ayarlar → "Kullanım verisi gönder" ile kapatabilir.
- PostHog proje ayarlarında **Discard client IP data** açılır (IP saklanmaz).
- Ödeme ekranı hunisi (iPhone): `paywall_shown` / `paywall_closed` (`reason`: hangi kilit; `plan`), `purchase_started`,
  `purchase_completed` (`trial`, `price`, `currency`), `purchase_cancelled`, `purchase_pending`, `purchase_failed`, `restore`
  (`found`). 1.5.0'dan beri satın alma olaylarında da `reason` (ödeme ekranının açıldığı kilit): kilit başına dönüşüm
  `paywall_shown` → `purchase_completed` aynı `reason`la okunur. Ödeme ekranının başlığı da kilide göre değişir
  (`PremiumEkrani.baslik`).
- Apple ile giriş (`Ekranlar/AppleIleGiris.swift`): `apple_sign_in` (`source`: welcome, settings, onboarding, assistant;
  `new`), `apple_sign_in_failed` (`stage`: apple, server, network; `status`); yeni hesapta `account_created` `method: apple`.
  Apple hesabını silerken: `apple_token_revoked` ya da `apple_revoke_failed` (`status`: 0 ağ, 503 anahtar yok, 502 Apple).
- Abonelik olayları sunucudan (`mcp/abonelik.js`, App Store bildirimleri): `subscription_subscribed`, `subscription_did_renew`,
  `subscription_did_change_renewal_status` (iptal), `subscription_expired`, `subscription_refund`… Production'daki tahsilatta
  `revenue` ve `currency` (PostHog → Revenue analytics'te bu özellik seçilir); sandbox gelir sayılmaz.
- Karşılama hunisi (iPhone ilk açılış akışı, `Uygulama/Karsilama.swift`, `Ekranlar/KarsilamaEkrani.swift`): yalnızca yeni
  kurulum. `onboarding_started` (deneme girişi, bir kez; `variant`), `onboarding_step_viewed` / `onboarding_step_completed`
  (`step`: intro, card, cutoff, purchase, build, aha, auto_add, assistant; `seconds`, `method`) / `onboarding_step_skipped` (`reason`, `seconds`),
  `onboarding_aha_viewed` (`reminder_offered`: hatırlatma teklifi göründü mü), `onboarding_add_another`,
  `onboarding_closed` (`step`, `seconds`: o adımda geçen süre), `onboarding_backgrounded`, `onboarding_completed`
  (`assistant` adımı: Premium'u olmayana "Planın hazır"dan sonra yapay zekâ asistanı ekranı; "Premium'u gör" →
  `onboarding_step_completed` `method: paywall` ve `paywall_shown` `reason: onboarding_ai`, "Şimdi değil" ya da ✕ →
  `onboarding_step_skipped` `reason: not_now`; ekran kapanınca akış biter; `auto_add` adımı (1.5.0): "Planın hazır"dan
  sonra, Apple Pay / SMS kurulmamışsa kendiliğinden ekleme ekranı; "Devam" → `onboarding_step_completed` `method`: wallet,
  sms (kurulum ekranı açıldı) ya da continue, "Sonra kurarım" → `onboarding_step_skipped` `reason: later`, ✕ → `reason:
  closed` ve akış biter; `onboarding_completed` → `auto_add_opened`: wallet, sms, none; `build` adımı (1.5.0, "Ayını
  kendin kur"): harcamadan sonra, maaş ve ülkenin düzenli giderleri (`para.js` `planItems`) parça parça; "Ayımı kaydet" →
  `onboarding_plan_built` (`blocks`, `income`, `items`: kalemlerin kimlikleri, ör. `maas,miete,rundfunkbeitrag`,
  `with_card`, `seconds`) ve `onboarding_step_completed` `method: built`; `onboarding_aha_viewed` ve `onboarding_completed`
  → `plan_blocks`)
  (`path`: offline, account, closed), `activation_reached` (ödeme planı ilk kez göründü; `via_flow`). Akıştan gelen
  `card_added`, `purchase_added`, `reminders_enabled`, `started_without_account` olaylarında `source: onboarding`.
- Banka e-postaları (iPhone): `inbox_added` (`count`), `inbox_test_received` (deneme e-postası geldi),
  `inbox_card_assigned` (`set_last4`: son 4 hane karta yazıldı mı), `inbox_notifications` (`enabled`).
- Banka mesajları (iPhone, SMS): `sms_received` (`result`: added, pending, queued, skipped; 1.5.0'dan önce Türkiye
  dışında off; `ai`: telefondaki model de okudu mu), `sms_setup_opened` (kurulumdan Kısayollar açıldı), `sms_shortcut_added` (hazır kısayolun bağlantısı açıldı),
  `sms_tried` (bir mesaj denendi; `ai`).
  Mesajın metni, tutarı ya da işyeri gönderilmez. Mesajdan onayla eklenen harcamada `purchase_added` → `source: sms`.
- Apple Pay (iPhone, Cüzdan otomasyonu): `wallet_received` (`result`: added, pending, queued, skipped),
  `wallet_setup_opened`, `wallet_shortcut_added`, `wallet_card_assigned` (`cash`: nakit / banka kartı mı). Tutar, işyeri
  ve kartın adı gönderilmez. Onayla eklenen harcamada `purchase_added` → `source: wallet`.
- Kendiliğinden eklemenin tanıtımı (iPhone, `Ekranlar/OtomatikEkle.swift`): `auto_add_setup_opened` (`path`: wallet, sms;
  `surface`: onboarding — akışın `auto_add` adımı, purchases_tip — Harcamalar'daki bir kezlik teklif), `auto_add_tip_dismissed`.
  Etkisi: `wallet_received` / `sms_received` ilk 7 günde, `auto_add_setup_opened` olanlarla olmayanlarda; ilk hafta geri dönüş.
- Kayıt, bildirim ve geri dönüş (iPhone; ürün çalışmasının ölçüleri): `purchase_added` olayında `source` kaydın nereden
  geldiğini söyler (`manual`, `suggestion`: işyeri önerisi, `repeat`: "Yine", `email` / `sms` / `wallet`: onay bekleyen banka e-postası,
  mesajı ya da Apple Pay işlemi, `shortcut`: "Harcama ekle" kısayolu, `preset`: ülkenin hazır gideri;
  web'de `web`) — otomatik ve yarı otomatik kaydın payı bununla, kayıt süresi `add_opened` ile `purchase_added` arasından
  ölçülür. `merchant_suggestion_used` (öneriye dokunuldu), `preset_used` (gelir ya da harcama formunda ülkenin hazır kalemine
  dokunuldu; `id`, ör. vakantiegeld; kayıtta `entry_added` → `preset`, harcamada `source: preset`), `notification_opened` (`kind`: payment, cutoff,
  installment_finished, month_summary, inbox), `installment_finished_shown` (kutlama kartı ilk kez göründü; `count`),
  `month_summary_opened` (`source`: overview, notification), `month_summary_shared`. Kısayollar (App Intents,
  `Uygulama/Kisayollar.swift`): `shortcut_run` (`intent`: add_purchase, due_this_month); widget'a dokununca `widget_opened` (`target`: ozet,
  harcama); tepedeki iyi haber satırı
  açılınca `insight_headline_opened` (`id`). Tek satırla kayıt: `quick_line_used` (`installments`, `card`), kayıtta
  `source: quick`. Ekstreyi asistana yönlendirme: `statement_tip_opened`, `statement_prompt_copied`, `assistant_opened`
  (`source`: statement, settings). `notification_setting_changed` (Ayarlar → Bildirimler; `kind`: payment, cutoff,
  installment_finished, month_summary, bank_added, bank_pending; `enabled`; `granted`: bildirim izni var mı). Ödeme günü
  anahtarı ayrıca eski adlarla `reminders_enabled` (`source: settings`) / `reminders_disabled` yazar.
- Karşılama: A/B denemesi yok (Kasım 2026 kararı; kol başına ~2.900 kurulum gerekiyordu). Her yeni kurulum yeni akışı
  görür, `onboarding_flow` bayrağı okunmaz; olaylarda `variant: default`. Etki önce / sonra kohortlarıyla ölçülür:
  birincil ölçü ilk hafta geri dönüş (1–7. günde `app_opened`), etkinleşme ikincil (akış kartı ve harcamayı kendisi
  yazdığı için tek başına karar vermez). Simülatörde yeni kurulumda `-karsilama` akışı açar.
- Simülatör ve otomatik çalıştırmalar olay göndermez (`Analitik.otomasyon`): CI'daki `-oz-denetim` / `-zeka-dene` her koşuda
  yeni kurulum gibi `onboarding_started` yazıyordu (1.3.5'e kadar; `$app_version` 1.3.0–1.3.4, `$os_version` 26.5 / 27.2,
  kişi başına üç olay: `app_opened`, `onboarding_started`, `onboarding_step_viewed` intro). Eski veride bu kişiler elle
  ayıklanır. Simülatörde göndermeyi denemek için `-analitik`. Not: `country` ortak özelliği ülke seçilmeden önce `TR`
  yazar (varsayılan); ilk ekranın olaylarında ülkeye göre bölme yapılmaz, `started_without_account` → `country` kullanılır.

#### Abonelik (CashFollow Premium)

Haftalık, aylık, yıllık otomatik yenilenen abonelik (StoreKit 2, `Uygulama/Abonelik.swift`, ödeme ekranı
`Ekranlar/PremiumEkrani.swift`: önde çekirdek vaat ve kullanıcının kendi 12 ayı, yapay zekâ asistanı özellik listesinde).
Fiyat App Store Connect'te; kodda fiyat yok. Ücretsiz deneme süresi `magaza/ayarlar.json` → `abonelik.deneme`'de
(yıllıkta `ONE_WEEK`; 26 Kasım 2026'ya kadar `TWO_WEEKS` idi), `magaza.yml` → `abonelik` işlemiyle yazılır. Asistanı
bağlama iPhone'da Ayarlar → CashFollow Premium → Yapay zekâ asistanı (`Ekranlar/AsistanEkrani.swift`; web'deki Yapay zekâ
penceresiyle aynı Claude / ChatGPT / Gemini bağlantıları).

- **Ücretsiz sürüm:** 2 kart, 2 kişi (kullanıcı ve eşi gibi biri), Özet, harcamalar ve taksitler, borçlar
  (`Abonelik.ucretsizKart`, `ucretsizKisi`; web `FREE_CARDS`, `FREE_PEOPLE`); iyi haber içgörüleri (serbest nakit, son
  taksit, bugünün kartı: `icgoru.js` `FREE`; biri Özet'in tepesinde tek satır, `headline`); asistanda yalnızca özet
  okuması (`get_overview`; `mcp/server.js` `FREE_TOOLS`); Akış'ta ilk 3 ayın (bu ay ve sonraki iki ay; 1.5.0'a kadar 2)
  ödeme planı (ücretsiz tat:
  `Abonelik.tatAy`, web `TASTE_MONTHS`; PostHog'da `free_taste` bayrağının `off` kolu kapatır, bayrak yoksa açıktır);
  2 farklı etiket ve etiketin toplamı (`Abonelik.ucretsizEtiket`, web `FREE_TAGS`; kilitler: yeni etiket `tags`, raporun
  ayrıntısı `tag_report`).
  Web kilitlerinde App Store bağlantısı ve geniş ekranda QR (`config.js` `APP_STORE_URL`, `appstore-qr.svg`; `app_store_opened`). **Premium:** sınırsız kart ve kişi, Akış sekmesi, "Alabilir
  miyim?", öbür içgörüler (uyarılar, öneriler), Varlığın seyri, kart borcu geri ödeme planı, asistanın öbür araçları
  (yazma dahil), sınırsız etiket ve etiket raporunun ayrıntısı (ödenen / kalan, dağılımlar). Sınırı aşan eski kart ve kişiler kalır;
  yalnızca yenisi eklenemez. **Web** aynı sınırları uygular (`app.js` → CashFollow Premium; web'de "Alabilir miyim?" ve
  borç planı yok): satın alma yok, Premium iPhone'da alınır ve hesaba bağlanınca web'de de açılır. Web hesabın satırını
  oturum açılınca ve sekme öne gelince (en sık dakikada bir) okur, son değeri saklar; girişsiz web ücretsizdir.
- **Premium kimde:** cihazdaki geçerli App Store aboneliği (girişsiz de) ya da hesabın `subscriptions` satırı (kural
  `tablo.js premium`: etkin ya da ödeme ek süresinde ve bitiş tarihi geçmemiş; bitişi boş satır süresiz). 8.2.0'dan önce
  açılmış hesaplar ömür boyu Premium'dur (`source = grandfathered`).
- **Sunucu** (`mcp/abonelik.js`): uygulama satın alma / geri yüklemeden sonra işlem kimliğini `POST /api/abonelik`'e
  gönderir; App Store `POST /api/appstore`'a bildirim (Server Notifications V2) yollar. İkisinde de durum App Store Server
  API'ye sorulur (önce production, yoksa sandbox) ve satırı service role yazar. Girişliyken alınan abonelik hesaba
  `appAccountToken` (kullanıcı kimliği) ile bağlıdır; aynı abonelik başka hesaba bağlanamaz (409).
- **Asistan** araç çağrısında Premium'a bakar (`mcp/server.js`, bir dakika önbellek); iPhone'un cihazdaki araç çağrıları
  bunun dışındadır.

Bir kez yapılacaklar:

1. App Store Connect → İş → **Anlaşmalar**: Paid Applications (banka ve vergi bilgisi). Bu olmadan sandbox'ta bile ürün gelmez.
2. Uygulama → Abonelikler → grup **CashFollow Premium** (EN ve TR görünen ad). Ürünler, seviye sırasıyla:
   | Ürün kimliği | Süre | ABD fiyatı | Tanıtım teklifi |
   | --- | --- | --- | --- |
   | `app.cashfollow.ios.premium.yearly` | 1 yıl | $39.99 | 1 hafta ücretsiz |
   | `app.cashfollow.ios.premium.monthly` | 1 ay | $6.99 | — |
   | `app.cashfollow.ios.premium.weekly` | 1 hafta | $2.99 | — |

   Her ürüne EN ve TR ad / açıklama ve inceleme görüntüsü (`ekran-goruntuleri` dalında `en-ucretsiz-galeri7-light.png`).
   Öteki ülkelerin fiyatlarını App Store ABD fiyatından kendisi hesaplar.
3. Uygulama → App Information → **App Store Server Notifications**: production ve sandbox adresi
   `https://cashfollow.app/api/appstore`, sürüm 2.
4. Kullanıcılar ve Erişim → Entegrasyonlar → **In-App Purchase** → anahtar oluştur, `.p8`'i indir. Cloudflare → Workers →
   `para` → Settings → Variables and Secrets'a **Secret** olarak: `APPSTORE_KEY_ID`, `APPSTORE_ISSUER_ID` (Issuer ID,
   App Store Connect API sayfasında), `APPSTORE_KEY_P8` (`.p8`'in bütün içeriği), `SUPABASE_SERVICE_KEY` (Supabase →
   Settings → API Keys → secret / service_role; eposta Worker'ındakiyle aynı). Biri eksikse uçlar 503 verir; uygulama
   cihazdaki aboneliğe güvenir, asistan açılmaz.
   İsteğe bağlı `GELIR_PANELI_URL` (ör. `https://gelir-takip.<hesap>.workers.dev/assn`): gelir panelinin Worker'ı.
   App Store Connect tek bildirim adresi kabul ettiği için `/api/appstore` her bildirimi bayt bayt aynı haliyle oraya da
   iletir (beklemeden; panel kapalıysa Apple'ın yanıtı etkilenmez, panel imzayı kendisi doğrular). Boşsa iletim yok.
5. İlk abonelikler uygulama sürümüyle birlikte incelemeye gönderilir (sürüm sayfasında "In-App Purchases and
   Subscriptions" bölümüne eklenir).

Deneme: TestFlight'taki alımlar sandbox'tır, ücret alınmaz; yıllık 1 hafta yerine birkaç dakikada yenilenir. Satın
alınca Supabase'te `subscriptions` satırı (`environment = Sandbox`) ve asistanın açıldığı görülür. Örnek modunda
(`-ornek`) Premium açıktır, `-ucretsiz` ile kilitler, `-galeri 7` ile ödeme ekranı, `-galeri 8` ile asistan ekranı görünür.

---

Sync çalışma mantığı (`sync.js`, `tablo.js`): Veri cihazda localStorage'da durur, uygulama çevrimdışı da çalışır.
Giriş yapmamış kullanıcıya ilk açılışta karşılama penceresi çıkar (iPhone'un ilk ekranı gibi: "Kartına bu ay ne
ödeyeceğini bil", ülke, birincil düğme **Hesap açmadan başla**, altında "Hesabım var, giriş yap" ile giriş / kayıt formu).
"Hesap açmadan başla" seçilirse pencere bir daha çıkmaz (`para.offline`), Özet'te üç adımlı **Başlarken** paneli karşılar
(kart, harcama, maaş; bitince ya da "Gizle" ile kaybolur, `para.baslarken.gizli`) ve üstünde verilerin yalnızca bu cihazda
durduğunu söyleyen bir not görünür.
Girişsiz kullanımın verisi `cashflow.v1`'de, hesabınki `cashflow.v1.<kullanıcı id>`'de durur. Girişsizken veri girilmiş
cihazda giriş yapılınca kullanıcı seçer: **Hesabıma taşı** (önce hesaptaki veri çekilir, cihazdakiler eklenir; aynı id'li
kayıt bir kez, aynı adlı kişi ve aynı son 4 haneli / aynı adlı kart birleşir, kartta erken takip tarihi kalır —
`Tablo.combine`) ya da **Sil, hesabımdakilerle devam et**. Seçilene kadar cihazdaki veri silinmez, pencere her girişte
yeniden çıkar.
Her kayıttan 1.5s sonra yalnızca değişen kişi / kart / harcama / varlık hareketi / borç satırları yazılır (borç, alacak,
kredi ve ödemeleri tek tabloda, `debts`; ödeme borcundan önce yazılabilir, sıra önemsizdir); silinenler satırdan kalkmaz,
`deleted_at` ile işaretlenir. Uygulama açılınca, öne gelince ve başka cihaz (ya da asistan) yazınca (Realtime)
son okumadan beri değişen satırlar çekilir. Aynı anda farklı kayıtlar değişirse hepsi korunur; aynı kayıt iki
cihazda değişirse sonra yazan kazanır. Hiç eşitlenmemiş cihazda buluttaki veri esastır. Cihazdaki hesap verisi boşsa
(yalnızca varsayılan kişi; kart, harcama, hareket, borç yok) ama eşitleme tabanı (`cashflow.v1.<kullanıcı id>.sync`)
kayıt biliyorsa taban geçersiz sayılır (`Tablo.stale`): silme yazılmaz, cihaz hiç eşitlenmemiş gibi bütün satırları
yeniden çeker. Yoksa yerel verisi kaybolmuş cihaz girişte hesaptaki her kaydı silinmiş sanıp silerdi (29 Ekim 2026'da
oldu; satırlar `deleted_at`'leri temizlenerek geri getirilir). Bedeli: bütün kayıtlar tek tek silinip son silme henüz
yazılmadan bu duruma gelinirse o son kayıt geri gelir.

## 4. Kartlar ve nakit akışı

Uygulama beş sekmeden oluşur (1.1.0; iPhone'la aynı): **Özet** yalnızca "bu ay ve yakında" — bu ayın ödemesi (ödenen /
kalan çubuğu, sonraki ay hafifliyor mu, taksitlerin bittiği ay), sıradaki ödemeler, içgörüler, dönemlik nakit grafiği;
hiç veri yokken yalnızca Başlarken. **Akış** (üstte ücretsiz 12 aylık grafik ve ayın girdi / çıktıları; ödeme planı ay
ay, tarih + kart bazında, borç ve kredi ödemeleri her ayın altında ayrı; "Tablo" görünümü Excel'deki ay × kişi özeti),
**Harcamalar** (mobilde "Harcama"; Liste ya da Kategoriler), **Kartlar** ("Kartlar ve borçlar": toplam borç, kartlar,
kişiler, borç ve alacaklar; eski Borçlar sekmesi buraya katıldı, `#borclar` adresi bu görünümü borçlar bölümünde açar) ve
**Varlıklar**. Yeni harcama (Varlıklar'da yeni hareket, Kartlar'da borç ya da alacak) `+` düğmesiyle eklenir; içe/dışa
aktarma ve tema ayarlardadır.
Harcamalar listesi **Sırala**'dan sıradaki ödemeye (varsayılan; bitenler son ödemeye göre), en yeniye (alış günü), en
yüksek toplama (TL karşılığı; taksitlide toplam, tekrarlayanda bir seferlik) ya da ada göre dizilir; seçim cihazda
kalır (`para.purchaseSort`).

Özet'in üstündeki tutar yine kart ve nakit taksitleridir; borç ve kredi taksitleri altında ayrı satırdadır
("+ ₺5.500 borç ödemesi", dokununca Borçlar) ve sıradaki ödemelere karışır. Eski "Kalan borç"un adı **Kalan ödeme**
oldu, tutarı aynı (seçilen aydan başlayarak ödenecek kart ve nakit taksitleri); kişilerde "borç yok" yerine "kalan yok".

**Kartlar** sekmesinde her kart için ad, limit, hesap kesim günü ve son ödeme günü girilir.
Harcama eklerken tarih ve kart seçilir (ya da "Nakit / banka kartı"):

- Kesim günü dahil o güne kadarki harcama o ayın ekstresine, sonrası bir sonraki ayın ekstresine girer.
- Ekstre, son ödeme günü kesimden sonraysa aynı ay, değilse bir sonraki ay ödenir
  (ör. kesim 12 / son ödeme 22 → 12 Eki ekstresi 22 Eki'de; kesim 25 / son ödeme 5 → 25 Eki ekstresi 5 Kas'ta).
- Taksitler sonraki ekstrelere birer ay kayarak düşer. Ay kısaysa gün ayın son gününe çekilir.
- **Bonus ödemesi** (yalnızca Japonya, ボーナス払い; `taksit.js bonus`): tutar kartın bonus ayındaki son ödeme gününde
  ödenir; "2 bonus"ta yarısı bir bonusta, yarısı sonrakinde. Bonus ayları kartta (yaz 6–9, kış 11–2; varsayılan Ağustos
  ve Ocak). Harcama, ekstresi bonus ayından en az 2 ay önce kesilen ilk bonusa girer: kesim 15 / ödeme ertesi ay 10 olan
  kartta 15 Haziran'a kadar alınan 10 Ağustos'ta, 16 Haziran – 15 Kasım arası 10 Ocak'ta; ay sonu kesimli kartta 30
  Haziran'a kadar Ağustos, 1 Temmuz – 30 Kasım Ocak. Kartların bonus kullanılamayan aralıkları ayrıca tutulmaz.
- Nakit harcama kendi gününde ödenir.
- Kartın kesim ya da son ödeme günü değiştirilirken karttaki harcamalar etkileniyorsa uygulama arada kalanların ne
  olacağını sorar: **açık ekstre eski günlerle kesilsin** (yeni günler sonraki ekstreden başlar), **yeni günler hemen
  başlasın** (kesilmiş ekstreler kalır, henüz kesilmemişler yeni günlere göre bir ekstreye girer) ya da **günleri yanlış
  girmiştim** (şimdiki günlerle hesaplananlar, geçmiş dahil, yeni günlerle; daha önceki gün değişiklikleri kalır). Kesilmiş ekstrelerin günleri kartta saklanır (`history`).

Kart limiti, bugünden sonra ödenecek taksitlerin toplamıyla dolar; elle ödenen kartta (aşağıda) ödenmemiş geçmiş
ekstreler de limitte kalır, ön ödeme düşülür (`B.cardUsed`).

Harcama formu sade tutulur: görünen yalnızca tutar (Türkçe yazım: `1.250,50`), ne alındığı (önceki harcamalardan öneri),
taksit ("Diğer" ile istenen sayı; taksitliyse "Yazdığım tutar taksit başına" kutusu) ve kart; altta tek satır özet
(taksit × tutar, toplam, ilk ödeme). Tarih (varsayılan bugün; Bugün / Dün kısayolu), kategori (kendiliğinden önerilir;
emin olunamazsa "… olabilir" önerisine dokunulur) ve kişi (tek kişide gizli) tek satırdır, dokununca açılır. Başka bir
kartla ilk ödeme en az 10 gün daha geç geliyorsa tek satır ipucu çıkar, dokununca o kart seçilir. Uyarı yalnızca kart
limiti aşılıyorsa. Düzenlemede ödenen / kalan taksit ve açılır ödeme planı; **Kopyala** aynı harcamayı bugünün
tarihiyle yeni harcama olarak açar. Kategori elle seçilmediyse kaydedince verilir: kullanıcının aynı işyerine önceki
seçimi hemen, modelin önerisi kayıttan sonra (açıklama değiştiyse önceki otomatik kategori yenilenir; elle seçilen
kategoriye dokunulmaz).

### Varlıklar: TL, dolar, euro, gram altın, fon ve hisse

**Varlıklar** sekmesinde tarihli girişler (maaş, döviz ya da altın alımı) ve çıkışlar tutulur. Çıkış harcamadır: tek
form, harcama formu. Varlık formunda **Çıkış** seçilince yazılanlar harcama formuna taşınır; harcama formunda kart, taksit,
tekrar ve **Varlık** (TL, dolar, euro, gram altın) seçilir. Döviz ve altın harcaması kartsız ve peşindir, TL ödeme
akışına girmez. Kartsız (nakit) harcamalar ödendikçe o varlığın bakiyesinden düşer ve Varlıklar'daki listede çıkış olarak
görünür. Eski sürümlerden kalan çıkış hareketleri de harcama formunda açılır; kaydedilince harcamaya dönüşür.
Miktar varlığın kendi birimindedir (altında gram); bakiye girişlerden nakit harcamalar düşülerek bulunur, borç
hareketleri ve takipteki kartların ödenen ekstreleri de bakiyeye işler (aşağıda). Her hareket bakiyeye tarihinde girer:
tarihi gelmemiş tek seferlik giriş (ör. gelecek haftaki prim) bugünkü bakiyede yoktur, Nakit grafiğinde kendi gününde
görünür; formun önizlemesi "(5 Kas tarihinde)" diye yazar.

**Döviz ve altın alımı / bozdurma.** Dolar, euro ya da altın girişinde **TL'yle aldım: tutar TL bakiyemden düşülsün**
işaretlenirse kur (güncel kurla dolar) × miktar TL bakiyesinden düşer; işaretsiz giriş gelirdir (dolarla maaş, hediye).
Varlık formundaki **Bozdur** dövizi ya da altını kurla TL'ye çevirir: miktar o varlıktan düşer, TL bakiyesine eklenir.
İkisi de tek seferliktir ve aktarımdır (`entries.price`, `entries.settle`; fon ve hissedeki gibi): gelir ya da gider
değildir, Varlık toplamını değiştirmez (güncel kurla). Çıkış harcama olarak kalır (harcama formu). Her varlığın ve toplamın TL karşılığı
güncel satış kuruyla gösterilir. Üstteki **Varlık** alacakları da içerir ("₺3.000 alacak dahil"; ayrıca **Alacak**
kutusu), altındaki "= Özvarlık + Borç" satırı Borçlar'a götürür.

Giriş de harcama da tekrarlanabilir (maaş, kira, abonelik, haftalık market): formdaki **Tekrar** ile günde, haftada,
ayda bir ya da **Diğer**le her N gün / hafta / ayda bir (`tekrar.js`); süresiz ya da N kez. Aylık tekrar ilk tarihin
gününde düşer (ay kısaysa ayın son günü); bakiyeye yalnızca tarihi gelmiş tekrarlar girer. Tekrarlayan harcamanın her
tekrarı kendi tarihiyle ayrı bir alışveriştir (kartlıysa kendi ekstresine, taksitliyse kendi taksitleriyle); kart
limitine yalnızca tarihi gelmiş tekrarlar girer. Süresiz tekrarı durdurmak için kaç kez, işlenen tekrar sayısına çekilir
(hiç işlenmediyse kayıt silinir).

### Fon ve hisse

Varlıklar'daki **Fon ve hisse** bölümü elde tutulan TEFAS fonlarını (yatırım, emeklilik ve borsa yatırım fonları) ve
Borsa İstanbul hisselerini gösterir: adet, güncel birim fiyat, TL karşılığı, kâr / zarar ve hissede bugünkü değişim.
Üstteki Varlık toplamına girerler. **Ekle** ya da bir satır hareket formunu açar; varlık olarak **Fon** ya da **Hisse**
seçilince form alış / satış formudur (`varlik.js`):

- **Kod**: fonda kod ya da adın kelimeleri yazılır ("ak portföy tekno"), TEFAS listesinden öneri çıkar
  (`GET /api/fonlar`); hissede işlem kodu (THYAO). Bulunan fonun adı ve fiyatı ya da hissenin fiyatı altta görünür,
  bilinmeyen kod kaydedilmez (çevrimdışıyken doğrulanamaz, kaydedilir).
- **Adet** ve **birim fiyat**: fiyat bulununca güncel fiyatla dolar, değiştirilebilir ya da silinebilir. Kâr ortalama
  maliyetle hesaplanır (`V.positions`): alışlar adet × fiyatla maliyete eklenir, satış ortalama maliyetle düşer; fiyatı
  girilmemiş alış ya da elde olandan fazla satış varsa kâr gösterilmez.
- **Tutar TL bakiyemden düşülsün** (satışta "eklensin"): işaretliyse adet × fiyat kişinin TL bakiyesinden düşer (satışta
  eklenir; `entries.settle`). Önceden elde olan fon ve hisseler işaretsiz girilir. Son seçim cihazda kalır (`para.settle`).
- Fon ve hisse hareketi tekrarlamaz, açıklaması isteğe bağlıdır ("THYAO alışı"). TL bakiyesine işlenen alış ve satış
  (döviz ve altın alımı / bozdurmasıyla birlikte) **aktarımdır**: gelir ya da gider değildir. Özet'teki Girdi ve
  çıktılar'da "aktarım" satırıdır, toplama girmez; içgörülerde gelir sayılmaz. Nakde etkisi nakit tanımına göredir
  (aşağıda, Nakit tanımı): TL'den hisseye nakitten çıkar (serbest nakitte "yatırıma"), TL'den para piyasası fonuna (varsayılan
  olarak nakit) nakdi değiştirmez.

Fiyatlar sitenin Worker'ından gelir (`mcp/piyasa.js`), anahtar gerekmez:

- `GET /api/fiyat?kod=FON:AFT,BIST:THYAO` → `{ prices: { "FON:AFT": { price, date, name, kind }, "BIST:THYAO":
  { price, prev, at, date } }, missing, failed, updatedAt }`. `missing` bulunamayan kodlar, `failed` kaynağı alınamayan
  pazarlar (`FON`, `BIST`).
- `GET /api/fonlar` → `{ date, funds: [{ code, name, kind, price, date }] }` (formdaki arama için bütün fonlar).
- `GET /api/gecmis?kod=USD,EUR,GAU,FON:AFT,BIST:THYAO&gun=365` → `{ from, to, series: { "USD": [["2026-10-20", 49.57],
  …] }, failed }`: günlük kapanışlar (en fazla 1830 gün, 40 kod). Dolar, euro, gram altın ve hisseler İş Yatırım'ın
  grafik verisinden (`ChartData.aspx/IndexHistoricalAll`: `USDTRY`, `EURTRY`, `GLDGR`, işlem kodu; aynı anda gelen
  istekleri geri çevirdiği için sırayla sorulur), fonlar TEFAS'ın fiyat geçmişinden (`fonFiyatBilgiGetir`; 1, 3, 6, 12,
  36, 60 aylık dönemler). 6 saat saklanır, cevap 1 saat önbellekte.
- Fonlar: TEFAS'ın sitesinin kullandığı fon bilgisi uç noktası (`/api/funds/fonGnlBlgSiraliGetir`, belgelenmemiş). Fiyat
  günde bir kez açıklanır; bugünden geriye (hafta sonları atlanır) fiyatı olan ilk günün listesi alınır, 1 saat saklanır.
- Hisseler: İş Yatırım'ın piyasa verisi (`Data.aspx/OneEndeks`), yaklaşık 15 dakika gecikmeli son fiyat ve seansın baz
  fiyatı (önceki kapanış); 2 dakika saklanır.

Uygulama elde tutulan kodların fiyatlarını 2 dakikada bir yeniler, son fiyatları cihazda saklar (`para.prices`) ve
çevrimdışıyken onları kullanır. Kaynaklardan biri değişir ya da kapanırsa yalnızca o pazarın fiyatları eksik kalır
(Varlık notunda "fiyatı alınamayan var"); `mcp/piyasa.js`'teki adres ve alan adları güncellenir.

### Varlığın seyri

Varlıklar'daki **Varlığın seyri** grafiği üstteki Varlık toplamının (eldeki + alacak, `B.totals`; kişi seçiliyse
onunki) son 1, 3, 6 ay, 1 yıl ya da ilk kayıttan bu yana (en fazla 5 yıl) gün gün seyridir. Her gün o güne kadarki
kayıtlarla (o güne kadarki hareketler, harcamalar ve borç kayıtları; tarihsiz harcama ilk ödeme ayından) ve o günün kur
ve fiyatlarıyla hesaplanır (`/api/gecmis`; kapanışı olmayan gün öncekiyle). Bugünkü nokta güncel kur ve fiyatla
üstteki toplamla aynıdır. Geçmişi alınamayan varlık bugünkü fiyatla sayılır, altta yazar. Uzun dönemde birkaç günde bir
nokta çizilir (en fazla ~180). Üzerine gelince (ya da odaklanıp ok tuşlarıyla) o günün TL, döviz ve altın, fon ve
hisse, alacak dağılımı görünür. Dönem cihazda kalır (`para.assetRange`), son alınan geçmiş de (`para.history`;
çevrimdışıyken kullanılır). Özet'teki Nakit grafiğinden ayrıdır: o yalnızca nakdi (aşağıda) bugünkü kur ve fiyatla
gösterir.

### Kurlar

Kurlar sitenin Worker'ından gelir: `GET /api/kur` → `{ rates: { TRY, USD, EUR, GAU }, updatedAt, source }`
(`mcp/kur.js`). Kaynak [Truncgil](https://finans.truncgil.com) (Türkiye piyasası, gram altın dahil); erişilemezse
dolar / euro open.er-api.com'dan, gram altın gold-api.com'un ons fiyatından hesaplanır (Kapalıçarşı farkı olmaz).
Sonuç 10 dakika önbellekte tutulur; uygulama son alınan kuru cihazda saklar, çevrimdışıyken onu kullanır.
Ek ayar ya da anahtar gerekmez.

### Borçlar ve alacaklar

**Borçlar** sekmesi (`borc.js`) kart borcunu, kişilerle borç / alacağı ve banka kredilerini bir arada gösterir:
**Borçlarım** ve **Alacaklarım** diye ikiye ayrılır, kapananlar altta açılır listededir. Tutarlar güncel kurla TL'dir,
Tümü ya da tek kişi için hesaplanır:

- **Eldeki**: varlık bakiyeleri (Varlıklar'daki); borç hareketleri ve takipteki kartların ödenen ekstreleri dahil.
- **Alacak**: başlamış alacakların kalanı, diğer kişilerin takipteki kartlardaki payı (ödedikleri düşülerek) ve kartta
  artı bakiye (kart borcundan fazla ödenen).
- **Varlık** = Eldeki + Alacak.
- **Borç**: takipteki kartların ödenmemiş taksitleri (bütün kişilerinki), nakit harcamaların kalan taksitleri, kredilerin
  ve kişilere borçların kalanı, fazla ödenmiş kart payları.
- **Özvarlık** = Varlık − Borç.

Borçlar'ın ve Varlıklar'ın üstünde **Varlık = Özvarlık + Borç** yazar. Borç almak, ödemek, borç vermek, tahsil etmek ve
ekstrenin ödenmesi Özvarlık'ı değiştirmez (para bir yerden çıkıp ötekine girer); değiştiren harcamalar ve kredinin faiz ve
masrafıdır.

**Kart borcu** kaydedilmez, harcamalardan gelir: kartın ödenmemiş taksitleri (Kartlar'daki bekleyen borç). Borçlarım'da
her kart için bu ekstre (kesildiyse son ödeme günüyle, değilse dönem içi), toplam kalan ve kişi payları görünür. Kartta
diğer kişiler için yapılan harcamaların taksitleri onlardan **alacaktır**: Alacaklarım'da kişi başına ödemesi gelen,
sonraki ve toplam. **Ödendi** (kişi ödedi) payın tamamını ya da bir kısmını kapatır (ödenen ilk kişinin TL varlığına
girer, taksitleri ilk taksitten başlayarak kapatır); fazla ödenen pay borca geçer. Paylaşım düğmesi kişiye taksitlerini,
ödediğini ve kalanını metin olarak verir.

**Kart takibi kendiliğindendir.** Yeni sürüm ilk açıldığı gün bütün kartlar o günden takibe girer (`cards.track_since`),
sonra eklenen kart eklendiği günden. Takipteki kartın bu tarihten sonra gelen ekstresi, son ödeme gününün ertesi günü ilk
kişinin TL varlığından düşer (kartları ilk kişi öder; ekstreyi ayrıca çıkış olarak girmek gerekmez); kartta diğer kişilerin
bu tarihten sonraki taksitleri alacak olur, öncekiler ödenmiş sayılır. Takip başlayınca Borçlar'da bir kez bilgi şeridi
çıkar (`para.trackNotice`); ilk kişinin hiç TL girişi yoksa açılış bakiyesi önerilir (**Bakiye gir**).
Kart formunda tek seçim vardır, **Ekstre ödemesi**: **Otomatik** (varsayılan, yukarıdaki gibi), **Ben işaretlerim**
(elle ödeme, aşağıda) ve **Hesaba katılmasın**. Seçimin altında seçili seçeneğin anlamı her zaman yazar; kayıtlı kartta
seçim değişince ikinci satır kaydın etkisini söyler ("Kaydedince: …"). Kartın borcu formda etiketli satırlarla görünür
(Gecikmiş / Son gün bugün / Ekstre kesildi ya da Bu dönemki harcamalar · kesim · son ödeme / Kart borcu / kişilerin
harcamaları, kart borcuna dahil); kartın ödeme formunun durumu da aynı satırlardır. Kullanıcının ödemediği kart (ör.
eşinin kartı) **Hesaba katılmasın** ile takipten çıkar (`cards.track_off`), düşülmüş ekstreleri (kart ödemeleri dahil)
TL bakiyesine geri döner ve **her yerde dışarıdadır**: Borçlar'da başlığında toplam olmayan "Hesaba katılmayan kartlar"
grubunda soluk; Özet'in "Bu ay ödenecek" kutusu, sonraki ay, Kalan ödeme, Aylık ödemeler grafiği ve Kişiler'in ay
toplamları, Borçlar'ın "Bu ay ödenecek"i, Nakit grafiği, içgörüler (`icgoru.js` ödeme akışı, düzenli ödemeler, kart
önerisi, limit uyarısı), harcama formundaki kart önerisi ve asistanın `get_overview` / `get_cashflow` (`notCounted`) /
`list_people` / `simulate_purchase`'ı onu saymaz (`app.js` ve `mcp/tools.js` `cashflow`: ekstre olayları `ignored`,
etkilenen ay yeniden toplanır); ödeme penceresini de uzatmaz (`lastPaymentIndex`). Özet'te "Son taksit" ödenecek bir şey
kalan son aydır, hesaba katılan süresiz tekrarlayan harcama varsa "Süresiz" (asistanda `lastPaymentMonth` null,
`endless`); Akış, takvim ve ekstre ayrıntısında soluk "hesaba katılmıyor" etiketiyle görünür, Sıradaki ödemeler'de
yoktur; Kartlar sekmesindeki kutusunda "Hesaba katılmıyor" yazar. Yeniden hesaba katılan kart bugünden takibe girer.
Formda tarih yoktur: takibin geçmiş bir günden başlaması asistanla girilir (`update_card` `track_since`).

**Aynı gün kuralı**: kartta bugün tarihli kart ödemesi varsa (`B.cardPaidToday`) yeni başlangıç yarındır; uyarı çıkmaz,
önizleme gri bir satırla söyler. Yeniden hesaba katılan kartın takibi yarın başlar (bugünkü ödeme, ödediği ekstreyle
birlikte takipten önce kalır; bugünden başlasa sonraki ekstreleri kapatırdı). Otomatikten **Ben işaretlerim**'e geçişte
`manual_since` yarındır (bugünden başlasa o güne kadar ödenmiş sayılan ekstrelerde erimiş ödeme ikinci kez düşerdi;
yarından başlayınca bugün otomatikteki hâliyle aynıdır); kart o gün otomatik gibi görünür (`manualCard`: elle mod bugün
ya da önce başlamış olmalı). Asistanda da aynı (`update_card`; açıkça `track_since` = bugün verilirse hata).

**Kartın ödeme modu**: **Ben işaretlerim** seçilirse (`cards.manual_since` = bugün; takibe aynı kayıtta giren kartta
takibin başladığı gün) o günden sonraki ekstreler **Ödendi** ile kart ödemesi kaydedilene kadar borçta kalır, son ödeme
günü geçince "2 gün gecikti", son günde "Son gün bugün" görünür; öncekiler ödenmiş kalır. Kart ödemesi (`debts.card_id`)
kayıt gününde ilk kişinin TL varlığından düşer; yalnızca **Ben işaretlerim** kartına, elle modun başladığı gün ile bugün
arasındaki bir tarihe girilir. Ödeme formu günü gelmiş ekstrelerin (yoksa kesilmiş ekstrenin) tamamıyla dolu açılır,
değiştirilebilir: ödemeler en eski ödenmemiş ekstreden başlayarak kapatır, kısmi ödemede kalan borçta (günü geçmişse
gecikmiş) ve limitte kalır, fazlası sonraki ekstreleri önceden kapatır (önizleme söyler); kart borcunu da aşarsa karta
fazla ödenmiş olur (Alacaklarım'da "Fazla ödenen kartlar"; varlıktır, Alacak'a girer, sonraki ekstrelerden düşülür).
Borçlarım'da kart satırı ödenmemiş tutarı ve gecikmeyi (ya da sıradaki ekstreyi) yazar, günü gelmiş ya da kesilmiş
ekstrede satır içi **Ödendi** vardır. **Ekstre ayrıntısı** her kartta durumu yazar: Ben işaretlerim'de ödendi / kısmen /
gecikti / son gün bugün / kesildi (Ödendi ile) ya da henüz kesilmedi; Otomatik'te hangi gün ödenmiş sayıldığı ya da
sayılacağı; hesaba katılmayan kartta ve takipten önceki ekstrede TL bakiyesini etkilemediği. Takvim rozetleri "ödendi",
"son gün bugün", "gecikti" (yalnızca gecikti kırmızı). Otomatiğe dönünce ödenmemiş geçmiş ekstreler ödenmiş sayılır
(form önizlemede söyler); kaydedilmiş ödemelerin bir kısmı otomatikte ödenmiş sayılan önceki ekstrelerde eriyecekse
(elle modun başından sonraki erken ödeme) dönülmez: form son ödeme günü gelmemiş ekstreler için kaydedilen erken ödemeyi
tutarıyla söyler ("“Otomatik”e geçilemiyor: … ₺X erken ödeme kaydettin … Önce “Kart ödemelerin”den bu ödemeyi sil ya da
₺X kadar azalt"); engel yalnızca son günü bugün olan ekstrenin ödemesindense "Yarın geçebilirsin" der. Kart ödemeleri
Borçlarım'daki satırdan ya da kart formundaki "Kart ödemelerin"den açılıp düzeltilir, silinir. Ben işaretlerim kartında
Nakit grafiği ekstre yerine kaydedilen ödemeleri kendi gününde, ödenmemiş günü gelmiş ekstreleri bugünde düşer; Sıradaki
ödemeler ve Bu ay ödenecek ödenmemiş ekstreleri sayar (gecikmişler "gecikti" ile en üstte), ödenmiş kısmı düşer; geciken
ekstre `borc-vade` içgörüsünde de çıkar (tek gecikmiş kayıt kart ekstresiyse başlık "Bonus ekstresi gecikti").

**Kişiyle borç / alacak** (formda Borç aldım / Borç verdim): karşı taraf serbest metindir (kişiler listesinde olması
gerekmez), kayıt bir kişinin varlığına aittir (varsayılan ilk kişi, tek kişide sorulmaz). Geri ödeme tek sefer (vadesiz
ya da vadeli) ya da taksitlidir. Ödeme ve tahsilat varsayılan olarak elle kaydedilir (satır içi **Ödendi**, kısmi
olabilir); ödemeler taksitleri ilk taksitten başlayarak kapatır, vadesi ya da günü geçip kapanmamış tutar gecikmiştir
("3 gün gecikti"; geçmiş tarihli kayıtta da). Vadeli ya da taksitlide **Taksitler tarihinde ödenmiş sayılsın** seçilirse
taksitler, kredideki gibi, tarihinde kendiliğinden ödenir; gecikme olmaz, satırda Ödendi görünmez (yalnızca formdan ara
ödeme). **Mod kilidi**: kayıt tarihi ile bugün arasında taksiti olan borçta ve kredide bu kutu değiştirilemez,
kilitlenir ve nedenini yazar (değiştirmek geçmiş taksitleri yeniden yorumlardı: ödenmiş sayılan gecikmiş olur ya da
kaydedilen ödemeler ikinci kez düşer). Kalanın tümü ödenince borç kendiliğinden kapanır (Kapananlar). Kalanı silmek
(bağışlamak) için borç formunun durum satırında **Borcu kapat** vardır (onay sorar, bugünle kapatır); kapanmış kayıtta
orada **Yeniden aç** çıkar. Formun altında kapatma ya da ödeme düğmesi yoktur (Sil ve Kaydet; geniş ekranda Vazgeç de);
ödeme Borçlar'daki satırdan (**Ödendi**) ya da formdaki Ödemeler başlığından (**+ Ödeme**) eklenir; tamamı ödenmiş ya da
kapanmış borca ödeme eklenmez, önceki ödemeleri düzeltilir. Kapanmış borcun ödemesi silinince borç yeniden açılır; kalan
sessizce silinmez. Borç alınan para kayıt tarihinde varlığa girer, verilen çıkar; "Para varlığıma girdi / çıktı"
kapatılırsa (önceden alınmış borcu bakiyeyi bozmadan girmek için) yalnızca borç / alacak eklenir.

**Banka kredisi**: taksit sayısı, taksit tutarı (ya da toplam), ilk taksit tarihi ve çekilen tutar. Taksitler varsayılan
olarak tarihinde kendiliğinden ödenir (**Taksitler tarihinde ödenmiş sayılsın** işaretli); ek ödeme sondaki taksitlerden
düşer (ödeme günündeki taksit dahil; formda **+ Ara ödeme**), kalanın tümü ödenince kredi biter. Kutu kapatılırsa
(`debts.auto_pay` false) kredi kişiyle borç gibi elle ödenir: satır içi **Ödendi**, ödemeler ilk taksitten başlayarak
kapatır, günü geçen taksit gecikir. Çekilen tutar yalnızca ilk taksitten önceki bir günde girilir. Çekilen tutar varlığa
girer, borç faiz dahil kalan taksitlerin toplamıdır: aradaki fark (**faiz ve masraf**) kredi başlarken Özvarlık'tan bir
kez düşer, form aylık faizi yaklaşık gösterir. Ortasından girilen kredinin kayıt tarihinden önceki taksitleri (iki modda
da) önceden ödenmiş sayılır, varlığa etkisi olmaz.

**Döviz ve altın**: borç ve alacak dolar, euro ya da gram altın da olabilir. Hareketleri o varlığın bakiyesini değiştirir,
toplamlarda güncel kurla TL'dir (kuru alınamayan varlık sayılmaz, altta yazar).

**Ne zaman ödenmiş sayılır:** otomatik modda kart ekstresi ve taksit gününün ertesi günü; o gün hâlâ "bugün
ödenecek"tir (Nakit grafiğindeki kart kuralı gibi). Elle modda kaydedilen ödemenin gününde (Ödendi). Nakit grafiği
gecikmiş ya da bugün beklenen tahsilatı alınmış saymaz. Borç alma / verme, ödeme ve tahsilat kendi gününde. İleri
tarihli borç ya da alacak o güne kadar başlamamıştır: Borç'a, Alacak'a ve bakiyeye girmez.

Nakit grafiği borç hareketlerini de sayar; Girdi ve çıktılar'da bunlar gün başlığında işarettir, toplama girmez
(aşağıda). Kişi silinince borç / alacakları ve ödemeleri de silinir; kart silinince kart ödemeleri de silinir, o karttan
düşülmüş ekstreler TL bakiyesine geri döner (onay metni tutarı ve ödeme sayısını söyler).

### Kategoriler ve içgörüler

Harcamaların kategorisi vardır (`kategori.js`: Market, Yeme-içme, Ulaşım, Alışveriş, Elektronik, Ev, Faturalar, Sağlık ve
bakım, Eğitim, Eğlence, Seyahat, Diğer). Formda seçilir; kullanıcının seçtiği kategori öğrenilir (`category_by = 'user'`):
aynı işyerinin sonraki harcamasına (farklı yazılışı dahil: "MIGROS TICARET A.S." / "Migros Ticaret A.Ş. 0042") aynı
kategori verilir. Sabit bir işyeri sözlüğü yoktur; öğrenilmemiş işyerine dil modeli kategori önerir
(`category_by = 'ai'`, aşağıda: bulutta ya da cihazda). Kullanıcı düzeltirse düzeltmesi öğrenilir.

Özet'teki **Nakit** grafiği bir dönemin nakdini gün gün gösterir. **Nakit tanımı** Ayarlar → Nakit sayılanlar'dan (ya da
grafiğin altındaki "Değiştir"den) seçilir, cihazda kalır (`para.cashDef`): varsayılan TL ve TL para piyasası fonları
(TEFAS'ta adında "para piyasası" geçen yatırım fonları; aynı gün nakde döner, T+0; emeklilik fonları sayılmaz,
`varlik.js` `moneyMarket`). Dolar, euro, gram altın ve eldeki fon ve hisseler tek tek eklenebilir; en az biri seçili
kalır. Grafik yalnızca nakit sayılan varlıkların bakiyesini ve hareketlerini sayar; kart ekstreleri ve nakit taksitler
TL'dir. TL'den ödenen fon / hisse alışı nakitten çıkar, satışı girer; fon nakitse (para piyasası fonu) ikisi tek
harekettir ve nakdi yalnızca bugünkü fiyatla alış fiyatı arasındaki fark kadar değiştirir. Dönem, seçilen başlangıç gününden (Bugün, süren
tekrarlayan bir TL girişinin günü — ör. maaş günü — ya da ayın herhangi bir günü) bir ay sonrasının bir gün öncesine kadar
sürer; oklarla önceki / sonraki döneme geçilir, tarih aralığına dokununca bugünün dönemine dönülür. Hareketler bütün varlık
hareketleri (tekrarlayanın her tekrarı kendi gününde, tarihi gelmemiş tek seferlik hareket de kendi gününde), kart / nakit
ödemeleri (elle ödenen kartta ekstre yerine kaydedilen kart ödemeleri; ödenmemiş günü gelmiş ekstreler bugünde),
döviz / altın harcamaları ve borç hareketleridir (borç alma / verme, ödeme, tahsilat, kredi taksiti, kart payı ödemesi;
elle ödenecek borcun beklenen ödemesi kendi gününde, gecikmişse bugün); döviz, altın ve fonlar güncel kur ve fiyatla TL'ye
çevrilir, kuru ya da fiyatı alınamayan varlık sayılmaz (altta yazar). **Bakiye** görünümü bugüne bağlıdır: bugünün sonu,
bugüne kadarki nakitten (Varlıklar'daki nakit sayılan bakiyeler) bugün ödenecekler (kart ekstresi, ödenmemiş ekstre,
kredi taksiti) düşülerek bulunur; sonraki günler hareketlerle ileri, önceki günler geri taşınır.
**Dönem net** görünümü dönem başında sıfırdan başlar, girdi / çıktı / net toplamlarını gösterir. Sıfırın altı kırmızıdır;
üzerine gelince (ya da odaklanıp ok tuşlarıyla) o günün hareketleri görünür. Seçimler cihazda saklanır
(`para.cashStart`, `para.cashMode`).

Özet'teki **Girdi ve çıktılar** bir dönemin gelir ve giderlerini liste ya da takvim olarak gösterir. **Başlangıç** ile dönem
ayın 1'i yerine başka bir günden başlatılabilir: dönem o günden bir ay sonrasının bir gün öncesine kadar sürer (bu ayda
bugünü içeren dönem); liste, takvim ve girdi / çıktı / net toplamları bu döneme göredir. Seçim cihazda saklanır
(`para.timelineStart`).
Satırlar varlık hareketleri ve harcamalardır: harcama alındığı gün görünür (kartı ya da nakit / döviz / altın; taksitli
alışveriş tamamıyla, taksit sayısıyla; tekrarlayanın her tekrarı kendi gününde), dokununca düzenlenir. Tarihi bilinmeyen
(içe aktarılmış) harcama satır olmaz. Kart ödemeleri satır değildir: ödeme gününün başlığında işaret olarak durur
(takvimde günün altında renkli nokta, üzerine gelince tutarı); dokununca ödemenin ayrıntısı açılır. Toplamlar varlık
hareketleri ve harcamalardandır, kart ödemeleri harcamalarla zaten sayıldığından toplama girmez. Borç hareketleri (borç
alma / verme, ödeme, tahsilat, kredi taksiti, kart payı ödemesi) de kart ödemeleri gibi gün başlığında işarettir, dokununca
borç açılır; para el değiştirir, gelir ya da gider değildir, toplama girmez. Toplama giren tek borç kalemi kredinin faiz ve
masrafıdır (çekildiği gün, çıktı olarak). Aynı nedenle TL bakiyesine işlenen alış ve satışlar (fon, hisse, döviz, altın)
gri "aktarım" satırıdır (miktar ve TL tutarı), toplama girmez; TL'ye işlenmeyen fon / hisse hareketi listede yoktur.
Dönemin Girdi'si içgörülerdeki gelirle aynıdır.

Özet'te **İçgörüler** (`icgoru.js`, model gerekmez; MCP `get_insights` aynısını döndürür): bu ayın serbest nakdi ya da
açık veren ilk ay, önümüzdeki 6 ayın taksit / gelir oranı (gelir bütün varlıkların girişleri; aktarım değil), önümüzdeki 6 ayın taksit / gelir oranı, dolmak üzere olan limitler,
yaklaşan ödeme sıçraması, bir kategoride önceki 3 ayın ortalamasının üstüne çıkan harcama, bugünkü alışverişte ilk
ödemesi en geç gelen kart, düzenli ödemeler (her ay aynı işyerine peşin ödeme, tekrarlayan çıkışlar), geciken ya da 7 gün
içinde gelen borç ödemeleri ve elle ödenen kartların geciken ekstreleri (`borc-vade`), ödemesi gelmiş kart payları ve
geciken alacaklar (`alacak`), diğer kişilerin bu ayki payı (`paylar`; yalnızca hiç takipte kart yoksa, varsa yerine
`alacak` çıkar), son taksitin ayı.

**Serbest nakit** nakit tanımına göredir (Nakit grafiğiyle aynı hesap, `monthFlows`): nakde giren (nakit sayılan
varlıklara gelir, gerçekleşen tahsilat ve kart payı ödemesi) − taksit ve giderler (kart ve nakit taksitler, nakit
varlıktan harcama, borç ve kredi ödemeleri, beklenen borç ödemeleri, verilen borç) − yatırıma giden (nakitten fona,
hisseye, nakit sayılmayan dövize; satışta nakde dönen) ± kur / fiyat farkı (nakit sayılan dövizin ya da fonun bugünkü
değeriyle işlem tutarı arasındaki fark). Borç alınan para serbest değildir (metinde "borç alınan para hariç" yazar),
beklenen (henüz gelmemiş) tahsilat ihtiyaten sayılmaz; bu ikisi dışında ayın serbest nakdi Nakit grafiğinin dönem
net'idir. **Açık**: gider ve ödemelerin nakde gireni aştığı ilk ay; yatırım birikimden yapılabildiği için tek başına açık
değildir (serbest nakit "nakdin bu ay ₺X azalıyor" der). `borc-vade` ve `alacak`a dokununca Borçlar açılır. Altında ayın harcamaları kategoriye göre (harcama tarihine göre; taksitli alışveriş
tamamıyla alındığı aya). Kişiler listesinde diğer kişilerin yanındaki düğme o kişinin ayın taksitlerini, kart ve
tarihleriyle paylaşım menüsüne (yoksa WhatsApp'a) metin olarak verir (kart payı varsa ödediği ve kalanıyla); kişinin alt
satırında alacağı ve geciken kısmı yazar.
Harcama formu, başka bir kartla ilk ödeme en az 10 gün daha geç geliyorsa söyler.

### Kategori önerisi: bulut ve cihaz

Ayarlar → **Yapay zekâ** → **Kategori önerisi**: **Bulut** (varsayılan), **Cihazda** ya da **Kapalı** (`yz.js`). İkisi de aynı
sıralamayı kullanır (`kategori.js`): açıklama, her kategorinin anlam kelimelerine (Türkçe ve İngilizce, işyeri adı
değil) ve kullanıcının kategorisini seçtiği son 64 harcamaya olan benzerliğe göre sıralanır. Açıklama temizlenerek gider
(`Kategori.clean`: tarih / tutar gibi sayılar, parantez içi notlar ve "taksit" sözleri atılır). Güveni `Kategori.SURE`'un
(0,3) altındaki tahmin kendiliğinden verilmez; formda "emin değilim · … olabilir" önerisine dokunup seçilir.

**Bulut** — giriş yapmış kullanıcılara. Sitenin Worker'ı `POST /api/kategori` (`mcp/kategori.js`):
`Authorization: Bearer <Supabase oturum anahtarı>` (MCP'deki gibi doğrulanır), gövde `{ items: [açıklama…] (≤ 50),
examples: [{ text, id }] (≤ 64) }`, cevap `{ model, results: [{ category, confidence }] }`. Vektörler
[Cloudflare Workers AI](https://developers.cloudflare.com/workers-ai/) `@cf/baai/bge-m3` ile (`wrangler.jsonc` → `ai`
bağlaması; hesapta Workers AI açık olmalı). Veri saklanmaz; vektörler yalnızca Worker örneğinin belleğinde önbellekte.
Kullanıcı başına dakikada 300 açıklama sınırı (Worker örneği içinde). Maliyet: günde 10.000 neuron ücretsiz, bge-m3
milyon token başına 1.075 neuron; bir açıklama ~10–20 token, yani ücretsiz kota günde yüz binlerce öneriye yeter.
PR önizlemelerinde (`previews`) AI bağlaması yok; uç orada 503 döner, uygulama öneri göstermez.

Ölçüm (115 harcamalık, test markalarını hiç görmemiş deneme): bge-m3'te güveni ≥ 0,3 olan tahminlerin %96'sı doğru,
harcamaların %59'u eşiği geçiyor (cls ya da mean havuzlamada aynı). qwen3-embedding-0.6b daha çok atıyor ama doğru oranı
%85'te kaldı.

**Cihazda** — internetsiz ve verinin cihazdan çıkmaması için (mobil uygulama için de). Küçük, çok dilli model
([multilingual-e5-small](https://huggingface.co/Xenova/multilingual-e5-small), 8 bit ONNX, ~135 MB) tarayıcıda
[transformers.js](https://huggingface.co/docs/transformers.js) ile çalışır: seçilince bir kez Hugging Face'ten indirilir,
tarayıcının önbelleğinde kalır. `yz-worker.js`'te (Web Worker, WASM) çalışır; harcama formu açılınca önceden yüklenir,
5 dakika kullanılmazsa bellek bırakılır. Başka seçeneğe geçince model ve vektörler silinir. Service worker yalnızca
kendi `cashfollow-<sürüm>` önbelleklerini temizler; model sürüm güncellemesinde silinmez. Vektörler cihazda saklanır
(Cache Storage `yz-vektor`). Ölçümler (tek çekirdek WASM): öneri başına 12–50 ms; model önbellekten açılırken ilk
öneri ~3 sn; aynı denemede güveni ≥ 0,3 olanların %91'i doğru, harcamaların %57'si eşiği geçiyor.

Neden metin üreten bir model değil: 0.3–1 milyar parametreli modeller (Gemma 3 270M / 1B, Qwen 2.5 0.5B, Qwen 3 0.6B)
aynı denemede %13–38 doğru buldu, 300–800 MB indirme ve telefonda öneri başına saniyeler gerektirdi.

Açılışta, eşitlemeden sonra ve e-postadan harcama eklenince kategorisiz harcamalar en yeniden başlayarak ayrılır
(bulutta 25'erli istekler). Mobil uygulamada: web görünümüyle (Capacitor gibi) paketlenirse bu kod olduğu gibi çalışır;
yerel (native) uygulamada aynı ONNX dosyası ONNX Runtime Mobile ile çalıştırılır, sıralama `kategori.js`'teki gibidir.

### Etiketler

Harcamaya serbest adlı, birden fazla etiket ("Maldivler", "Düğün", "Ev tadilatı"): bir olayın ya da projenin bütün
harcamalarını kart, kişi, kategori ve ay fark etmeden toplar. Kategori *ne* alındığını, etiket *neden* alındığını söyler.
Tasarım ve kararlar: `ETIKETLER.md`. Öncelik sadelik: etiket ekle, toplamı gör, gerekirse düzelt.

- **Veri:** yalnızca `purchases.tags text[]` (1.4.0; harcama başına en fazla 10, her biri 1–40 harf, virgül / satır sonu
  yok; boşsa null). Ad ve kimlik `tablo.js` `tags` / `tagName` / `tagKey`: baştaki `#` atılır, boşluklar teke iner;
  büyük / küçük harf, Türkçe İ / ı ve İngilizce I / i farkı aynı etiket sayılır, hesapta var olan yazılış kullanılır.
  Eski istemciler sütunu bilmez ama silmez (yazma yalnızca gönderilen sütunları değiştirir).
- **Rapor** (`icgoru.js` `tagList`, `tagSummary`): toplam maliyet harcamanın tamamıdır (bütün taksitler, gelecektekiler
  dahil; tekrarlayanda bugüne kadar gelen tekrarlar; tarihsiz kayıtta asıl toplamı); ödenen / kalan, son ödeme günü,
  ilk ve son harcama; kategoriye ve kişiye göre dağılım; dövizler tek satır not. Döviz ve altın bugünkü kurla (kategori
  dağılımı gibi); kuru bilinmeyen harcama toplama girmez (`missing`). Hesaba katılmayan kartın (eşin kartı) harcamaları
  da sayılır: gezinin maliyetidir.
- **Raporun üç işi** (hepsi ücretsiz; `tablo.js` `tagPurchases`, `renameTag`): **Eski harcamaları etiketle** (tarih
  aralığındaki, etiketi olmayan tarihli harcamalar listelenir; hiçbiri işaretli gelmez), **Yeniden adlandır** (yeni ad
  başka bir etiketse ikisi birleşir), **Etiketi sil** (etiket bütün harcamalardan kalkar, harcamalar kalır).
- **Web:** harcama formunda Etiketler satırı (yazıp Enter / virgül, önceki etiketlere dokunma; etiketi olan harcamada
  açık gelir), harcama satırında `#etiket` (dokununca rapor), Harcamalar → **Etiketler** görünümü, rapor penceresi.
- **iPhone:** formda Etiketler (`HarcamalarEkrani.swift` `etiketAlani`), Harcamalar → Etiketler ve rapor
  (`EtiketlerEkrani.swift`; üç iş sağ üstteki menüde), harcama ayrıntısında etiket (dokununca rapor). Örnek veride
  "Kapadokya" (ABD'de "Hawaii", Hollanda'da "Lissabon"); galeri 12–15. Galeri 17 gelir formu, 18 boş harcama formu (ülkenin hazır
  kalemleri), 19 şimdi al sonra öde'li harcama (`-ulke NL` ile in3).
- **Asistan:** `add_purchase` / `update_purchase` `tags` (düzenlemede verilen liste eskisinin yerine geçer, null siler),
  `list_purchases` `tag`, `from` / `to`; `tag_summary` (etiketsiz: bütün etiketler), `tag_purchases` (kimlikle ya da
  tarih aralığıyla ekle / çıkar), `rename_tag` (boş ad siler).
- **Premium:** ücretsizde 2 farklı etiket (`Abonelik.ucretsizEtiket`, web `FREE_TAGS`; var olanlar harcamalara eklenmeye
  devam eder, yenisi kilitli: `tags`), raporda toplam, tarihler, harcamalar ve üç iş. Premium: ödenen / kalan, son ödeme
  ve dağılımlar (`tag_report`). Yalnızca iki kilit. Abonelik bitince etiketler kalır. Analitik: `tag_added` (`count`,
  `tags`, `source`: form / bulk), `tag_report_viewed` (`locked`).

## 5. Taksitler Excel'ini içe aktarma

Ayarlar → **İçe aktar** → `.xlsx` dosyasını seç. Başlık satırında **Ürün** olan her sayfa bir kişi olarak alınır
(sayfa adı = kişi adı); sütunlar: `Ürün`, `Ekstre`, `Taksit`, `Toplam` ve/veya `Taksit Tutarı`,
isteğe bağlı `Orijinal Tutar`. Excel'de harcama tarihi olmadığı için satırlar ilk karta, ödeme
ayıyla eklenir (`Ekstre` ayındaki taksit bir sonraki ay ödenir, `Taksit` kadar sürer). Hiç kart
yoksa özet sayfasındaki `22 Ekim` gibi başlıklardan son ödeme günü okunarak yeni bir kart açılır.
Aynı kişinin daha önce Excel'den aktarılan kayıtları yenileriyle değiştirilir; uygulamada tarihle
girilen harcamalara dokunulmaz. Yılsız ay adları (ör. `Eylül`) içinde bulunulan yıla oturtulur;
bir sonraki aydan ilerideyse geçen yıla sayılır.

## 6. Banka e-postalarından otomatik harcama

Her kullanıcıya özel bir adres verilir (`<12 hane>@INBOX_DOMAIN`, Ayarlar → **Banka e-postaları**). Kullanıcı bunu
bankasına harcama bildirim adresi olarak girer. Alan adına gelen e-postaları Cloudflare Email Worker (`workers/eposta`)
karşılar, düz metne çevirir ve Supabase'deki kutusuna yazar; telefonun açık olması gerekmez. CashFollow açıldığında
(açıksa anında, Realtime ile) okunmamış e-postalardan tutar, tarih, taksit, işyeri ve kartın son 4 hanesi çıkarılır,
harcama son 4 hanesi eşleşen karta, ilk kişi adına eklenir.

### Bir kez yapılacak kurulum

1. **Supabase → SQL Editor**: `supabase/eposta.sql` dosyasını çalıştır
   (`inbox_addresses`, `inbox_messages`, Realtime yayını ve yalnızca service role'ün çağırabildiği `ingest_email`).
2. **Alan adı**: Cloudflare DNS'inde yönetilen bir alan adı (şu an `cashfollow.app`); `config.js` → `window.INBOX_DOMAIN`.
   Alan adı başka bir firmadan alındıysa Cloudflare'e site olarak eklenip ad sunucuları Cloudflare'inkilerle değiştirilir.
3. **Worker**:
   ```sh
   cd workers/eposta
   npm install          # yalnızca wrangler
   npx wrangler login
   npx wrangler secret put SUPABASE_SERVICE_KEY   # Supabase → Settings → API Keys → secret (service_role)
   npm run deploy
   ```
   `wrangler.toml` içindeki `SUPABASE_URL` projeninkiyle aynı olmalı. Testler: `npm test`.
   Komut satırı yerine panelden de kurulabilir (Worker'ın bağımlılığı yok): `workers/eposta/src/index.js`'in içeriğini
   Cloudflare → Workers & Pages → Create → Hello World worker → **Edit code**'a yapıştır, Deploy et;
   Settings → Variables and Secrets'a `SUPABASE_URL` (Text) ve `SUPABASE_SERVICE_KEY` (Secret) ekle.
4. **Cloudflare → Email → Email Routing**: alan adında Email Routing'i aç (MX/SPF kayıtlarını Cloudflare ekler),
   **Routing rules → Catch-all address → Send to a Worker → `para-eposta`**.

### Kullanıcı tarafı

1. Ayarlar → **Banka e-postaları**'ndaki adresi kopyala. Bankanın e-postalarını bu adrese getirmenin iki yolu var:
   - **Kendi e-postandan ilet (önerilen):** bankanın e-postaları kendi kutuna da gelmeye devam eder. Gmail'de (bilgisayardan)
     Ayarlar → Yönlendirme ve POP/IMAP → yönlendirme adresi ekle, sonra Filtreler → Kimden: bankanın adresi → Şu adrese
     yönlendir. Outlook ve iCloud Mail'de kural: Kimden bankanın adresi → ilet. Uygulamadaki pencerede adım adım yazılı.
   - **Bankada bildirim adresini değiştir:** internet ya da mobil şubede harcama bildirim adresini bu adres yap.
2. Gmail'in yönlendirme onayı ve bankanın adres doğrulama e-postası harcama değildir (`eposta.js` → `verification`):
   Harcamalar → "E-postadan gelenler"de **Onayla** düğmesiyle (bağlantıyı açar) ve Gmail'in onay koduyla görünür.
3. Kartların son 4 hanesini önceden girmek gerekmez: son 4 hanesi tanımlı olmayan bir harcama gelince "•••• 1234 hangi
   kartın?" diye sorulur; seçilen karta hane yazılır ve o hanedeki bekleyenler (sonrakiler de) kendiliğinden eklenir.
   Kartın başka bir son 4 hanesi varsa sorulur: değiştir (kart yenilendi) ya da yalnızca bu harcamayı ekle. Tek kartın
   varsa son 4 hanesi okunamayan e-postalar da ona eklenir.
4. Pencerede **son e-posta** görünür (ne zaman, ne türde, kimden; `inbox_messages`'ın en yenisi, işlenmiş olsa da):
   kurulum çalışıyor mu diye. **Deneme e-postası gönder** kullanıcının e-posta uygulamasını konusu `CashFollow deneme`
   (`eposta.js` → `TEST_SUBJECT`) olan bir e-postayla açar; gelince "Deneme e-postası ulaştı" denir, harcama eklenmez.
5. iPhone uygulama kapalıyken de bakar: arka plan yenilemesi (`Uygulama/EpostaBildirim.swift`, `BGAppRefreshTask`
   `app.cashfollow.ios.eposta`, `ios/CashFollow-Info.plist`) iOS'un verdiği zamanda (en erken 15 dakikada bir, ne zaman
   olacağına iOS karar verir) eşitler, e-postaları işler ve eklenen harcamayı / onay bekleyen yeni e-postayı yerel
   bildirimle söyler; dokununca Harcamalar açılır. Ayarlar → Bildirimler → Bankadan gelenler: "Harcama eklenince" ve
   "Onay bekleyen olunca", ayrı ayrı (varsayılan açık, bildirim izni gerekir; ikisi de kapalıysa arka planda bakılmaz).
   Uygulamada görülen bekleyenler için sonradan bildirim gitmez.

Worker yalnızca 12 onaltılık haneli adresleri kabul eder; kayıtlı olmayan adrese ve 2 MB'tan büyük e-postalara
ret döner. Aynı e-posta iki kez gelirse ikincisi yok sayılır (`Message-ID`).
Tutarı, tarihi ya da kartı okunamayan, yabancı para birimli ve iade/iptal e-postaları kendiliğinden eklenmez;
**Harcamalar** sekmesinde *Ekle* (form doldurulmuş açılır), *Göster* ya da *Yok say* ile beklerler.
Ayarlar'daki "Bir e-postayı dene" alanına bir bildirim yapıştırıp neyin okunduğunu görebilirsin.
Adres yenilenirse eskisine gelen e-postalar reddedilir. Sıradaki iyileştirmeler: `YAPILACAKLAR.md`.

### Banka mesajları (SMS) — iPhone

Bankanın harcama **mesajı** da harcama olarak eklenir; e-postanın tersine sunucudan geçmez, hesap gerektirmez ve mesaj
telefondan çıkmaz. Her ülkede (1.5.0'dan önce yalnızca Türkiye): mesaj hesabın para birimiyle okunur. Banka e-postası
olmayan ülkede `Model.checkInbox` yalnızca telefondaki listeyi işler; köprü araçları buna `ctx.inbox.phone` ile izin
verir (`tools.js` → `checkInboxAllowed`; sunucudaki asistanda banka araçları yine yalnızca Türkiye'de).

- **Nasıl çalışır:** kullanıcı Kısayollar'da bir kez otomasyon kurar (Mesaj → para biriminin sözcüğünü içerirse →
  Hemen Çalıştır → CashFollow'un **Banka mesajından harcama ekle** eylemi, giriş: Kısayol Girdisi). Sözcük
  `eposta.js` → `smsWords` (köprüde `constants().smsWords`): TRY "TL", USD/CAD/AUD/NZD "$", EUR "€" (ikincisi "EUR":
  bazı bankalar öyle yazar, onun için ikinci otomasyon önerilir), GBP "£", JPY "円", CHF "CHF"…; listede olmayan para
  biriminde kodu. Adımlar uygulamada: Ayarlar → **Banka mesajları (SMS)**. Eylem `Uygulama/Kisayollar.swift` (App
  Intents; uygulama öne gelmez), giriş `Mesajlar.geldi`.
- **"Kısayolu ekle" düğmesi (hazır kısayol):** bağlantı Supabase'de, **`app_config`** tablosunda, anahtarı
  **`sms_shortcut_url`** (Supabase → Table Editor → `app_config` → değeri yaz ya da sil; sürüm gerekmez). Uygulama her
  açılışta ve kurulum ekranı açılınca okur, telefonda saklar (`Cekirdek/UzakAyar.swift`). Doluysa kurulum ekranı önce
  hazır kısayolu ekletir (iCloud bağlantısı açılır, kullanıcı "Kısayolu Ekle"ye dokunur), otomasyonun son adımında eylem
  aranmaz, listeden `mesajKisayoluAdi` adlı kısayol seçilir; boşsa eylem seçilerek kurulur. Yalnızca
  `https://www.icloud.com/shortcuts/…` kabul edilir: başka bir adres yazılırsa düğme görünmez. Bağlantıyı uygulama ya da
  CI üretemez (Apple kısayolun bir Apple hesabıyla imzalanmasını ister); bir kez elle oluşturulur: 1.3.0 kurulu bir
  iPhone'da Kısayollar → yeni kısayol → eylem: CashFollow **Banka mesajından harcama ekle**, Mesaj: **Kısayol Girdisi** →
  adı `CashFollow Banka Mesajı` → Paylaş → **iCloud Bağlantısını Kopyala**. Kısayol paylaşanın iCloud hesabında durur:
  silinirse tablodaki değer de silinir. Düğme yalnızca kısayolu ekler; tetikleyiciyi (otomasyonu) iOS yine kullanıcıya
  kurdurur.
- **Kurulum neden elle:** iOS bir uygulamanın otomasyon (tetikleyici) kurmasına izin vermez; paylaşılan kısayol
  bağlantıları da tetikleyiciyi taşımaz. Bu yüzden kullanıcıdan banka adı ya da kelime istenmez: tek otomasyon, para
  biriminin sözcüğüyle bütün bankaların mesajlarını yakalar. O sözcüğün geçtiği kişisel mesajlar da uygulamaya gelir;
  telefonda elenir ve hiçbir yere yazılmaz (model yokken: harcama sözü de karttan söz eden bir şey de yoksa alınmaz).
- **Okuma:** önce kurallar (`eposta.js` → `smsKind`, `sms`; `home`: hesabın para birimi): tek kullanımlık şifre mesajı
  (tutarı ve işyerini de yazar, harcamadan önce gelir), reddedilen işlem ve ekstre, karta ödeme, havale, kampanya gibi
  harcama olmayan mesajlar **hiçbir yere yazılmaz**. Kurallar Türkçe kalıpların yanında İngilizce, Almanca, Fransızca,
  İspanyolca, İtalyanca, Felemenkçe, Portekizce, Japonca ve Korece başlıca karşılıkları da tanır ("ending in 1234",
  "endet auf", "chez CARREFOUR", "ご利用先："…); para birimleri `CURRENCY` ("$" / "¥" / "kr" hesabın para birimine göre
  çözülür), Türkiye dışında boşluklu ve kesmeli binlik ("1 250,00 €", "CHF 1'250.00"). Türkiye dışında metindeki tarih
  okunmaz (gün / ay sırası ülkeye göre değişir), mesajın geldiği gün kullanılır. Kalanı telefondaki model de okur
  (`Uygulama/MesajZekasi.swift`: Apple Intelligence, FoundationModels; iOS 26 ve sonrası, destekleyen iPhone'larda ve
  açıksa; 10 saniyede yanıt gelmezse beklenmez; yönergesi İngilizce, mesaj her dilde olabilir): harcama mı, işyeri,
  tutar. İşyeri yalnızca mesajda gerçekten geçiyorsa kullanılır; modelin tutarı kuralın okuduğuyla uyuşmazsa ya da ikisi
  harcama olup olmadığında anlaşamazsa harcama eklenmez, **onaya düşer**. Model yoksa (ya da mesajın dilini
  desteklemiyorsa) yalnızca kurallar çalışır; şablon bankaya göre değildir, tanınmayan biçimde işyeri boş kalabilir.
- **İşleme:** mesaj telefondaki kuyruğa girer (`Uygulama/Mesajlar.swift`, `mesajlar.json`; eksi kimlik, `source: "sms"`)
  ve banka e-postalarıyla aynı yoldan işlenir (`Model.checkInbox`, `tools.js` → `smsItem`): okunan ve kartı bulunan
  harcama ilk kişiye eklenir, kalan Harcamalar → **Bankadan gelenler**'de bekler (kart sorusu, Ekle, Yok say aynı). Aynı
  kartta aynı gün aynı tutarda harcama varsa (e-postası da gelmiş olabilir) sorulur; aynı mesaj ikinci kez gelirse
  (iki otomasyon) işlenmez (metnin özeti saklanır, kendisi değil). Uygulama kapalıyken gelen mesaj için uygulama arka
  planda açılır; model kurulamazsa mesaj sıraya alınır ve uygulama açılınca işlenir.
- **Deneme:** Ayarlar → Banka mesajları → "Bir mesajı dene" (`try_bank_email` aracına `sms: true`; hiçbir şey kaydedilmez).
- **Sistemin gösterdiği metinler** (eylemin adı, açıklaması, parametresi) uygulamanın sözlüğüne (`dil/<kod>.json`)
  ulaşmaz: `Uygulama/<dil>.lproj/Localizable.strings`'tedir, anahtar Türkçe metnin kendisidir (geliştirme dili Türkçe).
- **Sınanmayanlar:** simülatörde Apple Intelligence yoktur; modelin banka mesajlarındaki doğruluğu ve Kısayollar
  otomasyonunun davranışı gerçek telefonda denenir. Testlerdeki mesajlar bankaların yazış biçimine benzetilmiş
  örneklerdir (`ios/test/kopru.test.mjs`); gerçek mesaj örnekleri geldikçe eklenir.

### Apple Pay harcamaları (Cüzdan) — iPhone

Cüzdan'daki bir kartla **Apple Pay** ödemesi yapılınca harcama kendiliğinden eklenir (1.5.0). Banka uygulamalarının
bildirimleri okunamaz (iOS hiçbir uygulamaya başka uygulamanın bildirimini vermez, Kısayollar'da "bildirim gelince"
tetikleyicisi yoktur); Cüzdan'ın işlemi ise Kısayollar'a hazır alanlarla gelir: bankaya, dile ve ülkeye göre değişmez,
model gerekmez. Her ülkede; hesap gerekmez, işlem telefondan çıkmaz.

- **Nasıl çalışır:** kullanıcı Kısayollar'da bir kez otomasyon kurar (Cüzdan → kartlar → Hemen Çalıştır → CashFollow'un
  **Cüzdan ödemesini ekle** eylemi; Tutar, İşyeri ve Kart alanlarına Kısayol Girdisi'nin aynı adlı bilgileri). Adımlar
  uygulamada: Ayarlar → **Apple Pay harcamaları** (`Ekranlar/CuzdanAyarlari.swift`). Eylem `Uygulama/Kisayollar.swift`
  → `ApplePayHarcamasiEkle` (iOS 17+ "İşlem" tetikleyicisi), giriş `Cuzdan.geldi`. Hazır kısayol: `app_config` →
  **`wallet_shortcut_url`** (`Yapilandirma.cuzdanKisayolu`; SMS'teki gibi bir kez elle oluşturulur: yeni kısayol →
  eylem **Cüzdan ödemesini ekle**, Tutar / İşyeri / Kart: Kısayol Girdisi → Tutar / İşyeri / Kart → adı
  `CashFollow Apple Pay` → iCloud bağlantısı). Doluysa otomasyonun son adımında listeden bu kısayol seçilir.
- **Okuma:** tutar Cüzdan'ın yazdığı gibi gelir ("₺450,00", "$45.00", "45,00 €"): `eposta.js` → `wallet` sayıyı ve
  para birimini okur (yazmıyorsa hesabınki); eksi işaretli tutar iadedir. Gün telefonun günü, taksit 1.
- **Kart:** Cüzdan kartın adını verir, numarasını vermez. Kart `tools.js` → `walletItem` / `walletCard` ile bulunur:
  kullanıcının eşlediği (telefonda `Cuzdan.eslesmeler`: Cüzdan'daki ad → kart kimliği ya da `"nakit"`: banka kartı;
  kuyruk her işlenişte satıra `cardId` olarak yazılır, `Mesajlar.birlestir`), yoksa adı bir kartın adıyla aynıysa ya da
  adında kartın son 4 hanesi geçiyorsa (tek eşleşme). Bulunamazsa Harcamalar → **Bankadan gelenler**'de "Apple Pay ·
  “Bonus” hangi kartın?" sorulur (kartlar ve Nakit); cevap saklanır, bu karttan bekleyenler ve sonrakiler kendiliğinden
  eklenir. Eşlemeler Ayarlar → Apple Pay harcamaları → **Eşlenen kartlar**'da görünür, sola kaydırınca unutulur.
- **İşleme:** banka mesajlarıyla aynı kuyruk (`mesajlar.json`, `source: "wallet"`, alanlar `wallet`) ve aynı yol
  (`Model.cuzdanGeldi` → `yerelIsle` → `checkInbox`). Yabancı para (yurt dışında ödeme), iade ve aynı kartta aynı gün
  aynı tutarda harcama varsa (elle girilmiş ya da SMS'i de gelmiş) onaya düşer. Aynı işlem iki otomasyondan gelirse
  (aynı tutar, işyeri ve kart, 2 dakika içinde) bir kez işlenir.
- **Sınırlar:** yalnızca Apple Pay ödemeleri (temassız, uygulama içi ve web'de Apple Pay); kartın kendisiyle ya da
  numarası girilerek yapılanlar gelmez (onlar için banka mesajı ya da e-postası). Kısayol Girdisi'nin bilgi adları
  (Tutar, İşyeri, Kart) iOS sürümüne ve diline göre değişebilir.
- **Sınanmayanlar:** Cüzdan tetikleyicisi simülatörde çalışmaz; otomasyonun davranışı (hangi ödemelerde tetiklendiği,
  tutarın metin olarak nasıl geldiği, kartın adı) gerçek telefonda denenir. Köprü testi: `ios/test/kopru.test.mjs`
  ("Apple Pay: …").

### Siri — iPhone

- **Sınır:** iOS bir uygulamanın kısayolunu (App Shortcuts, `Uygulama/Kisayollar.swift`) yalnızca cümlede uygulamanın
  adı geçerse çalıştırır; "Hey Siri, harcama ekle" CashFollow'a gitmez. Cümleler: "CashFollow ile / CashFollow'a /
  CashFollow'da harcama ekle" (diller: `<dil>.lproj/AppShortcuts.strings`). Türkçe konuşan için ad zor: Info.plist'te
  `INAlternativeAppNames` (`ios/CashFollow-Info.plist`: "Cash Follow" — söyleniş "keş folov", "Keş Folov", "Keş Follow").
- **Adsız:** kişisel kısayol adıyla çalışır. Hazır kısayol: iPhone'da Kısayollar → yeni kısayol → eylem: CashFollow
  **Harcama ekle** (alanlar boş) → adı **Harcama ekle** → Paylaş → iCloud bağlantısını kopyala → `app_config`'e
  `siri_shortcut_url_tr` (her dil için kendi adıyla: `siri_shortcut_url_en` "Add purchase", `_de` "Ausgabe hinzufügen"…;
  dile özel yoksa `siri_shortcut_url`). Ayarlar → Siri'de "Kısayolu ekle" düğmesi çıkar; ekleyen "Hey Siri, harcama
  ekle" der. Bağlantı yokken Ayarlar kurulumu anlatır. Analitik: `siri_shortcut_add_tapped`.
- **Konuşarak ekleme:** "Harcama ekle" uygulamayı açmaz; Siri eksikleri sorar (Ne kadar? → Ne aldın? → Hangi kartla?
  — kart cümlede söylendiyse `KartSecenegi.bul` eşler: son 4 hane, ad, ekli ad "bonusla", söylenişe yakın yazım
  "maksimum" → Maximum; söylenmediyse, bulunamadıysa ya da birden çok uyduysa Siri listeden seçtirir
  (`requestDisambiguation`; serbest cevapla yeniden sormak döngüye giriyordu), seçilemezse form açılır. Analitik:
  `siri_card_asked` (`reason`: none / no_match / many, `options`)), harcamayı ekler, hemen buluta yazar ve sonucu
  söyler. Formdaki gibi ayrıntılı: kredi kartında, taksidin öne çıktığı ülkede "Kaç taksit? Peşin için 1." (listeden);
  işyerine daha önce kategori verilmediyse "Hangi kategori?" (verildiyse o: `rememberedCategory`, araç da aynısını
  koyar); birden çok kişi varsa "Kimin?". "Her ay" söylenirse ("Netflix her ay", "aylık kira") ya da ülkenin hazır
  kalemiyse (Kira, Strom…) her ay tekrarlar (hazır kalemin tekrarı ve kategorisiyle; tekrarlayan taksitlenmez).
  Tarih, kişi, kategori, her ay Kısayollar'da da verilebilir. Uygulama kilidi (Face ID) açıksa uygulama açılır, form
  verilenlerle dolu gelir. Analitik: `shortcut_run` (`intent`: add_purchase, `mode`: voice / form, `repeat`,
  `category_asked`).
- **Gelir ekle:** aynı biçimde, add_entry: Ne kadar? → Ne geldi? → "Her ay tekrarlansın mı?" (söylendiyse ya da hazır
  gelirse sorulmaz) → Kimin? Para birimi (yoksa ana para birimi; "USD", "dolar", "altın") ve tarih Kısayollar'da.
  Cümleler: "CashFollow ile / CashFollow'a / CashFollow'da gelir ekle", "CashFollow'a maaş ekle". Kilitliyse gelir formu
  dolu açılır. Analitik: `shortcut_run` (`intent`: add_income).
- **Sesli soru:** Siri soruyu yalnızca yazıyorsa iPhone Ayarlar → Siri → Siri Yanıtları → "Sesli yanıtları tercih et".
  Soruların sabit metni `requestValueDialog` (çevirisi `Localizable.strings`), değişken olanı `needsValueError`'ın.
- **Eylem metinleri:** başlık, açıklama ve parametre adlarında (her dilde) "Apple" / "Siri" geçemez (ITMS-90626).
- **Sınanmayanlar:** Siri simülatörde denenmez; ek adların ve "CashFollow'a" biçimlerinin tanınması gerçek telefonda.

## 7. Yapay zekâ asistanları (MCP)

CashFollow, `https://cashfollow.app/mcp` adresinde bir [MCP](https://modelcontextprotocol.io) sunucusu sunar.
Claude, ChatGPT, Claude Code gibi MCP destekleyen asistanlar, giriş yapmış kullanıcının adına ön yüzdeki
çekirdek işlemlerin hepsini yapabilir:

| Alan | Araçlar |
| --- | --- |
| Özet / akış | `get_overview` (bu ay, gelecek ay, kalan, yaklaşan ödemeler, ayrıca borç / kredi ödemeleri ve elle ödenen kartların ödenmemiş ekstreleri: `debts.unpaidCardStatements`), `get_cashflow` (ay ay ödemeler, kişi / kart toplamları) |
| Harcamalar | `list_purchases`, `get_purchase` (taksit takvimi), `add_purchase` (`dry_run` ile önizleme), `update_purchase`, `delete_purchase` |
| Kartlar | `list_cards` (kullanılan / kalan limit, ekstre takibi ve ödeme modu, sıradaki ekstre; elle ödenen kartta `unpaid`, `overdue`, kart ödemeleri), `add_card` (eklendiği günden takipte; `auto_pay` false: elle ödenir), `update_card` (takip: `track_statements`, `track_since`; ödeme modu `auto_pay`, erken ödeme varken otomatiğe dönüş hata döner; kartta bugün ödeme varsa yeniden takip ve elle mod yarın başlar), `delete_card` (kart ödemeleriyle), `card_statements` (dönem dönem: dönemde yapılan harcamalar, harcanan ve ekstreye düşen tutar; iPhone kart ayrıntısı) |
| Kişiler | `list_people` (kart payı alacağı), `add_person`, `rename_person`, `delete_person` |
| Varlıklar | `get_assets` (TL / dolar / euro / gram altın bakiyeleri, güncel kurla TL karşılığı; elde tutulan fon ve hisseler `holdings`: adet, fiyat, kâr; alacak, borç, Varlık, Özvarlık), `list_entries`, `add_entry` (fon ve hisse: `asset` `FON:AFT` / `BIST:THYAO`, `price`, `settle`), `update_entry`, `delete_entry`, `search_market` (TEFAS fon arama; fon ve hisse fiyatları) |
| Borçlar / alacaklar | `list_debts` (Eldeki / Alacak / Borç / Varlık / Özvarlık toplamları, kart borçları ve kişi payları, nakit taksitler, kart payları, borçlar), `get_debt` (ödeme planı), `add_debt` (borç aldım / verdim / kredi; tek tutar ya da taksitli; `auto_pay`: kredide varsayılan true, kişiyle borçta false; `dry_run` ile önizleme), `update_debt` (kapatma dahil; kayıt tarihi ile bugün arasında taksiti olanda `auto_pay` değişmez, hata döner), `delete_debt` (ödemeleriyle), `pay_debt` (ödeme / tahsilat; kart payı için `person`; elle ödenen kartın ekstresi için `card`: `amount` verilmezse ödemesi gelen (yoksa kesilmiş ekstre), kısmi olabilir; `close` kendiliğinden ödenen borcu bugünle kapatır), `delete_debt_payment` (kart ödemesi dahil; kapanmış borcu yeniden açar: `reopened`) |
| Banka e-postaları | `get_inbox_address` (adres ve `lastEmail`: gelen son e-posta), `renew_inbox_address`, `list_inbox` (`kind`: purchase / verification / test; doğrulamada bağlantı ve Gmail onay kodu; `lastEmail`), `check_inbox` (deneme e-postasını işlendi yapar: `tests`), `add_inbox_purchase`, `dismiss_inbox_email`, `try_bank_email` |
| İçgörüler | `get_insights` (Özet'teki içgörüler), `spending_by_category` (ay ay kategori dağılımı), `get_month_summary` (ay kapanışı: ödenen, biten taksitler, gelecek ay, öne çıkan kategori), `simulate_purchase` (kaydetmeden: ödeme planı, aylara ve serbest nakde etkisi, kartların karşılaştırması) |
| Yedek | `export_data` (kişiler, kartlar, harcamalar, varlık hareketleri ve borçlar; Ayarlar → Dışa aktar ile aynı), `import_data` |

Ödeme tarihleri ve borç hesapları uygulamayla aynı kodla (`taksit.js`, `borc.js`, `eposta.js`) hesaplanır; doğrulama
kuralları formlardakiyle aynıdır.
Sunucu `mcp/server.js`, sitenin Worker'ında çalışır (`mcp/worker.js`, `wrangler.jsonc`); `main`'e birleştirince sitenin
yanında kendiliğinden yayınlanır. Testler: `cd mcp && npm test`.

**Güvenlik:** Asistanlar Supabase OAuth 2.1 ile yetki alır. Kullanıcı `cashfollow.app/oauth/consent` sayfasında giriş yapıp
izin verir; asistan, kullanıcının kendi erişim token'ıyla çalışır ve RLS onu yalnızca kendi verisiyle sınırlar.
MCP sunucusunda gizli anahtar yoktur. İzinler uygulamada Ayarlar → **Yapay zekâ asistanları**'ndan görülüp kaldırılabilir.

### Bir kez yapılacak kurulum

1. **Supabase → Authentication → OAuth Server**:
   - OAuth 2.1 server'ı **aç**
   - **Authorization Path**: `/oauth/consent` (Site URL `https://cashfollow.app` olmalı — bkz. 2. bölüm)
   - **Allow dynamic client registration**: **aç** (Claude / ChatGPT kendini kaydeder; kapalıysa her asistan için
     Authentication → OAuth Apps'ten elle istemci açılır, Claude'un dönüş adresi `https://claude.ai/api/mcp/auth_callback`)
2. (Önerilir) **Supabase → Settings → JWT Keys**: asimetrik imzalama anahtarına (ES256/RS256) geç.

Asistanın yaptığı değişiklik açık uygulamada anında görünür: tablolar `supabase/tablolar.sql` ile Realtime yayınına eklenir.

Kontrol: `https://bffqfhgctlgexjdyvaup.supabase.co/.well-known/oauth-authorization-server/auth/v1` JSON döndürmeli
(şu an `OAuth server is disabled` döner — 1. adım yapılınca düzelir).

### Kullanıcı tarafı

Uygulamada Ayarlar → **Yapay zekâ** → **Tek tıkla ekle** (`app.js` → `AI_CLIENTS`): **Claude** düğmesi Claude'un resmi
kurulum bağlantısıyla ([install link](https://claude.com/docs/connectors/building/directory-vs-custom#custom-connector-install-link))
"Özel bağlayıcı ekle" penceresini ad ve adres dolu açar, kullanıcı onaylar. ChatGPT ve Gemini'de adresi dolduran bir
bağlantı yok: **ChatGPT** ve **Gemini** düğmeleri adresi panoya kopyalar, ekleneceği sayfayı açar
(`chatgpt.com/plugins` → + → Add custom MCP server; `gemini.google.com/apps` → Custom apps → Add a custom app; Gemini'de
özel uygulamalar şimdilik ABD'de, kişisel hesapla ve İngilizce) ve ne yapılacağını yazar. Elle:

- **Claude (claude.ai / masaüstü / mobil)**: Ayarlar → Bağlayıcılar → **Özel bağlayıcı ekle** → `https://cashfollow.app/mcp`
- **ChatGPT**: [chatgpt.com/plugins](https://chatgpt.com/plugins) → + → **Add custom MCP server** → `https://cashfollow.app/mcp`, kimlik doğrulama OAuth
- **Gemini**: [gemini.google.com/apps](https://gemini.google.com/apps) → Custom apps → **Add a custom app** → `https://cashfollow.app/mcp`
- **Claude Code**: `claude mcp add --transport http cashfollow https://cashfollow.app/mcp`, sonra `/mcp` ile giriş

Bağlanırken CashFollow izin sayfası açılır; giriş yapıp **İzin ver**'e dokunulur. Sonra "Telefonu 6 taksitle Bonus karta ekle",
"Kasımda kime ne kadar ödeyeceğim?", "Bekleyen banka e-postalarını işle" gibi istekler doğrudan yapılabilir.

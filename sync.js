// ---------- Cloud Sync (Supabase) ----------
(function () {
  let db = null;
  let user = null;
  let pushTimer = null;
  let pullTimer = null;
  let getStateCb = null;
  let onRemoteDataCb = null;
  let onSyncedCb = null;
  let inboxChannel = null;
  let dataChannel = null;
  let welcome = false;   // ilk açılış penceresi: kapatılamaz; "Hesap açmadan başla" ile ya da giriş yapınca geçilir
  let loginFor = null;   // onAuthLogin'in çağrıldığı kullanıcı

  // Görünen metinler (dil.js): tarayıcı Türkçe değilse İngilizcesi; sözlüğü dil-sayfa.js bu betikten önce yükler
  const L = window.Dil.t;

  const OFFLINE_PREF = 'para.offline';   // girişsiz devam etmeyi seçti; ilk açılış penceresi bir daha çıkmaz

  function enabled() {
    return !!(window.SUPABASE_URL && window.SUPABASE_ANON_KEY && window.supabase);
  }

  // ── Modal helpers — IIFE scope so onAuthStateChange can reach them ──────────
  function showView(id) {
    ['authWelcome','authLoginForm','authForgotForm','authResetForm','authLoggedIn'].forEach(v => {
      const el = document.getElementById(v);
      if (el) v === id ? el.removeAttribute('hidden') : el.setAttribute('hidden', '');
    });
    // Karşılamanın kendi başlığı var; pencerenin başlık satırı (ad ve kapat) yalnızca diğer görünümlerde
    document.getElementById('authHead')?.toggleAttribute('hidden', id === 'authWelcome');
    document.getElementById('authModal')?.querySelector('.modal-box')?.setAttribute('aria-labelledby', id === 'authWelcome' ? 'welcomeTitle' : 'authTitle');
  }

  function openModal() {
    const modal = document.getElementById('authModal');
    if (!modal) return;
    setWelcome(false);
    modal.removeAttribute('hidden');
    if (user) {
      showView('authLoggedIn');
      const el = document.getElementById('authUserEmail');
      if (el) el.textContent = user.email || L('Apple ile giriş');
    } else {
      showView('authLoginForm');
      const el = document.getElementById('authMsg');
      if (el) el.textContent = '';
    }
  }

  function closeModal() {
    document.getElementById('authModal')?.setAttribute('hidden', '');
    setWelcome(false);
  }

  // İlk açılış penceresi iki görünümdür: karşılama (authWelcome: ne işe yaradığı, ülke, "Hesap açmadan başla") ve
  // "Hesabım var, giriş yap" ile açılan giriş / kayıt formu ("← Geri" ile karşılamaya dönülür). İkisi de kapatılamaz.
  function setWelcome(on) {
    welcome = on;
    const title = document.getElementById('authTitle');
    if (title) title.textContent = on ? L('CashFollow\'a hoş geldin') : L('Bulut senkronizasyonu');
    document.getElementById('authClose')?.toggleAttribute('hidden', on);
    document.getElementById('authWelcomeDesc')?.toggleAttribute('hidden', !on);
    document.getElementById('authBackBtn')?.toggleAttribute('hidden', !on);
    showCountry();
  }

  // Ülke seçimi: ilk açılışta karşılamada (hesap açmadan başlayana da), kayıtta formda; ana para birimi ondan (para.js)
  let authModeNow = 'login';
  function showCountry() {
    document.getElementById('authCountry')?.toggleAttribute('hidden', authModeNow !== 'register');
    document.getElementById('authLegal')?.toggleAttribute('hidden', authModeNow !== 'register');
  }

  // Giriş yapılmamış ve hesap açmadan başlamak seçilmemişse karşılama açılır: önce ne işe yaradığı ve hesapsız yol
  function maybeWelcome() {
    if (user || hasStoredSession()) return;
    try { if (localStorage.getItem(OFFLINE_PREF)) return; } catch { return; }
    const modal = document.getElementById('authModal');
    if (!modal || !modal.hidden) return;
    setWelcome(true);
    showView('authWelcome');
    modal.removeAttribute('hidden');
  }

  // Ağ yokken süresi dolmuş oturum yenilenemez ve getSession boş döner; kayıtlı oturum varsa kullanıcı girişsiz sayılmaz
  function hasStoredSession() {
    try { return !!localStorage.getItem(db.auth.storageKey); } catch { return false; }
  }

  function showResetForm() {
    document.getElementById('authModal')?.removeAttribute('hidden');
    showView('authResetForm');
  }

  // E-postadaki bağlantı (supabase/eposta-sablonlari): cashfollow.app/?token_hash=…&type=…
  // Bağlantı Supabase'in adresine değil uygulamaya gelir (gönderenle aynı alan adı; spam filtreleri ve önceden tıklayan
  // e-posta tarayıcıları için). Doğrulanınca oturum açılır; şifre sıfırlamada yeni şifre formu çıkar.
  async function handleEmailLink() {
    const params = new URLSearchParams(location.search);
    const tokenHash = params.get('token_hash'), type = params.get('type');
    if (!tokenHash || !type) return;
    params.delete('token_hash');
    params.delete('type');
    const rest = params.toString();
    history.replaceState(null, '', location.pathname + (rest ? '?' + rest : '') + location.hash);

    const { error } = await db.auth.verifyOtp({ token_hash: tokenHash, type });
    if (error) {
      showView('authLoginForm');
      document.getElementById('authModal')?.removeAttribute('hidden');
      const msg = document.getElementById('authMsg');
      if (msg) {
        msg.textContent = '⚠ ' + (type === 'recovery'
          ? L('Bağlantının süresi dolmuş ya da daha önce kullanılmış. "Şifremi unuttum" ile yenisini iste.')
          : L('Bağlantının süresi dolmuş ya da daha önce kullanılmış. Hesabın zaten doğrulanmış olabilir; giriş yapmayı dene.'));
        msg.style.color = 'var(--expense)';
      }
    } else if (type === 'recovery') {
      showResetForm();
    } else if (typeof window.toast === 'function') {
      window.toast(type === 'email_change' ? L('E-posta adresin güncellendi') : L('E-posta adresin doğrulandı'));
    }
  }

  // ── Public API ──────────────────────────────────────────────────────────────
  // callbacks.getState(userId): ekrandaki veri o kullanıcınınsa veri, değilse null
  // callbacks.onRemoteData(veri): başka cihazdan / asistandan gelenler işlenmiş yeni veri
  window.syncInit = function (callbacks) {
    getStateCb = callbacks.getState;
    onRemoteDataCb = callbacks.onRemoteData;
    onSyncedCb = callbacks.onSynced;
    if (!enabled()) { renderBtn(null); return; }

    db = window.supabase.createClient(window.SUPABASE_URL, window.SUPABASE_ANON_KEY);

    handleEmailLink().then(() => db.auth.getSession()).then(({ data }) => {
      user = data.session?.user ?? null;
      renderBtn(user);
      if (user) { refresh(); watchInbox(); watchData(); }
      else maybeWelcome();
    });
    window.addEventListener('online', () => window.syncRefresh());

    db.auth.onAuthStateChange((event, session) => {
      user = session?.user ?? null;
      window.CF_USER_ID = user?.id || null;
      renderBtn(user);
      if (event === 'SIGNED_IN' || event === 'PASSWORD_RECOVERY') {
        // Giriş formu ya da karşılama açıksa pencere kapanır (başka sekmede giriş yapıldıysa karşılama da)
        if (event === 'SIGNED_IN' && (welcome || !document.getElementById('authLoginForm')?.hidden)) closeModal();
        // Aynı oturum için bir kez: SIGNED_IN sekme öne gelince de gelir, şifre sıfırlama bağlantısı yalnızca PASSWORD_RECOVERY verir
        if (loginFor !== user.id) {
          loginFor = user.id;
          if (typeof window.onAuthLogin === 'function') window.onAuthLogin(user.id);
          refresh();
          watchInbox();
          watchData();
          syncZone();
          window.Analitik?.identify(user.id);
          window.Analitik?.event('signed_in');
        }
      }
      if (event === 'SIGNED_OUT') {
        loginFor = null;
        window.Analitik?.event('signed_out');
        window.Analitik?.reset();
        unwatchInbox();
        unwatchData();
        if (typeof window.onAuthLogout === 'function') window.onAuthLogout();
      }
      if (event === 'PASSWORD_RECOVERY') showResetForm();
    });
  };

  window.syncSchedulePush = function () {
    if (!db || !user) return;
    clearTimeout(pushTimer);
    pushTimer = setTimeout(() => run(push), 1500);
  };

  window.syncPushNow = function () {
    if (!db || !user) return;
    clearTimeout(pushTimer);
    return run(push);
  };

  window.syncGetUser = function () { return user; };
  window.syncOpenAuth = function () { openModal(); };

  // Cihazın saat dilimi hesaba yazılır (user_metadata.tz): asistan "bugün"ü kullanıcının saatine göre hesaplar
  async function syncZone() {
    let tz = null;
    try { tz = Intl.DateTimeFormat().resolvedOptions().timeZone; } catch {}
    if (!db || !user || !tz || user.user_metadata?.tz === tz) return;
    try {
      const { data } = await db.auth.updateUser({ data: { tz } });
      if (data?.user) user = data.user;
    } catch {}
  }

  // Hesabın ülkesi (user_metadata.country): web, iPhone ve asistan aynı para birimini kullanır
  window.syncSetCountry = async function (country) {
    if (!db || !user) return;
    const { data, error } = await db.auth.updateUser({ data: { country } });
    if (error) throw error;
    user = data.user ?? user;
  };

  // Sitenin sunucu uçları için (ör. /api/kategori) oturum anahtarı; girişsizse null
  window.syncAccessToken = async function () {
    if (!db || !user) return null;
    const { data } = await db.auth.getSession();
    return data?.session?.access_token ?? null;
  };

  // Bu cihazda hesabın verisi en az bir kez çekildi mi
  window.syncPulled = function () { return !!(user && loadMeta(user.id)); };

  // Uygulama öne gelince: başka cihazdaki değişiklikler ve yeni e-postalar
  window.syncRefresh = function () {
    if (db && user) return refresh();
  };

  // ── E-postadan harcama (supabase/eposta.sql) ────────────────────────────────
  // İşlenmemiş e-postalar; tablo yoksa ya da hata olursa null
  window.syncInboxFetch = async function () {
    if (!db || !user) return null;
    const { data, error } = await db.from('inbox_messages')
      .select('id, sender, subject, body, received_at')
      .is('processed_at', null)
      .order('received_at')
      .limit(50);
    return error ? null : data;
  };

  // E-postaları işlendi olarak işaretler ve işaretlenenlerin id'lerini döndürür.
  // Başka bir cihaz aynı e-postayı önce işlediyse o id dönmez — harcama iki kez eklenmez.
  window.syncInboxClaim = async function (ids) {
    if (!db || !user || !ids.length) return [];
    const { data, error } = await db.from('inbox_messages')
      .update({ processed_at: new Date().toISOString() })
      .in('id', ids)
      .is('processed_at', null)
      .select('id');
    return error ? [] : data.map(r => r.id);
  };

  // Gelen son e-posta (işlenmiş olsa da): kurulum çalışıyor mu; yoksa null, okunamazsa undefined
  window.syncInboxLatest = async function () {
    if (!db || !user) return undefined;
    const { data, error } = await db.from('inbox_messages')
      .select('id, sender, subject, body, received_at, processed_at')
      .order('received_at', { ascending: false })
      .limit(1);
    return error ? undefined : data[0] ?? null;
  };

  // Kullanıcının e-posta adresi ("<address>@INBOX_DOMAIN"); yoksa (ya da renew ile) yenisi oluşturulur
  window.syncInboxAddress = async function (renew) {
    if (!db || !user) return null;
    if (renew) {
      const { error } = await db.from('inbox_addresses').delete().eq('user_id', user.id);
      if (error) throw error;
    } else {
      const { data, error } = await db.from('inbox_addresses').select('address').eq('user_id', user.id).maybeSingle();
      if (error) throw error;
      if (data) return data.address;
    }
    const { data, error } = await db.from('inbox_addresses').insert({ user_id: user.id }).select('address').single();
    if (error) throw error;
    return data.address;
  };

  // Uygulama açıkken gelen e-posta beklemeden işlensin
  function watchInbox() {
    unwatchInbox();
    if (!db || !user || typeof db.channel !== 'function') return;
    // Banka e-postaları yalnızca Türkiye'de (para.js features bankEmails; ülkesi yazılmamış eski hesap Türkiye)
    const P = window.Para;
    if (P && !P.features(P.country(user.user_metadata?.country)?.code ?? P.DEFAULT_COUNTRY).bankEmails) return;
    inboxChannel = db.channel('inbox-' + user.id)
      .on('postgres_changes',
        { event: 'INSERT', schema: 'public', table: 'inbox_messages', filter: `user_id=eq.${user.id}` },
        () => { if (typeof onSyncedCb === 'function') onSyncedCb(); })
      .subscribe();
  }

  function unwatchInbox() {
    if (inboxChannel) db.removeChannel(inboxChannel);
    inboxChannel = null;
  }

  // ── Yapay zekâ asistanları (Supabase OAuth 2.1 → /mcp) ─────────────────────
  // Kullanıcının izin verdiği uygulamalar; OAuth sunucusu kapalıysa ya da hata olursa null
  window.syncOAuthGrants = async function () {
    if (!db || !user || !db.auth.oauth?.listGrants) return null;
    const { data, error } = await db.auth.oauth.listGrants();
    return error ? null : data;
  };

  // CashFollow Premium: hesabın abonelik satırı (subscriptions; tablo.js premium). Asistan bağlantısı Premium ister
  // (mcp/server.js); okunamazsa null
  window.syncPremium = async function () {
    if (!db || !user) return null;
    const { data, error } = await db.from('subscriptions').select('source,status,expires_at').maybeSingle();
    return error ? null : Tablo.premium(data);
  };

  // İzni kaldırır: uygulamanın oturumları ve yenileme token'ları geçersiz olur
  window.syncOAuthRevoke = async function (clientId) {
    const { error } = await db.auth.oauth.revokeGrant({ clientId });
    if (error) throw error;
  };

  // Asistan (MCP) ya da başka cihaz veriyi değiştirince açık uygulama beklemeden güncellensin
  // (supabase/tablolar.sql: tablolar Realtime yayınında). Kendi yazdıklarımız gelince değişiklik çıkmaz.
  function watchData() {
    unwatchData();
    if (!db || !user || typeof db.channel !== 'function') return;
    let channel = db.channel('data-' + user.id);
    for (const table of window.Tablo.TABLES) {
      channel = channel.on('postgres_changes',
        { event: '*', schema: 'public', table, filter: `user_id=eq.${user.id}` }, schedulePull);
    }
    dataChannel = channel.subscribe();
  }

  function schedulePull() {
    clearTimeout(pullTimer);
    pullTimer = setTimeout(() => run(pull), 300);
  }

  function unwatchData() {
    if (dataChannel) db.removeChannel(dataChannel);
    dataChannel = null;
  }

  // ── Internal ────────────────────────────────────────────────────────────────
  // Önce uzak veri çekilir (ve bekleyen değişiklikler yazılır), sonra e-postalar işlenir: harcama güncel verinin
  // üstüne eklensin
  // onSynced(pulled): pulled, uzak veri bu sefer gerçekten çekildiyse true (çekilemediyse uzaktaki değerler henüz bilinmez)
  async function refresh() {
    let pulled = false;
    await run(async uid => { await pull(uid); pulled = true; await push(uid); });
    if (typeof onSyncedCb === 'function') onSyncedCb(pulled);
  }

  // ── Veri: kişiler, kartlar, harcamalar (supabase/tablolar.sql, tablo.js) ──────
  // Her kayıt ayrı bir satırdır; yalnızca değişenler yazılır. Kullanıcıya özel saklananlar:
  //   base   tablo → id → son eşitlenen satır (yerel değişiklikler buna göre bulunur)
  //   cursor tablo → okunan son updated_at (sonraki okuma oradan devam eder)
  // Hiç eşitlenmemiş cihazda tablolarda veri varsa o esastır; tablolar boşsa yerel veri yazılır.
  const PAGE = 1000;        // PostgREST'in bir cevapta döndürdüğü en fazla satır
  const BATCH = 200;        // bir istekte yazılan / silinen en fazla satır
  const OVERLAP = 30000;    // imleçten bu kadar ms geriden okunur: aynı anda biten yazmalar kaçmasın
  let queue = Promise.resolve();

  const metaKey = uid => `cashflow.v1.${uid}.sync`;
  function loadMeta(uid) {
    let meta = null;
    try { meta = JSON.parse(localStorage.getItem(metaKey(uid))); } catch {}
    if (!meta?.base || !meta?.cursor) return null;
    const { SCHEMA, rekey } = window.Tablo;
    if (meta.schema !== SCHEMA) {   // önceki sürümün tabanı: yeni satır biçimine çevrilir, bütün satırlar yeniden çekilir
      meta = { base: rekey(meta.base, window.Para.homeOf(getStateCb?.(uid))), cursor: {}, schema: SCHEMA };
      try { saveMeta(uid, meta); } catch {}
    }
    return meta;
  }
  function saveMeta(uid, meta) {
    localStorage.setItem(metaKey(uid), JSON.stringify(meta));
  }

  // Eşitlemeler sırayla çalışır, aynı cihazdaki başka sekmelerle de (taban aynı anda iki yerden değişmesin);
  // hata sonraki denemeye kalır
  function run(task) {
    const uid = user?.id;
    const go = () => (db && uid && user?.id === uid && getStateCb?.(uid) ? task(uid) : null);
    queue = queue
      .then(() => (navigator.locks ? navigator.locks.request('cashfollow-sync-' + uid, go) : go()))
      .catch(err => console.warn('sync:', err?.message || err));
    return queue;
  }

  // PostgREST zamanı (mikrosaniyeli) → ms; Safari yalnızca 3 haneli kesri okur
  const time = s => Date.parse(String(s).replace(/\.(\d+)/, (_, f) => '.' + (f + '00').slice(0, 3)));

  const quote = v => `"${String(v).replace(/["\\]/g, '\\$&')}"`;

  // since'ten sonra değişen satırlar (silinenler dahil), updated_at sırasıyla
  async function fetchRows(table, uid, since) {
    const rows = [];
    for (let last = null; ;) {
      let q = db.from(table).select('*').eq('user_id', uid).order('updated_at').order('id').limit(PAGE);
      if (last) {
        const at = quote(last.updated_at);
        q = q.or(`updated_at.gt.${at},and(updated_at.eq.${at},id.gt.${quote(last.id)})`);
      } else if (since) {
        q = q.gt('updated_at', since);
      }
      const { data, error } = await q;
      if (error) throw error;
      rows.push(...data);
      if (data.length < PAGE) return rows;
      last = data[data.length - 1];
    }
  }

  async function pull(uid) {
    const { TABLES, toState, baseOf, merge, stale } = window.Tablo;
    let meta = loadMeta(uid);
    // Ekrandaki veri boşken taban doluysa taban geçersizdir: hiç eşitlenmemiş cihaz gibi bütün satırlar baştan çekilir
    const current = getStateCb(uid);
    if (meta && current && stale(current, meta.base)) meta = null;
    const rows = {};
    for (const t of TABLES) {
      const at = meta?.cursor[t];
      rows[t] = await fetchRows(t, uid, at && new Date(time(at) - OVERLAP).toISOString());
    }
    let state = getStateCb(uid);
    if (!state || user?.id !== uid) return;   // bu arada çıkış yapıldı

    let base, changed = false;
    if (!meta && TABLES.some(t => rows[t].length)) {
      const home = window.Para.homeOf(state);   // ana para birimi (harcamada boş varlık)
      state = { ...state, ...toState(rows, home) };
      base = baseOf(rows, home);
      changed = true;
    } else {
      base = meta?.base || {};
      for (const t of TABLES) {
        const out = merge(state, base, t, rows[t]);
        ({ state, base } = out);
        changed = changed || out.changed;
      }
    }
    const cursor = { ...meta?.cursor };
    for (const t of TABLES) {
      for (const r of rows[t]) {
        if (!cursor[t] || time(r.updated_at) > time(cursor[t])) cursor[t] = r.updated_at;
      }
    }
    saveMeta(uid, { base, cursor, schema: window.Tablo.SCHEMA });
    if (changed && typeof onRemoteDataCb === 'function') onRemoteDataCb(state);
  }

  async function push(uid) {
    const { TABLES, changes } = window.Tablo;
    if (!loadMeta(uid)) await pull(uid);
    const meta = loadMeta(uid);
    const state = getStateCb(uid);
    if (!meta || !state) return;
    // Boş ekran tabandaki her kaydı silinmiş gösterir: silme yazılmaz, veri tablolardan yeniden alınır (pull)
    if (window.Tablo.stale(state, meta.base)) { await pull(uid); return; }
    const plan = changes(state, meta.base);
    const commit = (t, list, fn) => {
      const known = meta.base[t] = { ...meta.base[t] };
      for (const x of list) fn(known, x);
      saveMeta(uid, meta);
    };

    for (const t of TABLES) {
      const list = plan[t].upsert;
      for (let i = 0; i < list.length; i += BATCH) {
        const part = list.slice(i, i + BATCH);
        const { error } = await db.from(t)
          .upsert(part.map(x => ({ ...x.row, user_id: uid, deleted_at: null })), { onConflict: 'user_id,id' });
        if (error) throw error;
        commit(t, part, (known, x) => { known[x.id] = x.key; });
      }
    }
    // Silinenler: önce harcamalar, sonra kartlar ve kişiler
    const deletedAt = new Date().toISOString();
    for (const t of [...TABLES].reverse()) {
      const ids = plan[t].delete;
      for (let i = 0; i < ids.length; i += BATCH) {
        const part = ids.slice(i, i + BATCH);
        const { error } = await db.from(t).update({ deleted_at: deletedAt }).eq('user_id', uid).in('id', part);
        if (error) throw error;
        commit(t, part, (known, id) => { delete known[id]; });
      }
    }
  }

  function renderBtn(u) {
    window.onAuthUser?.(u);   // app.js: Premium durumu bu kullanıcıya göre (oturum belli olunca ve her değişince)
    const btn = document.getElementById('authBtn');
    if (!btn) return;
    if (!enabled()) { btn.style.display = 'none'; return; }
    btn.style.display = '';
    // Apple ile açılan hesapta e-posta olmayabilir
    btn.textContent = u ? ('☁ ' + (u.email ? u.email.split('@')[0] : L('Hesap'))) : L('☁ Giriş');
    btn.title = u ? (u.email || L('Apple ile giriş')) : L('Cloud sync için giriş yap');
    btn.classList.toggle('auth-active', !!u);
    document.getElementById('offlineNote')?.toggleAttribute('hidden', !!u || hasStoredSession());
  }

  // ── Event wiring ────────────────────────────────────────────────────────────
  document.addEventListener('DOMContentLoaded', () => {
    let authMode = 'login';

    document.getElementById('authBtn')?.addEventListener('click', openModal);
    document.getElementById('authOverlay')?.addEventListener('click', () => { if (!welcome) closeModal(); });
    document.getElementById('authClose')?.addEventListener('click', closeModal);
    document.getElementById('offlineLoginBtn')?.addEventListener('click', openModal);
    // Hesap açmadan başla: ülke cihaza yazılır, pencere kapanır; Özet'te "Başlarken" karşılar (app.js)
    document.getElementById('authOfflineBtn')?.addEventListener('click', () => {
      try { localStorage.setItem(OFFLINE_PREF, '1'); } catch {}
      const country = document.getElementById('welcomeCountry')?.value;
      if (country) window.setCountry?.(country);
      window.Analitik?.event('started_without_account', { country: country || 'TR', source: 'welcome' });
      closeModal();
    });
    // Hesabım var: giriş / kayıt formu; karşılamada seçilen ülke kayıt formuna taşınır
    document.getElementById('authHaveBtn')?.addEventListener('click', () => {
      const country = document.getElementById('welcomeCountry')?.value;
      const select = document.getElementById('authCountry');
      if (country && select) select.value = country;
      showView('authLoginForm');
      document.getElementById('authEmail')?.focus();
    });
    document.getElementById('authBackBtn')?.addEventListener('click', () => showView('authWelcome'));

    // Apple ile giriş (apple-giris.js): Apple'dan /oauth/consent'e dönülür, oturum açılınca buraya. Yeni hesabın ülkesi
    // kayıt formundaki ülkeden. Hata olursa ?apple=hata ile dönülür: pencere hata yazısıyla açılır.
    const appleBox = document.getElementById('authAppleBox');
    if (appleBox) appleBox.hidden = !enabled() || !window.AppleGiris?.ready();
    document.getElementById('authAppleBtn')?.addEventListener('click', e => {
      e.currentTarget.disabled = true;
      window.Analitik?.event('apple_sign_in_started', { source: 'web' });
      const country = document.getElementById('authCountry')?.value || document.getElementById('welcomeCountry')?.value || 'TR';
      window.AppleGiris.start({ next: '/', country }).catch(() => { e.currentTarget.disabled = false; });
    });
    const params = new URLSearchParams(location.search);
    if (params.get('apple') === 'hata') {
      params.delete('apple');
      history.replaceState(null, '', location.pathname + (params.size ? '?' + params : '') + location.hash);
      setTimeout(() => {
        openModal();
        showView('authLoginForm');
        authMessage(L('Apple ile giriş yapılamadı.'), false);
      }, 0);
    }

    // Giriş / Kayıt tabs
    document.querySelectorAll('.auth-tab').forEach(tab => {
      tab.addEventListener('click', () => {
        authMode = tab.dataset.tab;
        authModeNow = authMode;
        showCountry();
        document.querySelectorAll('.auth-tab').forEach(t => t.classList.toggle('active', t === tab));
        document.getElementById('authSubmitBtn').textContent = authMode === 'login' ? L('Giriş Yap') : L('Kayıt Ol');
        document.getElementById('authPassword').autocomplete = authMode === 'login' ? 'current-password' : 'new-password';
        const m = document.getElementById('authMsg'); if (m) m.textContent = '';
        showResend(null);
      });
    });

    // Doğrulanmamış hesap: doğrulama e-postası yeniden gönderilebilir (Supabase aynı adrese 60 sn'de bir izin verir)
    let resendEmail = null;
    function showResend(email) {
      resendEmail = email;
      document.getElementById('resendBtn')?.toggleAttribute('hidden', !email);
    }
    function authMessage(text, ok) {
      const msgEl = document.getElementById('authMsg');
      msgEl.textContent = (ok ? '✓ ' : '⚠ ') + text;
      msgEl.style.color = ok ? 'var(--income)' : 'var(--expense)';
    }

    document.getElementById('resendBtn')?.addEventListener('click', async e => {
      if (!db || !resendEmail) return;
      const btn = e.currentTarget;
      btn.disabled = true;
      const { error } = await db.auth.resend({ type: 'signup', email: resendEmail, options: { emailRedirectTo: window.location.origin } });
      if (error) {
        btn.disabled = false;
        authMessage(error.status === 429 ? L('Biraz bekleyip yeniden dene.') : error.message, false);
        return;
      }
      authMessage(L('Doğrulama e-postası yeniden gönderildi. Gelmezse gereksiz / spam klasörüne de bak.'), true);
      setTimeout(() => { btn.disabled = false; }, 60000);
    });

    // Giriş / Kayıt form
    document.getElementById('authForm')?.addEventListener('submit', async e => {
      e.preventDefault();
      if (!db) return;
      const email    = document.getElementById('authEmail').value.trim();
      const password = document.getElementById('authPassword').value;
      const btn = e.submitter;
      btn.disabled = true; btn.textContent = '…';

      const { data, error } = authMode === 'login'
        ? await db.auth.signInWithPassword({ email, password })
        : await db.auth.signUp({ email, password, options: { emailRedirectTo: window.location.origin,
          // lang: giriş e-postalarının dili; sayfanın dili (dil-sayfa.js; şablonlar "tr" dışındaki dillere İngilizce)
          data: { country: document.getElementById('authCountry')?.value || 'TR', lang: window.Dil.lang } } });

      btn.disabled = false;
      btn.textContent = authMode === 'login' ? L('Giriş Yap') : L('Kayıt Ol');
      showResend(null);
      if (authMode !== 'login' && !error) window.Analitik?.event('account_created', { country: document.getElementById('authCountry')?.value || 'TR' });

      if (error?.code === 'email_not_confirmed' || error?.message === 'Email not confirmed') {
        authMessage(L('E-posta adresin henüz doğrulanmadı. E-postana gelen bağlantıya tıkla.'), false);
        showResend(email);
      } else if (error) {
        authMessage(error.message === 'Invalid login credentials' ? L('E-posta veya şifre hatalı.') : error.message, false);
      } else if (authMode === 'register' && data.user && !data.user.identities?.length) {
        // Adres zaten kayıtlı: Supabase bunu belli etmemek için başarılı döner ama e-posta göndermez
        authMessage(L('Bu e-postayla zaten bir hesap var. Giriş Yap sekmesinden gir; şifreni hatırlamıyorsan "Şifremi unuttum".'), false);
      } else if (authMode === 'register') {
        if (data.session) { authMessage(L('Kayıt olundu!'), true); return; }
        authMessage(L('Kayıt olundu! E-postana gelen bağlantıyla hesabını doğrula. Gelmezse gereksiz / spam klasörüne de bak.'), true);
        showResend(email);
      } else {
        closeModal();
      }
    });

    // Şifremi unuttum
    document.getElementById('forgotBtn')?.addEventListener('click', () => {
      const email = document.getElementById('authEmail')?.value || '';
      const fi = document.getElementById('forgotEmail'); if (fi) fi.value = email;
      const fm = document.getElementById('forgotMsg');  if (fm) fm.textContent = '';
      showView('authForgotForm');
    });
    document.getElementById('backToLoginBtn')?.addEventListener('click', () => showView('authLoginForm'));

    document.getElementById('forgotForm')?.addEventListener('submit', async e => {
      e.preventDefault();
      if (!db) return;
      const email = document.getElementById('forgotEmail').value.trim();
      const btn = e.submitter;
      btn.disabled = true; btn.textContent = '…';
      const { error } = await db.auth.resetPasswordForEmail(email, {
        redirectTo: window.location.origin,
      });
      btn.disabled = false; btn.textContent = L('Link gönder');
      const msgEl = document.getElementById('forgotMsg');
      msgEl.textContent = error ? '⚠ ' + error.message : L('✓ Link gönderildi — e-postanı kontrol et.');
      msgEl.style.color = error ? 'var(--expense)' : 'var(--income)';
    });

    // Yeni şifre belirle
    document.getElementById('resetForm')?.addEventListener('submit', async e => {
      e.preventDefault();
      if (!db) return;
      const password = document.getElementById('newPassword').value;
      const btn = e.submitter;
      btn.disabled = true; btn.textContent = '…';
      const { error } = await db.auth.updateUser({ password });
      btn.disabled = false; btn.textContent = L('Şifreyi güncelle');
      const msgEl = document.getElementById('resetMsg');
      if (error) {
        msgEl.textContent = '⚠ ' + error.message;
        msgEl.style.color = 'var(--expense)';
      } else {
        msgEl.textContent = L('✓ Şifre güncellendi!');
        msgEl.style.color = 'var(--income)';
        setTimeout(closeModal, 1200);
      }
    });

    // Çıkış
    document.getElementById('authLogoutBtn')?.addEventListener('click', async () => {
      await db?.auth.signOut();
      closeModal();
    });

    // Hesabı sil: hesap ve bütün verisi buluttan (delete_my_account; tablolar hesaba "on delete cascade" bağlı) ve bu
    // tarayıcıdan silinir
    document.getElementById('authDeleteBtn')?.addEventListener('click', async () => {
      if (!db || !user) return;
      if (!confirm(L('Hesabın ve bütün verilerin (kartlar, harcamalar, varlıklar, borçlar) kalıcı olarak silinsin mi? Geri alınamaz.'))) return;
      const msg = document.getElementById('authDeleteMsg');
      const uid = user.id;
      const { error } = await db.rpc('delete_my_account');
      if (error) {
        if (msg) { msg.hidden = false; msg.style.color = 'var(--expense)'; msg.textContent = L('Hesap silinemedi: {0}', error.message); }
        return;
      }
      try {
        localStorage.removeItem(metaKey(uid));
        localStorage.removeItem('cashflow.v1.' + uid);
      } catch {}
      await db.auth.signOut({ scope: 'local' });
      closeModal();
    });
  });
})();

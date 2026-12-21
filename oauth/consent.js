// ---------- Yapay zekâ uygulamasına erişim izni (Supabase OAuth 2.1) ----------
// MCP istemcisi kullanıcıyı Supabase'in yetkilendirme adresine yollar; Supabase de buraya
// ?authorization_id=… ile yönlendirir. Kullanıcı giriş yapıp izin verince istemciye kod ile dönülür.
// Giriş: e-posta + şifre ya da Apple ile (iPhone'da Apple ile açılan hesabın şifresi yoktur). Apple kimlik belirtecini
// verir, Supabase'e signInWithIdToken ile geçer (gizli anahtar gerekmez; Supabase belirtecin alıcısını Apple istemci
// kimlikleriyle denetler). İstemci kimliği web'in Services ID'si: config.js →
// APPLE_WEB_CLIENT_ID; boşsa düğme görünmez. Kurulum: SETUP.md → Apple ile giriş.
(function () {
  const $ = id => document.getElementById(id);
  const VIEWS = ["consentLoading", "consentLogin", "consentAsk", "consentError"];
  let authorizationId = new URLSearchParams(location.search).get("authorization_id");
  let db = null;

  function show(id) {
    for (const v of VIEWS) $(v).hidden = v !== id;
  }

  function showError(message) {
    $("consentErrorMsg").textContent = message;
    show("consentError");
  }

  function loginError(text) {
    const msg = $("consentLoginMsg");
    msg.textContent = text ? "⚠ " + text : "";
    msg.style.color = "var(--expense)";
  }

  // ── Apple ile giriş ──
  // Açılır pencere yerine aynı sekmede yönlendirme: yapay zekâ uygulamalarının giriş penceresi (ör. iPhone'daki
  // ASWebAuthenticationSession) açılır pencereye izin vermeyebilir. Kapsam istenmez, böylece Apple belirteci adresin
  // #… kısmıyla döner (e-posta / ad istenince yalnızca form_post olur, o da sunucu ister); hesap Apple kimliğiyle
  // (sub) bulunur. Apple'ın dönüş adresi sorgu taşıyamaz (Services ID'de kayıtlı olanla birebir): authorization_id,
  // state ve nonce sessionStorage'da bekler.
  const APPLE_KEY = "cf.consent.apple";

  function hex(bytes) { return Array.from(bytes, b => b.toString(16).padStart(2, "0")).join(""); }

  async function signInWithApple() {
    $("consentApple").disabled = true;
    const raw = hex(crypto.getRandomValues(new Uint8Array(32)));
    // Apple'a nonce'un SHA-256'sı gider, Supabase'e kendisi (Supabase ikisini karşılaştırır)
    const hashed = hex(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(raw))));
    const state = hex(crypto.getRandomValues(new Uint8Array(16)));
    sessionStorage.setItem(APPLE_KEY, JSON.stringify({ authorizationId, state, nonce: raw }));
    const q = new URLSearchParams({
      client_id: window.APPLE_WEB_CLIENT_ID,
      redirect_uri: location.origin + "/oauth/consent",   // Services ID'de kayıtlı (Cloudflare .html'siz sunar)
      response_type: "code id_token",
      response_mode: "fragment",
      state,
      nonce: hashed,
    });
    location.assign("https://appleid.apple.com/auth/authorize?" + q);
  }

  // Apple'dan dönüş: { authorizationId, error? } ya da null (dönüş değil). Belirteç Supabase'e verilir.
  async function appleReturn() {
    const hash = new URLSearchParams(location.hash.slice(1));
    if (!hash.has("state")) return null;
    let saved = null;
    try { saved = JSON.parse(sessionStorage.getItem(APPLE_KEY)); } catch {}
    sessionStorage.removeItem(APPLE_KEY);
    if (!saved || saved.state !== hash.get("state")) return { authorizationId: null };
    // Adres eski haline: yenilemede belirteç yeniden kullanılmasın
    history.replaceState(null, "", location.pathname + "?authorization_id=" + encodeURIComponent(saved.authorizationId));
    const token = hash.get("id_token");
    if (!token) {
      return { authorizationId: saved.authorizationId, error: hash.get("error") === "user_cancelled_authorize" ? "" : "Apple ile giriş yapılamadı. Yeniden dene." };
    }
    const { error } = await db.auth.signInWithIdToken({ provider: "apple", token, nonce: saved.nonce });
    return { authorizationId: saved.authorizationId, error: error ? "Apple ile giriş yapılamadı: " + error.message : null };
  }

  function hostOf(uri) {
    try { return new URL(uri).host || uri; } catch { return uri || "—"; }
  }

  async function loadDetails() {
    show("consentLoading");
    const { data, error } = await db.auth.oauth.getAuthorizationDetails(authorizationId);
    if (error || !data) {
      showError(error?.message === "Auth session missing!" ? "Oturum bulunamadı, yeniden giriş yap." : "İstek geçersiz ya da süresi dolmuş. Bağlantıyı yapay zekâ uygulamasından yeniden başlat.");
      return;
    }
    // Daha önce izin verilmiş: istemciye doğrudan dönülür
    if (!data.authorization_id && data.redirect_url) { location.assign(data.redirect_url); return; }
    $("consentClient").textContent = data.client?.name || "Bir uygulama";
    $("consentEmail").textContent = data.user?.email || "";
    $("consentRedirect").textContent = hostOf(data.redirect_uri);
    show("consentAsk");
  }

  async function decide(approve) {
    for (const b of [$("consentApprove"), $("consentDeny")]) b.disabled = true;
    const fn = approve ? db.auth.oauth.approveAuthorization : db.auth.oauth.denyAuthorization;
    const { data, error } = await fn.call(db.auth.oauth, authorizationId, { skipBrowserRedirect: true });
    if (error || !data?.redirect_url) {
      showError(error?.message || "İzin kaydedilemedi. Yeniden dene.");
      return;
    }
    location.assign(data.redirect_url);
  }

  async function start() {
    if (!window.SUPABASE_URL || !window.SUPABASE_ANON_KEY || !window.supabase) { showError("Bulut hesabı bu kurulumda kapalı."); return; }
    // Adresin #… kısmı Apple'ın dönüşüdür, Supabase'in değil
    db = window.supabase.createClient(window.SUPABASE_URL, window.SUPABASE_ANON_KEY, { auth: { detectSessionInUrl: false } });
    const apple = await appleReturn();
    if (apple) authorizationId = apple.authorizationId;
    if (!authorizationId) { showError("Yetkilendirme isteği bulunamadı. Bağlantıyı yapay zekâ uygulamasından başlat."); return; }
    if (!db.auth.oauth?.getAuthorizationDetails) { showError("Tarayıcı kitaplığı güncel değil; sayfayı yenile."); return; }
    $("consentAppleBox").hidden = !window.APPLE_WEB_CLIENT_ID;
    const { data } = await db.auth.getSession();
    if (data.session) await loadDetails();
    else {
      show("consentLogin");
      if (apple?.error) loginError(apple.error);
    }
  }

  $("consentLoginForm").addEventListener("submit", async e => {
    e.preventDefault();
    const btn = e.submitter;
    btn.disabled = true;
    const { error } = await db.auth.signInWithPassword({
      email: $("consentEmailInput").value.trim(),
      password: $("consentPassword").value,
    });
    btn.disabled = false;
    if (error) {
      loginError(error.message === "Invalid login credentials" ? "E-posta veya şifre hatalı." : error.message);
      return;
    }
    await loadDetails();
  });

  $("consentApple").addEventListener("click", () => signInWithApple());
  $("consentApprove").addEventListener("click", () => decide(true));
  $("consentDeny").addEventListener("click", () => decide(false));
  $("consentSwitch").addEventListener("click", async () => {
    await db.auth.signOut();
    show("consentLogin");
  });

  start().catch(() => showError("Beklenmeyen bir hata oldu. Sayfayı yenile."));
})();

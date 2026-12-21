// ---------- Yapay zekâ uygulamasına erişim izni (Supabase OAuth 2.1) ----------
// MCP istemcisi kullanıcıyı Supabase'in yetkilendirme adresine yollar; Supabase de buraya
// ?authorization_id=… ile yönlendirir. Kullanıcı giriş yapıp izin verince istemciye kod ile dönülür.
// Giriş: e-posta + şifre ya da Apple ile (iPhone'da Apple ile açılan hesabın şifresi yoktur; apple-giris.js).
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

  // ── Apple ile giriş (apple-giris.js) ──
  // Apple'ın tek dönüş adresi bu sayfa: sitenin giriş penceresinden başlayan Apple girişi de buraya döner (next), oturum
  // açılınca oraya gidilir.
  function signInWithApple() {
    $("consentApple").disabled = true;
    window.AppleGiris.start({ authorizationId }).catch(() => { $("consentApple").disabled = false; });
  }

  // Apple'dan dönüş: { authorizationId, error? } ya da null (dönüş değil). Siteye dönülecekse sayfa oraya gider.
  async function appleReturn() {
    const ret = window.AppleGiris?.takeReturn();
    if (!ret) return null;
    if (!ret.saved) return { authorizationId: null };
    const { error } = await window.AppleGiris.signIn(db, ret);
    if (ret.saved.next) {
      // Yeni açılan hesabın ülkesi sitede seçili ülkeden (e-postayla kayıttaki gibi)
      if (!error && ret.token && ret.saved.country) {
        const { data } = await db.auth.getUser();
        if (data?.user && !data.user.user_metadata?.country) await db.auth.updateUser({ data: { country: ret.saved.country } });
      }
      const next = new URL(ret.saved.next, location.origin);
      if (error) next.searchParams.set("apple", "hata");
      location.replace(next.origin === location.origin ? next.href : "/");
      return { redirecting: true };
    }
    if (ret.saved.authorizationId) history.replaceState(null, "", location.pathname + "?authorization_id=" + encodeURIComponent(ret.saved.authorizationId));
    return { authorizationId: ret.saved.authorizationId, error: error ? "Apple ile giriş yapılamadı" + (error.message !== "apple" ? ": " + error.message : ". Yeniden dene.") : null };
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
    if (apple?.redirecting) return;
    if (apple) authorizationId = apple.authorizationId;
    if (!authorizationId) { showError("Yetkilendirme isteği bulunamadı. Bağlantıyı yapay zekâ uygulamasından başlat."); return; }
    if (!db.auth.oauth?.getAuthorizationDetails) { showError("Tarayıcı kitaplığı güncel değil; sayfayı yenile."); return; }
    $("consentAppleBox").hidden = !window.AppleGiris?.ready();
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

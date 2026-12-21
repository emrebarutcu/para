// ---------- Apple ile giriş (web) ----------
// iPhone'da Apple ile açılan hesabın şifresi yoktur; web'de de aynı Apple kimliğiyle girilir. Apple'ın yetkilendirme
// sayfasına aynı sekmede gidilir (açılır pencere değil: yapay zekâ uygulamalarının giriş penceresi, ör. iPhone'daki
// ASWebAuthenticationSession, izin vermeyebilir). Kapsam istenmez, böylece belirteç adresin #… kısmıyla döner (e-posta /
// ad istenince yalnızca form_post olur, o da sunucu ister); hesap Apple kimliğiyle (sub) bulunur. Belirteç Supabase'e
// signInWithIdToken ile verilir (gizli anahtar gerekmez; Supabase alıcıyı Apple istemci kimlikleriyle denetler).
// İstemci kimliği web'in Services ID'si (config.js → APPLE_WEB_CLIENT_ID; boşsa düğmeler görünmez). Apple'ın dönüş adresi
// Services ID'de kayıtlı tek adrestir ve sorgu taşıyamaz: /oauth/consent. Dönüş orada işlenir (oauth/consent.js); nereye
// dönüleceği, state ve nonce sessionStorage'da bekler. Kurulum: SETUP.md → Apple ile giriş.
(function (root) {
  const KEY = "cf.apple";
  const RETURN_PATH = "/oauth/consent";

  const hex = bytes => Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
  const ready = () => !!root.APPLE_WEB_CLIENT_ID;

  // Apple'a gider. extra: dönüşte geri verilir ({ authorizationId } ya da { next: "/", country })
  async function start(extra) {
    const raw = hex(crypto.getRandomValues(new Uint8Array(32)));
    // Apple'a nonce'un SHA-256'sı gider, Supabase'e kendisi (Supabase ikisini karşılaştırır)
    const hashed = hex(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(raw))));
    const state = hex(crypto.getRandomValues(new Uint8Array(16)));
    sessionStorage.setItem(KEY, JSON.stringify({ ...extra, state, nonce: raw }));
    const q = new URLSearchParams({
      client_id: root.APPLE_WEB_CLIENT_ID,
      redirect_uri: location.origin + RETURN_PATH,
      response_type: "code id_token",
      response_mode: "fragment",
      state,
      nonce: hashed,
    });
    location.assign("https://appleid.apple.com/auth/authorize?" + q);
  }

  // Apple'dan dönüş mü? null: değil. Değilse { saved, token, cancelled }: saved start'a verilen extra (state tutmadıysa null).
  // Adresin #… kısmı silinir (yenilemede belirteç yeniden kullanılmasın).
  function takeReturn() {
    const hash = new URLSearchParams(location.hash.slice(1));
    if (!hash.has("state")) return null;
    let saved = null;
    try { saved = JSON.parse(sessionStorage.getItem(KEY)); } catch {}
    sessionStorage.removeItem(KEY);
    history.replaceState(null, "", location.pathname + location.search);
    if (!saved || saved.state !== hash.get("state")) return { saved: null };
    const { state, nonce, ...extra } = saved;
    return { saved: extra, nonce, token: hash.get("id_token"), cancelled: hash.get("error") === "user_cancelled_authorize" };
  }

  // Belirteçle Supabase oturumu: { error }
  async function signIn(db, ret) {
    if (!ret.token) return { error: ret.cancelled ? null : new Error("apple") };
    const { error } = await db.auth.signInWithIdToken({ provider: "apple", token: ret.token, nonce: ret.nonce });
    return { error };
  }

  root.AppleGiris = { ready, start, takeReturn, signIn };
})(typeof window !== "undefined" ? window : globalThis);

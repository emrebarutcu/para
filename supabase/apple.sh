#!/bin/sh
# Supabase Auth'ta Apple ile girişi açar: iPhone'un yerel "Apple ile devam et"i ve web'in yapay zekâ izin sayfası
# (oauth/consent) Apple'ın kimlik belirtecini Supabase'e verir (grant_type=id_token); Supabase belirtecin alıcısını (aud)
# istemci kimlikleriyle denetler. Gizli anahtar gerekmez. İstemci kimlikleri: uygulamanın paket kimliği ve web'in Services
# ID'si (config.js → APPLE_WEB_CLIENT_ID). Var olan başka istemci kimlikleri korunur. Yeniden çalıştırılabilir. Yalnızca iki alan yazdırılır (auth ayarlarının geri
# kalanında SMTP şifresi gibi gizli değerler var).
#   SUPABASE_ACCESS_TOKEN=… sh supabase/apple.sh   (GitHub'da: Actions → Supabase SQL → dosya: supabase/apple.sh)
set -eu
: "${SUPABASE_ACCESS_TOKEN:?SUPABASE_ACCESS_TOKEN tanımlı değil}"
ref=${SUPABASE_PROJECT_REF:-bffqfhgctlgexjdyvaup}
kimlikler=${APPLE_CLIENT_IDS:-app.cashfollow.ios app.cashfollow.web}
api="https://api.supabase.com/v1/projects/$ref/config/auth"
govde=$(curl -sS --fail-with-body "$api" -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" | KIMLIKLER="$kimlikler" node -e '
let s = ""; process.stdin.on("data", d => s += d).on("end", () => {
  const c = JSON.parse(s);
  const ids = String(c.external_apple_client_id || "").split(",").map(x => x.trim()).filter(Boolean);
  for (const id of process.env.KIMLIKLER.split(/\s+/).filter(Boolean)) if (!ids.includes(id)) ids.push(id);
  process.stdout.write(JSON.stringify({ external_apple_enabled: true, external_apple_client_id: ids.join(",") }));
});')
curl -sS --fail-with-body -X PATCH "$api" -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H "Content-Type: application/json" \
  --data "$govde" | node -e '
let s = ""; process.stdin.on("data", d => s += d).on("end", () => {
  const c = JSON.parse(s);
  console.log(`Apple ile giriş: ${c.external_apple_enabled ? "açık" : "KAPALI"}, istemci kimlikleri: ${c.external_apple_client_id}`);
  if (!c.external_apple_enabled) process.exit(1);
});'

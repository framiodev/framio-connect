/**
 * Framio Connect — Zero-cost Cloudflare Workers + Durable Objects Relay & Mobile PWA
 *
 * Free tier: 100,000 requests/day ($0/month).
 * Deploy: `npx wrangler deploy` inside the `worker/` folder.
 */

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders() });
    }

    // Serve the standalone Mobile PWA at root
    if (request.method === "GET" && (url.pathname === "/" || url.pathname === "/index.html")) {
      return new Response(MOBILE_HTML, {
        headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" },
      });
    }

    if (request.method === "GET" && url.pathname === "/manifest.json") {
      return new Response(JSON.stringify({
        name: "Framio Connect Mobile",
        short_name: "Framio",
        start_url: "/",
        display: "standalone",
        background_color: "#0b1020",
        theme_color: "#0b1020",
      }), { headers: { "Content-Type": "application/manifest+json" } });
    }

    // Route /api/:deviceId/... to that device's Durable Object room
    const m = url.pathname.match(/^\/api\/([A-Za-z0-9_-]{4,32})\/(.+)$/);
    if (!m) {
      return json({ error: "not found" }, 404);
    }

    const deviceId = m[1];
    const id = env.ROOMS.idFromName(deviceId);
    const stub = env.ROOMS.get(id);
    return stub.fetch(request);
  },
};

export class DeviceRoom {
  constructor(state) {
    this.state = state;
    this.pcSecret = null;
    this.pcStatus = null;
    this.pcLastSeen = 0;
    this.queue = [];          // pending commands for PC
    this.latestFrame = null;  // ArrayBuffer (JPEG)
    this.frameSeq = 0;
    this.streamUntil = 0;     // timestamp until which PC should push frames
  }

  async fetch(request) {
    const url = new URL(request.url);
    const sub = url.pathname.replace(/^\/api\/[^/]+\//, "");
    const auth = request.headers.get("X-Framio-Key") || url.searchParams.get("k") || "";

    // ---- PC endpoints ----
    if (sub === "pc/poll" && request.method === "POST") {
      const body = await request.json().catch(() => ({}));
      if (!auth || auth.length < 4) return json({ error: "missing key" }, 401);
      this.pcSecret = auth;
      this.pcLastSeen = Date.now();
      if (body.status) this.pcStatus = body.status;

      const cmds = this.queue.splice(0, 32);
      return json({
        ok: true,
        commands: cmds,
        stream: Date.now() < this.streamUntil,
      });
    }

    if (sub === "pc/frame" && request.method === "POST") {
      if (!this.pcSecret || auth !== this.pcSecret) return json({ error: "unauthorized" }, 401);
      this.latestFrame = await request.arrayBuffer();
      this.frameSeq += 1;
      this.pcLastSeen = Date.now();
      return json({ ok: true, seq: this.frameSeq });
    }

    // ---- Phone endpoints ----
    if (!this.pcSecret) {
      return json({ error: "PC is offline or not connected to relay" }, 404);
    }
    if (auth !== this.pcSecret) {
      return json({ error: "Invalid password" }, 401);
    }

    if (sub === "phone/status" && request.method === "GET") {
      const online = Date.now() - this.pcLastSeen < 15000;
      return json({
        online,
        last_seen_ms: Date.now() - this.pcLastSeen,
        status: this.pcStatus || {},
      });
    }

    if (sub === "phone/cmd" && request.method === "POST") {
      const body = await request.json().catch(() => ({}));
      this.queue.push({ ...body, t: Date.now() });
      if (this.queue.length > 64) this.queue.shift();
      return json({ ok: true });
    }

    if (sub === "phone/frame" && request.method === "GET") {
      this.streamUntil = Date.now() + 8000;
      if (!this.latestFrame) {
        return new Response(null, { status: 204, headers: corsHeaders() });
      }
      return new Response(this.latestFrame, {
        status: 200,
        headers: {
          ...corsHeaders(),
          "Content-Type": "image/jpeg",
          "Cache-Control": "no-store",
          "X-Frame-Seq": String(this.frameSeq),
        },
      });
    }

    return json({ error: "unknown endpoint" }, 404);
  }
}

function corsHeaders() {
  return {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
    "Access-Control-Allow-Headers": "Content-Type, X-Framio-Key",
  };
}

function json(obj, status = 200) {
  return new Response(JSON.stringify(obj), {
    status,
    headers: { ...corsHeaders(), "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

const MOBILE_HTML = `<!doctype html>
<html lang="tr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
<meta name="theme-color" content="#0b1020">
<link rel="manifest" href="/manifest.json">
<title>Framio Connect — Internet Remote</title>
<style>
:root{--bg:#0b1020;--card:#131a2e;--b:rgba(255,255,255,.09);--t:#eef2ff;--m:#8b96b3;--p:#3b7bff;--teal:#2be6d2;--r:#ef4444}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--t);font-family:system-ui,-apple-system,sans-serif}
.w{max-width:680px;margin:0 auto;padding:14px}.card{background:var(--card);border:1px solid var(--b);border-radius:16px;padding:16px;margin-bottom:12px}
.top{display:flex;justify-content:space-between;align-items:center;margin-bottom:12px}
.inp{width:100%;padding:12px;border-radius:10px;border:1px solid var(--b);background:#0c1222;color:var(--t);font-size:15px;margin-bottom:8px}
.btn{border:0;border-radius:10px;padding:11px 16px;font-size:14px;font-weight:600;cursor:pointer;color:#fff;background:var(--p)}
.btn.g{background:rgba(255,255,255,.08)}.btn.sm{padding:8px 12px;font-size:13px}.btn.full{width:100%}
.grid{display:grid;grid-template-columns:1fr 1fr;gap:10px}.pbtn{text-align:left;padding:14px;border-radius:14px;border:1px solid var(--b);background:rgba(255,255,255,.04);color:var(--t);cursor:pointer}
.pbtn b{display:block;font-size:15px}.pbtn small{color:var(--m);font-size:12px}.pbtn.d{border-color:rgba(239,68,68,.4);color:#fecaca}
.tabs{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-bottom:12px}.tab{padding:11px;border-radius:12px;border:1px solid var(--b);background:var(--card);color:var(--m);font-weight:600;cursor:pointer}.tab.on{background:var(--p);color:#fff}
.pane{display:none}.pane.on{display:block}.sbox{background:#050811;border:1px solid var(--b);border-radius:12px;min-height:220px;display:flex;align-items:center;justify-content:center;overflow:hidden;touch-action:none}
.sbox img{width:100%;height:auto;display:block}.badge{font-size:12px;padding:4px 9px;border-radius:99px;background:rgba(43,230,210,.12);color:var(--teal)}
.toast{position:fixed;left:50%;bottom:20px;transform:translateX(-50%);background:#1e293b;color:#fff;padding:10px 16px;border-radius:99px;font-size:13px;border:1px solid var(--b)}
</style>
</head>
<body>
<div class="w">
  <div class="top">
    <div><b id="pcName">Framio Connect</b><div style="font-size:12px;color:var(--m)" id="pcSub">Internet Remote</div></div>
    <button id="btnOut" class="btn g sm" hidden>Çıkış</button>
  </div>
  <div id="vLogin" class="card">
    <h3 style="margin:0 0 10px">PC'ye Bağlan</h3>
    <input id="idIn" class="inp" placeholder="Cihaz ID (örn. 123456789)">
    <input id="pwIn" class="inp" type="password" placeholder="Mobil Şifre">
    <button id="btnGo" class="btn full">Bağlan</button>
    <div id="err" style="color:#fca5a5;font-size:13px;margin-top:8px" hidden></div>
  </div>
  <div id="vApp" hidden>
    <div class="tabs">
      <button class="tab on" data-t="p">Güç &amp; WoL</button>
      <button class="tab" data-t="s">Uzak Masaüstü</button>
    </div>
    <div id="tp" class="pane on">
      <div class="card">
        <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:10px">
          <b>Bu Bilgisayar</b><span id="badge" class="badge">--</span>
        </div>
        <div class="grid">
          <button class="pbtn" data-a="wake"><b>Uyandır</b><small>Ekranı anında aç</small></button>
          <button class="pbtn" data-a="standby"><b>Uzak Bekleme</b><small>Ekranı kapat, bağlı kal</small></button>
          <button class="pbtn" data-a="lock"><b>Kilitle</b><small>Oturumu kilitle</small></button>
          <button class="pbtn d" data-a="shutdown"><b>Kapat</b><small>Bilgisayarı kapat</small></button>
        </div>
      </div>
      <div class="card">
        <b style="display:block;margin-bottom:8px">WoL Bridge (Diğer PC)</b>
        <div style="display:flex;gap:8px">
          <input id="wolMac" class="inp" style="margin:0" placeholder="AA:BB:CC:DD:EE:FF">
          <button id="btnWol" class="btn">Gönder</button>
        </div>
      </div>
    </div>
    <div id="ts" class="pane">
      <div style="display:flex;gap:6px;margin-bottom:8px">
        <button id="btnSt" class="btn sm">Ekranı Başlat</button>
        <button id="btnRc" class="btn g sm">Sağ Tık</button>
        <button id="btnWin" class="btn g sm">Win</button>
        <button id="btnEsc" class="btn g sm">Esc</button>
      </div>
      <div class="sbox"><img id="img" hidden><span id="hint" style="color:var(--m);font-size:13px">Başlat'a dokunun</span></div>
    </div>
  </div>
</div>
<div id="toast" class="toast" hidden></div>
<script>
const $ = (i) => document.getElementById(i);
let devId = localStorage.getItem("f_id") || "", key = localStorage.getItem("f_pw") || "", timer = null;
const toast = (m) => { const e = $("toast"); e.textContent = m; e.hidden = false; clearTimeout(toast._t); toast._t = setTimeout(() => e.hidden = true, 2500); };
async function api(p, o = {}) {
  const r = await fetch("/api/" + encodeURIComponent(devId) + "/" + p, { ...o, headers: { "Content-Type": "application/json", "X-Framio-Key": key, ...(o.headers || {}) } });
  const d = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(d.error || "Hata");
  return d;
}
async function load() {
  const s = await api("phone/status");
  $("pcName").textContent = (s.status && s.status.name) || devId;
  const p = (s.status && s.status.power) || {};
  $("badge").textContent = (s.online ? "Çevrimiçi" : "Çevrimdışı") + (p.battery != null ? " · %" + p.battery : "");
}
$("btnGo").onclick = async () => {
  $("err").hidden = true;
  devId = $("idIn").value.replace(/\\s+/g, "");
  key = $("pwIn").value.trim();
  try {
    await load();
    localStorage.setItem("f_id", devId); localStorage.setItem("f_pw", key);
    $("vLogin").hidden = true; $("vApp").hidden = false; $("btnOut").hidden = false;
  } catch (e) { $("err").textContent = e.message; $("err").hidden = false; }
};
$("btnOut").onclick = () => { localStorage.removeItem("f_pw"); clearInterval(timer); $("vApp").hidden = true; $("btnOut").hidden = true; $("vLogin").hidden = false; };
document.querySelectorAll(".tab").forEach((b) => b.onclick = () => {
  document.querySelectorAll(".tab").forEach((x) => x.classList.toggle("on", x === b));
  document.querySelectorAll(".pane").forEach((p) => p.classList.toggle("on", p.id === "t" + b.dataset.t));
});
document.querySelectorAll(".pbtn").forEach((b) => b.onclick = async () => {
  const a = b.dataset.a;
  if ((a === "shutdown" || a === "sleep") && !confirm(a + " gönderilsin mi?")) return;
  try { await api("phone/cmd", { method: "POST", body: JSON.stringify({ type: "power", action: a }) }); toast("Gönderildi: " + a); } catch (e) { toast(e.message); }
});
$("btnWol").onclick = async () => {
  try { await api("phone/cmd", { method: "POST", body: JSON.stringify({ type: "wol", mac: $("wolMac").value.trim() }) }); toast("WoL gönderildi"); } catch (e) { toast(e.message); }
};
const sendIn = (cmd) => api("phone/cmd", { method: "POST", body: JSON.stringify({ type: "input", cmd }) }).catch(() => {});
$("btnRc").onclick = () => { sendIn("B 2 1"); sendIn("B 2 0"); };
$("btnWin").onclick = () => { sendIn("K 91 1"); sendIn("K 91 0"); };
$("btnEsc").onclick = () => { sendIn("K 27 1"); sendIn("K 27 0"); };
$("img").addEventListener("pointerdown", (e) => {
  const r = $("img").getBoundingClientRect();
  sendIn("A " + ((e.clientX - r.left) / r.width).toFixed(4) + " " + ((e.clientY - r.top) / r.height).toFixed(4));
  sendIn("B 1 1"); sendIn("B 1 0");
});
$("btnSt").onclick = () => {
  if (timer) { clearInterval(timer); timer = null; $("btnSt").textContent = "Ekranı Başlat"; return; }
  $("img").hidden = false; $("hint").hidden = true; $("btnSt").textContent = "Durdur";
  timer = setInterval(async () => {
    try {
      const r = await fetch("/api/" + encodeURIComponent(devId) + "/phone/frame?k=" + encodeURIComponent(key) + "&_=" + Date.now());
      if (r.status === 200) {
        const blob = await r.blob();
        const u = URL.createObjectURL(blob);
        if ($("img")._u) URL.revokeObjectURL($("img")._u);
        $("img").src = u; $("img")._u = u;
      }
    } catch {}
  }, 350);
};
if (devId && key) { $("idIn").value = devId; $("pwIn").value = key; $("btnGo").click(); }
</script>
</body>
</html>`;

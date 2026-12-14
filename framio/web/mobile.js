(() => {
  const $ = (id) => document.getElementById(id);
  let token = localStorage.getItem("framio_m_tok") || "";
  let streaming = false;

  function toast(msg) {
    const el = $("toast");
    el.textContent = msg;
    el.hidden = false;
    clearTimeout(toast._t);
    toast._t = setTimeout(() => { el.hidden = true; }, 2600);
  }

  async function api(path, opts = {}) {
    const headers = Object.assign({ "Content-Type": "application/json" }, opts.headers || {});
    if (token) headers["X-Mobile-Token"] = token;
    const res = await fetch(path, { ...opts, headers });
    if (res.status === 401) {
      logout();
      throw new Error("Oturum süresi doldu");
    }
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(data.error || "Hata");
    return data;
  }

  function logout() {
    token = "";
    localStorage.removeItem("framio_m_tok");
    stopStream();
    $("viewApp").hidden = true;
    $("btnLogout").hidden = true;
    $("viewLogin").hidden = false;
  }

  async function loadStatus() {
    const st = await api("/api/status");
    $("pcName").textContent = st.name || "Framio PC";
    const p = st.power || {};
    let txt = p.ac === true ? "Şarjda" : (p.ac === false ? "Pilde" : "Çevrimiçi");
    if (p.battery != null) txt += ` · %${p.battery}`;
    $("battBadge").textContent = txt;

    const list = $("wolList");
    list.innerHTML = "";
    (st.wol_devices || []).forEach((d) => {
      const row = document.createElement("div");
      row.className = "wol-item";
      row.innerHTML = `<span><b>${d.name || "PC"}</b> <small class="mono">${d.mac}</small></span>`;
      const b = document.createElement("button");
      b.className = "btn sm";
      b.textContent = "Uyandır";
      b.onclick = () => sendWol(d.mac);
      row.appendChild(b);
      list.appendChild(row);
    });
  }

  async function sendWol(mac) {
    try {
      const r = await api("/api/wol", { method: "POST", body: JSON.stringify({ mac }) });
      toast(`Magic Packet gönderildi: ${r.mac}`);
    } catch (e) {
      toast(e.message);
    }
  }

  function startStream() {
    streaming = true;
    $("screenImg").src = `/api/stream?t=${encodeURIComponent(token)}&_=${Date.now()}`;
    $("screenImg").hidden = false;
    $("screenHint").hidden = true;
    $("btnStreamToggle").textContent = "Durdur";
  }

  function stopStream() {
    streaming = false;
    $("screenImg").src = "";
    $("screenImg").hidden = true;
    $("screenHint").hidden = false;
    $("btnStreamToggle").textContent = "Ekranı Başlat";
  }

  function sendInput(cmd) {
    api("/api/input", { method: "POST", body: JSON.stringify({ cmd }) }).catch(() => {});
  }

  // Login
  $("btnLogin").onclick = async () => {
    $("loginErr").hidden = true;
    try {
      const r = await api("/api/login", {
        method: "POST",
        body: JSON.stringify({ password: $("pwInput").value }),
      });
      token = r.token;
      localStorage.setItem("framio_m_tok", token);
      $("viewLogin").hidden = true;
      $("viewApp").hidden = false;
      $("btnLogout").hidden = false;
      await loadStatus();
    } catch (e) {
      $("loginErr").textContent = e.message;
      $("loginErr").hidden = false;
    }
  };
  $("btnLogout").onclick = logout;

  // Tabs
  document.querySelectorAll(".tab").forEach((b) => {
    b.onclick = () => {
      document.querySelectorAll(".tab").forEach((x) => x.classList.toggle("on", x === b));
      document.querySelectorAll(".pane").forEach((p) => p.classList.toggle("on", p.id === "tab-" + b.dataset.t));
    };
  });

  // Power buttons
  document.querySelectorAll(".pbtn").forEach((b) => {
    b.onclick = async () => {
      const act = b.dataset.act;
      if ((act === "shutdown" || act === "sleep") && !confirm(`Bilgisayara "${act}" komutu gönderilsin mi?`)) return;
      try {
        await api("/api/power", { method: "POST", body: JSON.stringify({ action: act }) });
        toast(`Komut gönderildi: ${act}`);
      } catch (e) {
        toast(e.message);
      }
    };
  });

  // WoL manual send
  $("btnWolSend").onclick = () => sendWol($("wolMac").value.trim());

  // Stream & touch remote
  $("btnStreamToggle").onclick = () => (streaming ? stopStream() : startStream());
  $("btnRightClick").onclick = () => { sendInput("B 2 1"); sendInput("B 2 0"); };
  $("btnKeyWin").onclick = () => { sendInput("K 91 1"); sendInput("K 91 0"); };
  $("btnKeyEsc").onclick = () => { sendInput("K 27 1"); sendInput("K 27 0"); };

  const img = $("screenImg");
  img.addEventListener("pointerdown", (e) => {
    const r = img.getBoundingClientRect();
    const rx = Math.max(0, Math.min(1, (e.clientX - r.left) / r.width));
    const ry = Math.max(0, Math.min(1, (e.clientY - r.top) / r.height));
    sendInput(`A ${rx.toFixed(4)} ${ry.toFixed(4)}`);
    sendInput("B 1 1");
    sendInput("B 1 0");
  });

  $("btnSendText").onclick = () => {
    const txt = $("kbdInput").value;
    if (!txt) return;
    for (const ch of txt) {
      const code = ch.toUpperCase().charCodeAt(0);
      if (code >= 32 && code <= 126) {
        sendInput(`K ${code} 1`);
        sendInput(`K ${code} 0`);
      }
    }
    $("kbdInput").value = "";
  };

  // Auto-resume if token exists
  if (token) {
    $("viewLogin").hidden = true;
    $("viewApp").hidden = false;
    $("btnLogout").hidden = false;
    loadStatus().catch(() => {});
  }
})();

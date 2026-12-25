import Foundation

/// The page a phone opens to set up the sign. Served by the Apple TV itself.
enum ControlPage {
    static let html = #"""
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>ParkWait</title>
<style>
:root { --bg:#0b1230; --card:#141d45; --line:#26306a; --text:#eef1ff; --dim:#9aa3d6; --gold:#ffc857; --teal:#3fd6c8; --bad:#ff6b6b; }
* { box-sizing:border-box; }
body { margin:0; font:16px/1.4 -apple-system, system-ui, sans-serif; background:var(--bg); color:var(--text); }
header { padding:18px 16px 8px; }
h1 { margin:0; font-size:22px; color:var(--gold); }
#status { color:var(--dim); font-size:13px; margin-top:4px; }
section { background:var(--card); border:1px solid var(--line); border-radius:16px; margin:12px; padding:14px; }
h2 { margin:0 0 10px; font-size:17px; color:var(--teal); }
label { display:block; margin:8px 0; }
input[type=text], input[type=number], input[type=datetime-local], input[type=url], input[type=password] {
  width:100%; padding:10px; border-radius:10px; border:1px solid var(--line); background:#0d1538; color:var(--text); font-size:16px; }
.row { display:flex; gap:8px; align-items:center; flex-wrap:wrap; }
.row > * { flex:1; }
button { background:var(--gold); color:#1a1300; border:0; border-radius:10px; padding:10px 14px; font-size:15px; font-weight:600; }
button.ghost { background:transparent; color:var(--text); border:1px solid var(--line); }
button.bad { background:transparent; color:var(--bad); border:1px solid var(--bad); }
.item { border-top:1px solid var(--line); padding:10px 0; }
.item:first-of-type { border-top:0; }
.dim { color:var(--dim); font-size:13px; }
.chk { display:flex; align-items:center; gap:10px; margin:6px 0; }
.chk input { width:20px; height:20px; }
progress { width:100%; height:8px; }
#pinbox { text-align:center; padding:40px 20px; }
.hide { display:none; }
.err { color:var(--bad); }
</style>
</head>
<body>
<header><h1>ParkWait</h1><div id="status"></div></header>

<div id="pinbox" class="hide">
  <p>Enter the code shown on the TV.</p>
  <input id="pinInput" type="password" inputmode="numeric" maxlength="4" style="text-align:center;font-size:28px;letter-spacing:8px">
  <p><button onclick="savePin()">Connect</button></p>
  <p id="pinErr" class="err"></p>
</div>

<div id="app" class="hide">
<section>
  <h2>On the TV now</h2>
  <div class="row">
    <button class="ghost" onclick="screen('sign')">Sign</button>
    <button class="ghost" onclick="screen('menu')">Menu</button>
    <button class="ghost" onclick="screen('multiview')">Multiview</button>
  </div>
  <div class="row" style="margin-top:8px" id="jumpRow"></div>
</section>

<section>
  <h2>Sign</h2>
  <label>Welcome name<input id="guestName" type="text" placeholder="Name on the welcome screen"></label>
  <label>Countdown title<input id="countdownTitle" type="text" placeholder="e.g. Our trip"></label>
  <label>Countdown to<input id="countdownDate" type="datetime-local"></label>
  <label>Seconds per screen<input id="secondsPerScreen" type="number" min="5" max="300"></label>
  <div id="screens"></div>
  <div class="chk"><input id="sortByWait" type="checkbox"><span>Longest waits first</span></div>
  <div class="chk"><input id="hideClosed" type="checkbox"><span>Hide closed rides</span></div>
  <div class="chk"><input id="streamers" type="checkbox"><span>Streamers</span></div>
  <div class="chk"><input id="ticker" type="checkbox"><span>Moving line of short waits and shows</span></div>
  <div class="chk"><input id="use24Hour" type="checkbox"><span>24-hour clock</span></div>
  <button onclick="saveSettings()">Save</button>
</section>

<section>
  <h2>Parks</h2>
  <div class="dim">None ticked shows all Walt Disney World parks.</div>
  <div id="parks"></div>
  <button onclick="saveSettings()">Save</button>
</section>

<section>
  <h2>Photos</h2>
  <input id="photoFiles" type="file" accept="image/*" multiple>
  <button onclick="uploadPhotos()">Send</button>
  <progress id="photoProg" value="0" max="1" class="hide"></progress>
  <div id="photos"></div>
</section>

<section>
  <h2>Shows</h2>
  <label>Name<input id="showName" type="text"></label>
  <label>Video<input id="showVideo" type="file" accept="video/mp4,video/quicktime,video/x-m4v,.mp4,.mov,.m4v"></label>
  <label>Magic Maker capture log (optional)<input id="showCues" type="file" accept=".csv,text/csv"></label>
  <button onclick="addShow()">Add show</button>
  <progress id="showProg" value="0" max="1" class="hide"></progress>
  <div id="shows"></div>
</section>

<section>
  <h2>Streams</h2>
  <div class="dim">Direct links (HLS .m3u8 or MP4) play here. YouTube links open in the YouTube app.</div>
  <label>Name<input id="streamName" type="text"></label>
  <label>Link<input id="streamUrl" type="url" placeholder="https://"></label>
  <button onclick="addStream()">Add</button>
  <div id="streams"></div>
</section>

<section>
  <h2>Multiview</h2>
  <div class="dim">Pick up to four.</div>
  <div id="multi"></div>
  <button onclick="saveSettings()">Save</button>
</section>

<section>
  <h2>Transmitter</h2>
  <div id="tx" class="dim"></div>
  <div class="chk"><input id="autoConnectTransmitter" type="checkbox"><span>Link when the app opens</span></div>
  <div class="row">
    <button class="ghost" onclick="post('/api/transmitter/connect')">Link</button>
    <button class="bad" onclick="post('/api/transmitter/forget')">Forget</button>
  </div>
  <label>Test packet<input id="testHex" type="text" placeholder="hex"></label>
  <button class="ghost" onclick="testTx()">Send 3 s</button>
</section>
<p id="msg" class="dim" style="margin:12px 16px 40px"></p>
</div>

<script>
const SCREENS = {welcome:"Welcome", waits:"Ride waits", greetings:"Character greetings", map:"Park map", hours:"Park hours", countdown:"Countdown", photos:"Photos"};
let pin = new URLSearchParams(location.search).get("pin") || localStorage.getItem("ws_pin") || "";
let st = null;
const $ = id => document.getElementById(id);
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"})[c]);

function say(t, bad) { $("msg").textContent = t || ""; $("msg").className = bad ? "err" : "dim"; }

async function api(path, opts = {}) {
  opts.headers = Object.assign({"X-Pin": pin}, opts.headers || {});
  const r = await fetch(path, opts);
  let body = {};
  try { body = await r.json(); } catch (e) {}
  if (r.status === 401) { showPin("That code didn't match."); throw new Error("code"); }
  if (!r.ok) throw new Error(body.error || ("Error " + r.status));
  return body;
}
async function post(path, data) {
  try {
    const s = await api(path, {method:"POST", headers:{"Content-Type":"application/json"}, body: data === undefined ? "{}" : JSON.stringify(data)});
    if (s.settings) render(s);
    say("Done");
    return s;
  } catch (e) { if (e.message !== "code") say(e.message, true); }
}

function upload(path, file, prog) {
  return new Promise((ok, fail) => {
    const x = new XMLHttpRequest();
    x.open("POST", path);
    x.setRequestHeader("X-Pin", pin);
    x.upload.onprogress = e => { if (e.lengthComputable) { prog.value = e.loaded / e.total; } };
    x.onload = () => {
      let b = {}; try { b = JSON.parse(x.responseText); } catch (e) {}
      if (x.status === 401) { showPin("That code didn't match."); fail(new Error("code")); }
      else if (x.status >= 200 && x.status < 300) ok(b); else fail(new Error(b.error || ("Error " + x.status)));
    };
    x.onerror = () => fail(new Error("Upload failed"));
    x.send(file);
  });
}

function showPin(err) { $("pinbox").classList.remove("hide"); $("app").classList.add("hide"); $("pinErr").textContent = err || ""; }
function savePin() { pin = $("pinInput").value.trim(); localStorage.setItem("ws_pin", pin); load(); }

async function load() {
  if (!pin) { showPin(); return; }
  try {
    const s = await api("/api/state");
    localStorage.setItem("ws_pin", pin);
    $("pinbox").classList.add("hide"); $("app").classList.remove("hide");
    render(s, true);
  } catch (e) { if (e.message !== "code") say(e.message, true); }
}

function localInput(iso) {
  if (!iso) return "";
  const d = new Date(iso); const p = n => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${p(d.getMonth()+1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}`;
}

function render(s, fillForm) {
  st = s;
  const S = s.settings;
  $("status").textContent = "TV: " + s.route + (s.freeBytes ? " · " + (s.freeBytes/1e9).toFixed(1) + " GB free" : "");
  if (fillForm) {
    $("guestName").value = S.guestName || "";
    $("countdownTitle").value = S.countdownTitle || "";
    $("countdownDate").value = localInput(S.countdownDate);
    $("secondsPerScreen").value = S.secondsPerScreen;
    for (const k of ["sortByWait","hideClosed","use24Hour","autoConnectTransmitter","streamers","ticker"]) $(k).checked = !!S[k];
    $("screens").innerHTML = Object.entries(SCREENS).map(([k,v]) =>
      `<div class="chk"><input type="checkbox" data-screen="${k}" ${S.screens.includes(k) ? "checked" : ""}><span>${esc(v)}</span></div>`).join("");
    let lastDest = "";
    $("parks").innerHTML = s.parks.map(p => {
      const head = p.destination !== lastDest ? `<div class="dim" style="margin-top:10px">${esc(p.destination)}</div>` : "";
      lastDest = p.destination;
      return head + `<div class="chk"><input type="checkbox" data-park="${esc(p.id)}" ${S.parkIds.includes(p.id) ? "checked" : ""}><span>${esc(p.name)}</span></div>`;
    }).join("") || `<div class="dim">Park list not loaded yet.</div>`;
  }
  $("jumpRow").innerHTML = Object.entries(SCREENS).map(([k,v]) => `<button class="ghost" onclick="screen('${k}')">${esc(v)}</button>`).join("");
  $("photos").innerHTML = s.photos.map(n => `<div class="item row"><span>${esc(n)}</span><button class="bad" style="flex:0" data-photo="${esc(n)}" onclick="post('/api/photo/delete?name='+encodeURIComponent(this.dataset.photo))">Remove</button></div>`).join("") || `<div class="dim">No photos yet.</div>`;
  $("shows").innerHTML = s.shows.map(sh => {
    const ready = s.videoReady.includes(sh.id);
    return `<div class="item">
      <div><b>${esc(sh.name)}</b> <span class="dim">${ready ? "video ready" : "no video on TV"} · ${sh.cueCount} band cues</span></div>
      <div class="row" style="margin-top:6px">
        <label style="margin:0">Band offset (s)<input type="number" step="0.1" value="${sh.cueOffset}" id="off_${sh.id}"></label>
      </div>
      <div class="row" style="margin-top:6px">
        <button onclick="post('/api/show/play?id=${sh.id}')" ${ready ? "" : "disabled"}>Play</button>
        <button class="ghost" onclick="post('/api/show/update',{id:'${sh.id}',cueOffset:parseFloat($('off_${sh.id}').value)||0})">Save offset</button>
        <button class="bad" onclick="if(confirm('Remove this show?'))post('/api/show/delete?id=${sh.id}')">Remove</button>
      </div></div>`;
  }).join("") || `<div class="dim">No shows yet.</div>`;
  $("streams").innerHTML = S.streams.map(x => `<div class="item"><div><b>${esc(x.name)}</b> <span class="dim">${esc(x.url)}</span></div>
      <div class="row" style="margin-top:6px"><button onclick="post('/api/stream/play?id=${x.id}')">Play</button>
      <button class="bad" onclick="removeStream('${x.id}')">Remove</button></div></div>`).join("") || `<div class="dim">No streams yet.</div>`;
  const isYT = u => /^https?:\/\/([a-z0-9-]+\.)*(youtube\.com|youtu\.be)\//i.test(u);
  const choices = S.streams.filter(x => !isYT(x.url)).map(x => ({id:x.id, name:x.name + " (stream)"})).concat(s.shows.filter(x => s.videoReady.includes(x.id)).map(x => ({id:x.id, name:x.name + " (show)"})));
  $("multi").innerHTML = choices.map(c => `<div class="chk"><input type="checkbox" data-multi="${c.id}" ${S.multiview.includes(c.id) ? "checked" : ""}><span>${esc(c.name)}</span></div>`).join("") || `<div class="dim">Add streams or shows first.</div>`;
  $("tx").textContent = s.transmitter.state;
}

function gather() {
  const S = Object.assign({}, st.settings);
  S.guestName = $("guestName").value.trim();
  S.countdownTitle = $("countdownTitle").value.trim();
  const d = $("countdownDate").value;
  S.countdownDate = d ? new Date(d).toISOString().replace(/\.\d{3}Z$/, "Z") : null;
  if (!S.countdownDate) delete S.countdownDate;
  S.secondsPerScreen = Math.min(300, Math.max(5, parseFloat($("secondsPerScreen").value) || 15));
  for (const k of ["sortByWait","hideClosed","use24Hour","autoConnectTransmitter","streamers","ticker"]) S[k] = $(k).checked;
  S.screens = [...document.querySelectorAll("[data-screen]")].filter(e => e.checked).map(e => e.dataset.screen);
  S.parkIds = [...document.querySelectorAll("[data-park]")].filter(e => e.checked).map(e => e.dataset.park);
  S.multiview = [...document.querySelectorAll("[data-multi]")].filter(e => e.checked).map(e => e.dataset.multi).slice(0, 4);
  return S;
}
async function saveSettings() {
  const n = document.querySelectorAll("[data-multi]:checked").length;
  if (n > 4) { say("Multiview takes four at most.", true); return; }
  await post("/api/settings", gather());
}
function screen(name) { post("/api/screen?name=" + name); }

async function uploadPhotos() {
  const files = [...$("photoFiles").files];
  if (!files.length) return;
  const prog = $("photoProg"); prog.classList.remove("hide");
  try {
    for (const [i, f] of files.entries()) {
      say(`Sending ${i+1} of ${files.length}`);
      const s = await upload("/api/upload/photo?name=" + encodeURIComponent(f.name), f, prog);
      render(s);
    }
    say("Photos sent"); $("photoFiles").value = "";
  } catch (e) { if (e.message !== "code") say(e.message, true); }
  prog.classList.add("hide");
}

async function addShow() {
  const v = $("showVideo").files[0], c = $("showCues").files[0];
  if (!v) { say("Pick a video.", true); return; }
  const prog = $("showProg"); prog.classList.remove("hide");
  try {
    const made = await api("/api/show/new", {method:"POST", headers:{"Content-Type":"application/json"}, body: JSON.stringify({name: $("showName").value})});
    const ext = (v.name.split(".").pop() || "mp4").toLowerCase();
    say("Sending video");
    let s = await upload(`/api/upload/video?show=${made.id}&ext=${encodeURIComponent(ext)}`, v, prog);
    if (c) { say("Sending capture log"); s = await upload(`/api/upload/cues?show=${made.id}`, c, prog); }
    render(s); say("Show added");
    $("showName").value = ""; $("showVideo").value = ""; $("showCues").value = "";
  } catch (e) { if (e.message !== "code") say(e.message, true); }
  prog.classList.add("hide");
}

async function addStream() {
  const name = $("streamName").value.trim(), url = $("streamUrl").value.trim();
  if (!/^https?:\/\//i.test(url)) { say("Enter a link starting with http.", true); return; }
  const S = gather(); S.streams = S.streams.concat([{id: crypto.randomUUID ? crypto.randomUUID().toUpperCase() : uuid(), name: name || "Stream", url}]);
  const s = await post("/api/settings", S);
  if (s) { $("streamName").value = ""; $("streamUrl").value = ""; }
}
function removeStream(id) { const S = gather(); S.streams = S.streams.filter(x => x.id !== id); S.multiview = S.multiview.filter(x => x !== id); post("/api/settings", S); }
function uuid() { return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, c => { const r = Math.random()*16|0; return (c === "x" ? r : (r&3|8)).toString(16); }).toUpperCase(); }
function testTx() { post("/api/transmitter/test", {hex: $("testHex").value, ms: 3000}); }

load();
setInterval(async () => {
  if (!st) return;
  try {
    const s = await api("/api/state");
    $("status").textContent = "TV: " + s.route + (s.freeBytes ? " · " + (s.freeBytes/1e9).toFixed(1) + " GB free" : "");
    $("tx").textContent = s.transmitter.state;
  } catch (e) {}
}, 15000);
</script>
</body>
</html>
"""#
}

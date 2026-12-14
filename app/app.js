"use strict";
const API = "https://api.themeparks.wiki/v1";
const $ = id => document.getElementById(id);
const store = {
  get park() { return localStorage.getItem("pw_park"); }, set park(v) { localStorage.setItem("pw_park", v); },
  get favs() { try { return new Set(JSON.parse(localStorage.getItem("pw_favs") || "[]")); } catch { return new Set(); } },
  set favs(s) { localStorage.setItem("pw_favs", JSON.stringify([...s])); },
};
let tab = "rides", live = [], sched = [], tz = undefined, updated = null, parks = [];

const color = m => m < 20 ? "var(--teal)" : m < 45 ? "var(--gold)" : m < 75 ? "var(--orange)" : "var(--rose)";
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const time = iso => new Date(iso).toLocaleTimeString([], {hour: "numeric", minute: "2-digit", timeZone: tz});
const statusLabel = s => ({OPERATING:"Open", DOWN:"Down", CLOSED:"Closed", REFURBISHMENT:"Refurb"}[s] || (s ? s[0] + s.slice(1).toLowerCase() : ""));

async function get(path) {
  const r = await fetch(API + path, {cache: "no-store"});
  if (!r.ok) throw new Error("HTTP " + r.status);
  return r.json();
}

async function loadParks() {
  const d = await get("/destinations");
  parks = d.destinations.flatMap(x => x.parks.map(p => ({id: p.id, name: p.name, dest: x.name})))
    .sort((a, b) => a.dest.localeCompare(b.dest) || a.name.localeCompare(b.name));
  const groups = {};
  for (const p of parks) (groups[p.dest] ||= []).push(p);
  $("park").innerHTML = Object.entries(groups).map(([d, ps]) =>
    `<optgroup label="${esc(d)}">${ps.map(p => `<option value="${p.id}">${esc(p.name)}</option>`).join("")}</optgroup>`).join("");
  const saved = store.park && parks.find(p => p.id === store.park);
  const def = saved || parks.find(p => /magic kingdom/i.test(p.name)) || parks[0];
  $("park").value = def.id;
}

async function loadPark() {
  const id = $("park").value;
  store.park = id;
  try {
    const [l, s] = await Promise.all([get(`/entity/${id}/live`), get(`/entity/${id}/schedule`).catch(() => ({schedule: []}))]);
    live = l.liveData || [];
    tz = l.timezone || s.timezone;
    sched = s.schedule || [];
    updated = new Date();
    render();
  } catch (e) {
    $("list").innerHTML = `<p class="note">Can't read live waits right now (${esc(e.message)}).</p>`;
  }
}

function today() {
  const key = new Date().toLocaleDateString("en-CA", {timeZone: tz});
  return sched.filter(x => x.date === key);
}

function hero() {
  const rides = live.filter(x => x.entityType === "ATTRACTION");
  const open = rides.filter(x => x.status === "OPERATING");
  const waits = open.map(x => x.queue?.STANDBY?.waitTime).filter(w => w != null);
  const avg = waits.length >= 3 ? Math.round(waits.reduce((a, b) => a + b, 0) / waits.length) : null;
  const h = today().find(x => x.type === "OPERATING");
  $("hero").innerHTML = (avg != null ? `<span><b>${avg}</b> min average</span>` : "") +
    `<span>${open.length} of ${rides.length} rides open</span>` +
    (h ? `<span>Hours ${time(h.openingTime)} to ${time(h.closingTime)}</span>` : "");
}

function rideRow(x, favs) {
  const w = x.queue?.STANDBY?.waitTime;
  const on = x.status === "OPERATING";
  const badge = on && w != null
    ? `<div class="badge" style="background:${color(w)}">${w}<small>min</small></div>`
    : `<div class="badge off">${esc(on ? "Open" : statusLabel(x.status))}</div>`;
  const bits = [];
  const sr = x.queue?.SINGLE_RIDER?.waitTime;
  if (on && sr != null) bits.push(`Single rider ${sr} min`);
  const rt = x.queue?.RETURN_TIME;
  if (rt?.state === "AVAILABLE" && rt.returnStart) bits.push(`Return time from ${time(rt.returnStart)}`);
  else if (rt?.state === "FINISHED") bits.push("Return times gone");
  const paid = x.queue?.PAID_RETURN_TIME;
  if (paid?.state === "AVAILABLE" && paid.price?.formatted) bits.push(`Paid return ${esc(paid.price.formatted)}`);
  return `<div class="row">${badge}<div class="info"><div class="name">${esc(x.name)}</div>` +
    `<div class="sub">${bits.join(" · ")}</div></div>` +
    `<button class="star ${favs.has(x.id) ? "on" : ""}" data-fav="${x.id}" aria-label="Favorite">★</button></div>`;
}

function render() {
  hero();
  const favs = store.favs, q = $("q").value.trim().toLowerCase();
  let items = [];
  if (tab === "rides" || tab === "favs") {
    items = live.filter(x => x.entityType === "ATTRACTION");
    if (tab === "favs") items = items.filter(x => favs.has(x.id));
  } else if (tab === "shows") {
    items = live.filter(x => x.entityType === "SHOW");
  } else {
    items = live.filter(x => x.entityType === "RESTAURANT");
  }
  if (q) items = items.filter(x => x.name.toLowerCase().includes(q));
  if ($("short").checked && tab !== "shows") {
    items = items.filter(x => {
      const w = tab === "dining" ? diningWait(x) : x.queue?.STANDBY?.waitTime;
      return x.status === "OPERATING" && w != null && w <= 20;
    });
  }
  let html = "";
  if (tab === "shows") {
    const now = Date.now();
    const rows = items.map(x => ({x, next: (x.showtimes || []).map(s => s.startTime).filter(t => t && Date.parse(t) > now).sort()[0]}))
      .filter(r => r.next).sort((a, b) => $("byname").checked ? a.x.name.localeCompare(b.x.name) : a.next.localeCompare(b.next));
    html = rows.map(({x, next}) => `<div class="row"><div class="badge" style="background:var(--teal)">${esc(time(next))}</div>` +
      `<div class="info"><div class="name">${esc(x.name)}</div><div class="sub">${(x.showtimes || []).filter(s => Date.parse(s.startTime) > now).length} more today</div></div></div>`).join("");
    if (!rows.length) html = `<p class="note">No more showtimes posted today.</p>`;
  } else if (tab === "dining") {
    const rows = items.map(x => ({x, w: diningWait(x)})).filter(r => r.w != null)
      .sort((a, b) => $("byname").checked ? a.x.name.localeCompare(b.x.name) : a.w - b.w);
    html = rows.map(({x, w}) => `<div class="row"><div class="badge" style="background:${color(w)}">${w}<small>min</small></div>` +
      `<div class="info"><div class="name">${esc(x.name)}</div><div class="sub">Walk-up wait</div></div></div>`).join("");
    if (!rows.length) html = `<p class="note">No walk-up dining waits posted right now.</p>`;
  } else {
    const rank = x => x.status === "OPERATING" ? (x.queue?.STANDBY?.waitTime ?? -1) : -2;
    items.sort((a, b) => $("byname").checked ? a.name.localeCompare(b.name) : rank(b) - rank(a) || a.name.localeCompare(b.name));
    html = items.map(x => rideRow(x, favs)).join("");
    if (!items.length) html = `<p class="note">${tab === "favs" ? "Tap a ride's star to keep it here." : "Nothing matches."}</p>`;
  }
  $("list").innerHTML = html;
  $("updated").textContent = updated ? `Updated ${updated.toLocaleTimeString([], {hour: "numeric", minute: "2-digit"})}` : "";
}

function diningWait(x) {
  const w = (x.diningAvailability || []).map(d => d.waitTime).filter(v => v != null);
  return w.length ? Math.min(...w) : null;
}

$("list").addEventListener("click", e => {
  const id = e.target.dataset?.fav;
  if (!id) return;
  const f = store.favs;
  f.has(id) ? f.delete(id) : f.add(id);
  store.favs = f;
  render();
});
$("tabs").addEventListener("click", e => {
  const t = e.target.dataset?.tab;
  if (!t) return;
  tab = t;
  for (const b of $("tabs").children) b.classList.toggle("on", b.dataset.tab === t);
  render();
});
for (const id of ["q", "short", "byname"]) $(id).addEventListener("input", render);
$("park").addEventListener("change", loadPark);
$("refresh").addEventListener("click", loadPark);
document.addEventListener("visibilitychange", () => {
  if (!document.hidden && (!updated || Date.now() - updated > 60_000)) loadPark();
});
setInterval(() => { if (!document.hidden) loadPark(); }, 5 * 60_000);
if ("serviceWorker" in navigator) navigator.serviceWorker.register("sw.js");

loadParks().then(loadPark).catch(e => {
  $("list").innerHTML = `<p class="note">Can't reach ThemeParks.wiki from this browser (${esc(e.message)}).</p>`;
});

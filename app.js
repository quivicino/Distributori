/*
 * Distributori – interfaccia: mappa, posizione, caricamento prezzi, elenco.
 * Stessa struttura di Qui-Parking.
 */
(function () {
  "use strict";
  const cfg = window.DISTRIBUTORI_CONFIG;
  const $ = (id) => document.getElementById(id);
  const PREF = "distributori.";
  const leggiPref = (k, def) => { try { const v = localStorage.getItem(PREF + k); return v === null ? def : v; } catch (e) { return def; } };
  const salvaPref = (k, v) => {
    try { localStorage.setItem(PREF + k, String(v)); } catch (e) { /* ignora */ }
    if (k in PREF_APP) inviaPreferenzeApp();
  };
  // Nelle app Qui Car le scelte passano anche all'app: così Siri, Comandi Rapidi e CarPlay usano lo stesso
  // carburante, modo, raggio, pausa prima di «Ti porto lì?» e percorso dei pulsanti.
  const PREF_APP = { carburante: cfg.carburante || "B", modo: cfg.modo || "self", raggio: String(cfg.raggioMetri || 5000),
    domanda: "3", percFascia: "1000", percEvita: "0", marchi: "" };
  function inviaPreferenzeApp() {
    const dati = {};
    for (const k in PREF_APP) dati[k] = leggiPref(k, PREF_APP[k]);
    try {
      const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.quiCarPreferenze;
      if (h) h.postMessage(dati);
      else if (window.QuiCarPreferenze) window.QuiCarPreferenze.salva(JSON.stringify(dati));
    } catch (e) { /* ignora */ }
  }
  inviaPreferenzeApp();

  const stato = {
    gps: null,          // ultima posizione GPS {lat, lon, acc}
    centro: null,       // punto della ricerca {lat, lon, daGps}
    raggio: +leggiPref("raggio", cfg.raggioMetri || 5000),
    carburante: leggiPref("carburante", cfg.carburante || "B"),
    modo: leggiPref("modo", cfg.modo || "self"),
    ordine: leggiPref("ordine", "prezzo"),
    tutti: [],          // distributori delle tessere scaricate
    vicini: [],         // distributori entro il raggio, con prezzo e fascia
    filtri: new Set(),
    marchi: DL.leggiMarchi(leggiPref("marchi", "")),   // null = tutti i marchi
    segnaposto: leggiPref("segnaposto", "prezzo"),     // "prezzo", "marchio" o "entrambi"
    caricando: false,
    seguiGps: true,
    percorso: null      // percorso attivo: { perc, da, a, metri, secondi, fascia }
  };
  if (![1000, 2000, 5000, 10000].includes(stato.raggio)) stato.raggio = 5000;
  if (!DL.CARBURANTI[stato.carburante]) stato.carburante = "B";
  if (!["self", "servito"].includes(stato.modo)) stato.modo = "self";
  if (!["prezzo", "distanza"].includes(stato.ordine)) stato.ordine = "prezzo";
  if (!["prezzo", "marchio", "entrambi"].includes(stato.segnaposto)) stato.segnaposto = "prezzo";

  // ---------- Mappa ----------
  const mappa = L.map("mappa", { zoomControl: false, attributionControl: true })
    .setView([41.9, 12.5], 6);
  const ESRI = "https://server.arcgisonline.com/ArcGIS/rest/services/";
  const sfondi = {
    stradale: L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      maxZoom: 19,
      attribution: '© <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> · Prezzi: MIMIT'
    }),
    // Stessa cartina, ma ogni tessera è disegnata grande il doppio (si usa quella del livello di zoom
    // precedente): così i nomi delle vie si leggono meglio. L'immagine è un po' meno nitida.
    grande: L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      maxZoom: 19, tileSize: 512, zoomOffset: -1,
      attribution: '© <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> · Prezzi: MIMIT'
    }),
    satellite: L.layerGroup([
      L.tileLayer(ESRI + "World_Imagery/MapServer/tile/{z}/{y}/{x}", {
        maxZoom: 19, maxNativeZoom: 19,
        attribution: "Immagini: Esri, Vantor, Earthstar Geographics, GIS User Community · Strade: Esri, HERE, Garmin, © OpenStreetMap · Prezzi: MIMIT"
      }),
      L.tileLayer(ESRI + "Reference/World_Transportation/MapServer/tile/{z}/{y}/{x}", { maxZoom: 19, opacity: .8 }),
      L.tileLayer(ESRI + "Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}", { maxZoom: 19 })
    ])
  };
  let sfondoAttivo = leggiPref("sfondo", "stradale");
  if (!sfondi[sfondoAttivo]) sfondoAttivo = "stradale";
  function impostaSfondo(nome) {
    Object.values(sfondi).forEach((l) => mappa.removeLayer(l));
    sfondoAttivo = sfondi[nome] ? nome : "stradale";
    sfondi[sfondoAttivo].addTo(mappa);
    $("mappa").classList.toggle("satellite", sfondoAttivo === "satellite");
    salvaPref("sfondo", sfondoAttivo);
  }
  impostaSfondo(sfondoAttivo);

  const livelli = {
    raggio: L.layerGroup().addTo(mappa),
    senzaPrezzo: L.layerGroup().addTo(mappa),
    distributori: L.layerGroup().addTo(mappa),
    io: L.layerGroup().addTo(mappa)
  };
  const markerPerId = new Map();
  mappa.on("dragstart", () => { stato.seguiGps = false; });

  const icona = (cls, html) => L.divIcon({ className: "", html: `<div class="mk ${cls}">${html ?? ""}</div>`, iconSize: null });

  // ---------- Icone dei marchi ----------
  // Disegni generici (cerchio colorato con una sigla), non i loghi ufficiali.
  const svgTesto = (t, size, col) => `<text x="20" y="${(20 + size * 0.35).toFixed(1)}" text-anchor="middle" font-family="Arial, Helvetica, sans-serif" font-weight="900" font-size="${size}" fill="${col}">${t}</text>`;
  const svgPompa = (col) => `<g fill="none" stroke="${col}" stroke-width="2.4" stroke-linejoin="round" stroke-linecap="round"><rect x="12" y="10" width="11" height="20" rx="2"/><path d="M12 17h11M23 14l4 3v9a2 2 0 0 0 4 0v-9l-3-4M10 30h15"/></g>`;
  const DISEGNI_MARCHI = {
    eni: ["#ffd200", svgTesto("eni", 15, "#111")],
    ip: ["#0b4ea2", '<path d="M6 27h28" stroke="#ffcc00" stroke-width="3"/>' + svgTesto("IP", 15, "#fff")],
    q8: ["#0b2a6f", svgTesto("Q8", 15, "#f7a600")],
    esso: ["#fff", svgTesto("Esso", 12.5, "#d8001e") + '<circle cx="20" cy="20" r="17" fill="none" stroke="#1a3d8f" stroke-width="2"/>'],
    tamoil: ["#f06a1d", svgTesto("TAM", 11.5, "#fff")],
    bianche: ["#eef1f5", svgPompa("#5b6475")],
    altri: ["#dfe4ec", svgPompa("#8a93a3")]
  };
  function svgMarchio(gruppo) {
    const [fondo, disegno] = DISEGNI_MARCHI[gruppo] || DISEGNI_MARCHI.altri;
    return `<svg viewBox="0 0 40 40" aria-hidden="true"><circle cx="20" cy="20" r="20" fill="${fondo}"/>${disegno}</svg>`;
  }
  const iconaMarchio = (d, cls, prezzo) => L.divIcon({
    className: "", iconSize: null, popupAnchor: [0, -24],   // l'icona è centrata sul punto: il riquadro parte dal suo bordo alto
    html: `<div class="mb ${cls}">${svgMarchio(DL.gruppoMarchio(d.b))}${cls.includes("top") ? '<span class="mb-stella">★</span>' : ""}` +
      `${prezzo ? `<span class="mb-prezzo">${prezzo}</span>` : ""}</div>`
  });

  // ---------- Utilità UI ----------
  function messaggio(testo, errore) {
    const el = $("stato");
    el.textContent = testo;
    el.classList.toggle("errore", !!errore);
    if (errore && $("pannello").hidden) toast(testo);
  }
  let timerToast;
  function toast(testo) {
    const t = $("toast");
    t.textContent = testo;
    t.hidden = false;
    clearTimeout(timerToast);
    timerToast = setTimeout(() => { t.hidden = true; }, 3200);
  }
  const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const attr = (t) => String(t).replace(/&/g, "&amp;").replace(/"/g, "&quot;").replace(/</g, "&lt;");
  // dir_action=navigate: sul telefono Google Maps parte subito in navigazione, come con Siri.
  // Stessi link di Navigazione.linkGoogle nell'app per iPhone.
  const linkNavigazione = (lat, lon) =>
    `https://www.google.com/maps/dir/?api=1&destination=${lat},${lon}&travelmode=driving&dir_action=navigate`;
  // Navigatore verso l'arrivo del percorso con una sosta al distributore
  const linkTappa = (d, p) =>
    `https://www.google.com/maps/dir/?api=1&destination=${p.arrivo[0]},${p.arrivo[1]}&waypoints=${d.la},${d.lo}&travelmode=driving&dir_action=navigate`;
  const unita = () => DL.CARBURANTI[stato.carburante].unita;
  const nomeCarburante = () => DL.CARBURANTI[stato.carburante].nome;

  // Scarica e legge il JSON entro "ms" millisecondi in tutto (risposta + dati)
  async function fetchJson(url, opts, ms) {
    const ctrl = new AbortController();
    const t = setTimeout(() => ctrl.abort(), ms);
    try {
      const r = await fetch(url, { ...opts, signal: ctrl.signal });
      if (!r.ok) throw new Error("HTTP " + r.status);
      return await r.json();
    } finally {
      clearTimeout(t);
    }
  }

  // ---------- Prezzi salvati nel sito ----------
  // Più volte al giorno GitHub scarica i file del MIMIT e li salva nella cartella "dati" del sito,
  // divisi in tessere da 0,25 gradi. L'app scarica solo le tessere intorno a te.
  let indice = null, indiceLetto = 0;
  const tessere = new Map();   // nome → { t: quando, lista }
  async function leggiIndice(forza) {
    if (!forza && indice && Date.now() - indiceLetto < 15 * 60000) return indice;
    const nuovo = await fetchJson("dati/indice.json", {}, 10000);
    if (!indice || nuovo.aggiornato !== indice.aggiornato) tessere.clear(); // prezzi nuovi: via le tessere vecchie
    indice = nuovo;
    indiceLetto = Date.now();
    return indice;
  }
  // "quali" riceve il passo delle tessere e restituisce i nomi delle tessere da scaricare
  async function caricaDistributori(quali, forza) {
    const ind = await leggiIndice(forza);
    const esistenti = new Set(ind.tessere || []);
    const nomi = quali(ind.passo || 0.25).filter((t) => esistenti.has(t));
    const mancanti = nomi.filter((t) => !tessere.has(t));
    const parti = await Promise.all(mancanti.map((t) => fetchJson("dati/" + t, {}, 15000)));
    mancanti.forEach((t, i) => tessere.set(t, parti[i].d || []));
    return nomi.flatMap((t) => tessere.get(t) || []);
  }

  // ---------- Suoni ----------
  let audio = null;
  let suoniAttivi = leggiPref("suoni", "1") !== "0";
  // Mentre un comando dell'app (Siri) parla e ascolta, la pagina non suona: i suoni gli toglierebbero il microfono
  let suoniSospesiFino = 0;
  function sbloccaAudio() {
    try {
      if (!audio) audio = new (window.AudioContext || window.webkitAudioContext)();
      if (audio.state !== "running") audio.resume();
    } catch (e) { /* audio non disponibile */ }
  }
  document.addEventListener("pointerdown", sbloccaAudio, { passive: true });
  document.addEventListener("touchend", sbloccaAudio, { passive: true });
  // L'iPhone fa parlare l'app solo dopo che la voce è partita una volta da un tocco:
  // al primo tocco qualsiasi la sblocchiamo in silenzio, così la lettura vocale funziona subito.
  let voceSbloccata = false;
  function sbloccaVoce() {
    const s = window.speechSynthesis;
    if (voceSbloccata || !s) return;
    voceSbloccata = true;
    const u = new SpeechSynthesisUtterance(" ");
    u.lang = "it-IT";
    u.volume = 0;
    const v = vocItaliana();
    if (v) u.voice = v;
    s.speak(u);
  }
  document.addEventListener("touchend", sbloccaVoce, { passive: true });
  document.addEventListener("click", sbloccaVoce, { passive: true });
  function suona(note, volume) {
    if (!suoniAttivi || !audio || document.hidden || Date.now() < suoniSospesiFino) return;
    if (audio.state !== "running") { audio.resume().catch(() => {}); if (audio.state !== "running") return; }
    const t0 = audio.currentTime + 0.02;
    for (const [freq, inizio, durata] of note) {
      const osc = audio.createOscillator(), g = audio.createGain();
      osc.type = "sine";
      osc.frequency.value = freq;
      g.gain.setValueAtTime(0.0001, t0 + inizio);
      g.gain.exponentialRampToValueAtTime(volume || 0.35, t0 + inizio + 0.01);
      g.gain.exponentialRampToValueAtTime(0.0001, t0 + inizio + durata);
      osc.connect(g).connect(audio.destination);
      osc.start(t0 + inizio);
      osc.stop(t0 + inizio + durata + 0.05);
    }
  }
  const SUONO = {
    aggiornato: () => suona([[1318.5, 0, 0.6], [2637, 0, 0.25]], 0.3),   // "bing"
    errore: () => suona([[392, 0, 0.25], [311, 0.22, 0.45]], 0.3)        // due note che scendono
  };

  // ---------- Caricamento ----------
  let giroCarica = 0;
  async function carica(forza, silenzioso) {
    if (!stato.centro && !stato.percorso) return;
    const giro = ++giroCarica;
    stato.caricando = true;
    $("btn-aggiorna").classList.add("gira");
    const perc = stato.percorso;
    if (!silenzioso) messaggio(perc ? "Cerco i distributori lungo il percorso…" : "Cerco distributori entro " + DL.formattaDistanza(stato.raggio) + "…");
    let errore = null;
    try {
      const quali = perc
        ? (passo) => DL.tesserePercorso(perc.perc.punti, perc.fascia, passo)
        : (passo) => DL.tessereNelRaggio(stato.centro.lat, stato.centro.lon, stato.raggio, passo);
      const lista = await caricaDistributori(quali, forza);
      if (giro !== giroCarica) return;
      stato.tutti = lista;
      stato.tentativi = 0;
    } catch (e) {
      errore = e;
      console.warn("Prezzi non disponibili", e);
    }
    if (giro !== giroCarica) return;
    stato.caricando = false;
    $("btn-aggiorna").classList.remove("gira");
    ricalcola();

    clearTimeout(stato.timerRiprova);
    if (errore) {
      const attese = [30, 60, 120, 300];
      const sec = attese[Math.min(stato.tentativi || 0, attese.length - 1)];
      stato.tentativi = (stato.tentativi || 0) + 1;
      stato.timerRiprova = setTimeout(() => carica(true), sec * 1000);
      SUONO.errore();
      messaggio(`Non riesco a scaricare i prezzi. Riprovo da solo tra ${sec >= 60 ? sec / 60 + " min" : sec + " secondi"}.`, true);
      return;
    }
    SUONO.aggiornato();
    const ora = new Date().toLocaleTimeString("it-IT", { hour: "2-digit", minute: "2-digit" });
    const dove = stato.centro.daGps ? "dalla tua posizione" : "dal punto cercato";
    let delGiorno = "";
    if (indice && indice.estrazione) {
      const g = DL.giorniDa(indice.estrazione + "T08:00");
      const data = new Date(indice.estrazione + "T08:00").toLocaleDateString("it-IT", { day: "numeric", month: "long" });
      delGiorno = g <= 0 ? " · prezzi di oggi" : g === 1 ? " · prezzi di ieri (" + data + ")" : " · prezzi del " + data;
    }
    if (perc) {
      messaggio(`Sul percorso ${perc.daGps ? "verso " + perc.a : perc.da + " → " + perc.a} (${kmPercorso(perc)}, ${DL.formattaDurata(perc.secondi)}) · ` +
        `entro ${DL.formattaDistanza(perc.fascia)} dalla strada${delGiorno} · aggiornato alle ${ora}`);
      return;
    }
    messaggio(`Entro ${DL.formattaDistanza(stato.raggio)} ${dove}${delGiorno} · aggiornato alle ${ora}`);
  }

  // Ricalcola distanze, prezzi e colori senza riscaricare (cambio carburante, modo, filtri)
  function ricalcola() {
    if (!stato.centro && !stato.percorso) return;
    const p = stato.percorso;
    stato.vicini = (p
      ? DL.preparaPercorso(stato.tutti, p.perc, p.fascia, stato.carburante, stato.modo)
      : DL.preparaDistributori(stato.tutti, stato.centro.lat, stato.centro.lon, stato.raggio, stato.carburante, stato.modo))
      .filter(passaFiltri);
    DL.classifica(stato.vicini, cfg.giorniInFondo);
    // Il filtro MARCHI viene dopo le fasce: verde, giallo e rosso restano calcolati su tutta la zona
    stato.vicini = DL.soloMarchi(stato.vicini, stato.marchi);
    render();
  }

  function passaFiltri(d) {
    if (stato.filtri.has("autostrada") && d.t) return false;
    if (stato.filtri.has("recenti")) {
      const g = DL.giorniDa(d.dataPrezzo);
      if (g == null || g > (cfg.giorniPrezzoVecchio || 7)) return false;
    }
    return true;
  }
  const vecchio = (d) => { const g = DL.giorniDa(d.dataPrezzo); return g != null && g > (cfg.giorniPrezzoVecchio || 7); };

  // ---------- Rendering ----------
  // Riquadri larghi al massimo il 70% dello schermo (32 px: margini interni e bordo del riquadro)
  const OPZ_POPUP = {
    get maxWidth() { return Math.min(360, Math.floor(window.innerWidth * 0.7) - 32); },
    get minWidth() { return Math.min(270, Math.floor(window.innerWidth * 0.7) - 32); },
    // lo spostamento lo fa liberaRiquadro, che misura i pulsanti veri
    autoPan: false
  };
  // «1 virgola 789»: la voce dice «uno virgola settecentottantanove» e non «uno virgola sette otto nove».
  // Stessa regola di Logica.prezzoParlato nell'app per iPhone.
  function prezzoParlato(p) {
    const [intero, dec] = Number(p).toFixed(3).split(".");
    const resto = dec.replace(/^0+/, "");
    if (!resto) return intero + " virgola zero";
    return intero + " virgola " + "zero ".repeat(dec.length - resto.length) + resto;
  }
  function distanzaParlata(m) {
    if (m < 1000) return Math.round(m / 10) * 10 + " metri";
    return (m / 1000).toFixed(1).replace(".", ",") + " chilometri";
  }

  function popupDistributore(d) {
    const tit = DL.titolo(d);
    const ind = DL.indirizzo(d);
    const voce = [tit + ".", ind + "."];
    const righe = [];
    const nome = DL.capitalizza(d.n || "");
    if (nome && nome.toLowerCase() !== tit.toLowerCase()) righe.push(`<p>${esc(nome)}</p>`);
    righe.push(`<p>${esc(ind)}</p>`);
    if (d.t) righe.push('<p><span class="tag autostrada">Autostrada</span></p>');
    let modoTesto = stato.modo === "servito" ? "servito" : "self";
    if (d.prezzo != null) {
      if (d.prezzoSelf != null) modoTesto = d.prezzoSelf ? "self" : "servito";
      righe.push(`<p class="pop-prezzo ${d.fascia}">${esc(nomeCarburante())} ${modoTesto} <b>${DL.formattaPrezzo(d.prezzo)}</b> €/${unita()}</p>`);
      voce.push(`${nomeCarburante()} ${modoTesto}: ${prezzoParlato(d.prezzo)} euro al ${unita() === "kg" ? "chilo" : "litro"}.`);
      if (d.fascia === "economico") voce.push("Tra i più economici in zona.");
      else if (d.fascia === "caro") voce.push("Tra i più cari in zona.");
      // Solo il giorno, senza l'ora: «oggi», «ieri», «3 giorni fa»
      const g = DL.giorniDa(d.dataPrezzo);
      const quando = g == null ? "data non indicata" : g <= 0 ? "oggi" : g === 1 ? "ieri" : g + " giorni fa";
      righe.push(vecchio(d) ? `<p class="avviso">Prezzo comunicato ${esc(quando)}: potrebbe non essere aggiornato</p>`
        : `<p>Prezzo comunicato ${esc(quando)}</p>`);
      if (vecchio(d)) voce.push("Attenzione: prezzo non aggiornato da " + DL.giorniDa(d.dataPrezzo) + " giorni.");
    } else {
      righe.push(`<p class="avviso">Nessun prezzo ${esc(modoTesto)} comunicato per ${esc(nomeCarburante().toLowerCase())}</p>`);
      voce.push(`Nessun prezzo ${modoTesto} per ${nomeCarburante().toLowerCase()}.`);
    }
    const tab = DL.tabellaPrezzi(d);
    if (tab.length) {
      righe.push(`<table class="pop-tab"><tr><th>Carburante</th><th>Self</th><th>Servito</th></tr>${tab.map((r) =>
        `<tr${r.cat === stato.carburante ? ' class="scelto"' : ""}><td>${esc(r.nome)}</td><td>${DL.formattaPrezzo(r.self)}</td><td>${DL.formattaPrezzo(r.servito)}</td></tr>`).join("")}</table>`);
    }
    const p = stato.percorso;
    if (p && d.km != null) {
      righe.push(`<p>${DL.formattaDistanza(d.distanza)} dalla strada · al km ${Math.round(d.km)} di ${Math.round(p.metri / 1000)}</p>`);
      voce.push(distanzaParlata(d.distanza) + " dalla strada, al chilometro " + Math.round(d.km) + " del percorso.");
    } else {
      righe.push(`<p>${DL.formattaDistanza(d.distanza)} · circa ${DL.minutiInAuto(d.distanza)} min in auto</p>`);
      voce.push(distanzaParlata(d.distanza) + ".");
    }
    righe.push('<p class="fonte">Fonte: MIMIT – Osservatorio prezzi carburanti</p>');
    const tappa = p && d.km != null
      ? `<a class="pop-vai pop-tappa" href="${linkTappa(d, p)}" target="_blank" rel="noopener">Fermati qui e prosegui</a>` : "";
    return `<div class="pop" data-voce="${attr(voce.join(" "))}"><h3>${esc(tit)}</h3>${righe.join("")}
      <a class="pop-vai" href="${linkNavigazione(d.la, d.lo)}" target="_blank" rel="noopener">Portami qui</a>${tappa}</div>`;
  }

  // Prezzi più vecchi di cfg.giorniInFondo giorni: sempre in fondo alle classifiche
  const inFondo = (d) => DL.inFondo(d, cfg.giorniInFondo);
  // Solo i prezzi recenti, se ce ne sono; altrimenti tutti quelli con prezzo
  function conPrezzoRecente() {
    const tutti = stato.vicini.filter((d) => d.prezzo != null);
    const recenti = tutti.filter((d) => !inFondo(d));
    return recenti.length ? recenti : tutti;
  }
  function piuEconomico() {
    return conPrezzoRecente()
      .sort((a, b) => a.prezzo - b.prezzo || a.distanza - b.distanza)[0] || null;
  }
  function piuVicino() {
    const conPrezzo = conPrezzoRecente();
    const p = stato.percorso;
    if (p) {
      // Sul percorso: il prossimo distributore davanti a te (se sei sulla strada), altrimenti il primo dalla partenza
      const io = stato.gps ? DL.vicinoAlPercorso(p.perc, stato.gps.lat, stato.gps.lon, 3000) : null;
      const km = io ? io.lungo / 1000 : 0;
      return conPrezzo.filter((d) => d.km >= km).sort((a, b) => a.km - b.km)[0] || null;
    }
    return conPrezzo.sort((a, b) => a.distanza - b.distanza)[0] || null;
  }

  function render() {
    Object.entries(livelli).forEach(([k, g]) => { if (k !== "io") g.clearLayers(); });
    markerPerId.clear();
    if (!stato.centro && !stato.percorso) return;
    const blu = getComputedStyle(document.documentElement).getPropertyValue("--blu").trim() || "#1b4f9c";
    if (stato.percorso) {
      disegnaPercorso(blu);
    } else {
      const { lat, lon } = stato.centro;
      L.circle([lat, lon], {
        radius: stato.raggio, color: blu,
        weight: 1.5, opacity: .6, fillOpacity: .04, dashArray: "6 6", interactive: false
      }).addTo(livelli.raggio);
      if (!stato.centro.daGps) {
        L.circleMarker([lat, lon], { radius: 6, color: "#fff", weight: 2, fillColor: "#172033", fillOpacity: 1 }).addTo(livelli.raggio);
      }
    }

    const migliore = piuEconomico();
    for (const d of stato.vicini) {
      let m;
      if (d.prezzo == null) {
        m = L.marker([d.la, d.lo], { icon: icona("nd"), title: DL.titolo(d) })
          .bindPopup(popupDistributore(d), OPZ_POPUP).addTo(livelli.senzaPrezzo);
      } else {
        const cls = ["prezzo", d.fascia, vecchio(d) ? "vecchio" : "", migliore && migliore.id === d.id ? "top" : ""].join(" ");
        // i più economici sopra gli altri quando si sovrappongono
        const z = d.fascia === "economico" ? 300 : d.fascia === "medio" ? 200 : 100;
        const ic = stato.segnaposto === "prezzo" ? icona(cls, DL.formattaPrezzo(d.prezzo))
          : iconaMarchio(d, cls, stato.segnaposto === "entrambi" ? DL.formattaPrezzo(d.prezzo) : "");
        m = L.marker([d.la, d.lo], { icon: ic, title: DL.titolo(d), zIndexOffset: z + (migliore && migliore.id === d.id ? 500 : 0) })
          .bindPopup(popupDistributore(d), OPZ_POPUP).addTo(livelli.distributori);
      }
      markerPerId.set(d.id, m);
    }

    const st = DL.statistiche(stato.vicini);
    $("k-min").textContent = st.min != null ? DL.formattaPrezzo(st.min) : "–";
    $("k-media").textContent = st.media != null ? DL.formattaPrezzo(st.media) : "–";
    $("k-n").textContent = st.n;
    $("k-unita").textContent = "€/" + unita();
    aggiornaEtichettaMarchi();
    $("btn-economico").disabled = !migliore;
    $("btn-vicino").disabled = !migliore;

    renderLista();
  }

  function voceLista(d) {
    const li = document.createElement("li");
    li.className = "voce";
    li.tabIndex = 0;
    const meta = [`<span>${esc(DL.indirizzo(d))}</span>`];
    if (d.t) meta.push('<span class="tag autostrada">Autostrada</span>');
    if (d.prezzo != null) {
      const g = DL.giorniDa(d.dataPrezzo);
      if (vecchio(d)) meta.push(`<span class="tag vecchio">non aggiornato da ${g} giorni</span>`);
      else meta.push(`<span>${g <= 0 ? "aggiornato oggi" : g === 1 ? "aggiornato ieri" : "aggiornato " + g + " giorni fa"}</span>`);
    } else {
      meta.push(`<span>nessun prezzo ${stato.modo === "servito" ? "servito" : "self"}</span>`);
    }
    li.innerHTML = `
      <div class="icona prezzo ${d.prezzo != null ? d.fascia : "nd"}${vecchio(d) ? " vecchio" : ""}">${d.prezzo != null ? DL.formattaPrezzo(d.prezzo) : "–"}</div>
      ${stato.segnaposto !== "prezzo" ? `<div class="voce-marchio ${d.prezzo != null ? d.fascia : "nd"}">${svgMarchio(DL.gruppoMarchio(d.b))}</div>` : ""}
      <div class="voce-testo">
        <div class="voce-titolo">${esc(DL.titolo(d))}</div>
        <div class="voce-meta">${meta.join("")}</div>
      </div>
      ${stato.percorso && d.km != null
        ? `<div class="voce-dist"><b>km ${Math.round(d.km)}</b><small>a ${DL.formattaDistanza(d.distanza)}</small></div>`
        : `<div class="voce-dist"><b>${DL.formattaDistanza(d.distanza)}</b><small>~${DL.minutiInAuto(d.distanza)} min</small></div>`}`;
    const apri = () => { mostra(d); chiudiElenco(); };
    li.addEventListener("click", apri);
    li.addEventListener("keydown", (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); apri(); } });
    return li;
  }

  function renderLista() {
    const ol = $("lista");
    ol.innerHTML = "";
    const lista = stato.vicini.slice().sort((a, b) => {
      // senza prezzo in fondo, e subito sopra i prezzi più vecchi di 10 giorni
      if ((a.prezzo == null) !== (b.prezzo == null)) return a.prezzo == null ? 1 : -1;
      if (a.prezzo != null && inFondo(a) !== inFondo(b)) return inFondo(a) ? 1 : -1;
      if (stato.ordine === "prezzo") {
        if (a.prezzo != null && a.prezzo !== b.prezzo) return a.prezzo - b.prezzo;
      }
      // sul percorso "per distanza" vuol dire nell'ordine in cui li incontri
      return stato.percorso ? a.km - b.km : a.distanza - b.distanza;
    });
    if (!lista.length) {
      const li = document.createElement("li");
      li.className = "vuoto";
      li.textContent = stato.filtri.size
        ? "Nessun distributore con questi filtri. Prova a toglierne uno o ad allargare il raggio."
        : stato.percorso ? "Nessun distributore vicino alla strada. Prova ad allargare la distanza dalla strada."
        : "Nessun distributore in questo raggio. Prova ad allargarlo.";
      ol.appendChild(li);
      return;
    }
    lista.slice(0, 200).forEach((d) => ol.appendChild(voceLista(d)));
  }

  let introVoce = "", timerIntro;
  function mostra(d, intro) {
    if (!d) return;
    introVoce = intro || "";
    clearTimeout(timerIntro);
    timerIntro = setTimeout(() => { introVoce = ""; }, 3000);
    stato.seguiGps = false;
    mappa.setView([d.la, d.lo], Math.max(mappa.getZoom(), 15));
    const m = markerPerId.get(d.id);
    if (m) setTimeout(() => m.openPopup(), 250);
  }

  // ---------- Posizione ----------
  let marcatoreIo, cerchioPrecisione;

  function impostaCentro(lat, lon, daGps) {
    const prima = stato.centro;
    stato.centro = { lat, lon, daGps };
    const spostato = !prima || prima.daGps !== daGps ||
      DL.distanza(prima.lat, prima.lon, lat, lon) > (cfg.ricaricaDopoMetri || 300);
    if (spostato) {
      mappa.fitBounds(L.latLng(lat, lon).toBounds(stato.raggio * 2.1));
      carica();
    }
  }

  function suPosizione(p) {
    const { latitude: lat, longitude: lon, accuracy: acc } = p.coords;
    stato.gps = { lat, lon, acc };
    if (!marcatoreIo) {
      marcatoreIo = L.marker([lat, lon], { icon: L.divIcon({ className: "", html: '<div class="io-box"><div class="io-cono" hidden></div><div class="io"></div></div>', iconSize: [18, 18] }), zIndexOffset: 1000, interactive: false }).addTo(livelli.io);
      cerchioPrecisione = L.circle([lat, lon], { radius: acc, color: "#2f7cf6", weight: 0, fillOpacity: .12, interactive: false }).addTo(livelli.io);
    } else {
      marcatoreIo.setLatLng([lat, lon]);
      cerchioPrecisione.setLatLng([lat, lon]).setRadius(acc);
    }
    if (window.QuiBussola) QuiBussola.gps(p.coords);   // cono dell'orientamento (bussola.js)
    if (stato.seguiGps && !stato.percorso) impostaCentro(lat, lon, true);
    else if (stato.seguiGps) mappa.panTo([lat, lon]);
  }

  function erroreGps(e) {
    const testi = {
      1: "Posizione non autorizzata. Consenti l'accesso alla posizione oppure cerca un indirizzo.",
      2: "Posizione non disponibile. Cerca un indirizzo qui sopra.",
      3: "Il GPS non risponde. Cerca un indirizzo qui sopra."
    };
    if (!stato.gps) messaggio(testi[e.code] || testi[2], true);
  }

  function avviaGps() {
    if (!("geolocation" in navigator)) {
      messaggio("Questo browser non fornisce la posizione. Cerca un indirizzo qui sopra.", true);
      return;
    }
    if (!window.isSecureContext) {
      messaggio("Il GPS funziona solo su HTTPS. Pubblica l'app su un sito https o cerca un indirizzo.", true);
    }
    navigator.geolocation.watchPosition(suPosizione, erroreGps, { enableHighAccuracy: true, maximumAge: 10000, timeout: 20000 });
  }

  // Cerca un luogo con Nominatim (OpenStreetMap) e restituisce il primo risultato.
  // Capoluoghi di provincia: per «Pavia» Nominatim mette per prima la provincia, che ha lo stesso nome,
  // e il suo punto è il centro della provincia (in campagna). In quel caso vince la città.
  // Comuni: se al confine del comune non è collegato il punto del paese, Nominatim dà il centro geometrico
  // del territorio (per Travacò Siccomario in campagna lungo il Po). In quel caso vince il centro abitato
  // con lo stesso nome o, se in mappa non c'è, il municipio del comune.
  const NOMINATIM = "https://nominatim.openstreetmap.org/search?format=jsonv2&countrycodes=it&accept-language=it";
  const normale = (t) => String(t || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().trim();
  function eProvincia(r) {
    const rango = +r.place_rank;
    return r.addresstype === "province" || r.addresstype === "county" || (r.category === "boundary" && rango >= 10 && rango <= 12);
  }
  function eComune(r) {
    const rango = +r.place_rank;
    return r.category === "boundary" && r.type === "administrative" && rango >= 13 && rango <= 16;
  }
  const ABITATI = ["city", "town", "village", "hamlet", "suburb"];
  async function centroAbitato(comune, q, intesta) {
    const b = (comune.boundingbox || []).map(Number);
    if (b.length !== 4 || b.some(isNaN)) return null;
    // Solo dentro il rettangolo del comune: niente paesi omonimi altrove
    const zona = "&viewbox=" + [b[2], b[1], b[3], b[0]].join(",") + "&bounded=1";
    const lista = await fetchJson(NOMINATIM + "&limit=10&dedupe=0" + zona + "&q=" + encodeURIComponent(q), intesta, 12000);
    const nomi = [normale(q), normale(comune.name)];
    const abitati = (lista || []).filter((r) => r.category === "place" && ABITATI.includes(r.type));
    const perNome = abitati.find((r) => nomi.includes(normale(r.name))) ||
      abitati.find((r) => nomi.some((n) => n && (normale(r.name).startsWith(n) || n.startsWith(normale(r.name)))));
    if (perNome) return perNome;
    // Se in mappa il paese non ha un punto col suo nome (es. Travacò Siccomario) si usa il municipio,
    // ma solo quello del comune cercato: nel rettangolo possono cadere municipi di comuni vicini.
    const municipi = await fetchJson(NOMINATIM + "&limit=10&addressdetails=1" + zona + "&q=municipio", intesta, 12000);
    const comuneDi = (r) => { const a = r.address || {}; return [a.city, a.town, a.village, a.municipality].map(normale); };
    return (municipi || []).find((r) => r.category === "amenity" && r.type === "townhall" &&
      comuneDi(r).includes(normale(comune.name))) || null;
  }
  async function cercaLuogo(q) {
    const intesta = { headers: { Accept: "application/json" } };
    let [primo] = await fetchJson(NOMINATIM + "&limit=1&q=" + encodeURIComponent(q), intesta, 12000);
    if (!primo) return primo;
    if (eProvincia(primo)) {
      try {
        const [citta] = await fetchJson(NOMINATIM + "&limit=1&featureType=city&q=" + encodeURIComponent(q), intesta, 12000);
        if (citta && (normale(citta.name) === normale(primo.name) || normale(citta.name) === normale(q))) primo = citta;
      } catch (e) { /* senza seconda risposta resta il primo risultato */ }
    }
    if (eComune(primo)) {
      try {
        const abitato = await centroAbitato(primo, q, intesta);
        if (abitato) return abitato;
      } catch (e) { /* senza risposta resta il punto del comune */ }
    }
    return primo;
  }

  // ---------- Ricerca indirizzo (finestra "Vai a") ----------
  function apriVai() {
    chiudiFormPercorso();
    $("form-cerca").hidden = false;
    $("btn-vai").setAttribute("aria-expanded", "true");
    setTimeout(() => $("cerca-indirizzo").focus(), 50);
  }
  function chiudiVai() {
    if ($("form-cerca").hidden) return false;
    $("form-cerca").hidden = true;
    $("btn-vai").setAttribute("aria-expanded", "false");
    return true;
  }
  $("btn-vai").addEventListener("click", () => { if (!chiudiVai()) apriVai(); });
  $("btn-chiudi-vai").addEventListener("click", chiudiVai);
  $("form-cerca").addEventListener("submit", async (e) => {
    e.preventDefault();
    const q = $("cerca-indirizzo").value.trim();
    if (!q) return;
    messaggio("Cerco “" + q + "”…");
    try {
      const primo = await cercaLuogo(q);
      if (!primo) { messaggio("Indirizzo non trovato. Prova ad aggiungere la città.", true); return; }
      stato.seguiGps = false;
      $("cerca-indirizzo").blur();
      chiudiVai();
      if (stato.percorso) chiudiPercorso(true);
      impostaCentro(+primo.lat, +primo.lon, false);
    } catch (err) {
      messaggio("Ricerca non riuscita. Controlla la connessione.", true);
    }
  });

  // ---------- Distributori sul percorso ----------
  // Scrivi partenza e arrivo: il percorso in auto lo calcola OSRM (servizio gratuito basato su OpenStreetMap),
  // poi l'app mostra solo i distributori vicini alla strada.
  async function geocodifica(q) {
    const url = "https://nominatim.openstreetmap.org/search?format=jsonv2&limit=1&countrycodes=it&accept-language=it&q=" + encodeURIComponent(q);
    const [primo] = await fetchJson(url, { headers: { Accept: "application/json" } }, 12000);
    if (!primo) return null;
    const nome = (primo.name || String(primo.display_name || q).split(",")[0] || q).trim();
    return { lat: +primo.lat, lon: +primo.lon, nome };
  }

  async function calcolaPercorso(da, a, evita) {
    const base = "https://router.project-osrm.org/route/v1/driving/" +
      `${da.lon.toFixed(6)},${da.lat.toFixed(6)};${a.lon.toFixed(6)},${a.lat.toFixed(6)}?overview=full&geometries=geojson`;
    let r = null, evitate = false;
    if (evita) {
      try { r = await fetchJson(base + "&exclude=motorway", {}, 20000); evitate = r && r.code === "Ok"; } catch (e) { r = null; }
    }
    if (!evitate) r = await fetchJson(base, {}, 20000);
    if (!r || r.code !== "Ok" || !r.routes || !r.routes.length) throw new Error("percorso non trovato");
    const rt = r.routes[0];
    return {
      punti: rt.geometry.coordinates.map(([lon, lat]) => [lat, lon]),
      metri: rt.distance, secondi: rt.duration,
      autostradeEvitate: evitate, evitaNonRiuscito: evita && !evitate
    };
  }

  const kmPercorso = (p) => Math.round(p.metri / 1000) + " km";
  let lineaPercorso = null;
  function disegnaPercorso(blu) {
    const p = stato.percorso;
    L.polyline(p.perc.punti, { color: "#fff", weight: 9, opacity: .9, interactive: false }).addTo(livelli.raggio);
    lineaPercorso = L.polyline(p.perc.punti, { color: blu, weight: 5, opacity: .9, interactive: false }).addTo(livelli.raggio);
    const pin = (cls, testo) => L.divIcon({ className: "", html: `<div class="perc-pin ${cls}">${testo}</div>`, iconSize: [26, 26], iconAnchor: [13, 13] });
    const pts = p.perc.punti;
    L.marker(pts[0], { icon: pin("da", "P"), interactive: false, zIndexOffset: 900 }).addTo(livelli.raggio);
    L.marker(pts[pts.length - 1], { icon: pin("a", "A"), interactive: false, zIndexOffset: 900 }).addTo(livelli.raggio);
  }

  function aggiornaModoPercorso() {
    const p = stato.percorso;
    $("percorso-barra").hidden = !p;
    $("btn-percorso").setAttribute("aria-pressed", String(!!p));
    $("raggio").disabled = !!p;
    $("raggio").title = p ? "Sul percorso conta la distanza dalla strada" : "";
    const chip = document.querySelector('.chip.ordine[data-ordine="distanza"]');
    if (chip) chip.textContent = p ? "Lungo il percorso" : "Per distanza";
    if (p) {
      $("percorso-testo").textContent = `${p.daGps ? "Verso " + p.a : p.da + " → " + p.a} · ${kmPercorso(p)} · ${DL.formattaDurata(p.secondi)}`;
    }
  }

  function apriPercorso() {
    chiudiVai();
    $("percorso").hidden = false;
    $("btn-percorso").setAttribute("aria-expanded", "true");
    const a = $("perc-a");
    setTimeout(() => (a.value ? $("btn-perc-vai") : a).focus(), 50);
  }
  function chiudiFormPercorso() {
    if ($("percorso").hidden) return false;
    $("percorso").hidden = true;
    $("btn-percorso").setAttribute("aria-expanded", "false");
    return true;
  }
  // Esce dal percorso e torna ai distributori intorno a te (o al punto cercato, se "silenzioso")
  function chiudiPercorso(silenzioso) {
    if (!stato.percorso) return;
    stato.percorso = null;
    lineaPercorso = null;
    stato.tutti = [];
    aggiornaModoPercorso();
    if (silenzioso) return;
    stato.seguiGps = true;
    if (stato.gps) {
      stato.centro = null;
      impostaCentro(stato.gps.lat, stato.gps.lon, true);
    } else if (stato.centro) {
      mappa.fitBounds(L.latLng(stato.centro.lat, stato.centro.lon).toBounds(stato.raggio * 2.1));
      carica();
    } else render();
  }

  $("perc-da").value = leggiPref("percDa", "");
  $("perc-a").value = leggiPref("percA", "");
  $("perc-fascia").value = leggiPref("percFascia", "1000");
  if (!$("perc-fascia").value) $("perc-fascia").value = "1000";
  $("perc-evita").checked = leggiPref("percEvita", "0") === "1";

  $("percorso").addEventListener("submit", async (e) => {
    e.preventDefault();
    const testoDa = $("perc-da").value.trim(), testoA = $("perc-a").value.trim();
    if (!testoA) { $("perc-a").focus(); return; }
    const fascia = +$("perc-fascia").value || 1000;
    const evita = $("perc-evita").checked;
    salvaPref("percDa", testoDa); salvaPref("percA", testoA);
    salvaPref("percFascia", fascia); salvaPref("percEvita", evita ? "1" : "0");
    const vai = $("btn-perc-vai");
    const avviso = (t) => { $("perc-errore").textContent = t; $("perc-errore").hidden = !t; };
    avviso("");
    vai.disabled = true;
    vai.textContent = "Calcolo il percorso…";
    try {
      let da;
      if (!testoDa || /^(la )?mia posizione$|^qui$/i.test(testoDa)) {
        if (!stato.gps) { avviso("Posizione non ancora disponibile: scrivi anche da dove parti."); return; }
        da = { lat: stato.gps.lat, lon: stato.gps.lon, nome: "la tua posizione", gps: true };
      } else {
        da = await geocodifica(testoDa);
        if (!da) { avviso("Partenza non trovata. Prova ad aggiungere la città."); return; }
      }
      const a = await geocodifica(testoA);
      if (!a) { avviso("Arrivo non trovato. Prova ad aggiungere la città."); return; }
      const r = await calcolaPercorso(da, a, evita);
      impostaPercorso(da, a, r, fascia);
    } catch (err) {
      console.warn("Percorso non calcolato", err);
      avviso("Non riesco a calcolare il percorso. Controlla la connessione e riprova.");
    } finally {
      vai.disabled = false;
      vai.textContent = "Mostra i distributori";
    }
  });
  function impostaPercorso(da, a, r, fascia) {
    stato.percorso = {
      perc: DL.indicizzaPercorso(r.punti), da: da.nome, daGps: !!da.gps, a: a.nome, arrivo: [a.lat, a.lon],
      metri: r.metri, secondi: r.secondi, fascia
    };
    stato.tutti = [];
    stato.seguiGps = false;
    chiudiFormPercorso();
    aggiornaModoPercorso();
    mappa.closePopup();
    render();
    if (lineaPercorso) mappa.fitBounds(lineaPercorso.getBounds(), { padding: [30, 30] });
    if (r.evitaNonRiuscito) toast("Non è stato possibile evitare le autostrade: percorso normale.");
    if (window.goatcounter && window.goatcounter.count) window.goatcounter.count({ path: "percorso", title: "Distributori sul percorso", event: true });
    carica();
  }

  // ---------- Comandi dall'app Qui Car (Siri, Comandi Rapidi) ----------
  // Il comando «Distributore sul percorso» apre l'app e chiama QuiCar.mostraPercorso: si vede lo stesso
  // percorso del pulsante Percorso, con i distributori lungo la strada e il riquadro di quello scelto.
  // La lettura e la domanda «Ti porto lì?» le fa il comando (Siri), quindi qui il riquadro resta muto.
  const attendi = (ms) => new Promise((ok) => setTimeout(ok, ms));
  let popupMuto = false;
  window.QuiCar = {
    async mostraPercorso(o) {
      suoniSospesiFino = Date.now() + 120000;
      try {
        if (o.carburante && DL.CARBURANTI[o.carburante] && o.carburante !== stato.carburante) {
          stato.carburante = o.carburante;      // solo per questa volta: non cambia la scelta salvata
          $("carburante").value = o.carburante;
        }
        for (let i = 0; !stato.gps && i < 40; i++) await attendi(500);
        if (!stato.gps) { toast("Posizione non disponibile: non riesco a mostrare il percorso."); return "gps"; }
        const da = { lat: stato.gps.lat, lon: stato.gps.lon, nome: "la tua posizione", gps: true };
        const a = { lat: +o.lat, lon: +o.lon, nome: o.nome || "destinazione" };
        $("perc-da").value = ""; $("perc-a").value = a.nome;
        const fascia = +o.fascia || +leggiPref("percFascia", "1000") || 1000;
        const r = await calcolaPercorso(da, a, leggiPref("percEvita", "0") === "1");
        impostaPercorso(da, a, r, fascia);
        await attendi(100);
        for (let i = 0; stato.caricando && i < 60; i++) await attendi(500);
        const d = stato.vicini.find((x) => String(x.i) === String(o.id)) || piuEconomico();
        if (d) { popupMuto = true; mostra(d); setTimeout(() => { popupMuto = false; }, 3000); }
        return d ? "ok" : "vuoto";
      } catch (e) {
        console.warn("Percorso dal comando non riuscito", e);
        toast("Non riesco a calcolare il percorso. Controlla la connessione.");
        return "errore";
      }
    }
  };

  $("btn-percorso").addEventListener("click", () => { if (!chiudiFormPercorso()) apriPercorso(); });
  $("btn-chiudi-form-percorso").addEventListener("click", chiudiFormPercorso);
  $("percorso-testo").addEventListener("click", () => {
    if (lineaPercorso) { stato.seguiGps = false; mappa.fitBounds(lineaPercorso.getBounds(), { padding: [30, 30] }); }
    apriPercorso();
  });
  $("btn-esci-percorso").addEventListener("click", () => { chiudiFormPercorso(); chiudiPercorso(); });
  $("btn-perc-inverti").addEventListener("click", () => {
    const x = $("perc-da").value; $("perc-da").value = $("perc-a").value; $("perc-a").value = x;
  });

  // ---------- Controlli ----------
  $("btn-centra").addEventListener("click", () => {
    stato.seguiGps = true;
    if (stato.gps && stato.percorso) {
      // sul percorso la mappa ti segue senza uscire dal percorso
      mappa.setView([stato.gps.lat, stato.gps.lon], Math.max(mappa.getZoom(), 14));
    } else if (stato.gps) {
      impostaCentro(stato.gps.lat, stato.gps.lon, true);
      mappa.fitBounds(L.latLng(stato.gps.lat, stato.gps.lon).toBounds(stato.raggio * 2.1));
    } else toast("Posizione non ancora disponibile.");
  });
  $("btn-aggiorna").addEventListener("click", () => carica(true));
  // Prima del testo del riquadro si dice perché è stato scelto: le stesse frasi di Siri e Comandi Rapidi
  // (Logica.fraseComando e fraseSulPercorso nell'app per iPhone).
  const nomeBreve = (t) => String(t || "").split(",")[0].trim();
  $("btn-economico").addEventListener("click", () => {
    const d = piuEconomico();
    const p = stato.percorso;
    if (d) mostra(d, p ? `Verso ${nomeBreve(p.a)}, il più economico sulla strada.` : "Il più economico.");
    else toast("Nessun prezzo disponibile in questo raggio.");
  });
  $("btn-vicino").addEventListener("click", () => {
    const d = piuVicino();
    if (d) mostra(d, stato.percorso ? "Il prossimo sulla strada." : "Il più vicino.");
    else toast("Nessun distributore con prezzo in questo raggio.");
  });

  $("raggio").value = String(stato.raggio);
  $("raggio").addEventListener("change", (e) => {
    stato.raggio = +e.target.value;
    salvaPref("raggio", stato.raggio);
    if (stato.centro && !stato.percorso) {
      mappa.fitBounds(L.latLng(stato.centro.lat, stato.centro.lon).toBounds(stato.raggio * 2.1));
      carica();
    }
  });
  $("carburante").value = stato.carburante;
  $("carburante").addEventListener("change", (e) => {
    stato.carburante = e.target.value;
    salvaPref("carburante", stato.carburante);
    mappa.closePopup();
    ricalcola();
    toast("Ora vedi: " + nomeCarburante() + " " + (stato.modo === "servito" ? "servito" : "self"));
  });
  $("modo").value = stato.modo;
  $("modo").addEventListener("change", (e) => {
    stato.modo = e.target.value;
    salvaPref("modo", stato.modo);
    ricalcola();
  });
  function aggiornaChipOrdine() {
    document.querySelectorAll(".chip.ordine").forEach((c) => c.setAttribute("aria-pressed", String(c.dataset.ordine === stato.ordine)));
  }
  aggiornaChipOrdine();
  document.querySelectorAll(".chip.ordine").forEach((c) => c.addEventListener("click", () => {
    stato.ordine = c.dataset.ordine;
    salvaPref("ordine", stato.ordine);
    aggiornaChipOrdine();
    renderLista();
  }));
  document.querySelectorAll(".chip.filtro").forEach((c) => c.addEventListener("click", () => {
    const f = c.dataset.filtro;
    const on = !stato.filtri.has(f);
    on ? stato.filtri.add(f) : stato.filtri.delete(f);
    c.setAttribute("aria-pressed", String(on));
    ricalcola();
  }));
  function apriElenco() {
    $("pannello").hidden = false;
    $("btn-elenco").setAttribute("aria-expanded", "true");
    $("btn-chiudi").focus();
  }
  function chiudiElenco() {
    if ($("pannello").hidden) return;
    $("pannello").hidden = true;
    $("btn-elenco").setAttribute("aria-expanded", "false");
    $("btn-elenco").focus();
  }
  // Condividi su WhatsApp: messaggio già scritto con il link all'app (?ref=whatsapp per GoatCounter)
  const linkApp = location.origin + location.pathname + "?ref=whatsapp";
  $("btn-condividi").href = "https://wa.me/?text=" + encodeURIComponent(
    "Ti consiglio Qui-Distributori: trovi i distributori di carburante vicino a te con i prezzi aggiornati. " +
    "Gratis e senza registrazione: " + linkApp);
  $("btn-condividi").addEventListener("click", () => {
    if (window.goatcounter && window.goatcounter.count) window.goatcounter.count({ path: "condividi-whatsapp", title: "Condividi su WhatsApp", event: true });
  });
  $("btn-elenco").addEventListener("click", apriElenco);
  $("btn-chiudi").addEventListener("click", chiudiElenco);

  // ---------- Guida ----------
  let tornaA = null;
  function apriGuida(e) {
    tornaA = e && e.currentTarget ? e.currentTarget : $("btn-guida");
    $("guida").hidden = false;
    $("guida").querySelector(".pannello-corpo").scrollTop = 0;
    $("btn-guida").setAttribute("aria-expanded", "true");
    $("btn-chiudi-guida").focus();
  }
  function chiudiGuida() {
    if ($("guida").hidden) return false;
    $("guida").hidden = true;
    $("btn-guida").setAttribute("aria-expanded", "false");
    if (tornaA && tornaA.offsetParent) tornaA.focus();
    return true;
  }
  $("btn-guida").addEventListener("click", apriGuida);
  $("btn-chiudi-guida").addEventListener("click", chiudiGuida);
  $("guida").querySelectorAll(".g-indice a").forEach((a) => a.addEventListener("click", (e) => {
    e.preventDefault();
    const dest = $("guida").querySelector(a.getAttribute("href"));
    if (dest) dest.scrollIntoView({ behavior: "smooth", block: "start" });
  }));
  $("guida-versione").textContent = "Versione " + (cfg.versione || "");
  document.addEventListener("keydown", (e) => { if (e.key === "Escape" && !chiudiMarchi() && !chiudiGuida() && !chiudiFormPercorso() && !chiudiVai()) chiudiElenco(); });

  // ---------- Lettura vocale dei riquadri ----------
  let letturaAttiva = leggiPref("lettura", "1") !== "0";
  const sintesi = window.speechSynthesis;
  // Sceglie la voce italiana più naturale installata sul telefono, in quest'ordine:
  // Premium, poi Natural/Neural, poi Migliorata (Enhanced), poi Siri, poi Google, poi le altre.
  // Le voci "buffe" dell'iPhone (Eddy, Flo, Nonna, Nonno, Reed, Rocko, Sandy, Shelley) sono escluse.
  const VOCI_BUFFE = /eloquence|\b(eddy|flo|grandma|grandpa|nonna|nonno|reed|rocko|sandy|shelley)\b/i;
  function punteggioVoce(v) {
    const n = (v.name || "") + " " + (v.voiceURI || "");
    let p = 0;
    if (/premium/i.test(n)) p = 50;
    else if (/natural|neural/i.test(n)) p = 40;
    else if (/enhanced|migliorat/i.test(n)) p = 30;
    else if (/siri/i.test(n)) p = 20;
    else if (/google/i.test(n)) p = 10;
    if (/^it[-_]IT/i.test(v.lang)) p += 2;
    if (v.localService) p += 1;
    return p;
  }
  function vocItaliana() {
    const voci = sintesi ? sintesi.getVoices() : [];
    const it = voci.filter((v) => /^it([-_]|$)/i.test(v.lang || ""));
    const buone = it.filter((v) => !VOCI_BUFFE.test((v.name || "") + " " + (v.voiceURI || "")));
    const scelta = (buone.length ? buone : it).slice().sort((a, b) => punteggioVoce(b) - punteggioVoce(a));
    return scelta[0] || null;
  }
  function leggi(testo, fine) {
    if (!sintesi || !testo) return;
    sintesi.cancel();
    const u = new SpeechSynthesisUtterance(testo);
    u.lang = "it-IT";
    const v = vocItaliana();
    if (v) u.voice = v;
    u.rate = 1;
    if (fine) u.onend = fine;
    sintesi.speak(u);
  }

  // ---------- «Ti porto lì?» a voce ----------
  // Dopo la lettura del riquadro, e una pausa per guardare lo schermo, l'app chiede «Ti porto lì?»
  // e ascolta la risposta: se dici «sì» fa come il pulsante «Portami qui» (sul percorso: «Fermati
  // qui e prosegui»). Ascolta con il riconoscimento vocale delle app Qui Car o del browser.
  let domanda = leggiPref("domanda", "3");
  let giroDomanda = 0;   // cambia a ogni riquadro aperto o chiuso: annulla domande vecchie
  const Riconoscimento = window.SpeechRecognition || window.webkitSpeechRecognition;
  const ascoltoApp = !!((window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.quiCarAscolta) || window.QuiCarAscolto);
  const puoAscoltare = ascoltoApp || !!Riconoscimento;
  let richiesteApp = 0;
  const risposteApp = {};
  window.__quiCarRisposta = (id, testo) => { const r = risposteApp[id]; delete risposteApp[id]; if (r) r(testo || ""); };
  function ascolta() {
    // App Qui Car per iPhone
    const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.quiCarAscolta;
    if (h) return h.postMessage("ascolta").then((t) => t || "").catch(() => "");
    // App Qui Car per Android
    if (window.QuiCarAscolto) {
      return new Promise((ok) => {
        const id = "r" + (++richiesteApp);
        risposteApp[id] = ok;
        setTimeout(() => window.__quiCarRisposta(id, ""), 12000);
        window.QuiCarAscolto.ascolta(id);
      });
    }
    // Browser (Chrome, Safari)
    if (!Riconoscimento) return Promise.resolve("");
    return new Promise((ok) => {
      const r = new Riconoscimento();
      r.lang = "it-IT"; r.interimResults = false; r.maxAlternatives = 3;
      let fatto = false;
      const fine = (t) => { if (!fatto) { fatto = true; ok(t); } };
      r.onresult = (e) => fine(Array.from(e.results[0] || []).map((a) => a.transcript).join(" "));
      r.onerror = () => fine("");
      r.onend = () => fine("");
      try { r.start(); } catch (err) { fine(""); }
      setTimeout(() => { try { r.stop(); } catch (err) { /* già fermo */ } }, 6000);
    });
  }
  const RISPOSTA_SI = /(^|[^a-zà-ù])(s[iì]|certo|ok|okay|vai|andiamo|portami|perfetto|volentieri)(?![a-zà-ù])/i;
  function apriNavigatore(url) {
    // Nelle app il link lo apre l'app stessa (Google Maps o Mappe); nel browser una nuova scheda.
    if (/QuiCar\//.test(navigator.userAgent || "")) { location.href = url; return; }
    const w = window.open(url, "_blank", "noopener");
    if (!w) location.href = url;
  }
  // Stesse frasi di Siri e Comandi Rapidi (Logica.domanda… nell'app per iPhone)
  function chiediSePortare(pop, giro) {
    const tappa = pop.querySelector(".pop-tappa");
    const link = tappa || pop.querySelector(".pop-vai");
    if (!link || domanda === "no" || !puoAscoltare || giro !== giroDomanda) return;
    setTimeout(() => {
      if (giro !== giroDomanda) return;
      leggi(tappa ? "Ti porto lì e poi a destinazione?" : "Ti porto lì?", async () => {
        if (giro !== giroDomanda) return;
        const risposta = await ascolta();
        if (giro !== giroDomanda) return;
        if (RISPOSTA_SI.test(risposta)) {
          leggi(tappa ? "Ti porto lì e poi a destinazione." : "Ti porto lì.");
          apriNavigatore(link.href);
        }
      });
    }, (+domanda || 0) * 1000);
  }
  mappa.on("popupopen", (e) => {
    const giro = ++giroDomanda;
    if (popupMuto) { popupMuto = false; return; }
    if (!letturaAttiva) return;
    const el = e.popup.getElement && e.popup.getElement();
    const pop = el ? el.querySelector(".pop") : null;
    const intro = introVoce;
    introVoce = "";
    if (pop) leggi((intro ? intro + " " : "") + pop.dataset.voce, () => chiediSePortare(pop, giro));
  });
  // I riquadri non vanno né sopra né sotto i pulsanti (barra in alto, pulsanti tondi a destra,
  // pulsanti in basso, barra del percorso, etichetta dei marchi). Quando si apre, la mappa si sposta per lasciarlo nella zona libera;
  // se poi la mappa viene spostata e il riquadro finisce sotto un pulsante, torna al suo posto.
  function zonaLibera() {
    const m = mappa.getContainer().getBoundingClientRect();
    const z = { top: m.top + 12, left: m.left + 12, right: m.right - 12, bottom: m.bottom - 12 };
    const vis = (el) => el && !el.hidden && el.offsetParent !== null ? el.getBoundingClientRect() : null;
    const col = vis(document.querySelector(".fab-col"));
    if (col) z.right = Math.min(z.right, col.left - 8);
    const az = vis(document.querySelector(".fab-azioni"));
    if (az) z.bottom = Math.min(z.bottom, az.top - 8);
    // con le icone dei marchi sotto la punta del riquadro c'è mezza icona (22 px) da lasciare libera
    if (stato.segnaposto !== "prezzo") z.bottom -= 22;
    for (const sel of ["#percorso-barra", "#filtro-marchi", "#percorso", "#form-cerca"]) {
      const r = vis(document.querySelector(sel));
      if (r && r.bottom > z.top) z.top = r.bottom + 8;
    }
    return z;
  }
  function spostamentoRiquadro(popup) {
    const el = popup && popup.getElement && popup.getElement();
    if (!el) return null;
    const r = el.getBoundingClientRect(), z = zonaLibera();
    let dx = 0, dy = 0;
    if (r.right > z.right) dx = r.right - z.right;
    if (r.left - dx < z.left) dx = r.left - z.left;
    if (r.bottom > z.bottom) dy = r.bottom - z.bottom;
    if (r.top - dy < z.top) dy = r.top - z.top; // troppo alto per lo spazio: si vede l'inizio del riquadro
    return { dx: Math.round(dx), dy: Math.round(dy) };
  }
  let riquadroInSpostamento = false;
  function liberaRiquadro(popup) {
    const s = spostamentoRiquadro(popup);
    if (!s || (Math.abs(s.dx) < 2 && Math.abs(s.dy) < 2)) return;
    riquadroInSpostamento = true;
    mappa.panBy([s.dx, s.dy], { animate: true, duration: 0.25 });
  }
  mappa.on("popupopen", (e) => { requestAnimationFrame(() => liberaRiquadro(e.popup)); });
  mappa.on("moveend", () => {
    if (riquadroInSpostamento) { riquadroInSpostamento = false; return; }
    const popup = mappa._popup;
    if (!popup || !mappa.hasLayer(popup)) return;
    const s = spostamentoRiquadro(popup);
    if (!s || (Math.abs(s.dx) < 2 && Math.abs(s.dy) < 2)) return;
    liberaRiquadro(popup); // finito sotto un pulsante (spostato dalla persona o dall'app): torna nello spazio libero
  });
  window.addEventListener("resize", () => { if (mappa._popup && mappa.hasLayer(mappa._popup)) liberaRiquadro(mappa._popup); });
  mappa.on("popupclose", () => { giroDomanda++; if (sintesi && (sintesi.speaking || sintesi.pending)) sintesi.cancel(); });
  if (puoAscoltare && sintesi) $("riga-domanda").hidden = false;
  $("domanda").value = domanda;
  $("domanda").addEventListener("change", (e) => { domanda = e.target.value; salvaPref("domanda", domanda); });
  if (!sintesi) { $("riga-lettura").hidden = true; }
  $("lettura").value = letturaAttiva ? "1" : "0";
  $("lettura").addEventListener("change", (e) => {
    letturaAttiva = e.target.value === "1";
    salvaPref("lettura", letturaAttiva ? "1" : "0");
    if (letturaAttiva) leggi("Lettura vocale attiva.");
    else if (sintesi) sintesi.cancel();
  });

  // ---------- Marchi e segnaposto ----------
  // MARCHI: menu a scelta multipla (nessuna spunta o tutte = tutti i marchi). SEGNAPOSTO: prezzo, icona del
  // marchio o icona con il prezzo. La scelta dei marchi passa anche all'app (Siri, CarPlay, Android Auto).
  const testoMarchi = () => stato.marchi ? DL.MARCHI.filter((m) => stato.marchi.has(m.id)).map((m) => m.nome).join(", ") : "Tutti i marchi";
  function aggiornaEtichettaMarchi() {
    $("marchi-testo").textContent = testoMarchi();
    $("filtro-marchi").hidden = !stato.marchi;
    $("filtro-marchi-testo").textContent = testoMarchi();
  }
  function disegnaMenuMarchi() {
    const conta = {};
    for (const d of stato.tutti) {
      if (stato.centro && !stato.percorso && DL.distanza(stato.centro.lat, stato.centro.lon, d.la, d.lo) > stato.raggio) continue;
      const g = DL.gruppoMarchio(d.b); conta[g] = (conta[g] || 0) + 1;
    }
    const scelti = stato.marchi || new Set();
    $("marchi-lista").innerHTML = DL.MARCHI.map((m) => {
      const n = conta[m.id] || 0;
      const quanti = stato.percorso ? "" : `<small>${n ? n + (n === 1 ? " distributore" : " distributori") + " entro " + DL.formattaDistanza(stato.raggio) : "nessuno entro " + DL.formattaDistanza(stato.raggio)}</small>`;
      return `<label class="marchio">${svgMarchio(m.id)}<span class="marchio-nome">${esc(m.nome)}${quanti}</span>
        <input type="checkbox" value="${m.id}"${scelti.has(m.id) ? " checked" : ""}><span class="spunta" aria-hidden="true"></span></label>`;
    }).join("");
  }
  function impostaMarchi(ids) {
    stato.marchi = DL.leggiMarchi([...ids].join(","));
    salvaPref("marchi", stato.marchi ? [...stato.marchi].join(",") : "");
    mappa.closePopup();
    ricalcola();
    aggiornaEtichettaMarchi();
    riassuntoImpostazioni();
  }
  function apriMarchi() {
    disegnaMenuMarchi();
    $("menu-marchi").hidden = false;
    $("btn-marchi").setAttribute("aria-expanded", "true");
  }
  function chiudiMarchi() {
    if ($("menu-marchi").hidden) return false;
    $("menu-marchi").hidden = true;
    $("btn-marchi").setAttribute("aria-expanded", "false");
    return true;
  }
  $("btn-marchi").addEventListener("click", apriMarchi);
  $("filtro-marchi").addEventListener("click", apriMarchi);
  $("btn-marchi-fatto").addEventListener("click", chiudiMarchi);
  $("menu-marchi").addEventListener("click", (e) => { if (e.target === $("menu-marchi")) chiudiMarchi(); });
  $("marchi-lista").addEventListener("change", () => {
    impostaMarchi([...$("marchi-lista").querySelectorAll("input:checked")].map((i) => i.value));
  });
  $("btn-marchi-tutti").addEventListener("click", () => { impostaMarchi([]); disegnaMenuMarchi(); });
  $("segnaposto").value = stato.segnaposto;
  $("segnaposto").addEventListener("change", (e) => {
    stato.segnaposto = e.target.value;
    salvaPref("segnaposto", stato.segnaposto);
    render();
  });
  aggiornaEtichettaMarchi();

  // ---------- Auto-refresh ----------
  // Ogni N secondi torna sulla tua posizione e ricalcola i distributori vicini.
  // I prezzi vengono riscaricati solo se il sito ne ha di nuovi (controllo ogni 15 minuti).
  let timerAuto;
  function autoAggiorna() {
    if (document.hidden || !stato.gps) return;
    stato.seguiGps = true;
    if (stato.percorso) {
      // sul percorso: la mappa ti segue, i distributori restano quelli lungo la strada
      mappa.setView([stato.gps.lat, stato.gps.lon], Math.max(mappa.getZoom(), 12));
      carica(false, true);
      return;
    }
    stato.centro = { lat: stato.gps.lat, lon: stato.gps.lon, daGps: true };
    mappa.setView([stato.gps.lat, stato.gps.lon], Math.max(mappa.getZoom(), 13));
    carica(false, true);
  }
  function impostaAuto(sec) {
    clearInterval(timerAuto);
    if (sec > 0) timerAuto = setInterval(autoAggiorna, sec * 1000);
    autoAttivo = sec > 0;
    aggiornaSchermoAcceso();
    salvaPref("auto", sec);
  }

  // ---------- Schermo sempre acceso (Wake Lock) ----------
  let autoAttivo = false, bloccoSchermo = null, richiestaInCorso = false;
  function mostraOcchio() { $("occhio").hidden = !bloccoSchermo; }
  async function aggiornaSchermoAcceso() {
    const vuole = autoAttivo && document.visibilityState === "visible";
    if (!vuole) {
      if (bloccoSchermo) { const b = bloccoSchermo; bloccoSchermo = null; b.release().catch(() => {}); }
      mostraOcchio();
      return;
    }
    if (bloccoSchermo || richiestaInCorso || !("wakeLock" in navigator)) { mostraOcchio(); return; }
    richiestaInCorso = true;
    try {
      const b = await navigator.wakeLock.request("screen");
      b.addEventListener("release", () => { if (bloccoSchermo === b) { bloccoSchermo = null; mostraOcchio(); } });
      if (autoAttivo && document.visibilityState === "visible") bloccoSchermo = b;
      else b.release().catch(() => {});
    } catch (e) { /* non supportato o negato: l'app funziona lo stesso */ }
    richiestaInCorso = false;
    mostraOcchio();
  }
  document.addEventListener("visibilitychange", aggiornaSchermoAcceso);
  document.addEventListener("pointerdown", () => { if (autoAttivo && !bloccoSchermo) aggiornaSchermoAcceso(); }, { passive: true });

  // Riassunto delle impostazioni sul pulsante chiuso, es. "Self · 120 s · Suoni sì"
  function riassuntoImpostazioni() {
    const testo = (id) => { const s = $(id); return s && s.selectedOptions[0] ? s.selectedOptions[0].textContent : ""; };
    const auto = $("auto-refresh").value === "0" ? "refresh spento" : $("auto-refresh").value + " s";
    $("imp-riassunto").textContent = [testo("modo"), auto, testo("sfondo"), stato.marchi ? testoMarchi() : ""].filter(Boolean).join(" · ");
  }
  for (const id of ["modo", "auto-refresh", "suoni", "sfondo", "lettura"]) $(id).addEventListener("change", riassuntoImpostazioni);
  setTimeout(riassuntoImpostazioni, 0);

  let secAuto = cfg.autoRefreshSecondi ?? 120;
  const salvato = leggiPref("auto", null);
  if (salvato !== null && ["0", "30", "60", "120"].includes(salvato)) secAuto = +salvato;
  $("auto-refresh").value = String(secAuto);
  impostaAuto(secAuto);
  $("auto-refresh").addEventListener("change", (e) => {
    impostaAuto(+e.target.value);
    toast(+e.target.value ? `Auto-refresh ogni ${e.target.value} secondi` : "Auto-refresh disattivato");
  });
  $("sfondo").value = sfondoAttivo;
  $("sfondo").addEventListener("change", (e) => impostaSfondo(e.target.value));
  $("suoni").value = suoniAttivi ? "1" : "0";
  $("suoni").addEventListener("change", (e) => {
    suoniAttivi = e.target.value === "1";
    salvaPref("suoni", suoniAttivi ? "1" : "0");
    sbloccaAudio();
    if (suoniAttivi) setTimeout(SUONO.aggiornato, 150); // prova
  });

  // Ogni 15 minuti controlla se il sito ha prezzi nuovi
  setInterval(() => { if ((stato.centro || stato.percorso) && !stato.caricando && !document.hidden) carica(false, true); }, 15 * 60000);

  // Numero di versione nell'ultima riga della pagina Elenco
  $("elenco-versione").textContent = "Versione " + (cfg.versione || "");

  $("btn-economico").disabled = true;
  $("btn-vicino").disabled = true;
  avviaGps();

  if ("serviceWorker" in navigator && window.isSecureContext) {
    const cerano = !!navigator.serviceWorker.controller;
    let ricaricata = false;
    navigator.serviceWorker.addEventListener("controllerchange", () => {
      if (cerano && !ricaricata) { ricaricata = true; location.reload(); }
    });
    navigator.serviceWorker.register("sw.js").then((reg) => reg.update()).catch(() => {});
  }
})();

// Halo — simulations interactives pour le site. Aucun son : tout est faux, juste pour voir comment ça marche.
(() => {
  "use strict";

  // ——— Icônes ———
  const svg = (w, body, vb = "0 0 24 24") => `<svg width="${w}" height="${w}" viewBox="${vb}" aria-hidden="true">${body}</svg>`;
  const P = {
    play: '<path d="M7 4.6v14.8a1 1 0 0 0 1.5.86l12.4-7.4a1 1 0 0 0 0-1.72L8.5 3.74A1 1 0 0 0 7 4.6z"/>',
    pause: '<rect x="5.5" y="3.8" width="4.4" height="16.4" rx="1.3"/><rect x="14.1" y="3.8" width="4.4" height="16.4" rx="1.3"/>',
    next: '<path d="M1.5 6.3v11.4a.8.8 0 0 0 1.25.66l8.25-5.5v4.84a.8.8 0 0 0 1.25.66l8.6-5.7a.8.8 0 0 0 0-1.32l-8.6-5.7A.8.8 0 0 0 11 6.3v4.84L2.75 5.64A.8.8 0 0 0 1.5 6.3z"/>',
    star: '<path fill="none" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round" d="M12 3.4l2.65 5.37 5.93.86-4.29 4.18 1.01 5.9L12 16.93l-5.3 2.78 1.01-5.9-4.29-4.18 5.93-.86z"/>',
    starOn: '<path d="M12 3.4l2.65 5.37 5.93.86-4.29 4.18 1.01 5.9L12 16.93l-5.3 2.78 1.01-5.9-4.29-4.18 5.93-.86z"/>',
    lyr: '<path fill="none" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round" d="M5 4h14a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2h-7l-4.5 3.5V17H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z"/><path d="M8.6 8.3h2.1l-1.2 3.4H7.8zM13.3 8.3h2.1l-1.2 3.4h-1.7z"/>',
    wave: '<rect x="2.5" y="9" width="2.2" height="6" rx="1.1"/><rect x="7" y="5" width="2.2" height="14" rx="1.1"/><rect x="11.4" y="8" width="2.2" height="8" rx="1.1"/><rect x="15.8" y="4" width="2.2" height="16" rx="1.1"/><rect x="20" y="9.5" width="2" height="5" rx="1"/>',
    close: '<path fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" d="M6 6l12 12M18 6L6 18"/>',
    lock: '<rect x="5" y="10.5" width="14" height="10.5" rx="2.2"/><path fill="none" stroke="currentColor" stroke-width="2.2" d="M8 10.5V8a4 4 0 0 1 8 0v2.5"/>',
    home: '<path d="M12 3l9 7.4-1.25 1.55L19 11.4V20a1 1 0 0 1-1 1h-4.2v-6h-3.6v6H6a1 1 0 0 1-1-1v-8.6l-.75.55L3 10.4z"/>',
    tray: '<path d="M5.2 4h13.6a1 1 0 0 1 .97.76L21.5 12v6.5A1.5 1.5 0 0 1 20 20H4a1.5 1.5 0 0 1-1.5-1.5V12l1.73-7.24A1 1 0 0 1 5.2 4zm-.4 8h4.4a2.8 2.8 0 0 0 5.6 0h4.4L17.9 6H6.1z"/>',
    timer: '<circle cx="12" cy="13" r="8" fill="none" stroke="currentColor" stroke-width="2"/><path fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" d="M12 9v4l2.5 2M9.5 2.5h5"/>',
    gear: '<circle cx="12" cy="12" r="7.2" fill="none" stroke="currentColor" stroke-width="3.6" stroke-dasharray="2.9 2.75"/><circle cx="12" cy="12" r="5.6"/><circle cx="12" cy="12" r="2.4" fill="#000"/>',
    person: '<circle cx="12" cy="8" r="4.2"/><path d="M3.8 20.5c0-4.2 3.7-6.8 8.2-6.8s8.2 2.6 8.2 6.8z"/>',
    moon: '<path d="M20.5 14.6A8.6 8.6 0 0 1 9.4 3.5a8.6 8.6 0 1 0 11.1 11.1z"/>',
    claude: '<g fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round"><path d="M12 2.8v18.4M2.8 12h18.4M5.5 5.5l13 13M18.5 5.5l-13 13"/></g>',
    check: '<path fill="none" stroke="currentColor" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round" d="M5 12.5l4.5 4.5L19 7.5"/>',
    spk: '<path d="M3.5 9h3.6L12 4.8v14.4L7.1 15H3.5a1 1 0 0 1-1-1v-4a1 1 0 0 1 1-1z"/>',
  };
  const W = (n) => ['', '<path fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" d="M15.3 9.2a4 4 0 0 1 0 5.6"/>',
    '<path fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" d="M17.8 6.7a7.6 7.6 0 0 1 0 10.6"/>',
    '<path fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" d="M20.3 4.4a11 11 0 0 1 0 15.2"/>'].slice(0, n + 1).join("");
  const speaker = (level, muted) => {
    if (muted || level <= 0.001) return P.spk + '<path fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" d="M15.5 9.5l5 5M20.5 9.5l-5 5"/>';
    return P.spk + W(level < 0.34 ? 1 : level < 0.67 ? 2 : 3);
  };
  const prevIcon = `<g transform="translate(24 0) scale(-1 1)">${P.next}</g>`;

  // ——— Morceaux inventés ———
  const tracks = [
    { t: "Lumière du soir", a: "Les Néons", cov: "cov1", dur: 184, bg: ["#d9b3c8", "#d0399a", "#8f7aa8"],
      lyrics: ["Les lumières s'allument en bas de chez moi", "La ville respire, elle chante pour moi", "J'ai mis la musique, j'ai fermé l'écran",
        "Mais la pochette danse encore en grand", "Oh, lumière du soir", "Reste encore un peu", "Oh, lumière du soir", "Au fond de mes yeux",
        "Les paroles défilent, je connais la suite", "Le temps ralentit, le cœur bat plus vite"] },
    { t: "Minuit pile", a: "Aube Claire", cov: "cov2", dur: 201, bg: ["#f3c4ac", "#ff5f8f", "#8a5be0"],
      lyrics: ["Minuit pile sur le cadran", "Tout le monde dort, sauf le vent", "Je compte les étoiles au plafond", "Une par une, jusqu'à la chanson",
        "Et si la nuit ne finissait pas", "Je resterais là, juste là", "Minuit pile, rien ne bouge", "Sauf la lune, un peu rouge"] },
    { t: "Écho", a: "Satellite", cov: "cov3", dur: 167, bg: ["#a7b4ec", "#5446ff", "#27c4ea"],
      lyrics: ["Je t'envoie un signal depuis là-haut", "Est-ce que tu m'entends, dis-moi si tu m'entends", "Un écho qui traverse les nuages", "Un écho, un écho",
        "On flotte au-dessus des toits", "Sans bruit, sans poids", "Je t'envoie un signal", "Et tu réponds tout bas"] },
  ];
  const LINE = 4.5; // secondes par ligne de paroles

  const S = { i: 0, pos: 15, playing: true, fav: [false, false, false] };
  const cur = () => tracks[S.i];
  const fmt = (s) => { s = Math.max(0, Math.round(s)); return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0"); };
  const listeners = [];
  const emit = (what) => listeners.forEach((f) => f(what));
  const go = (d) => { S.i = (S.i + d + tracks.length) % tracks.length; S.pos = 0; emit("track"); };
  const ctl = {
    toggle() { S.playing = !S.playing; emit("play"); },
    next() { go(1); },
    prev() { if (S.pos > 3) { S.pos = 0; emit("time"); } else go(-1); },
    fav() { S.fav[S.i] = !S.fav[S.i]; emit("fav"); },
    seek(f) { S.pos = Math.max(0, Math.min(1, f)) * cur().dur; emit("time"); },
  };
  setInterval(() => {
    if (!S.playing) return;
    S.pos += 0.25;
    if (S.pos >= cur().dur) go(1); else emit("time");
  }, 250);

  // Mise à l'échelle : chaque scène est dessinée à taille réelle et réduite pour tenir dans la page.
  const fit = (wrap, stage, w) => {
    const apply = () => { stage.style.transform = `scale(${wrap.clientWidth / w})`; };
    apply();
    if ("ResizeObserver" in window) new ResizeObserver(apply).observe(wrap); else addEventListener("resize", apply);
  };
  const barSeek = (bar) => bar.addEventListener("click", (e) => {
    e.stopPropagation();
    const r = bar.getBoundingClientRect();
    ctl.seek((e.clientX - r.left) / r.width);
  });
  const dateFR = (d) => { const s = new Intl.DateTimeFormat("fr-FR", { weekday: "short", day: "numeric", month: "short" }).format(d); return s.charAt(0).toUpperCase() + s.slice(1); };
  const timeFR = (d) => d.toLocaleTimeString("fr-FR", { hour: "2-digit", minute: "2-digit" });

  // ——— Écran verrouillé ———
  const lockWrap = document.getElementById("demoLock");
  if (lockWrap) {
    lockWrap.innerHTML = `
      <div class="hl-stage" data-mode="compact">
        <div class="hl-wall"></div>
        <div class="hl-bg"><i></i><i></i><i></i></div>
        <div class="hl-top">
          <button data-a="close" aria-label="Réduire">${svg(24, P.close)}</button>
          <button data-a="lyr" class="top-lyr" aria-label="Paroles">${svg(24, P.lyr)}</button>
        </div>
        <div class="hl-date"></div>
        <div class="hl-clock"></div>
        <div class="hl-card"></div>
        <div class="hl-art" role="button" tabindex="0" aria-label="Agrandir ou réduire la pochette"><div class="cov"></div></div>
        <div class="hl-ctl">
          <div class="hl-title"><b></b><span></span><div class="wave">${svg(22, P.wave)}</div></div>
          <div class="hl-prog"><span class="el"></span><div class="hl-bar"><i></i></div><span class="rem"></span></div>
          <div class="hl-btns">
            <button data-a="fav" aria-label="Favori"></button>
            <button data-a="prev" aria-label="Précédent">${svg(30, prevIcon)}</button>
            <button data-a="play" aria-label="Lecture ou pause"></button>
            <button data-a="next" aria-label="Suivant">${svg(30, P.next)}</button>
            <button data-a="lyr" class="card-lyr" aria-label="Paroles">${svg(24, P.lyr)}</button>
          </div>
        </div>
        <div class="hl-lyr"><div class="in"></div></div>
        <div class="hl-user"><div class="av">${svg(30, P.person)}</div><b>Toi</b><span>Touch ID ou saisis ton mot de passe</span></div>
        <div class="hl-hint">👆 Clique sur la pochette</div>
      </div>`;
    const st = lockWrap.querySelector(".hl-stage");
    const $ = (s) => st.querySelector(s);
    fit(lockWrap, st, 1600);

    const hint = $(".hl-hint");
    let touched = false;
    const setMode = (m) => {
      st.dataset.mode = m;
      if (!touched) { touched = true; hint.classList.add("gone"); }
      st.querySelectorAll('[data-a="lyr"]').forEach((b) => b.classList.toggle("on-lyr", m === "lyrics"));
      if (m === "lyrics") requestAnimationFrame(() => syncLyrics(true));
    };
    const art = $(".hl-art");
    const toggleArt = () => setMode(st.dataset.mode === "compact" ? "art" : st.dataset.mode === "art" ? "compact" : "art");
    art.addEventListener("click", toggleArt);
    art.addEventListener("keydown", (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); toggleArt(); } });
    st.addEventListener("click", (e) => {
      const b = e.target.closest("button[data-a]");
      if (!b) return;
      const a = b.dataset.a;
      if (a === "close") setMode("compact");
      else if (a === "lyr") setMode(st.dataset.mode === "lyrics" ? "art" : "lyrics");
      else if (a === "play") ctl.toggle();
      else if (a === "next") ctl.next();
      else if (a === "prev") ctl.prev();
      else if (a === "fav") ctl.fav();
    });
    barSeek($(".hl-bar"));

    const lyrIn = $(".hl-lyr .in");
    let lastLine = -1;
    const lineNow = () => Math.floor(S.pos / LINE) % cur().lyrics.length;
    const buildLyrics = () => {
      lyrIn.innerHTML = cur().lyrics.map((l, k) => `<p data-k="${k}">${l}</p>`).join("");
      lastLine = -1;
    };
    lyrIn.addEventListener("click", (e) => {
      const p = e.target.closest("p");
      if (!p) return;
      const n = cur().lyrics.length, cycle = Math.floor(S.pos / (LINE * n));
      S.pos = cycle * LINE * n + Number(p.dataset.k) * LINE + 0.05;
      emit("time");
    });
    const syncLyrics = (force) => {
      const k = lineNow();
      if (k === lastLine && !force) return;
      lastLine = k;
      lyrIn.querySelectorAll("p").forEach((p, j) => { p.classList.toggle("on", j === k); p.classList.toggle("past", j < k); });
      const el = lyrIn.children[k];
      if (el) lyrIn.style.transform = `translateY(${150 - el.offsetTop}px)`;
    };
    const renderTrack = () => {
      const t = cur();
      $(".hl-art .cov").className = "cov " + t.cov;
      $(".hl-title b").textContent = t.t;
      $(".hl-title span").textContent = t.a;
      st.style.setProperty("--b0", t.bg[0]); st.style.setProperty("--b1", t.bg[1]); st.style.setProperty("--b2", t.bg[2]);
      buildLyrics();
    };
    const renderPlay = () => { $('[data-a="play"]').innerHTML = svg(36, S.playing ? P.pause : P.play); };
    const renderFav = () => { $('[data-a="fav"]').innerHTML = svg(24, S.fav[S.i] ? P.starOn : P.star); };
    const renderTime = () => {
      const t = cur();
      $(".hl-prog .el").textContent = fmt(S.pos);
      $(".hl-prog .rem").textContent = "-" + fmt(t.dur - S.pos);
      $(".hl-bar i").style.setProperty("--p", (S.pos / t.dur) * 100 + "%");
      syncLyrics(false);
    };
    const tickClock = () => { const d = new Date(); $(".hl-date").textContent = dateFR(d); $(".hl-clock").textContent = timeFR(d); };
    tickClock(); setInterval(tickClock, 5000);
    renderTrack(); renderPlay(); renderFav(); renderTime();
    listeners.push((w) => {
      if (w === "track") { renderTrack(); renderFav(); renderTime(); syncLyrics(true); }
      else if (w === "play") renderPlay();
      else if (w === "fav") renderFav();
      else renderTime();
    });
  }

  // ——— Encoche ———
  const ntWrap = document.getElementById("demoNotch");
  const btnWrap = document.getElementById("notchBtns");
  if (ntWrap) {
    ntWrap.innerHTML = `
      <div class="nt-stage playing">
        <div class="nt-wall"></div>
        <div class="nt-menubar"><div class="l"><span>Finder</span><span>Fichier</span><span>Édition</span></div><div class="r"></div></div>
        <div class="nt-shape" role="button" tabindex="0" aria-label="Encoche de Halo">
          <div class="nt-wing l"></div>
          <div class="nt-wing r"></div>
          <div class="nt-panel">
            <div class="nt-tabs">
              <button class="sel" aria-label="Accueil">${svg(17, P.home)}</button>
              <button aria-label="Étagère">${svg(17, P.tray)}</button>
              <div class="sp"></div>
              <button aria-label="Minuteur">${svg(17, P.timer)}</button>
              <button aria-label="Réglages">${svg(17, P.gear)}</button>
            </div>
            <div class="nt-main">
              <div class="nt-music">
                <div class="row"><div class="art"><div class="cov"></div></div><div class="tt"><b></b><span></span></div><div class="nt-eq" style="--eq:#fff"><i></i><i></i><i></i><i></i></div></div>
                <div class="nt-prog"><span class="el"></span><div class="nt-bar"><i></i></div><span class="rem"></span></div>
                <div class="nt-ctl">
                  <button data-a="fav" aria-label="Favori"></button>
                  <button data-a="prev" aria-label="Précédent">${svg(24, prevIcon)}</button>
                  <button data-a="play" aria-label="Lecture ou pause"></button>
                  <button data-a="next" aria-label="Suivant">${svg(24, P.next)}</button>
                  <button data-a="lockscr" aria-label="Verrouiller">${svg(18, P.lock)}</button>
                </div>
              </div>
              <div class="nt-div"></div>
              <div class="nt-cal">
                <h4></h4>
                <div class="nt-ev" style="--c:#5e9bff"><i></i><div>Café avec Sam<small>16:00 – 17:00</small></div></div>
                <div class="nt-ev" style="--c:#34c759"><i></i><div>Séance de sport<small>18:30 – 19:30</small></div></div>
                <div class="nt-ev" style="--c:#ff9f43"><i></i><div>Ciné<small>21:00</small></div></div>
              </div>
            </div>
            <div class="nt-row nt-claude hide"><span class="ic"></span><span class="tx"></span></div>
            <div class="nt-row nt-timer hide"><span style="color:#ff9f43">${svg(18, P.timer)}</span><span class="tm"></span><div class="nt-bar"><i></i></div><button data-a="tcancel" aria-label="Arrêter le minuteur">${svg(16, P.close)}</button></div>
          </div>
        </div>
      </div>`;
    const st = ntWrap.querySelector(".nt-stage");
    const $ = (s) => st.querySelector(s);
    const shape = $(".nt-shape"), panel = $(".nt-panel"), wl = $(".nt-wing.l"), wr = $(".nt-wing.r");
    fit(ntWrap, st, 760);

    const N = { open: false, hud: null, hudTimer: 0, vol: 0.5, muted: false, focus: false, claude: "idle", timerLeft: 0, timerTotal: 300 };
    const NOTCH = 180, WING = 50, HUDW = 112;

    const wingKey = { l: "", r: "" };
    const setWing = (side, key, html) => { if (wingKey[side] === key) return; wingKey[side] = key; (side === "l" ? wl : wr).innerHTML = html; };
    const eq = '<div class="nt-eq"><i></i><i></i><i></i><i></i></div>';

    const render = () => {
      let w;
      const hud = N.hud && !N.open ? N.hud : null;
      if (hud) {
        w = NOTCH + 2 * HUDW;
        if (hud === "vol") {
          setWing("l", "vol" + (N.muted ? "m" : Math.min(3, Math.ceil(N.vol * 3))), `<div class="nt-hud-l">${svg(17, speaker(N.vol, N.muted))}</div>`);
          setWing("r", "volbar", `<div class="nt-hud-bar"><i></i></div>`);
          const bar = wr.querySelector("i");
          bar.style.width = (N.muted ? 0 : N.vol * 100) + "%";
        } else {
          setWing("l", "focus", `<div class="nt-hud-l"><span style="color:${N.focus ? "#8c73ff" : "rgba(255,255,255,.5)"}">${svg(15, P.moon)}</span>Ne pas déranger</div>`);
          setWing("r", "focus" + N.focus, `<div class="nt-hud-l" style="color:${N.focus ? "#8c73ff" : "rgba(255,255,255,.6)"}">${N.focus ? "Activé" : "Désactivé"}</div>`);
        }
      } else {
        w = NOTCH + 2 * WING;
        if (N.claude === "work") setWing("l", "cw", `<span class="nt-spin">${svg(16, P.claude)}</span>`);
        else if (N.claude === "done") setWing("l", "cd", `<span class="nt-done">${svg(16, P.check)}</span>`);
        else setWing("l", "art" + S.i, `<div class="nt-thumb"><div class="cov ${cur().cov}"></div></div>`);
        if (N.timerLeft > 0) { setWing("r", "timer", `<span class="nt-timetxt"></span>`); wr.querySelector(".nt-timetxt").textContent = fmt(N.timerLeft); }
        else setWing("r", "eq", eq);
      }
      shape.classList.toggle("open", N.open);
      if (N.open) {
        shape.style.width = "620px";
        shape.style.height = panel.offsetHeight + "px";
      } else {
        shape.style.width = w + "px";
        shape.style.height = "32px";
      }
    };

    // Contenu du panneau
    const renderMusic = () => {
      const t = cur();
      $(".nt-music .cov").className = "cov " + t.cov;
      $(".nt-music b").textContent = t.t;
      $(".nt-music .tt span").textContent = t.a;
    };
    const renderTime = () => {
      const t = cur();
      $(".nt-prog .el").textContent = fmt(S.pos);
      $(".nt-prog .rem").textContent = "-" + fmt(t.dur - S.pos);
      $(".nt-prog .nt-bar i").style.setProperty("--p", (S.pos / t.dur) * 100 + "%");
    };
    const renderPlay = () => { $('.nt-ctl [data-a="play"]').innerHTML = svg(28, S.playing ? P.pause : P.play); st.classList.toggle("playing", S.playing); };
    const renderFav = () => { $('.nt-ctl [data-a="fav"]').innerHTML = svg(20, S.fav[S.i] ? P.starOn : P.star); };
    const renderRows = () => {
      const c = $(".nt-claude");
      c.classList.toggle("hide", N.claude === "idle");
      if (N.claude === "work") { c.querySelector(".ic").innerHTML = `<span class="nt-spin" style="display:block">${svg(17, P.claude)}</span>`; c.querySelector(".tx").textContent = "Claude travaille…"; }
      if (N.claude === "done") { c.querySelector(".ic").innerHTML = `<span class="nt-done">${svg(17, P.check)}</span>`; c.querySelector(".tx").textContent = "Claude a fini"; }
      const tr = $(".nt-timer");
      tr.classList.toggle("hide", N.timerLeft <= 0);
      tr.querySelector(".tm").textContent = fmt(N.timerLeft);
      tr.querySelector(".nt-bar i").style.setProperty("--p", (1 - N.timerLeft / N.timerTotal) * 100 + "%");
    };
    const tickClock = () => { const d = new Date(); $(".nt-menubar .r").textContent = dateFR(d) + "  " + timeFR(d); $(".nt-cal h4").textContent = new Intl.DateTimeFormat("fr-FR", { weekday: "long", day: "numeric" }).format(d).replace(/^./, (c) => c.toUpperCase()); };
    tickClock(); setInterval(tickClock, 5000);
    renderMusic(); renderTime(); renderPlay(); renderFav(); renderRows(); render();
    listeners.push((w) => {
      if (w === "track") { renderMusic(); renderFav(); renderTime(); render(); }
      else if (w === "play") renderPlay();
      else if (w === "fav") renderFav();
      else renderTime();
    });

    // Ouvrir / fermer comme le vrai : au survol, ou au toucher sur téléphone.
    let leaveT = 0;
    const setOpen = (o) => { N.open = o; render(); };
    const canHover = matchMedia("(hover: hover)").matches;
    if (canHover) {
      shape.addEventListener("mouseenter", () => { clearTimeout(leaveT); setOpen(true); });
      shape.addEventListener("mouseleave", () => { leaveT = setTimeout(() => setOpen(false), 250); });
    }
    shape.addEventListener("click", (e) => {
      const b = e.target.closest("button[data-a]");
      if (b) {
        e.stopPropagation();
        const a = b.dataset.a;
        if (a === "play") ctl.toggle(); else if (a === "next") ctl.next(); else if (a === "prev") ctl.prev(); else if (a === "fav") ctl.fav();
        else if (a === "tcancel") { N.timerLeft = 0; renderRows(); render(); syncBtns(); }
        else if (a === "lockscr") { const l = document.getElementById("demoLock"); if (l) l.scrollIntoView({ behavior: "smooth", block: "center" }); }
        return;
      }
      if (e.target.closest(".nt-panel") && N.open) return;
      setOpen(!N.open);
    });
    shape.addEventListener("keydown", (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); setOpen(!N.open); } });
    document.addEventListener("click", (e) => { if (N.open && !canHover && !ntWrap.contains(e.target)) setOpen(false); });

    const showHud = (kind) => {
      N.hud = kind; clearTimeout(N.hudTimer);
      if (N.open) setOpen(false);
      render();
      N.hudTimer = setTimeout(() => { N.hud = null; render(); }, 1800);
    };

    // Boutons d'essai
    let claudeT = [];
    let timerI = 0;
    const syncBtns = () => {
      if (!btnWrap) return;
      btnWrap.querySelector('[data-b="focus"]').classList.toggle("on", N.focus);
      btnWrap.querySelector('[data-b="mute"]').classList.toggle("on", N.muted);
      const c = btnWrap.querySelector('[data-b="claude"]');
      c.classList.toggle("on", N.claude !== "idle");
      const t = btnWrap.querySelector('[data-b="timer"]');
      t.classList.toggle("on", N.timerLeft > 0);
      t.textContent = N.timerLeft > 0 ? "⏱ Arrêter le minuteur" : "⏱ Minuteur 5 min";
    };
    if (btnWrap) {
      btnWrap.innerHTML = `
        <button data-b="down">🔉 Baisser le son</button>
        <button data-b="up">🔊 Monter le son</button>
        <button data-b="mute">🔇 Silence</button>
        <button data-b="focus">🌙 Ne pas déranger</button>
        <button data-b="claude">✳️ Claude travaille</button>
        <button data-b="timer">⏱ Minuteur 5 min</button>`;
      btnWrap.addEventListener("click", (e) => {
        const b = e.target.closest("button[data-b]");
        if (!b) return;
        const k = b.dataset.b;
        if (k === "up" || k === "down") {
          if (N.muted) N.muted = false;
          N.vol = Math.max(0, Math.min(1, N.vol + (k === "up" ? 1 : -1) / 16));
          showHud("vol");
        } else if (k === "mute") { N.muted = !N.muted; showHud("vol"); }
        else if (k === "focus") { N.focus = !N.focus; N.hudTimer && clearTimeout(N.hudTimer); showHud("focus"); clearTimeout(N.hudTimer); N.hudTimer = setTimeout(() => { N.hud = null; render(); }, 2400); }
        else if (k === "claude") {
          claudeT.forEach(clearTimeout);
          if (N.claude !== "idle") { N.claude = "idle"; }
          else {
            N.claude = "work";
            claudeT = [
              setTimeout(() => { N.claude = "done"; renderRows(); render(); syncBtns(); }, 6000),
              setTimeout(() => { N.claude = "idle"; renderRows(); render(); syncBtns(); }, 10000),
            ];
          }
          renderRows(); render();
        } else if (k === "timer") {
          clearInterval(timerI);
          if (N.timerLeft > 0) N.timerLeft = 0;
          else {
            N.timerLeft = N.timerTotal;
            timerI = setInterval(() => {
              N.timerLeft = Math.max(0, N.timerLeft - 1);
              renderRows(); render();
              if (N.timerLeft === 0) { clearInterval(timerI); syncBtns(); }
            }, 1000);
          }
          renderRows(); render();
        }
        syncBtns();
      });
      syncBtns();
    }
  }
})();

// Verbatim 手機遙控：單頁網頁，不依賴任何外部資源（手機只要連得到 Mac 就能用）。
// 網址的 #/… 決定目前顯示哪一頁；正在播放分頁一直留在頁面上，切換時只是隱藏。
(() => {
  "use strict";

  // ---------- 配對碼 ----------
  const params = new URLSearchParams(location.search);
  let token = params.get("t") || "";
  try {
    if (token) localStorage.setItem("verbatim.token", token);
    else token = localStorage.getItem("verbatim.token") || "";
  } catch (e) {}

  // ---------- 小工具 ----------
  const $ = (id) => document.getElementById(id);

  /** 建立 DOM（文字一律走 textContent，歌名裡的符號不會被當成 HTML）。 */
  function h(tag, attrs, ...children) {
    const el = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) {
      if (v === undefined || v === null || v === false) continue;
      if (k === "class") el.className = v;
      else if (k === "text") el.textContent = v;
      else if (k.startsWith("on")) el.addEventListener(k.slice(2), v);
      else el.setAttribute(k, v === true ? "" : v);
    }
    for (const c of children.flat()) if (c !== null && c !== undefined && c !== false) el.append(c);
    return el;
  }

  const ICONS = {
    play: '<svg width="30" height="30" viewBox="0 0 24 24" fill="currentColor"><path d="M8 5.4v13.2a.9.9 0 0 0 1.4.8l10.2-6.6a.9.9 0 0 0 0-1.6L9.4 4.6A.9.9 0 0 0 8 5.4z"/></svg>',
    pause: '<svg width="30" height="30" viewBox="0 0 24 24" fill="currentColor"><rect x="6" y="4.5" width="4" height="15" rx="1"/><rect x="14" y="4.5" width="4" height="15" rx="1"/></svg>',
    prev: '<svg width="30" height="30" viewBox="0 0 24 24" fill="currentColor"><path d="M6 5h2v14H6zM20 5.5v13a.8.8 0 0 1-1.2.7L9.5 12.7a.8.8 0 0 1 0-1.4l9.3-6.5a.8.8 0 0 1 1.2.7z"/></svg>',
    next: '<svg width="30" height="30" viewBox="0 0 24 24" fill="currentColor"><path d="M16 5h2v14h-2zM4 5.5v13a.8.8 0 0 0 1.2.7l9.3-6.5a.8.8 0 0 0 0-1.4L5.2 4.8A.8.8 0 0 0 4 5.5z"/></svg>',
    heart: '<svg width="24" height="24" viewBox="0 0 24 24"><path d="M12 20.5s-7.5-4.6-9.6-9.2C.9 8 2.9 4 6.6 4c2.2 0 3.7 1.2 5.4 3.1C13.7 5.2 15.2 4 17.4 4c3.7 0 5.7 4 4.2 7.3-2.1 4.6-9.6 9.2-9.6 9.2z" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"/></svg>',
    heartFill: '<svg width="24" height="24" viewBox="0 0 24 24"><path d="M12 20.5s-7.5-4.6-9.6-9.2C.9 8 2.9 4 6.6 4c2.2 0 3.7 1.2 5.4 3.1C13.7 5.2 15.2 4 17.4 4c3.7 0 5.7 4 4.2 7.3-2.1 4.6-9.6 9.2-9.6 9.2z" fill="currentColor" stroke="currentColor" stroke-width="2" stroke-linejoin="round"/></svg>',
    repeat: '<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M17 2l3 3-3 3"/><path d="M4 11V9a4 4 0 0 1 4-4h12"/><path d="M7 22l-3-3 3-3"/><path d="M20 13v2a4 4 0 0 1-4 4H4"/></svg>',
    repeatOne: '<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M17 2l3 3-3 3"/><path d="M4 11V9a4 4 0 0 1 4-4h12"/><path d="M7 22l-3-3 3-3"/><path d="M20 13v2a4 4 0 0 1-4 4H4"/><path d="M11 10l1.5-1v6" stroke-width="1.8"/></svg>',
    shuffle: '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M16 3h5v5"/><path d="M4 20L21 3"/><path d="M21 16v5h-5"/><path d="M15 15l6 6"/><path d="M4 4l5 5"/></svg>',
    trash: '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 6h18"/><path d="M8 6V4h8v2"/><path d="M6 6l1 14h10l1-14"/></svg>',
    more: '<svg width="22" height="22" viewBox="0 0 24 24" fill="currentColor"><circle cx="5" cy="12" r="1.8"/><circle cx="12" cy="12" r="1.8"/><circle cx="19" cy="12" r="1.8"/></svg>',
    back: '<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M15 5l-7 7 7 7"/></svg>',
    chev: '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M9 5l7 7-7 7"/></svg>',
    volLow: '<svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor"><path d="M3 9v6h4l5 4V5L7 9z"/></svg>',
    volHigh: '<svg width="20" height="20" viewBox="0 0 24 24" fill="currentColor"><path d="M3 9v6h4l5 4V5L7 9z"/><path d="M15.5 8.5a5 5 0 0 1 0 7M18.5 5.5a9 9 0 0 1 0 13" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>',
    now: '<svg width="24" height="24" viewBox="0 0 24 24" fill="currentColor"><path d="M9 18.5a3 3 0 1 1-2-2.83V5.2l12-2.2v12.5a3 3 0 1 1-2-2.83V7.4L9 8.8z"/></svg>',
    lyrics: '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"><path d="M4 5h16v11H9l-5 4z"/><path d="M8.5 9.5h.01M8.5 12h2.5M13 9.5h3M13 12h3" stroke-linecap="round"/></svg>',
    queue: '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M8 6h12M8 12h12M8 18h12"/><circle cx="4" cy="6" r="1" fill="currentColor"/><circle cx="4" cy="12" r="1" fill="currentColor"/><circle cx="4" cy="18" r="1" fill="currentColor"/></svg>',
    library: '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><rect x="3" y="7" width="18" height="14" rx="2"/><path d="M6 4h12"/></svg>',
    search: '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><circle cx="11" cy="11" r="7"/><path d="M20 20l-4-4"/></svg>',
    recent: '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>',
    playlist: '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M3 6h12M3 12h12M3 18h8"/><path d="M19 8v9a2 2 0 1 1-2-2"/></svg>',
    starred: '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"><path d="M12 20.5s-7.5-4.6-9.6-9.2C.9 8 2.9 4 6.6 4c2.2 0 3.7 1.2 5.4 3.1C13.7 5.2 15.2 4 17.4 4c3.7 0 5.7 4 4.2 7.3-2.1 4.6-9.6 9.2-9.6 9.2z"/></svg>',
    album: '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="4" y="4" width="16" height="16" rx="2"/><circle cx="12" cy="12" r="3"/></svg>',
    artist: '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="12" cy="8" r="4"/><path d="M4 21c1.5-4 4.5-6 8-6s6.5 2 8 6"/></svg>',
    song: '<svg width="20" height="20" viewBox="0 0 24 24" fill="currentColor"><path d="M9 18.5a3 3 0 1 1-2-2.83V5.2l12-2.2v12.5a3 3 0 1 1-2-2.83V7.4L9 8.8z"/></svg>',
  };
  const icon = (name) => { const s = h("span"); s.innerHTML = ICONS[name]; return s.firstChild; };
  const setIcon = (el, name) => { el.innerHTML = ICONS[name]; };

  const fmt = (s) => {
    s = Math.max(0, Math.floor(s || 0));
    const hh = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = String(s % 60).padStart(2, "0");
    return hh ? `${hh}:${String(m).padStart(2, "0")}:${r}` : `${m}:${r}`;
  };
  const coverURL = (id, size) => id ? `/api/cover?id=${encodeURIComponent(id)}&size=${size}&t=${encodeURIComponent(token)}` : "";
  const img = (id, size, cls) => id ? h("img", { src: coverURL(id, size), loading: "lazy", alt: "", class: cls }) : h("div", { class: (cls ? cls + " " : "") + "ph" });

  // ---------- 與 Mac 溝通 ----------
  const cache = new Map();  // 媒體庫資料：回上一頁時不用重抓

  /** 有逾時的 fetch：Mac 防火牆可能直接丟掉連線，不設逾時手機會空等很久。 */
  async function fetchWithTimeout(url, options = {}, ms = 8000) {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), ms);
    try { return await fetch(url, { ...options, signal: ctrl.signal }); }
    catch (e) {
      throw new Error(e.name === "AbortError"
        ? "連不上 Mac：Verbatim 可能已關閉，或網址的埠號變了，請在 Mac 的「設定 › 手機遙控」重新掃描 QR code"
        : "連不上 Mac，請確認手機和 Mac 在同一個 Wi-Fi");
    } finally { clearTimeout(timer); }
  }
  async function api(path, query = {}, { fresh = false } = {}) {
    const qs = new URLSearchParams({ ...query, t: token }).toString();
    const key = path + "?" + qs;
    if (!fresh && cache.has(key)) return cache.get(key);
    const res = await fetchWithTimeout(key, {}, 20000);  // 大型清單、藝人頁可能要幾秒
    if (res.status === 401) { needPairing(); throw new Error("需要配對"); }
    if (!res.ok) throw new Error((await res.text()) || `錯誤 ${res.status}`);
    const data = await res.json();
    cache.set(key, data);
    return data;
  }
  async function send(action, extra = {}) {
    if (action === "play" && extra.ids && extra.ids.length > 20) toast(`準備播放 ${extra.ids.length} 首…`);
    try {
      const res = await fetchWithTimeout(`/api/command?t=${encodeURIComponent(token)}`, {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ action, ...extra }),
      }, 15000);
      if (res.ok) renderState(await res.json());
      else if (res.status === 401) needPairing();
      else toast((await res.text()) || "指令失敗");
    } catch (e) { toast(e.message); }
  }

  let toastTimer = null;
  function toast(text) {
    const t = $("toast");
    t.textContent = text;
    t.classList.remove("hidden");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => t.classList.add("hidden"), 1600);
  }

  // ---------- 底部選單 ----------
  function openSheet(build) {
    const body = $("sheetBody");
    body.replaceChildren(...[].concat(build(closeSheet)));
    $("sheet").classList.remove("hidden");
  }
  function closeSheet() { $("sheet").classList.add("hidden"); }
  $("sheetBackdrop").addEventListener("click", closeSheet);

  /** 選項清單：[[標題, 動作, {danger}], …] */
  function optionsSheet(title, options) {
    openSheet((close) => [
      title ? h("div", { class: "sh", text: title }) : null,
      ...options.filter(Boolean).map(([label, run, opt]) =>
        h("button", { class: "opt" + (opt && opt.danger ? " danger" : ""), text: label, onclick: () => { close(); run(); } })),
      h("button", { class: "opt cancel", text: "取消", onclick: close }),
    ]);
  }

  /** 歌曲的「⋯」選單。 */
  function songSheet(song, context) {
    const artists = song.artists && song.artists.length ? song.artists : [];
    optionsSheet(song.title, [
      ["下一首播放", () => { send("playNext", { ids: [song.id], context }); toast("會在下一首播放"); }],
      ["加到佇列", () => { send("enqueue", { ids: [song.id], context }); toast("已加到佇列"); }],
      song.albumID && ["前往專輯", () => go(`#/album/${song.albumID}`)],
      ...artists.map((a) => [artists.length > 1 ? `前往「${a.name}」` : "前往藝人", () => go(`#/artist/${a.id}`)]),
      [song.starred ? "移除喜愛" : "加入喜愛", () => {
        song.starred = !song.starred;
        send("starSong", { id: song.id, flag: song.starred });
        toast(song.starred ? "已加入喜愛" : "已移除喜愛");
      }],
    ]);
  }

  // ---------- 正在播放 ----------
  let state = null;
  let seeking = false;
  let lastCover = null;
  let tick = null;
  let livePosition = 0;

  setIcon($("prev"), "prev"); setIcon($("next"), "next"); setIcon($("toggle"), "play");
  setIcon($("repeat"), "repeat"); setIcon($("shuffle"), "shuffle"); setIcon($("clear"), "trash");
  setIcon($("heart"), "heart"); setIcon($("moreBtn"), "more");
  setIcon($("volLow"), "volLow"); setIcon($("volHigh"), "volHigh");
  setIcon($("modeLyrics"), "lyrics"); setIcon($("modeQueue"), "queue"); setIcon($("heart2"), "heart");
  setIcon($("tLyrics"), "lyrics"); setIcon($("tQueue"), "queue");
  setIcon($("miniToggle"), "play"); setIcon($("miniNext"), "next"); setIcon($("back"), "back");
  document.querySelectorAll(".tabbar .ti, .sidebar .ti").forEach((el) => setIcon(el, el.dataset.icon));
  $("miniToggle").querySelector("svg").setAttribute("width", "24"); $("miniNext").querySelector("svg").setAttribute("width", "24");

  function setRange(el, value, max) {
    el.max = max || 1;
    el.value = value;
    el.style.setProperty("--pct", `${(max ? value / max : 0) * 100}%`);
  }

  function renderState(s) {
    const songChanged = !state || state.songID !== s.songID;
    state = s;
    $("device").textContent = s.device ? `Mac · ${s.device}` : "Mac";
    $("empty").classList.toggle("hidden", s.hasSong);
    $("player").classList.toggle("hidden", !s.hasSong);
    renderMini();
    if (!s.hasSong) return;

    if (s.coverID !== lastCover) {
      lastCover = s.coverID;
      $("cover").src = coverURL(s.coverID, 1200);
      $("compactCover").src = coverURL(s.coverID, 120);
      $("backdrop").style.backgroundImage = s.coverID ? `url("${coverURL(s.coverID, 400)}")` : "none";
    }
    $("title").textContent = s.title || "";
    $("sub").textContent = [s.artist, s.album].filter(Boolean).join(" — ");
    for (const id of ["heart", "heart2"]) {
      $(id).classList.toggle("on", s.starred);
      setIcon($(id), s.starred ? "heartFill" : "heart");
    }
    $("compactTitle").textContent = s.title || "";
    $("compactArtist").textContent = s.artist || "";

    livePosition = s.position;
    if (!seeking) showPosition(s.position);
    setIcon($("toggle"), s.isPlaying ? "pause" : "play");

    const dot = $("dot");
    dot.style.background = s.qualityColor || "#888";
    dot.style.color = s.qualityColor || "transparent";
    $("outputBtn").title = [s.quality, s.format].filter(Boolean).join(" · ");
    $("outName").textContent = s.device || "輸出";
    // 音量：一般模式顯示滑桿；Bit-perfect 模式顯示鎖定說明
    const hasVolume = s.volume !== null && s.volume !== undefined;
    $("volRow").classList.toggle("hidden", !hasVolume);
    $("volLocked").classList.toggle("hidden", hasVolume);
    $("volLocked").textContent = "🔒 Bit-perfect · 音量請用 DAC 調整";
    if (hasVolume && document.activeElement !== $("vol")) setRange($("vol"), s.volume, 1);
    $("status").textContent = s.statusText || "";
    $("status").classList.toggle("hidden", !s.statusText);

    $("repeat").classList.toggle("on", s.repeatMode !== "off");
    setIcon($("repeat"), s.repeatMode === "one" ? "repeatOne" : "repeat");


    renderQueue(s);
    if (songChanged) loadLyrics();
    restartTick();
  }

  function showPosition(p) {
    setRange($("seek"), p, state.duration);
    $("pos").textContent = fmt(p);
    $("rem").textContent = "-" + fmt(state.duration - p);
    highlightLyrics(p);
  }

  function renderMini() {
    const onNow = currentTab() === "now";
    const show = state && state.hasSong && !onNow;
    $("mini").classList.toggle("hidden", !show);
    if (!show) return;
    $("miniCover").src = coverURL(state.coverID, 120);
    $("miniTitle").textContent = state.title || "";
    $("miniArtist").textContent = state.artist || "";
    setIcon($("miniToggle"), state.isPlaying ? "pause" : "play");
  }

  let queueKey = "";
  function renderQueue(s) {
    const key = s.currentIndex + ":" + s.upcoming.map((i) => i.index + i.title).join("|");
    $("queueTitle").textContent = `接下來 · ${s.upcomingCount} 首`;
    $("shuffle").disabled = s.upcomingCount < 2;
    $("clear").disabled = s.upcomingCount < 1;
    const more = s.upcomingCount - s.upcoming.length;
    $("more").classList.toggle("hidden", more <= 0);
    $("more").textContent = more > 0 ? `還有 ${more} 首` : "";
    if (key === queueKey) return;
    queueKey = key;
    $("queue").replaceChildren(...s.upcoming.map((item, i) => h("li", { class: "row" },
      h("button", { class: "main", onclick: () => send("jump", { index: item.index }) },
        img(item.coverID, 120),
        h("span", { class: "col" }, h("span", { class: "t", text: item.title }), h("span", { class: "a", text: item.artist || "" }))),
      h("button", { class: "icon-btn", "aria-label": "更多", onclick: () => optionsSheet(item.title, [
        i > 0 && ["移到下一首", () => send("moveNext", { index: item.index })],
        ["從佇列移除", () => send("remove", { index: item.index }), { danger: true }],
      ]) }, icon("more")))));
  }

  // 兩次推送之間在手機上自己推進進度（和歌詞）
  function restartTick() {
    clearInterval(tick);
    if (!state || !state.isPlaying) return;
    const started = Date.now(), base = state.position;
    tick = setInterval(() => {
      if (seeking || !state || !state.isPlaying) return;
      livePosition = Math.min(state.duration, base + (Date.now() - started) / 1000);
      showPosition(livePosition);
    }, 250);
  }

  // 「⋯」：評分、前往專輯／藝人（同 Mac 版的更多選單）
  function openMore() {
    if (!state || !state.hasSong) return;
    openSheet((close) => {
      const stars = h("div", { class: "rate-row" }, ...[1, 2, 3, 4, 5].map((i) => h("button", {
        class: i <= state.rating ? "on" : "", text: "★", "aria-label": `${i} 顆星`,
        onclick: () => { send("rate", { value: state.rating === i ? 0 : i }); close(); },
      })));
      const go2 = (hash) => () => { close(); go(hash); };
      return [
        h("div", { class: "sh", text: state.title }),
        stars,
        state.albumID ? h("button", { class: "opt", text: "前往專輯", onclick: go2(`#/album/${state.albumID}`) }) : null,
        ...(state.artists || []).map((a) => h("button", { class: "opt",
          text: state.artists.length > 1 ? `前往「${a.name}」` : "前往藝人", onclick: go2(`#/artist/${a.id}`) })),
        h("button", { class: "opt", text: "輸出與訊號路徑…", onclick: () => { close(); openOutput(); } }),
        h("button", { class: "opt cancel", text: "取消", onclick: close }),
      ];
    });
  }
  $("moreBtn").addEventListener("click", openMore);

  // 音訊控制：一般模式拉音量；Bit-perfect 模式說明為什麼鎖住
  function openAudio() {
    if (!state) return;
    openSheet((close) => {
      if (state.volume === null || state.volume === undefined) {
        return [
          h("div", { class: "out-title" }, "音量已鎖定"),
          h("div", { class: "out-explain", text: "Bit-perfect 模式下 Mac 不調整音量，資料原樣送到 DAC。請用 DAC 本機的旋鈕調整音量。" }),
          h("button", { class: "opt", text: "切換到一般模式", onclick: async () => { await send("mode", { id: "normal" }); close(); openAudio(); } }),
          h("button", { class: "opt", text: "輸出與訊號路徑…", onclick: () => { close(); openOutput(); } }),
          h("button", { class: "opt cancel", text: "完成", onclick: close }),
        ];
      }
      const slider = h("input", { type: "range", min: "0", max: "1", step: "0.01", "aria-label": "音量" });
      setRange(slider, state.volume, 1);
      let timer = null;
      slider.addEventListener("input", () => {
        slider.style.setProperty("--pct", `${slider.value * 100}%`);
        clearTimeout(timer);
        timer = setTimeout(() => send("volume", { value: Number(slider.value) }), 80);
      });
      return [
        h("div", { class: "out-title" }, "音量"),
        h("div", { class: "vol-sheet" }, icon("volLow"), slider, icon("volHigh")),
        h("div", { class: "out-explain", text: "一般模式：軟體音量會改變樣本值（訊號路徑顯示 Enhanced）。" }),
        h("button", { class: "opt", text: "輸出與訊號路徑…", onclick: () => { close(); openOutput(); } }),
        h("button", { class: "opt cancel", text: "完成", onclick: close }),
      ];
    });
  }
  $("volLocked").addEventListener("click", openAudio);
  $("outputBtn").addEventListener("click", openOutput);
  let volTimer = null;
  $("vol").addEventListener("input", (e) => {
    e.target.style.setProperty("--pct", `${e.target.value * 100}%`);
    clearTimeout(volTimer);
    volTimer = setTimeout(() => send("volume", { value: Number(e.target.value) }), 80);
  });

  $("toggle").addEventListener("click", () => send("toggle"));
  $("prev").addEventListener("click", () => send("previous"));
  $("next").addEventListener("click", () => send("next"));
  $("heart").addEventListener("click", () => send("star"));
  $("heart2").addEventListener("click", () => send("star"));
  $("repeat").addEventListener("click", () => send("repeat"));
  $("shuffle").addEventListener("click", () => send("shuffle"));
  $("clear").addEventListener("click", () => optionsSheet("清除接下來的歌？", [["清除", () => send("clear"), { danger: true }]]));
  $("miniToggle").addEventListener("click", () => send("toggle"));
  $("miniNext").addEventListener("click", () => send("next"));
  $("miniOpen").addEventListener("click", () => go("#/now"));
  $("sub").addEventListener("click", () => {
    if (!state || !state.hasSong) return;
    const opts = [];
    if (state.albumID) opts.push(["前往專輯", () => go(`#/album/${state.albumID}`)]);
    for (const a of state.artists || []) opts.push([state.artists.length > 1 ? `前往「${a.name}」` : "前往藝人", () => go(`#/artist/${a.id}`)]);
    if (opts.length) optionsSheet(state.title, opts);
  });

  const seek = $("seek");
  seek.addEventListener("input", () => {
    seeking = true;
    seek.style.setProperty("--pct", `${(seek.value / seek.max) * 100}%`);
    $("pos").textContent = fmt(seek.value);
    $("rem").textContent = "-" + fmt(seek.max - seek.value);
  });
  seek.addEventListener("change", () => { seeking = false; send("seek", { value: Number(seek.value) }); });


  // ---------- 正在播放的三種畫面：封面／歌詞／佇列 ----------
  // 手機：底部兩顆按鈕切換，再按一次回到封面。平板：左欄固定是封面，右欄顯示歌詞或佇列。
  let mode = "cover";
  try { mode = sessionStorage.getItem("verbatim.nowMode") || "cover"; } catch (e) {}
  if (["cover", "lyrics", "queue"].includes(params.get("mode"))) mode = params.get("mode");  // 例如 ?mode=lyrics
  function setMode(next) {
    mode = next;
    try { sessionStorage.setItem("verbatim.nowMode", mode); } catch (e) {}
    $("now").dataset.mode = mode;
    document.body.classList.toggle("mode-lyrics", mode === "lyrics");
    $("modeLyrics").classList.toggle("on", mode === "lyrics");
    $("modeQueue").classList.toggle("on", mode === "queue");
    $("tLyrics").classList.toggle("on", mode === "lyrics");
    $("tQueue").classList.toggle("on", mode === "queue");
    if (mode === "lyrics") { lastLyric = -2; userScrollUntil = 0; highlightLyrics(livePosition, true); }
  }
  $("modeLyrics").addEventListener("click", () => setMode(mode === "lyrics" ? "cover" : "lyrics"));
  $("modeQueue").addEventListener("click", () => setMode(mode === "queue" ? "cover" : "queue"));
  $("compactInfo").addEventListener("click", () => setMode("cover"));
  $("tLyrics").addEventListener("click", () => setMode(mode === "lyrics" ? "cover" : "lyrics"));
  $("tQueue").addEventListener("click", () => setMode(mode === "queue" ? "cover" : "queue"));

  // ---------- 歌詞 ----------
  let lyrics = null;
  let lastLyric = -2;
  // 使用者自己捲歌詞時，暫停自動跟隨 4 秒（方便往回看或往後看）
  let userScrollUntil = 0;
  const pane = $("lyricsPane");
  for (const ev of ["touchstart", "touchmove", "wheel", "pointerdown"]) {
    pane.addEventListener(ev, () => { userScrollUntil = Date.now() + 4000; }, { passive: true });
  }

  async function loadLyrics() {
    lyrics = null;
    lastLyric = -2;
    $("lyrics").replaceChildren(h("div", { class: "none", text: "載入歌詞中…" }));
    try {
      const data = await api("/api/lyrics", {}, { fresh: true });
      if (!state || data.songID !== state.songID) return;
      lyrics = data;
      const box = $("lyrics");
      box.classList.toggle("plain", !data.synced);
      if (!data.groups.length) { box.replaceChildren(h("div", { class: "none", text: "沒有歌詞" })); return; }
      box.replaceChildren(...data.groups.map((g) => h("button", {
        class: "group",
        onclick: () => { if (data.synced && g.time !== null) { userScrollUntil = 0; send("seek", { value: g.time }); } },
      }, g.lines[0] || "", ...g.lines.slice(1).map((l) => h("span", { class: "tr", text: l })))));
      pane.scrollTop = 0;
      highlightLyrics(livePosition, true);
    } catch (e) {
      $("lyrics").replaceChildren(h("div", { class: "none", text: "無法載入歌詞" }));
    }
  }

  /** 目前這行亮起，並捲到歌詞區上方約三分之一的位置（使用者正在捲動時不搶）。 */
  function highlightLyrics(p, jump = false) {
    if (!lyrics || !lyrics.synced || mode !== "lyrics") return;
    let idx = -1;
    lyrics.groups.forEach((g, i) => { if (g.time !== null && g.time <= p + 0.15) idx = i; });
    if (idx === lastLyric && !jump) return;
    lastLyric = idx;
    [...$("lyrics").children].forEach((el, i) => {
      el.classList.toggle("on", i === idx);
      el.classList.toggle("past", i < idx);
    });
    if (currentTab() !== "now" || Date.now() < userScrollUntil) return;
    const cur = $("lyrics").children[Math.max(0, idx)];
    if (!cur) return;
    // 以歌詞區本身為基準計算（offsetTop 是相對整個頁面，會多捲掉上方標題列的高度，目前這行就被推到最上緣）
    const offset = cur.getBoundingClientRect().top - pane.getBoundingClientRect().top + pane.scrollTop;
    const top = offset - pane.clientHeight * 0.32;
    pane.scrollTo({ top: Math.max(0, top), behavior: jump ? "auto" : "smooth" });
  }

  // ---------- 輸出與訊號路徑 ----------
  async function openOutput() {
    let out;
    try { out = await api("/api/output", {}, { fresh: true }); } catch (e) { toast("無法取得輸出資訊"); return; }
    openSheet((close) => {
      const modeSeg = h("div", { class: "segmented" },
        ...[["bitPerfect", "Bit-perfect"], ["normal", "一般"]].map(([id, label]) =>
          h("button", { class: out.mode === id ? "on" : "", text: label, onclick: async () => {
            await send("mode", { id }); close(); openOutput();
          } })));
      const select = h("select", { onchange: async (e) => { await send("device", { id: e.target.value }); close(); setTimeout(openOutput, 600); } },
        h("option", { value: "", text: "系統預設" }),
        ...out.devices.map((d) => { const o = h("option", { value: d.uid, text: d.name }); if (d.uid === out.deviceUID) o.selected = true; return o; }));
      const hog = h("button", { class: "switch" + (out.hogMode ? " on" : ""), "aria-label": "獨占", onclick: async () => {
        await send("hog", { flag: !out.hogMode }); close(); openOutput();
      } });
      return [
        h("div", { class: "out-title" },
          h("span", { class: "dot", style: `background:${out.qualityColor || "#888"};color:${out.qualityColor || "transparent"}` }),
          out.quality || "訊號路徑"),
        out.qualityExplanation ? h("div", { class: "out-explain", text: out.qualityExplanation }) : null,
        h("div", { class: "out-row" }, h("span", { class: "k", text: "輸出" }), select),
        h("div", { class: "out-row" }, h("span", { class: "k", text: "模式" }), modeSeg),
        h("div", { class: "out-row" }, h("span", { class: "k", text: "獨占" }), hog),
        h("div", { style: "margin-top:12px" }, ...out.nodes.map((n) => h("div", { class: "node" },
          h("span", { class: "nd", style: `background:${n.color}` }),
          h("div", {}, h("div", { class: "nt", text: n.title }),
            ...n.lines.map((l) => h("div", { class: "nl", text: l })),
            ...n.notes.map((l) => h("div", { class: "nn", style: `color:${n.color}`, text: "⚠ " + l })))))),
        h("button", { class: "opt cancel", text: "完成", onclick: close }),
      ];
    });
  }

  // ---------- 瀏覽：路由 ----------
  const tabHash = { library: "#/library", search: "#/search" };
  const scrollMemo = new Map();
  let renderToken = 0;

  function currentTab() {
    const hsh = location.hash || "#/now";
    if (hsh.startsWith("#/now")) return "now";
    if (hsh.startsWith("#/search")) return "search";
    return "library";
  }
  function go(hash) { if (location.hash === hash) route(); else location.hash = hash; }
  $("back").addEventListener("click", () => history.length > 1 ? history.back() : go("#/library"));
  document.querySelectorAll(".tabbar button").forEach((b) => b.addEventListener("click", () => {
    const tab = b.dataset.tab;
    if (tab === "now") return go("#/now");
    // 再點一次目前的分頁：回到該分頁的第一層
    if (currentTab() === tab) return go(tab === "search" ? "#/search" : "#/library");
    go(tabHash[tab]);
  }));

  // 側欄（平板橫向）：直接跳到各頁
  document.querySelectorAll(".sidebar button").forEach((b) => b.addEventListener("click", () => go(b.dataset.href)));
  function updateSidebar(hash) {
    document.querySelectorAll(".sidebar button").forEach((b) => {
      const href = b.dataset.href;
      // 專輯／藝人／播放清單的內頁沒有對應項目：維持上一個選取
      b.classList.toggle("on", hash === href || (href !== "#/now" && href !== "#/search" && hash.startsWith(href + "/")) || (href === "#/now" && hash === "#/now"));
    });
  }

  function setNav(title, { back = false, search = false } = {}) {
    $("navTitle").textContent = title;
    // 內頁（專輯／藝人／播放清單）下面有大標題，導覽列只放小字
    $("nav").classList.toggle("detail", back && !title);
    $("back").classList.toggle("hidden", !back);
    $("searchBar").classList.toggle("hidden", !search);
    $("index").classList.add("hidden");
  }

  let previousHash = "";
  async function route() {
    const hash = location.hash || "#/now";
    if (previousHash) scrollMemo.set(previousHash, window.scrollY);
    previousHash = hash;
    const tab = currentTab();
    if (tab !== "now") tabHash[tab] = hash;
    document.querySelectorAll(".tabbar button").forEach((b) => b.classList.toggle("on", b.dataset.tab === tab));
    updateSidebar(hash);
    $("now").classList.toggle("hidden", tab !== "now");
    $("browse").classList.toggle("hidden", tab === "now");
    document.body.classList.toggle("browsing", tab !== "now");
    renderMini();
    if (tab === "now") { window.scrollTo(0, scrollMemo.get(hash) || 0); return; }

    const my = ++renderToken;
    const view = $("view");
    const [, page, id] = hash.match(/^#\/([^/]+)(?:\/(.+))?/) || [];
    const sub = page === "library" ? id : null;
    try {
      let content;
      if (page === "search") content = await searchView();
      else if (page === "album") content = await albumView(decodeURIComponent(id));
      else if (page === "artist") content = await artistView(decodeURIComponent(id));
      else if (page === "playlist") content = await playlistView(decodeURIComponent(id));
      else if (sub === "recent") content = await recentView();
      else if (sub === "playlists") content = await playlistsView();
      else if (sub === "starred") content = await starredView();
      else if (sub === "albums") content = await albumsView();
      else if (sub === "artists") content = await artistsView();
      else if (sub && sub.startsWith("songs")) content = await songsView(sub.split("/")[1]);
      else content = await libraryHome();
      if (my !== renderToken) return;  // 使用者已經切到別頁
      view.replaceChildren(content);
    } catch (e) {
      if (my !== renderToken) return;
      view.replaceChildren(h("div", { class: "note", text: e.message || "載入失敗" }));
    }
    window.scrollTo(0, scrollMemo.get(hash) || 0);
  }
  window.addEventListener("hashchange", route);

  function loading() { $("view").replaceChildren(h("div", { class: "loading", text: "載入中…" })); }

  // ---------- 共用元件 ----------
  /** context：這些歌從哪裡來（例如 "playlist:ID"）。Mac 重開過、對不上歌曲 ID 時，用它重新載入。 */
  function songList(songs, { numbered = false, showAlbum = true, onPlay, context } = {}) {
    return h("ul", { class: "list" }, ...songs.map((s, i) => h("li", { class: "row" + (state && state.songID === s.id ? " playing" : "") },
      h("button", { class: "main", onclick: () => onPlay(i) },
        numbered ? h("span", { class: "num", text: String(i + 1) }) : img(s.coverID, 120),
        h("span", { class: "col" }, h("span", { class: "t", text: s.title }),
          // 手機：歌手 · 專輯擠在第二行；平板：專輯獨立一欄（.al），第二行只留歌手
          h("span", { class: "a" }, s.artist || "", showAlbum && s.album ? h("span", { class: "a2", text: " · " + s.album }) : null)),
        showAlbum ? h("span", { class: "al", text: s.album || "" }) : null,
        s.duration ? h("span", { class: "d", text: fmt(s.duration) }) : null),
      h("button", { class: "icon-btn", "aria-label": "更多", onclick: () => songSheet(s, context) }, icon("more")))));
  }
  const playList = (songs, context) => (i) => send("play", { ids: songs.map((s) => s.id), index: i, context });

  function albumCard(a) {
    return h("button", { class: "card", onclick: () => go(`#/album/${a.id}`) },
      img(a.coverID, 400), h("span", { class: "t", text: a.name }), h("span", { class: "a", text: a.artist || "" }));
  }
  function artistCard(a) {
    return h("button", { class: "card round", onclick: () => go(`#/artist/${a.id}`) },
      img(a.coverID, 400), h("span", { class: "t", text: a.name }),
      a.albumCount ? h("span", { class: "a", text: `${a.albumCount} 張專輯` }) : null);
  }
  function playlistCard(p) {
    return h("button", { class: "card", onclick: () => go(`#/playlist/${p.id}`) },
      img(p.coverID, 400), h("span", { class: "t", text: p.name }), h("span", { class: "a", text: p.songCount ? `${p.songCount} 首` : "" }));
  }
  function playButtons(songsOrLoader, context) {
    const get = typeof songsOrLoader === "function" ? songsOrLoader : async () => songsOrLoader;
    return h("div", { class: "actions" },
      h("button", { class: "primary", onclick: async () => { const s = await get(); if (s.length) send("play", { ids: s.map((x) => x.id), context }); } },
        icon("play"), "播放"),
      h("button", { class: "secondary", onclick: async () => { const s = await get(); if (s.length) send("play", { ids: s.map((x) => x.id), flag: true, context }); } },
        icon("shuffle"), "隨機"));
  }

  /** 右側 A–Z 索引：點或滑動到字母就跳過去。 */
  function showIndex(letters) {
    const nav = $("index");
    nav.replaceChildren(...letters.map((l) => h("span", { text: l, "data-l": l })));
    nav.classList.toggle("hidden", letters.length < 2);
    const jump = (e) => {
      const p = e.touches ? e.touches[0] : e;
      const el = document.elementFromPoint(p.clientX, p.clientY);
      const l = el && el.dataset && el.dataset.l;
      const target = l && document.getElementById("sec-" + l);
      if (target) target.scrollIntoView({ block: "start" });
      e.preventDefault();
    };
    nav.ontouchstart = jump; nav.ontouchmove = jump; nav.onclick = jump;
  }

  // ---------- 各頁 ----------
  async function libraryHome() {
    setNav("媒體庫");
    const items = [
      ["recent", "最近加入", "recent"], ["playlists", "播放清單", "playlist"], ["starred", "喜愛", "starred"],
      ["albums", "專輯", "album"], ["artists", "藝人", "artist"], ["songs", "歌曲", "song"],
    ];
    const menu = h("ul", { class: "menu" }, ...items.map(([key, label, ic]) => h("li", {},
      h("button", { onclick: () => go(`#/library/${key}`) }, h("span", { class: "mi" }, icon(ic)), label, h("span", { class: "chev" }, icon("chev"))))));
    const wrap = h("div", {}, menu);
    try {
      const recent = await api("/api/recent", { offset: 0, size: 12 });
      if (recent.length) wrap.append(h("h2", { text: "最近加入" }), h("div", { class: "strip" }, ...recent.map(albumCard)));
    } catch (e) {}
    return wrap;
  }

  async function recentView() {
    setNav("最近加入", { back: true });
    loading();
    const grid = h("div", { class: "grid" });
    let offset = 0, done = false, busy = false;
    const sentinel = h("div", { class: "sentinel" });
    const more = async () => {
      if (busy || done) return;
      busy = true;
      try {
        const page = await api("/api/recent", { offset, size: 30 });
        page.forEach((a) => grid.append(albumCard(a)));
        offset += page.length;
        done = page.length < 30;
        if (done) sentinel.remove();
      } catch (e) { done = true; }
      busy = false;
    };
    await more();
    new IntersectionObserver((es) => { if (es.some((e) => e.isIntersecting)) more(); }, { rootMargin: "600px" }).observe(sentinel);
    return h("div", {}, grid, sentinel);
  }

  async function playlistsView() {
    setNav("播放清單", { back: true });
    loading();
    const lists = await api("/api/playlists");
    if (!lists.length) return h("div", { class: "note", text: "還沒有播放清單" });
    return h("div", { class: "grid" }, ...lists.map(playlistCard));
  }

  async function starredView() {
    setNav("喜愛", { back: true });
    loading();
    const s = await api("/api/starred", {}, { fresh: true });
    const wrap = h("div", {});
    if (s.artists.length) wrap.append(h("h2", { text: "藝人" }), h("div", { class: "strip" }, ...s.artists.map(artistCard)));
    if (s.albums.length) wrap.append(h("h2", { text: "專輯" }), h("div", { class: "strip" }, ...s.albums.map(albumCard)));
    if (s.songs.length) wrap.append(h("h2", { text: "歌曲" }), playButtons(s.songs, "starred"), songList(s.songs, { onPlay: playList(s.songs, "starred"), context: "starred" }));
    if (!wrap.children.length) wrap.append(h("div", { class: "note", text: "還沒有喜愛的項目" }));
    return wrap;
  }

  async function albumsView() {
    setNav("專輯", { back: true });
    loading();
    const sections = await api("/api/albums");
    showIndex(sections.map((s) => s.letter));
    return h("div", {}, ...sections.map((s) => [
      h("h3", { class: "letter", id: "sec-" + s.letter, text: s.letter }),
      h("div", { class: "grid" }, ...s.items.map(albumCard)),
    ]));
  }

  async function artistsView() {
    setNav("藝人", { back: true });
    loading();
    const sections = await api("/api/artists");
    showIndex(sections.map((s) => s.letter));
    return h("div", {}, ...sections.map((s) => [
      h("h3", { class: "letter", id: "sec-" + s.letter, text: s.letter }),
      h("ul", { class: "list" }, ...s.items.map((a) => h("li", { class: "row round" },
        h("button", { class: "main", onclick: () => go(`#/artist/${a.id}`) },
          img(a.coverID, 120),
          h("span", { class: "col" }, h("span", { class: "t", text: a.name }),
            a.albumCount ? h("span", { class: "a", text: `${a.albumCount} 張專輯` }) : null))))),
    ]));
  }

  // 歌曲可能上萬首：先選字母，一次只載一段
  async function songsView(letter) {
    setNav("歌曲", { back: true });
    loading();
    const index = await api("/api/songs/index");
    if (!index.length) return h("div", { class: "note", text: "沒有歌曲" });
    const current = letter || index[0].letter;
    const bar = h("div", { class: "letters" }, ...index.map((l) => h("button", {
      class: l.letter === current ? "on" : "", onclick: () => go(`#/library/songs/${encodeURIComponent(l.letter)}`),
    }, l.letter, h("span", { class: "c", text: String(l.count) }))));
    const songs = await api("/api/songs", { letter: current });
    const ctx = "songs:" + current;
    return h("div", {}, bar, playButtons(songs, ctx), songList(songs, { onPlay: playList(songs, ctx), context: ctx }));
  }

  async function albumView(id) {
    setNav("", { back: true });
    loading();
    const { album, songs } = await api("/api/album", { id });
    $("navTitle").textContent = album.name;
    const multiArtist = songs.some((s) => s.artist !== album.artist);
    return h("div", {},
      h("div", { class: "hero" }, img(album.coverID, 800),
        h("div", { class: "hinfo" },
          h("div", { class: "ht", text: album.name }),
          album.artist ? h("button", { class: "ha", text: album.artist, onclick: () => album.artistID && go(`#/artist/${album.artistID}`) }) : null,
          h("div", { class: "hm", text: [album.year, `${songs.length} 首`].filter(Boolean).join(" · ") }))),
      playButtons(songs, "album:" + album.id),
      songList(songs, { numbered: !multiArtist, showAlbum: false, onPlay: playList(songs, "album:" + album.id), context: "album:" + album.id }));
  }

  async function artistView(id) {
    setNav("", { back: true });
    loading();
    const { artist, albums, appearances } = await api("/api/artist", { id });
    $("navTitle").textContent = artist.name;
    // 播放全部：依序取各專輯的歌，再接參與的歌
    const loadAll = async () => {
      toast("準備中…");
      const lists = await Promise.all(albums.map((a) => api("/api/album", { id: a.id }).then((d) => d.songs).catch(() => [])));
      return lists.flat().concat(appearances);
    };
    const wrap = h("div", {},
      h("div", { class: "hero round" }, img(artist.coverID, 800),
        h("div", { class: "hinfo" }, h("div", { class: "ht", text: artist.name }),
          h("div", { class: "hm", text: [albums.length ? `${albums.length} 張專輯` : null, appearances.length ? `參與 ${appearances.length} 首` : null].filter(Boolean).join(" · ") }))),
      playButtons(loadAll, "artist:" + artist.id));
    if (albums.length) wrap.append(h("h2", { text: "專輯" }), h("div", { class: "grid" }, ...albums.map(albumCard)));
    if (appearances.length) wrap.append(h("h2", { text: albums.length ? "參與的歌曲" : "歌曲" }), songList(appearances, { onPlay: playList(appearances, "artist:" + artist.id), context: "artist:" + artist.id }));
    if (!albums.length && !appearances.length) wrap.append(h("div", { class: "note", text: "媒體庫裡沒有這位藝人的作品" }));
    return wrap;
  }

  async function playlistView(id) {
    setNav("", { back: true });
    loading();
    const { playlist, songs } = await api("/api/playlist", { id }, { fresh: true });
    $("navTitle").textContent = playlist.name;
    return h("div", {},
      h("div", { class: "hero" }, img(playlist.coverID, 800),
        h("div", { class: "hinfo" }, h("div", { class: "ht", text: playlist.name }),
          h("div", { class: "hm", text: [`${songs.length} 首`, playlist.duration ? `${Math.round(playlist.duration / 60)} 分鐘` : null].filter(Boolean).join(" · ") }))),
      playButtons(songs, "playlist:" + playlist.id),
      songList(songs, { onPlay: playList(songs, "playlist:" + playlist.id), context: "playlist:" + playlist.id }));
  }

  // 搜尋：停止輸入 300ms 後才查
  let searchTimer = null;
  let lastQuery = "";
  async function searchView() {
    setNav("搜尋", { search: true });
    const input = $("searchInput");
    const results = h("div", {});
    const run = async () => {
      const q = input.value.trim();
      lastQuery = q;
      if (!q) { results.replaceChildren(h("div", { class: "note", text: "輸入藝人、專輯或歌曲名稱" })); return; }
      results.replaceChildren(h("div", { class: "loading", text: "搜尋中…" }));
      try {
        const r = await api("/api/search", { q });
        if (q !== lastQuery) return;
        const nodes = [];
        if (r.artists.length) nodes.push(h("h2", { text: "藝人" }), h("div", { class: "strip" }, ...r.artists.map(artistCard)));
        if (r.albums.length) nodes.push(h("h2", { text: "專輯" }), h("div", { class: "strip" }, ...r.albums.map(albumCard)));
        if (r.songs.length) nodes.push(h("h2", { text: "歌曲" }), songList(r.songs, { onPlay: playList(r.songs, "search:" + q), context: "search:" + q }));
        results.replaceChildren(...(nodes.length ? nodes : [h("div", { class: "note", text: `找不到「${q}」` })]));
      } catch (e) {
        results.replaceChildren(h("div", { class: "note", text: "搜尋失敗" }));
      }
    };
    input.oninput = () => { clearTimeout(searchTimer); searchTimer = setTimeout(run, 300); };
    input.onkeydown = (e) => { if (e.key === "Enter") { clearTimeout(searchTimer); run(); input.blur(); } };
    run();
    return results;
  }

  // ---------- 即時狀態 ----------
  let events = null;
  async function connect() {
    if (!token) { needPairing(); return; }
    // 先確認配對碼還有效（被移除、過期就回到配對畫面），再開即時連線
    try {
      const res = await fetchWithTimeout(`/api/state?t=${encodeURIComponent(token)}`);
      if (res.status === 401) { needPairing(); return; }
      if (res.ok) renderState(await res.json());
    } catch (e) {}
    if (events) events.close();
    const es = new EventSource(`/api/events?t=${encodeURIComponent(token)}`);
    events = es;
    es.onopen = () => {
      $("topbar").classList.remove("offline");
      fetch(`/api/state?t=${encodeURIComponent(token)}`).then((r) => r.json()).then(renderState).catch(() => {});
    };
    es.onmessage = (e) => { try { renderState(JSON.parse(e.data)); } catch (err) {} };
    es.onerror = () => {
      $("topbar").classList.add("offline");
      $("device").textContent = "連線中斷，重新連線中…";
    };
  }

  // ---------- 數字配對 ----------
  // 加到 iPhone 主畫面的網頁 App 和 Safari 是分開存資料的，網址後面的配對碼也會不見：
  // 所以沒有（或失效的）配對碼時，顯示六位數字配對畫面，配對成功後把這台裝置專屬的配對碼存起來。
  let pairingShown = false;
  function needPairing() {
    if (events) { events.close(); events = null; }
    token = "";
    try { localStorage.removeItem("verbatim.token"); } catch (e) {}
    if (pairingShown) return;
    pairingShown = true;
    const input = h("input", { class: "pair-input", type: "text", inputmode: "numeric", autocomplete: "one-time-code",
      maxlength: "7", placeholder: "000 000", "aria-label": "六位數字" });
    const error = h("div", { class: "pair-error" });
    const button = h("button", { class: "pair-btn", text: "配對", disabled: true });
    const standalone = window.navigator.standalone === true || window.matchMedia("(display-mode: standalone)").matches;
    input.addEventListener("input", () => {
      const digits = input.value.replace(/\D/g, "").slice(0, 6);
      input.value = digits.length > 3 ? digits.slice(0, 3) + " " + digits.slice(3) : digits;
      button.disabled = digits.length !== 6;
      error.textContent = "";
      if (digits.length === 6) submit();
    });
    let busy = false;
    async function submit() {
      const code = input.value.replace(/\D/g, "");
      if (busy || code.length !== 6) return;
      busy = true;
      button.disabled = true;
      button.textContent = "配對中…";
      try {
        const res = await fetchWithTimeout("/api/pair", {
          method: "POST", headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ code, standalone }),
        });
        if (res.ok) {
          const data = await res.json();
          token = data.token;
          try { localStorage.setItem("verbatim.token", token); } catch (e) {}
          // 網址上的舊配對碼（如果有）拿掉，之後加到主畫面也不會帶著它
          history.replaceState(null, "", location.pathname + location.hash);
          overlay.remove();
          pairingShown = false;
          cache.clear();
          connect();
          route();
          toast(`已配對：${data.name}`);
          return;
        }
        error.textContent = (await res.text()) || "配對失敗";
        input.value = "";
        input.focus();
      } catch (e) {
        error.textContent = e.message;
      } finally {
        busy = false;
        button.textContent = "配對";
        button.disabled = input.value.replace(/\D/g, "").length !== 6;
      }
    }
    button.addEventListener("click", submit);
    input.addEventListener("keydown", (e) => { if (e.key === "Enter") submit(); });
    const overlay = h("div", { class: "pair" },
      h("div", { class: "pair-card" },
        h("img", { src: "/remote-icon-180.png", alt: "", class: "pair-logo" }),
        h("h1", { text: "與 Verbatim 配對" }),
        h("p", { text: "在 Mac 的 Verbatim 打開「設定 › 遙控」，按「配對新裝置」，再輸入畫面上的六位數字。" }),
        input, error, button));
    document.body.append(overlay);
    setTimeout(() => input.focus(), 50);
  }

  setMode(mode);
  connect();
  route();
})();

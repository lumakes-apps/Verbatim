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

  // <phosphor-icons> 由 scripts/icons/gen_mac_symbols.py 依 remote_icons.txt 產生，不要手改
  const ICONS = {
    play: '<svg width="32" height="32" viewBox="0 0 256 256" fill="currentColor"><path d="M240,128a15.74,15.74,0,0,1-7.6,13.51L88.32,229.65a16,16,0,0,1-16.2.3A15.86,15.86,0,0,1,64,216.13V39.87a15.86,15.86,0,0,1,8.12-13.82,16,16,0,0,1,16.2.3L232.4,114.49A15.74,15.74,0,0,1,240,128Z"/></svg>', // play-fill
    pause: '<svg width="32" height="32" viewBox="0 0 256 256" fill="currentColor"><path d="M216,48V208a16,16,0,0,1-16,16H160a16,16,0,0,1-16-16V48a16,16,0,0,1,16-16h40A16,16,0,0,1,216,48ZM96,32H56A16,16,0,0,0,40,48V208a16,16,0,0,0,16,16H96a16,16,0,0,0,16-16V48A16,16,0,0,0,96,32Z"/></svg>', // pause-fill
    prev: '<svg width="28" height="28" viewBox="0 0 256 256" fill="currentColor"><path d="M208,47.88V208.12a16,16,0,0,1-24.43,13.43L64,146.77V216a8,8,0,0,1-16,0V40a8,8,0,0,1,16,0v69.23L183.57,34.45A15.95,15.95,0,0,1,208,47.88Z"/></svg>', // skip-back-fill
    next: '<svg width="28" height="28" viewBox="0 0 256 256" fill="currentColor"><path d="M208,40V216a8,8,0,0,1-16,0V146.77L72.43,221.55A15.95,15.95,0,0,1,48,208.12V47.88A15.95,15.95,0,0,1,72.43,34.45L192,109.23V40a8,8,0,0,1,16,0Z"/></svg>', // skip-forward-fill
    heart: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M178,42c-21,0-39.26,9.47-50,25.34C117.26,51.47,99,42,78,42a60.07,60.07,0,0,0-60,60c0,29.2,18.2,59.59,54.1,90.31a334.68,334.68,0,0,0,53.06,37,6,6,0,0,0,5.68,0,334.68,334.68,0,0,0,53.06-37C219.8,161.59,238,131.2,238,102A60.07,60.07,0,0,0,178,42ZM128,217.11C111.59,207.64,30,157.72,30,102A48.05,48.05,0,0,1,78,54c20.28,0,37.31,10.83,44.45,28.27a6,6,0,0,0,11.1,0C140.69,64.83,157.72,54,178,54a48.05,48.05,0,0,1,48,48C226,157.72,144.41,207.64,128,217.11Z"/></svg>', // heart-light
    heartFill: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M240,102c0,70-103.79,126.66-108.21,129a8,8,0,0,1-7.58,0C119.79,228.66,16,172,16,102A62.07,62.07,0,0,1,78,40c20.65,0,38.73,8.88,50,23.89C139.27,48.88,157.35,40,178,40A62.07,62.07,0,0,1,240,102Z"/></svg>', // heart-fill
    repeat: '<svg width="20" height="20" viewBox="0 0 256 256" fill="currentColor"><path d="M26,128A70.08,70.08,0,0,1,96,58H209.51L195.76,44.24a6,6,0,0,1,8.48-8.48l24,24a6,6,0,0,1,0,8.48l-24,24a6,6,0,0,1-8.48-8.48L209.51,70H96a58.07,58.07,0,0,0-58,58,6,6,0,0,1-12,0Zm198-6a6,6,0,0,0-6,6,58.07,58.07,0,0,1-58,58H46.49l13.75-13.76a6,6,0,0,0-8.48-8.48l-24,24a6,6,0,0,0,0,8.48l24,24a6,6,0,0,0,8.48-8.48L46.49,198H160a70.08,70.08,0,0,0,70-70A6,6,0,0,0,224,122Z"/></svg>', // repeat-light
    repeatOne: '<svg width="20" height="20" viewBox="0 0 256 256" fill="currentColor"><path d="M26,128A70.08,70.08,0,0,1,96,58H209.51L195.76,44.24a6,6,0,0,1,8.48-8.48l24,24a6,6,0,0,1,0,8.48l-24,24a6,6,0,0,1-8.48-8.48L209.51,70H96a58.07,58.07,0,0,0-58,58,6,6,0,0,1-12,0Zm198-6a6,6,0,0,0-6,6,58.07,58.07,0,0,1-58,58H46.49l13.75-13.76a6,6,0,0,0-8.48-8.48l-24,24a6,6,0,0,0,0,8.48l24,24a6,6,0,0,0,8.48-8.48L46.49,198H160a70.08,70.08,0,0,0,70-70A6,6,0,0,0,224,122Zm-88,36a6,6,0,0,0,6-6V104a6,6,0,0,0-8.68-5.37l-16,8a6,6,0,1,0,5.36,10.73L130,113.7V152A6,6,0,0,0,136,158Z"/></svg>', // repeat-once-light
    shuffle: '<svg width="20" height="20" viewBox="0 0 256 256" fill="currentColor"><path d="M236.24,179.76a6,6,0,0,1,0,8.48l-24,24a6,6,0,0,1-8.48-8.48L217.52,190H200.94a70.16,70.16,0,0,1-57-29.31l-41.71-58.4A58.11,58.11,0,0,0,55.06,78H32a6,6,0,0,1,0-12H55.06a70.16,70.16,0,0,1,57,29.31l41.71,58.4A58.11,58.11,0,0,0,200.94,178h16.58l-13.76-13.76a6,6,0,0,1,8.48-8.48Zm-92.06-74.41a5.91,5.91,0,0,0,3.48,1.12,6,6,0,0,0,4.89-2.51l1.19-1.67A58.11,58.11,0,0,1,200.94,78h16.58L203.76,91.76a6,6,0,1,0,8.48,8.48l24-24a6,6,0,0,0,0-8.48l-24-24a6,6,0,0,0-8.48,8.48L217.52,66H200.94a70.16,70.16,0,0,0-57,29.31L142.78,97A6,6,0,0,0,144.18,105.35Zm-32.36,45.3a6,6,0,0,0-8.37,1.39l-1.19,1.67A58.11,58.11,0,0,1,55.06,178H32a6,6,0,0,0,0,12H55.06a70.16,70.16,0,0,0,57-29.31l1.19-1.67A6,6,0,0,0,111.82,150.65Z"/></svg>', // shuffle-light
    trash: '<svg width="20" height="20" viewBox="0 0 256 256" fill="currentColor"><path d="M216,50H174V40a22,22,0,0,0-22-22H104A22,22,0,0,0,82,40V50H40a6,6,0,0,0,0,12H50V208a14,14,0,0,0,14,14H192a14,14,0,0,0,14-14V62h10a6,6,0,0,0,0-12ZM94,40a10,10,0,0,1,10-10h48a10,10,0,0,1,10,10V50H94ZM194,208a2,2,0,0,1-2,2H64a2,2,0,0,1-2-2V62H194ZM110,104v64a6,6,0,0,1-12,0V104a6,6,0,0,1,12,0Zm48,0v64a6,6,0,0,1-12,0V104a6,6,0,0,1,12,0Z"/></svg>', // trash-light
    more: '<svg width="20" height="20" viewBox="0 0 256 256" fill="currentColor"><path d="M138,128a10,10,0,1,1-10-10A10,10,0,0,1,138,128ZM60,118a10,10,0,1,0,10,10A10,10,0,0,0,60,118Zm136,0a10,10,0,1,0,10,10A10,10,0,0,0,196,118Z"/></svg>', // dots-three-light
    back: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M165.66,202.34a8,8,0,0,1-11.32,11.32l-80-80a8,8,0,0,1,0-11.32l80-80a8,8,0,0,1,11.32,11.32L91.31,128Z"/></svg>', // caret-left
    chev: '<svg width="14" height="14" viewBox="0 0 256 256" fill="currentColor"><path d="M181.66,133.66l-80,80a8,8,0,0,1-11.32-11.32L164.69,128,90.34,53.66a8,8,0,0,1,11.32-11.32l80,80A8,8,0,0,1,181.66,133.66Z"/></svg>', // caret-right
    volLow: '<svg width="20" height="20" viewBox="0 0 256 256" fill="currentColor"><path d="M155.51,24.81a8,8,0,0,0-8.42.88L77.25,80H32A16,16,0,0,0,16,96v64a16,16,0,0,0,16,16H77.25l69.84,54.31A8,8,0,0,0,160,224V32A8,8,0,0,0,155.51,24.81ZM32,96H72v64H32ZM144,207.64,88,164.09V91.91l56-43.55Z"/></svg>', // speaker-none
    volHigh: '<svg width="20" height="20" viewBox="0 0 256 256" fill="currentColor"><path d="M155.51,24.81a8,8,0,0,0-8.42.88L77.25,80H32A16,16,0,0,0,16,96v64a16,16,0,0,0,16,16H77.25l69.84,54.31A8,8,0,0,0,160,224V32A8,8,0,0,0,155.51,24.81ZM32,96H72v64H32ZM144,207.64,88,164.09V91.91l56-43.55Zm54-106.08a40,40,0,0,1,0,52.88,8,8,0,0,1-12-10.58,24,24,0,0,0,0-31.72,8,8,0,0,1,12-10.58ZM248,128a79.9,79.9,0,0,1-20.37,53.34,8,8,0,0,1-11.92-10.67,64,64,0,0,0,0-85.33,8,8,0,1,1,11.92-10.67A79.83,79.83,0,0,1,248,128Z"/></svg>', // speaker-high
    now: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M54,96v64a6,6,0,0,1-12,0V96a6,6,0,0,1,12,0ZM88,26a6,6,0,0,0-6,6V224a6,6,0,0,0,12,0V32A6,6,0,0,0,88,26Zm40,32a6,6,0,0,0-6,6V192a6,6,0,0,0,12,0V64A6,6,0,0,0,128,58Zm40,32a6,6,0,0,0-6,6v64a6,6,0,0,0,12,0V96A6,6,0,0,0,168,90Zm40-16a6,6,0,0,0-6,6v96a6,6,0,0,0,12,0V80A6,6,0,0,0,208,74Z"/></svg>', // waveform-light
    lyrics: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M100,58H40A14,14,0,0,0,26,72v64a14,14,0,0,0,14,14h62v10a34,34,0,0,1-34,34,6,6,0,0,0,0,12,46.06,46.06,0,0,0,46-46V72A14,14,0,0,0,100,58Zm2,80H40a2,2,0,0,1-2-2V72a2,2,0,0,1,2-2h60a2,2,0,0,1,2,2ZM216,58H156a14,14,0,0,0-14,14v64a14,14,0,0,0,14,14h62v10a34,34,0,0,1-34,34,6,6,0,0,0,0,12,46.06,46.06,0,0,0,46-46V72A14,14,0,0,0,216,58Zm2,80H156a2,2,0,0,1-2-2V72a2,2,0,0,1,2-2h60a2,2,0,0,1,2,2Z"/></svg>', // quotes-light
    queue: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M34,64a6,6,0,0,1,6-6H216a6,6,0,0,1,0,12H40A6,6,0,0,1,34,64Zm102,58H40a6,6,0,0,0,0,12h96a6,6,0,0,0,0-12Zm0,64H40a6,6,0,0,0,0,12h96a6,6,0,0,0,0-12Zm110-26a6,6,0,0,1-2.82,5.09l-64,40A6,6,0,0,1,170,200V120a6,6,0,0,1,9.18-5.09l64,40A6,6,0,0,1,246,160Zm-17.32,0L182,130.83v58.34Z"/></svg>', // queue-light
    library: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M104,34H56A14,14,0,0,0,42,48V208a14,14,0,0,0,14,14h48a14,14,0,0,0,14-14V48A14,14,0,0,0,104,34ZM54,78h52V178H54Zm2-32h48a2,2,0,0,1,2,2V66H54V48A2,2,0,0,1,56,46Zm48,164H56a2,2,0,0,1-2-2V190h52v18A2,2,0,0,1,104,210Zm125.7-15L196.51,37.16a14,14,0,0,0-16.63-10.85L133.07,36.37A14.09,14.09,0,0,0,122.3,53l33.19,157.81a14,14,0,0,0,6.1,8.9,13.85,13.85,0,0,0,7.57,2.26,13.55,13.55,0,0,0,3-.32l46.81-10.05A14.09,14.09,0,0,0,229.7,195Zm-82.81-83.32,50.73-10.9,14.12,67.16L161,178.81Zm-6.63-31.56L191,69.19,195.15,89l-50.73,10.9Zm-4.66-32,46.8-10.05a2.18,2.18,0,0,1,.42,0,1.89,1.89,0,0,1,1.05.32,2,2,0,0,1,.89,1.31l3.75,17.82L137.79,68.34l-3.74-17.78A2.07,2.07,0,0,1,135.6,48.1Zm80.81,151.8L169.6,210a1.92,1.92,0,0,1-1.47-.27,2,2,0,0,1-.89-1.31l-3.75-17.82,50.72-10.9L218,197.43A2.07,2.07,0,0,1,216.41,199.9Z"/></svg>', // books-light
    search: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M228.24,219.76l-51.38-51.38a86.15,86.15,0,1,0-8.48,8.48l51.38,51.38a6,6,0,0,0,8.48-8.48ZM38,112a74,74,0,1,1,74,74A74.09,74.09,0,0,1,38,112Z"/></svg>', // magnifying-glass-light
    recent: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M128,26A102,102,0,1,0,230,128,102.12,102.12,0,0,0,128,26Zm0,192a90,90,0,1,1,90-90A90.1,90.1,0,0,1,128,218Zm62-90a6,6,0,0,1-6,6H128a6,6,0,0,1-6-6V72a6,6,0,0,1,12,0v50h50A6,6,0,0,1,190,128Z"/></svg>', // clock-light
    playlist: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M34,64a6,6,0,0,1,6-6H216a6,6,0,0,1,0,12H40A6,6,0,0,1,34,64Zm6,70H160a6,6,0,0,0,0-12H40a6,6,0,0,0,0,12Zm72,52H40a6,6,0,0,0,0,12h72a6,6,0,0,0,0-12Zm133.75-60.28a6,6,0,0,1-7.48,4L206,120.06V192a30,30,0,1,1-12-24V112a6,6,0,0,1,7.72-5.75l40,12A6,6,0,0,1,245.75,125.72ZM194,192a18,18,0,1,0-18,18A18,18,0,0,0,194,192Z"/></svg>', // playlist-light
    starred: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M178,42c-21,0-39.26,9.47-50,25.34C117.26,51.47,99,42,78,42a60.07,60.07,0,0,0-60,60c0,29.2,18.2,59.59,54.1,90.31a334.68,334.68,0,0,0,53.06,37,6,6,0,0,0,5.68,0,334.68,334.68,0,0,0,53.06-37C219.8,161.59,238,131.2,238,102A60.07,60.07,0,0,0,178,42ZM128,217.11C111.59,207.64,30,157.72,30,102A48.05,48.05,0,0,1,78,54c20.28,0,37.31,10.83,44.45,28.27a6,6,0,0,0,11.1,0C140.69,64.83,157.72,54,178,54a48.05,48.05,0,0,1,48,48C226,157.72,144.41,207.64,128,217.11Z"/></svg>', // heart-light
    album: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M128,26A102,102,0,1,0,230,128,102.12,102.12,0,0,0,128,26Zm37.52,96a37.79,37.79,0,0,0-6.76-16.27l37-36.95A89.61,89.61,0,0,1,217.8,122ZM154,128a26,26,0,1,1-26-26A26,26,0,0,1,154,128Zm-26,90A90,90,0,1,1,187.22,60.29L150.27,97.24A38,38,0,1,0,165.52,134H217.8A90.12,90.12,0,0,1,128,218Z"/></svg>', // disc-light
    artist: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M168,18A69.94,69.94,0,0,0,98.74,98l-70,95.46a13.92,13.92,0,0,0,1.39,18.17l14.3,14.3a13.93,13.93,0,0,0,18.17,1.39l95.46-70A70,70,0,1,0,168,18Zm58,70a57.65,57.65,0,0,1-13,36.52L131.49,43A57.95,57.95,0,0,1,226,88ZM55.5,217.59a2,2,0,0,1-2.6-.2L38.61,203.1a2,2,0,0,1-.2-2.6l64.22-87.56a70.32,70.32,0,0,0,40.44,40.43ZM110,88a57.73,57.73,0,0,1,13-36.52L204.53,133A58,58,0,0,1,110,88Zm-1.75,59.75a6,6,0,0,1,0,8.49l-8,8a6,6,0,1,1-8.49-8.49l8-8A6,6,0,0,1,108.26,147.74Z"/></svg>', // microphone-stage-light
    song: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M209.72,58.25l-80-24A6,6,0,0,0,122,40V153.05A46,46,0,1,0,134,184V96.06l72.28,21.69A6,6,0,0,0,214,112V64A6,6,0,0,0,209.72,58.25ZM88,218a34,34,0,1,1,34-34A34,34,0,0,1,88,218ZM202,103.94l-68-20.4V48.06l68,20.4Z"/></svg>', // music-note-light
    repeatFill: '<svg width="20" height="20" viewBox="0 0 256 256" fill="currentColor"><path d="M24,128A72.08,72.08,0,0,1,96,56h96V40a8,8,0,0,1,13.66-5.66l24,24a8,8,0,0,1,0,11.32l-24,24A8,8,0,0,1,192,88V72H96a56.06,56.06,0,0,0-56,56,8,8,0,0,1-16,0Zm200-8a8,8,0,0,0-8,8,56.06,56.06,0,0,1-56,56H64V168a8,8,0,0,0-13.66-5.66l-24,24a8,8,0,0,0,0,11.32l24,24A8,8,0,0,0,64,216V200h96a72.08,72.08,0,0,0,72-72A8,8,0,0,0,224,120Z"/></svg>', // repeat-fill
    repeatOneFill: '<svg width="20" height="20" viewBox="0 0 256 256" fill="currentColor"><path d="M24,128A72.08,72.08,0,0,1,96,56h96V40a8,8,0,0,1,13.66-5.66l24,24a8,8,0,0,1,0,11.32l-24,24A8,8,0,0,1,192,88V72H96a56.06,56.06,0,0,0-56,56,8,8,0,0,1-16,0Zm200-8a8,8,0,0,0-8,8,56.06,56.06,0,0,1-56,56H64V168a8,8,0,0,0-13.66-5.66l-24,24a8,8,0,0,0,0,11.32l24,24A8,8,0,0,0,64,216V200h96a72.08,72.08,0,0,0,72-72A8,8,0,0,0,224,120Zm-88,40a8,8,0,0,0,8-8V104a8,8,0,0,0-11.58-7.16l-16,8a8,8,0,1,0,7.16,14.31l4.42-2.21V152A8,8,0,0,0,136,160Z"/></svg>', // repeat-once-fill
    lyricsFill: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M116,72v88a48.05,48.05,0,0,1-48,48,8,8,0,0,1,0-16,32,32,0,0,0,32-32v-8H40a16,16,0,0,1-16-16V72A16,16,0,0,1,40,56h60A16,16,0,0,1,116,72ZM216,56H156a16,16,0,0,0-16,16v64a16,16,0,0,0,16,16h60v8a32,32,0,0,1-32,32,8,8,0,0,0,0,16,48.05,48.05,0,0,0,48-48V72A16,16,0,0,0,216,56Z"/></svg>', // quotes-fill
    queueFill: '<svg width="24" height="24" viewBox="0 0 256 256" fill="currentColor"><path d="M34,64a6,6,0,0,1,6-6H216a6,6,0,0,1,0,12H40A6,6,0,0,1,34,64Zm102,58H40a6,6,0,0,0,0,12h96a6,6,0,0,0,0-12Zm0,64H40a6,6,0,0,0,0,12h96a6,6,0,0,0,0-12Zm110-26a6,6,0,0,1-2.82,5.09l-64,40A6,6,0,0,1,170,200V120a6,6,0,0,1,9.18-5.09l64,40A6,6,0,0,1,246,160Z"/></svg>', // queue-fill
    shuffleFill: '<svg width="20" height="20" viewBox="0 0 256 256" fill="currentColor"><path d="M237.66,178.34a8,8,0,0,1,0,11.32l-24,24A8,8,0,0,1,200,208V192a72.15,72.15,0,0,1-57.65-30.14l-41.72-58.4A56.1,56.1,0,0,0,55.06,80H32a8,8,0,0,1,0-16H55.06a72.12,72.12,0,0,1,58.59,30.15l41.72,58.4A56.08,56.08,0,0,0,200,176V160a8,8,0,0,1,13.66-5.66ZM143,107a8,8,0,0,0,11.16-1.86l1.2-1.67A56.08,56.08,0,0,1,200,80V96a8,8,0,0,0,13.66,5.66l24-24a8,8,0,0,0,0-11.32l-24-24A8,8,0,0,0,200,48V64a72.15,72.15,0,0,0-57.65,30.14l-1.2,1.67A8,8,0,0,0,143,107Zm-30,42a8,8,0,0,0-11.16,1.86l-1.2,1.67A56.1,56.1,0,0,1,55.06,176H32a8,8,0,0,0,0,16H55.06a72.12,72.12,0,0,0,58.59-30.15l1.2-1.67A8,8,0,0,0,113,149Z"/></svg>', // shuffle-fill
  };
  // </phosphor-icons>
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
    setIcon($("repeat"), s.repeatMode === "one" ? "repeatOneFill" : s.repeatMode === "all" ? "repeatFill" : "repeat");
    // 隨機是開關（舊版 Mac 沒有 shuffle 欄位，當作關著）
    $("shuffle").classList.toggle("on", !!s.shuffle);
    $("shuffle").setAttribute("aria-pressed", String(!!s.shuffle));
    setIcon($("shuffle"), s.shuffle ? "shuffleFill" : "shuffle");


    renderQueue(s);
    if (songChanged) loadLyrics();
    restartTick();
  }

  function showPosition(p) {
    setRange($("seek"), p, state.duration);
    $("pos").textContent = fmt(p);
    $("rem").textContent = "−" + fmt(state.duration - p);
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
  $("shuffle").addEventListener("click", () => send("shuffle", { flag: !(state && state.shuffle) }));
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
    $("rem").textContent = "−" + fmt(seek.max - seek.value);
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
    // 開啟的狀態用 Fill（同 App）
    setIcon($("modeLyrics"), mode === "lyrics" ? "lyricsFill" : "lyrics"); setIcon($("tLyrics"), mode === "lyrics" ? "lyricsFill" : "lyrics");
    setIcon($("modeQueue"), mode === "queue" ? "queueFill" : "queue"); setIcon($("tQueue"), mode === "queue" ? "queueFill" : "queue");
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
      h("button", { class: "primary", onclick: async () => { const s = await get(); if (s.length) send("play", { ids: s.map((x) => x.id), flag: false, context }); } },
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

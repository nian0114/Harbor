/* ============ Harbor prototype app (macOS · Linux · Android) ============ */
"use strict";

/* ---------- unified SVG icon system (PRD §6.1) ---------- */
const P = {
  server: '<rect x="3" y="4" width="18" height="7" rx="2"/><rect x="3" y="13" width="18" height="7" rx="2"/><path d="M7 7.5h.01M7 16.5h.01"/>',
  key: '<circle cx="7.5" cy="15.5" r="4"/><path d="M10.4 12.6 19.5 3.5M15.8 7.2l2.6 2.6M18.6 4.4l2 2"/>',
  fwd: '<path d="M16 4l4 4-4 4M4 8h16M8 20l-4-4 4-4M20 16H4"/>',
  fingerprint: '<path d="M5 11.5a7 7 0 0 1 14 0v1.5c0 2.4-.5 4.5-1.4 6.2M8.5 11.5a3.5 3.5 0 0 1 7 0v2c0 2.1-.5 4-1.3 5.7M12 11.5v4.8c0 1.3-.3 2.5-.8 3.5M5.3 15.8c.2-.9.3-1.8.3-2.8"/>',
  clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v4.5l3 1.8"/>',
  calendar: '<rect x="3.5" y="5" width="17" height="16" rx="2.5"/><path d="M7.5 3v4M16.5 3v4M3.5 9.5h17M7.5 13h2M14.5 13h2M7.5 17h2"/>',
  broadcast: '<circle cx="12" cy="12" r="2" fill="currentColor" stroke="none"/><path d="M8.5 8.5a5 5 0 0 0 0 7M15.5 8.5a5 5 0 0 1 0 7M5.3 5.3a9.5 9.5 0 0 0 0 13.4M18.7 5.3a9.5 9.5 0 0 1 0 13.4"/>',
  cloud: '<path d="M6.8 18h10.8a4 4 0 0 0 .8-7.9A5.8 5.8 0 0 0 7.2 8.4 4.4 4.4 0 0 0 6.8 18z"/>',
  bell: '<path d="M18 9.5a6 6 0 1 0-12 0c0 5.5-2.3 6.8-2.3 6.8h16.6S18 15 18 9.5M10.4 19.8a1.9 1.9 0 0 0 3.2 0"/>',
  panel: '<rect x="3" y="4" width="18" height="16" rx="2.5"/><path d="M9.5 4v16"/>',
  search: '<circle cx="11" cy="11" r="6.8"/><path d="m20.3 20.3-4.4-4.4"/>',
  grid: '<rect x="3.5" y="3.5" width="7" height="7" rx="2"/><rect x="13.5" y="3.5" width="7" height="7" rx="2"/><rect x="3.5" y="13.5" width="7" height="7" rx="2"/><rect x="13.5" y="13.5" width="7" height="7" rx="2"/>',
  braces: '<path d="M8.2 4.5H6.8a2 2 0 0 0-2 2v3.1a2 2 0 0 1-1.6 2v.8a2 2 0 0 1 1.6 2v3.1a2 2 0 0 0 2 2h1.4M15.8 4.5h1.4a2 2 0 0 1 2 2v3.1a2 2 0 0 0 1.6 2v.8a2 2 0 0 0-1.6 2v3.1a2 2 0 0 1-2 2h-1.4"/>',
  tag: '<path d="M3.5 10.8V4.5a1 1 0 0 1 1-1h6.3L20.5 13l-7.5 7.5L3.5 10.8z"/><circle cx="8" cy="8" r="1.4"/>',
  list: '<path d="M8.5 6h12M8.5 12h12M8.5 18h12M3.8 6h.01M3.8 12h.01M3.8 18h.01"/>',
  plug: '<path d="M9 3v5M15 3v5M6 8h12v3a6 6 0 0 1-12 0V8zM12 17v4"/>',
  cert: '<rect x="4" y="3" width="16" height="13.5" rx="2"/><path d="M8 7h8M8 10.5h4.5"/><circle cx="15.8" cy="16.8" r="2.8"/><path d="M14.4 19.2 13.8 22l2-1.1 2 1.1-.6-2.8"/>',
  fido: '<rect x="5" y="10" width="14" height="10" rx="2.5"/><path d="M8.2 10V7.2a3.8 3.8 0 0 1 7.6 0V10M12 14v2.6"/>',
  lock: '<rect x="5" y="10" width="14" height="10" rx="2.5"/><path d="M8.2 10V7.2a3.8 3.8 0 0 1 7.6 0V10M12 14v2.6"/>',
  folder: '<path d="M3 7a2 2 0 0 1 2-2h4.2l2 2.5H19a2 2 0 0 1 2 2V17a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7z"/>',
  file: '<path d="M6 3h8l4 4v14H6V3zM14 3v4h4M9.2 12.5h5.6M9.2 16h5.6"/>',
  ubuntu: '<circle cx="12" cy="12" r="8.2" stroke-dasharray="11.5 5.7"/><circle cx="12" cy="3.8" r="1.9" fill="currentColor" stroke="none"/><circle cx="4.9" cy="16.1" r="1.9" fill="currentColor" stroke="none"/><circle cx="19.1" cy="16.1" r="1.9" fill="currentColor" stroke="none"/>',
  asterisk: '<path d="M12 4.5v15M5.5 8.25l13 7.5M18.5 8.25l-13 7.5"/>',
  win: '<path d="M4 4h7.4v7.4H4zM12.6 4H20v7.4h-7.4zM4 12.6h7.4V20H4zM12.6 12.6H20V20h-7.4z" fill="currentColor" stroke="none"/>',
  monitor: '<rect x="3" y="4" width="18" height="12" rx="2"/><path d="M9 20h6M12 16v4"/>',
  terminal: '<rect x="3" y="4" width="18" height="16" rx="2.5"/><path d="m7 9 3 3-3 3M13 15h4"/>',
  cols: '<rect x="3" y="4" width="18" height="16" rx="2.5"/><path d="M12 4v16"/>',
  rows: '<rect x="3" y="4" width="18" height="16" rx="2.5"/><path d="M3 12h18"/>',
  laptop: '<rect x="4.5" y="5" width="15" height="10" rx="1.8"/><path d="M2.5 19h19l-1.8-3.4H4.3L2.5 19z"/>',
  phone: '<rect x="7" y="3" width="10" height="18" rx="2.6"/><path d="M11 17.8h2"/>',
  check: '<path d="m4.8 12.6 4.8 4.8L19.4 6.6"/>',
  x: '<path d="M6 6l12 12M18 6 6 18"/>',
  info: '<circle cx="12" cy="12" r="8.6"/><path d="M12 11v5M12 7.8h.01"/>',
  user: '<circle cx="12" cy="8" r="3.8"/><path d="M4.5 20.5c1.4-3.8 4.2-5.7 7.5-5.7s6.1 1.9 7.5 5.7"/>',
  eye: '<path d="M2.8 12S6.2 5.8 12 5.8 21.2 12 21.2 12 17.8 18.2 12 18.2 2.8 12 2.8 12z"/><circle cx="12" cy="12" r="2.9"/>',
  eyeOff: '<path d="M3 3l18 18M10.6 10.6a2.9 2.9 0 0 0 4 4M9.9 5.9A9.3 9.3 0 0 1 12 5.8c5.8 0 9.2 6.2 9.2 6.2a16.5 16.5 0 0 1-3.1 3.9M6.6 7.4A16.7 16.7 0 0 0 2.8 12s3.4 6.2 9.2 6.2c1.4 0 2.7-.3 3.8-.8"/>',
  chevDown: '<path d="m6.5 9.5 5.5 5.5 5.5-5.5"/>',
  passdots: '<circle cx="6.5" cy="12" r="1.3" fill="currentColor" stroke="none"/><circle cx="10.5" cy="12" r="1.3" fill="currentColor" stroke="none"/><circle cx="14.5" cy="12" r="1.3" fill="currentColor" stroke="none"/><path d="M18 7.5v9"/>',
  stepUser: '<circle cx="12" cy="8.2" r="3.6" fill="currentColor" stroke="none"/><path d="M5.2 19.6c.7-3.4 3.4-5.4 6.8-5.4s6.1 2 6.8 5.4a1 1 0 0 1-1 1.2H6.2a1 1 0 0 1-1-1.2z" fill="currentColor" stroke="none"/>',
  stepPlug: '<path d="M14.5 6.5 17.5 3.5M17.5 9.5 20.5 6.5" stroke-width="2.2"/><path d="M9.6 8.2 15.8 14.4l-2.3 2.3a4.2 4.2 0 0 1-6 0l-.2-.2a4.2 4.2 0 0 1 0-6l2.3-2.3z" fill="currentColor" stroke="none"/><path d="M7.5 16.5 4.2 19.8" stroke-width="2.2"/>',
  stepFingerprint: '<path d="M5.5 11.4a6.5 6.5 0 0 1 13 0v1.6c0 2.3-.5 4.3-1.3 5.8M8.8 11.4a3.2 3.2 0 0 1 6.4 0v2c0 2-.4 3.8-1.2 5.4M12 11.4v4.6c0 1.2-.3 2.4-.8 3.3M5.8 15.5c.2-.9.3-1.8.3-2.7" stroke-width="2"/>',
  stepPass: '<circle cx="5.8" cy="12" r="1.7" fill="currentColor" stroke="none"/><circle cx="10.2" cy="12" r="1.7" fill="currentColor" stroke="none"/><circle cx="14.6" cy="12" r="1.7" fill="currentColor" stroke="none"/><path d="M18.6 7.4v9.2" stroke-width="2.2"/>',
  stepKey: '<circle cx="8" cy="15.2" r="3.6" stroke-width="2.1"/><path d="M10.7 12.5 19.2 4M15.8 7.4l2.5 2.5M18.4 4.8l1.9 1.9" stroke-width="2.1"/>',
  stepTerm: '<path d="m6.5 8.2 4.4 3.8-4.4 3.8M12.6 16h5.2" stroke-width="2.3"/>',
  stepTunnel: '<path d="M15.5 5.5 19 9l-3.5 3.5M5 9h14M8.5 18.5 5 15l3.5-3.5M19 15H5" stroke-width="2.1"/>',
  stepDesktop: '<rect x="4" y="5" width="16" height="11" rx="2" stroke-width="2.1"/><path d="M9.5 19.5h5M12 16v3.5" stroke-width="2.1"/>',
  stepFail: '<path d="M7.2 7.2 16.8 16.8M16.8 7.2 7.2 16.8" stroke-width="2.4"/>',
  focus: '<path d="M4 9V5.5A1.5 1.5 0 0 1 5.5 4H9M15 4h3.5A1.5 1.5 0 0 1 20 5.5V9M20 15v3.5a1.5 1.5 0 0 1-1.5 1.5H15M9 20H5.5A1.5 1.5 0 0 1 4 18.5V15"/>',
  wand: '<path d="M4.5 19.5 15 9M15.5 3.5v4M13.5 5.5h4M19 11.5v3M17.5 13h3"/>',
  palette: '<path d="M12 3a9 9 0 0 0 0 18h1.5a2 2 0 0 0 1.5-3.3c-.7-.8-.2-2 1-2h1.8A3.2 3.2 0 0 0 21 12.5 9 9 0 0 0 12 3z"/><circle cx="7.8" cy="10.5" r="1.2" fill="currentColor" stroke="none"/><circle cx="11.5" cy="7.5" r="1.2" fill="currentColor" stroke="none"/><circle cx="15.8" cy="10" r="1.2" fill="currentColor" stroke="none"/>',
  refresh: '<path d="M20.5 12a8.5 8.5 0 1 1-2.5-6M20.5 3.5V8H16"/>',
  download: '<path d="M12 4.5v11m0 0-4-4m4 4 4-4M4.5 19h15"/>',
  link: '<path d="M10.2 13.8a4.3 4.3 0 0 0 6.1 0l2.9-2.9a4.3 4.3 0 0 0-6.1-6.1l-1.4 1.4M13.8 10.2a4.3 4.3 0 0 0-6.1 0l-2.9 2.9a4.3 4.3 0 0 0 6.1 6.1l1.4-1.4"/>',
  globe: '<circle cx="12" cy="12" r="8.6"/><path d="M3.4 12h17.2M12 3.4a13.4 13.4 0 0 1 0 17.2 13.4 13.4 0 0 1 0-17.2z"/>',
  trash: '<path d="M4.5 7h15M9.5 7V4h5v3M6.5 7l1 13.5h9l1-13.5M10.2 11v6M13.8 11v6"/>',
  keyboard: '<rect x="3" y="7" width="18" height="11" rx="2"/><path d="M6.8 10.8h.01M10.4 10.8h.01M14 10.8h.01M17.4 10.8h.01M7.5 14.4h9"/>',
  back: '<path d="M19 12H5.5M11 6l-6 6 6 6"/>',
  arrowRight: '<path d="M5 12h13.5M13 6l6 6-6 6"/>',
  arrowUp: '<path d="M12 18V6M7 11l5-5 5 5"/>',
  arrowDown: '<path d="M12 6v12M7 13l5 5 5-5"/>',
  chev: '<path d="m9.5 5.5 6.5 6.5-6.5 6.5"/>',
  more: '<circle cx="12" cy="5.2" r="1.4" fill="currentColor" stroke="none"/><circle cx="12" cy="12" r="1.4" fill="currentColor" stroke="none"/><circle cx="12" cy="18.8" r="1.4" fill="currentColor" stroke="none"/>',
  wifi: '<path d="M2.8 9.3a13.5 13.5 0 0 1 18.4 0M5.8 12.6a9.2 9.2 0 0 1 12.4 0M8.9 15.9a4.8 4.8 0 0 1 6.2 0M12 19.2h.01"/>',
  battery: '<rect x="2.5" y="8" width="16.5" height="8" rx="2"/><path d="M21.8 10.8v2.4"/><rect x="5" y="10.4" width="9.5" height="3.2" rx=".8" fill="currentColor" stroke="none"/>',
  shield: '<path d="M12 3l7.8 2.9v5.9c0 4.8-3.3 7.7-7.8 8.9-4.5-1.2-7.8-4.1-7.8-8.9V5.9L12 3z"/><path d="m9 11.8 2.1 2.1 4-4.4"/>',
  plus: '<path d="M12 5.5v13M5.5 12h13"/>',
  minus: '<path d="M5.5 12h13"/>',
  volume: '<path d="M11 5 6 9H3v6h3l5 4V5z"/><path d="M15.5 8.5a5 5 0 0 1 0 7M18.5 6a8.5 8.5 0 0 1 0 12"/>',
  volumeOff: '<path d="M11 5 6 9H3v6h3l5 4V5z"/><path d="m16 9 6 6M22 9l-6 6"/>',
  clipboard: '<rect x="5" y="5" width="14" height="16" rx="2"/><path d="M9 5V3.8A1.8 1.8 0 0 1 10.8 2h2.4A1.8 1.8 0 0 1 15 3.8V5M9 5h6"/>',
  sliders: '<path d="M4 7h16M4 17h16"/><circle cx="9" cy="7" r="2.2" fill="currentColor"/><circle cx="15" cy="17" r="2.2" fill="currentColor"/>',
  shrink: '<path d="M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5"/>',
  copy: '<rect x="9" y="9" width="11" height="11" rx="2"/><path d="M5 15H4.5A1.5 1.5 0 0 1 3 13.5v-9A1.5 1.5 0 0 1 4.5 3h9A1.5 1.5 0 0 1 15 4.5V5"/>',
  extWin: '<rect x="3" y="6" width="14" height="14" rx="2"/><path d="M13 3h8v8M21 3l-9 9"/>',
  edit: '<path d="M12 20h9M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4L16.5 3.5z"/>',
  pin: '<path d="M12 17v5M8.5 4h7l-1 5.5 3 3.5H6.5l3-3.5-1-5.5z"/>',
  pinOff: '<path d="M12 17v5M9.5 4h6l-.8 4.4M17.5 13H6.5l3-3.5-.3-1.6M3.5 3.5l17 17"/>',
  nodes: '<circle cx="6" cy="6.5" r="2.5"/><circle cx="18" cy="6.5" r="2.5"/><circle cx="12" cy="18" r="2.5"/><path d="M8.5 6.5h7M7.2 8.7l3.6 7.1M16.8 8.7l-3.6 7.1"/>',
  play: '<path d="M7 5.5 18.5 12 7 18.5V5.5z" fill="currentColor" stroke="none"/>',
  bolt: '<path d="M13 2.5 5.5 13h5.8L10.5 21.5 18.5 11h-5.8L13 2.5z"/>',
};
const I = (n, cls = "") => `<svg class="ic ${cls}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${P[n] || ""}</svg>`;
const BRACES = I("braces");

/* ---------- state ---------- */
let _id = 100;
const nid = (p) => p + (++_id);

const S = {
  mode: "mac",
  aCtrl: false,
  aPrev: "account",
  activeTab: "vault",
  vaultSection: "hosts",
  tabs: [
    { id: "vault", type: "vault", title: "Vault", icon: I("server") },
    { id: "sftp", type: "sftp", title: "SFTP", icon: I("folder") },
  ],
  hosts: [
    { id: "h1", name: "10.10.21.84", user: "x", port: 22, type: "ssh", os: "ubuntu", group: "prod" },
    { id: "h2", name: "10.88.2.11", user: "nian", port: 22, type: "ssh", os: "ubuntu", group: "prod" },
    { id: "h3", name: "10.87.102.179", user: "root", port: 22, type: "ssh", os: "generic", group: "lab" },
    { id: "h4", name: "Local", user: "nian", port: 0, type: "local", os: "local", group: "local", sub: "本机 shell · zsh" },
    { id: "h5", name: "home-win (RDP)", user: "nian", port: 3389, type: "rdp", os: "rdp", addr: "127.0.0.1", via: "h3", group: "lab", sub: "rdp · 经由 10.87.102.179 隧道" },
    { id: "h6", name: "lab-vnc (VNC)", user: "", port: 5901, type: "vnc", os: "vnc", addr: "127.0.0.1", via: "h1", group: "lab", sub: "vnc · 经由 10.10.21.84 隧道" },
  ],
  prefs: {
    appTheme: "harbor-light", theme: "harbor", font: "sf", fs: 13, lh: 1.5,
    autocomplete: false, tabMode: "auto",
    startupPolicy: "ask", rememberRestoreOnQuit: true, linuxTrayMinimize: true,
    sshDropMode: "dual", sshDropAutoInsert: false,
  },
  closedTabs: [],
  restorePrompt: null,
  dropPreview: null,
  dropXfer: null,
  filters: { hosts: "", keys: "", fwd: "", snip: "", known: "", logs: "" },
  newQuery: "",
  hostSort: "name",
  hostView: "grid",
  hostTag: "all",
  selectedHosts: [],
  knownView: "grid",
  knownSearchOpen: false,
  knownDateSort: "",
  groups: ["prod", "lab", "local"],
  logDesc: true,
  transfers: [],
  pal: null,
  loggedOut: false,
  keys: [
    { id: "k1", name: "id_ed25519", type: "ED25519", fp: "SHA256:9uQ4x…c21A", bio: true, used: 3 },
    { id: "k2", name: "deploy_rsa", type: "RSA 4096", fp: "SHA256:Kf2m…z7Pw", bio: false, used: 1 },
  ],
  forwards: [
    { id: "f1", kind: "Local", bind: "127.0.0.1:13306", dest: "db.internal:3306", via: "10.88.2.11", on: true, traffic: "12.4 MB" },
    { id: "f2", kind: "Dynamic", bind: "127.0.0.1:1080", dest: "SOCKS5", via: "10.10.21.84", on: false, traffic: "—" },
    { id: "f3", kind: "Remote", bind: "0.0.0.0:8443", dest: "127.0.0.1:443", via: "10.87.102.179", on: true, traffic: "3.1 MB" },
  ],
  snippets: [
    { id: "s1", title: "更新系统", body: "sudo apt update && sudo apt upgrade -y", scope: "全局" },
    { id: "s2", title: "Docker 清理", body: "docker system prune -af --volumes", scope: "分组: prod" },
    { id: "s3", title: "跟踪日志", body: "tail -f {{path}}", scope: "全局" },
  ],
  known: [
    { id: "n1", host: "10.10.21.82", kt: "ssh-ed25519", fp: "SHA256:7c31…a8Bd", added: "2026-09-18" },
    { id: "n2", host: "10.10.21.84", kt: "ssh-ed25519", fp: "SHA256:aa41…9dQf", added: "2026-10-02" },
    { id: "n3", host: "10.88.2.11", kt: "ssh-ed25519", fp: "SHA256:bb17…k2Mw", added: "2026-10-14" },
    { id: "n4", host: "10.87.102.179", kt: "ecdsa-sha2-nistp256", fp: "SHA256:cc92…p0Xs", added: "2026-11-01" },
  ],
  logs: [
    { date: "2026-11-17 22:50", user: "nian", host: "10.88.2.11", proto: "SSH", result: "成功", dur: "2h 14m" },
    { date: "2026-11-17 21:12", user: "root", host: "10.87.102.179", proto: "SSH", result: "成功", dur: "36m" },
    { date: "2026-11-17 19:03", user: "nian", host: "home-win", proto: "RDP/Tunnel", result: "成功", dur: "1h 02m" },
    { date: "2026-11-17 10:44", user: "x", host: "10.10.21.84", proto: "SSH", result: "认证失败", dur: "—" },
    { date: "2026-11-16 23:31", user: "nian", host: "10.88.2.11", proto: "SFTP", result: "成功", dur: "12m" },
  ],
  notifications: [],
  devices: [
    { id: "d1", ico: "laptop", name: "Nian-MacBook Pro", sub: "macOS 27.0 · 当前设备 · 刚刚在线", current: true },
    { id: "d2", ico: "phone", name: "Pixel 8", sub: "Android 16 · 2 分钟前在线", current: false },
    { id: "d3", ico: "phone", name: "Xiaomi 15 (HyperOS)", sub: "Android 16 · 昨天 23:41 在线", current: false },
  ],
  sync: { hosts: true, keys: true, snippets: true, forwards: true, known: true, settings: true, history: false },
  sftp: { left: null, right: null, selected: null, pending: null, showLog: true },
};

const MOTD = [
  "Welcome to Ubuntu 24.04.4 LTS (GNU/Linux 7.0.0-43-generic x86_64)",
  "",
  " * Documentation:  https://help.ubuntu.com",
  " * Management:     https://landscape.canonical.com",
  " * Support:        https://ubuntu.com/pro",
  "",
  "Expanded Security Maintenance for Applications is not enabled.",
  "",
  "157 updates can be applied immediately.",
  "9 of these updates are standard security updates.",
  "To see these additional updates run: apt list --upgradable",
  "",
  "New release '26.04.1 LTS' available.",
  "Run 'do-release-upgrade' to upgrade to it.",
  "",
  "Last login: Tue Nov 17 22:50:31 2026 from 10.88.2.1",
];

const FILES = [
  ["..", "", "--", "folder"], [".ssh", "Nov 16, 9:32 PM", "--", "folder"],
  ["projects", "Nov 17, 9:56 PM", "--", "folder"], ["deploy", "Nov 15, 3:13 PM", "--", "folder"],
  ["backups", "Nov 5, 2:10 PM", "--", "folder"], ["ai-workspace", "Oct 25, 12:52 AM", "--", "folder"],
  ["logs", "Nov 17, 10:35 AM", "--", "folder"], ["docker", "Nov 6, 2:36 PM", "--", "folder"],
  [".config", "Nov 2, 10:37 AM", "--", "folder"], ["media", "Nov 4, 4:51 PM", "--", "folder"],
  ["scripts", "Oct 30, 4:20 PM", "--", "folder"], ["tmp", "Nov 15, 12:06 AM", "--", "folder"],
  ["app.tar.gz", "Nov 17, 11:32 AM", "412 MB", "archive"], ["notes.md", "Nov 17, 11:19 AM", "8 KB", "text"],
  ["docker-compose.yml", "Nov 15, 12:12 AM", "2 KB", "yaml"], [".bashrc", "Oct 12, 9:32 PM", "4 KB", "text"],
];

/* ---------- helpers ---------- */
const $ = (sel) => document.querySelector(sel);
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const hostById = (id) => S.hosts.find((h) => h.id === id);
const tabById = (id) => S.tabs.find((t) => t.id === id);
const now = () => new Date().toTimeString().slice(0, 5);
const isAndroid = () => S.mode === "android";
const osIco = { ubuntu: I("ubuntu"), generic: I("asterisk"), unsaved: I("server"), local: '<span class="mono-ico">&gt;_</span>', vnc: I("monitor"), rdp: I("win") };

let _tabDragSuppress = false;
function switchTab(id) {
  if (_tabDragSuppress) { _tabDragSuppress = false; return; }
  if (S.activeTab !== id) S._animTab = true;
  S.activeTab = id;
  const t = tabById(id);
  if (t && t.dot && t.dot !== "share") t.dot = null;
  if ($("#modalRoot")?.classList.contains("drawer-mode")) closeModal();
  closeNotifPanel();
  render();
  focusTerminal();
}

const isHostTab = (tab) => !!tab && (tab.type === "term" || tab.type === "connect" || tab.type === "remote" || tab.type === "workspace");

function closeTab(id, ev) {
  if (ev) ev.stopPropagation();
  const i = S.tabs.findIndex((t) => t.id === id);
  if (i < 0) return;
  const t = S.tabs[i];
  if (!t._skipClosedStack && (t.type === "term" || t.type === "workspace" || t.type === "remote") && !t.peer) {
    const snap = captureTabSnapshot(t, i);
    if (snap) {
      S.closedTabs.push(snap);
      if (S.closedTabs.length > 20) S.closedTabs.shift();
    }
  }
  if (t.remote && t.remote.fullscreen) {
    t.remote.fullscreen = false;
    if (document.fullscreenElement) document.exitFullscreen?.().catch(() => {});
  }
  if (t.remote && t.remote.detached) t.remote.detached = false;
  if (t.remote && t.remote.seamless) t.remote.seamless = false;
  (t.stageTimers || []).forEach(clearTimeout);
  (t.panes || [t.sess]).forEach((s) => { if(s && !S.tabs.some(other=>other!==t&&(other.sess===s||other.panes?.includes(s)))) s.timers?.forEach(clearTimeout); });
  S.tabs.splice(i, 1);
  if (!S.tabs.length) S.tabs = [
    { id: "vault", type: "vault", title: "Vault", icon: I("server") },
    { id: "sftp", type: "sftp", title: "SFTP", icon: I("folder") },
  ];
  if (S.activeTab === id) {
    if (isAndroid()) {
      S.activeTab = "vault"; S.vaultSection = "sessions";
    } else if (isHostTab(t)) {
      const nextHost = S.tabs.slice(i).find(isHostTab);
      const prevHost = [...S.tabs.slice(0, i)].reverse().find(isHostTab);
      S.activeTab = (nextHost || prevHost)?.id || (tabById("vault") ? "vault" : S.tabs[0].id);
    } else {
      const next = S.tabs[i];
      const prev = S.tabs[i - 1];
      S.activeTab = (next && next.id !== "sftp" ? next : prev && prev.id !== "sftp" ? prev : tabById("vault") || S.tabs[0]).id;
    }
  }
  render();
  focusTerminal();
}

/* ---------- platform mode switch ---------- */
function setMode(m) {
  S.mode = m;
  S.aCtrl = false;
  closeModal(); closeNotifPanel(); closeMenu();
  document.body.classList.toggle("mode-android", m === "android");
  $("#window").classList.toggle("linux", m === "linux");
  $("#window").hidden = m === "android";
  $("#phone").hidden = m !== "android";
  const root = m === "android" ? $("#phone") : $("#window");
  ["notifPanel", "modalRoot", "toastStack"].forEach((id) => root.appendChild(document.getElementById(id)));
  document.querySelectorAll("#modeSwitch button").forEach((b) => b.classList.toggle("active", b.dataset.mode === m));
  $("#stageHint").innerHTML = m === "android"
    ? 'Harbor Android 原型 · 底部导航切换 主机/会话/凭据/我的 · 点主机卡片连接 · 终端输入 <code>ai-task</code> 后切到别的页体验 heads-up 提醒 · 辅助键条 <code>Ctrl</code>+<code>C</code> 可中断任务'
    : m === "linux"
    ? 'Harbor Linux 原型（GTK4 / libadwaita 风格窗控）· 功能与 macOS 版一致 · 终端输入 <code>ai-task</code> 体验会话完成监控'
    : 'Harbor 交互原型 · 演示提示：在终端输入 <code>ai-task</code> 体验会话完成监控；点击主机卡片建立连接；悬停活动终端标签页或 Workspace pane 体验共享与监控。';
  render();
  focusTerminal();
}

/* ---------- notifications (FR-13) ---------- */
function notify({ kind = "ok", title, body, tabId }) {
  const n = { id: nid("n"), kind, title, body, tabId, time: now(), unread: true };
  S.notifications.unshift(n);
  updateBell();
  const focused = S.activeTab === tabId;
  if (!focused && tabId) {
    const t = tabById(tabId);
    if (t) t.dot = kind === "err" ? "err" : "ok";
    showToast(n);
    if (isAndroid()) { const cur = tabById(S.activeTab); if (cur && cur.type === "vault") render(); }
    else renderTabstrip();
  }
  if (!$("#notifPanel").hidden) renderNotifPanel();
}

function updateBell() {
  const c = S.notifications.filter((n) => n.unread).length;
  document.querySelectorAll(".badge-bell").forEach((b) => { b.hidden = c === 0; b.textContent = c; });
}

function showToast(n) {
  const stack = $("#toastStack");
  const d = document.createElement("div");
  d.className = "toast";
  d.innerHTML = `<div class="n-ico ${n.kind}">${n.kind === "ok" ? I("check") : n.kind === "err" ? I("x") : I("info")}</div>
    <div style="flex:1;min-width:0"><div class="n-title">${esc(n.title)}</div><div class="n-body">${esc(n.body)}</div>
    ${n.action ? `<button class="btn sm primary toast-act">${esc(n.action.label)}</button>` : ""}</div>
    <div class="t-app">Harbor · 现在</div>`;
  if (n.action) d.querySelector(".toast-act").onclick = (e) => { e.stopPropagation(); n.action.fn(); d.remove(); };
  d.onclick = () => {
    n.unread = false; updateBell();
    if (n.tabId && tabById(n.tabId)) switchTab(n.tabId);
    d.remove();
  };
  stack.appendChild(d);
  setTimeout(() => { d.classList.add("out"); setTimeout(() => d.remove(), 350); }, n.action ? 9000 : 6000);
}

function renderNotifPanel() {
  const p = $("#notifPanel");
  p.innerHTML = `<div class="notif-head"><span>通知中心</span>
    <span><button class="btn sm ghost" onclick="A.readAll()">全部已读</button>
    <button class="btn sm ghost" onclick="A.clearNotifs()">清空</button></span></div>` +
    (S.notifications.length === 0
      ? `<div style="padding:26px;text-align:center;color:var(--text-3);font-size:12.5px">暂无通知<br><span style="font-size:11.5px">会话完成提醒会出现在这里（FR-13）</span></div>`
      : S.notifications.map((n) => `
      <div class="notif-item ${n.unread ? "unread" : ""}" onclick="A.openNotif('${n.id}')">
        <div class="n-ico ${n.kind}">${n.kind === "ok" ? I("check") : n.kind === "err" ? I("x") : I("info")}</div>
        <div><div class="n-title">${esc(n.title)}</div><div class="n-body">${esc(n.body)}</div><div class="n-time">${n.time}</div></div>
      </div>`).join(""));
}
function closeNotifPanel() { $("#notifPanel").hidden = true; }

/* ---------- sessions / terminal ---------- */
function newSession(tabId, { host, local }) {
  return {
    id: nid("sess"), tabId, host, local,
    lines: [], hist: [], histIdx: -1,
    busy: false, ended: false,
    watch: true,
    watchCfg: { eof: true, osc133: true, ai: true, idle: false },
    shared: false, shareMode: "view", participants: [], timers: [],
    prompt: local ? "nian@Nian-MacBook:~$ " : `${host.user}@${host.name}:~$ `,
  };
}

function sessEl(sess) { return document.querySelector(`[data-sess="${sess.id}"]`); }

function renderTermLineHTML(l, sessId) {
  let html = esc(l.text);
  if (l.mdLinks) {
    html = html.replace(/\b([A-Za-z0-9._-]+\.md)\b/g, (m) => `<span class="md-link" title="点击预览 ${m}（FR-22 · 不修改终端输出）" onclick="event.stopPropagation();A.openMdFile('${sessId}','${m}')">${m}</span>`);
  }
  return html;
}

function appendLine(sess, text, cls = "", opts = {}) {
  const line = { text, cls, mdLinks: !!opts.mdLinks };
  sess.lines.push(line);
  const wrap = sessEl(sess);
  if (!wrap) return;
  const inputRow = wrap.querySelector(".term-inputline");
  const d = document.createElement("div");
  d.className = "term-line " + cls;
  if (line.mdLinks) d.innerHTML = renderTermLineHTML(line, sess.id);
  else d.textContent = text;
  wrap.insertBefore(d, inputRow);
  wrap.scrollTop = wrap.scrollHeight;
}

function later(sess, fn, ms) { sess.timers.push(setTimeout(fn, ms)); }

function runCommand(sess, raw) {
  const cmd = raw.trim();
  appendLine(sess, sess.prompt + raw, "white");
  if (!cmd) return;
  sess.hist.push(cmd); sess.histIdx = sess.hist.length;
  if (tools.page === "history" && sess === toolsSession()) updateToolRows();
  const [binRaw, ...args] = cmd.split(/\s+/);
  const bin = binRaw.toLowerCase();
  const out = (t, c) => appendLine(sess, t, c);
  const activeCli = sessionActiveAgentCli(sess);
  if (activeCli) {
    const eng = cliEngineById(activeCli);
    if (bin === "exit" || bin === "/exit" || bin === "quit" || bin === "/quit") {
      sess.runningCliTag = "";
      if (sess.shellPrompt) sess.prompt = sess.shellPrompt;
      out(`已退出 ${eng.name}，返回 shell`, "dim");
      syncSessionPromptAndStatus(sess);
      return;
    }
    if (bin === "clear") {
      sess.lines = [];
      const wrap = sessEl(sess);
      if (wrap) wrap.querySelectorAll(".term-line").forEach((e) => e.remove());
      return;
    }
    out(`● [${eng.name}] 已收到：「${cmd}」（输入 /exit 退出回到 shell）`, "cyan");
    return;
  }
  const matchedCli = AGENT_CLI_BINS[bin];
  if (matchedCli) {
    const eng = cliEngineById(matchedCli);
    if (!sess.shellPrompt) sess.shellPrompt = sess.prompt;
    sess.runningCliTag = eng.id;
    sess.prompt = `${eng.id} > `;
    out(`● ${eng.name} (${eng.defaultModel}) 已进入交互会话`, "ok");
    out(`  当前进程可直接点击底部「开启 Agent 协作」升级协作 · 输入 /exit 退出回到 shell`, "dim");
    syncSessionPromptAndStatus(sess);
    return;
  }
  switch (bin) {
    case "help":
      out("Harbor 演示终端 — 可用命令:", "cyan");
      out("  ls / pwd / whoami / uname -a / uptime / date / echo / clear");
      out("  claude / codex / kiro / agy / gemini  进入对应 Agent CLI（底部将出现「开启 Agent 协作」）");
      out("  cat notes.md  原样输出 Markdown 并浮出非侵入阅读胶囊（⌘⇧M 预览）");
      out("  cat PLAN.md   查看跨仓鉴权改造契约文档（支持点击 .md 文件名直达）");
      out("  ai-task       模拟 AI CLI 长任务（约 6s 后完成，触发监控提醒）");
      out("  fail-task     模拟失败任务（退出码 1，红色提醒）");
      out("  exit          结束会话（触发会话结束提醒）");
      break;
    case "ls":
      appendLine(sess, "projects  deploy  logs  app.tar.gz  notes.md  PLAN.md  README.md  docker-compose.yml", "", { mdLinks: true });
      break;
    case "cat": {
      const target = (args[0] || "").trim();
      if (!target) { out("cat: missing file operand (试试 cat notes.md 或 cat PLAN.md)", "dim"); break; }
      const base = target.split("/").pop();
      if (DEMO_MD_FILES[base] || /\.md$/i.test(base)) {
        const mdRaw = DEMO_MD_FILES[base] || `# ${base}\n\n> 该文件由 Harbor 演示终端生成，终端输出保持 100% 纯文本原样。\n\n- 支持 **标题 / 列表 / 表格 / 代码块** 渲染\n- 按 \`⌘⇧M\` 或点击右上角胶囊随时展开阅读抽屉\n`;
        mdRaw.split("\n").forEach((ln) => out(ln));
        offerMarkdownPreview(sess, base, mdRaw);
      } else if (base === "docker-compose.yml") {
        ["services:", "  harbor-relay:", "    image: harbor/relay:1.4", "    ports:", "      - \"8443:8443\""].forEach((ln) => out(ln));
      } else {
        out(`cat: ${target}: No such file or directory (试试 cat notes.md 或 cat PLAN.md)`, "red");
      }
      break;
    }
    case "pwd": out(sess.local ? "/Users/nian" : `/home/${sess.host.user}`); break;
    case "whoami": out(sess.local ? "nian" : sess.host.user); break;
    case "uname": out(sess.local ? "Darwin Nian-MacBook 27.0.0 arm64" : "Linux ubuntu 7.0.0-43-generic #44-Ubuntu SMP x86_64 GNU/Linux"); break;
    case "uptime": out(" 22:58:41 up 14 days,  3:22,  2 users,  load average: 0.42, 0.35, 0.31"); break;
    case "date": out(new Date().toString()); break;
    case "echo": out(args.join(" ")); break;
    case "clear": {
      sess.lines = [];
      const wrap = sessEl(sess);
      if (wrap) wrap.querySelectorAll(".term-line").forEach((e) => e.remove());
      break;
    }
    case "ai-task": aiTask(sess, true); break;
    case "fail-task": aiTask(sess, false); break;
    case "top": out("top - 22:58:41 up 14 days,  load average: 0.42", "dim"); out("Tasks: 213 total,   1 running, 212 sleeping", "dim"); out("%Cpu(s):  3.2 us,  1.1 sy, 95.7 id", "dim"); out("(演示模式：静态快照)", "dim"); break;
    case "exit": endSession(sess); break;
    default: out(`${bin}: command not found`, "red");
  }
}

function aiTask(sess, ok) {
  sess.busy = true;
  setInputVisible(sess, false);
  const steps = ok
    ? [["⠋ Analyzing repository…", 400], ["⠙ Reading 42 files, building context…", 1300], ["⠹ Planning changes (3 files)…", 2300], ["⠸ Applying edits to src/server.c …", 3400], ["⠼ Running tests: 128 passed, 0 failed", 4700], ["✔ Task completed — 3 files changed, tests green. (6.1s)", 6000]]
    : [["⠋ Building target harbor_core…", 400], ["⠙ CC src/vt.c", 1500], ["⠹ CC src/share.c", 2600], ["src/share.c:212: error: implicit declaration of 'relay_send'", 3800], ["✖ Build failed (exit code 1)", 4800]];
  steps.forEach(([t, ms], i) => later(sess, () => {
    appendLine(sess, t, i === steps.length - 1 ? (ok ? "ok" : "red") : "dim");
    if (i === steps.length - 1) {
      sess.busy = false;
      setInputVisible(sess, true);
      watchTrigger(sess, {
        ok, cmd: ok ? "ai-task" : "fail-task",
        rule: ok ? "AI CLI 完成预设（OSC 133 退出码 0）" : "OSC 133 退出码 1",
        dur: ok ? "6.1s" : "4.8s",
      });
    }
  }, ms));
}

function interruptSession(sess) {
  sess.timers.forEach(clearTimeout);
  sess.timers = [];
  sess.busy = false;
  appendLine(sess, "^C", "dim");
  setInputVisible(sess, true);
  watchTrigger(sess, { ok: false, cmd: "interrupt", rule: "SIGINT · Ctrl-C", dur: "" });
}

function watchTrigger(sess, { ok, cmd, rule, dur }) {
  if (!sess.watch) return;
  const tab = tabById(sess.tabId);
  const where = sess.local ? "Local" : sess.host.name;
  notify({
    kind: ok ? "ok" : "err",
    title: ok ? `会话任务完成 · ${where}` : `任务失败 · ${where}`,
    body: `${cmd} · ${rule}${dur ? " · 耗时 " + dur : ""} — 可以进行下一步了`,
    tabId: sess.tabId,
  });
  if (S.activeTab === sess.tabId) {
    // 聚焦中：不打扰，仅 Tab 角标
    if (tab) {
      tab.dot = ok ? "ok" : "err";
      if (!isAndroid()) renderTabstrip();
      setTimeout(() => { if (tab.dot !== "share") { tab.dot = null; if (!isAndroid()) renderTabstrip(); } }, 4000);
    }
  }
}

function endSession(sess) {
  sess.ended = true;
  sess.runningCliTag = "";
  appendLine(sess, "logout", "dim");
  appendLine(sess, sess.local ? "[本地进程已退出]" : "[连接已关闭 · SSH channel EOF]", "dim");
  setInputVisible(sess, false);
  const st = document.querySelector(`[data-status="${sess.id}"]`);
  if (st) st.innerHTML = `<span class="warn">● 会话已结束</span>`;
  watchTrigger(sess, { ok: true, cmd: "exit", rule: "会话结束（EOF）", dur: "" });
  if (S.activeTab === sess.tabId) render();
}

function setInputVisible(sess, vis) {
  const wrap = sessEl(sess);
  if (!wrap) return;
  const row = wrap.querySelector(".term-inputline");
  if (row) row.style.display = vis ? "flex" : "none";
  if (vis) { const inp = row.querySelector("input"); if (inp && S.activeTab === sess.tabId) inp.focus(); wrap.scrollTop = wrap.scrollHeight; }
}

/* ---------- open hosts / tabs ---------- */
function openHost(hostId) {
  const host = hostById(hostId);
  if (!host) return;
  const morph = tabById(S.activeTab)?.type === "new";
  if (host.type === "local") return openLocal(morph);
  if (host.type === "vnc" || host.type === "rdp") return openRemote(host, morph);
  openSSH(host);
}

function openLocal(morph = false) {
  const host = hostById("h4");
  const current = tabById(S.activeTab);
  const fromNewTab = morph && current?.type === "new";
  const tab = fromNewTab ? current : { id: nid("t"), type: "term", title: "Local", icon: osIco.local, local: true };
  let previous = null;
  if (fromNewTab) {
    previous = captureViewLayer();
    Object.assign(tab, { type: "term", title: "Local", icon: osIco.local, local: true, justAdded: false });
  }
  tab.sess = newSession(tab.id, { host, local: true });
  appendSeed(tab.sess, [["Harbor local shell — zsh (login)", "dim"], ["提示: 输入 help 查看演示命令", "dim"]]);
  if (!fromNewTab) S.tabs.push(tab);
  switchTab(tab.id);
  restoreViewLayer(previous);
}

function openNewTab() {
  const previous = captureViewLayer();
  S.newQuery = "";
  const tab = { id: nid("t"), type: "new", title: "New Tab", icon: I("plus", "sm"), justAdded: true };
  S.tabs.push(tab);
  switchTab(tab.id);
  restoreViewLayer(previous);
  requestAnimationFrame(() => $("#newTabSearch")?.focus());
}

const TAB_MODE_LABELS = { always: "始终精简", auto: "按需精简", never: "保持展开" };
function setTabMode(mode) {
  if (!TAB_MODE_LABELS[mode]) return;
  S.prefs.tabMode = mode;
  render();
}

function captureViewLayer() {
  if (isAndroid()) return null;
  const content = $("#appBody .content") || $("#appBody");
  const previous = document.createElement("div");
  previous.className = "view-layer view-layer-out";
  previous.setAttribute("aria-hidden", "true");
  previous.innerHTML = content.innerHTML;
  return { previous, content };
}

function restoreViewLayer(layer) {
  if (!layer) return;
  layer.content.prepend(layer.previous);
  setTimeout(() => layer.previous.remove(), 220);
}

const quickPlaceholder = "搜索主机，或输入 user@host[:port] / ssh user@host -p 端口 / rdp:// / vnc://";
const quickFormat = "格式：user@host[:port]、ssh user@host -p 端口、rdp://host 或 vnc://host";

function parseQuickTarget(raw) {
  const text = raw.trim();
  if (/^(rdp|vnc):\/\//i.test(text)) {
    if (/\s|[?#\\]|:\/?$/.test(text) || text.split("@").length > 2) return null;
    try {
      const url = new URL(text);
      const type = url.protocol.slice(0, -1);
      if (!url.hostname || (url.pathname && url.pathname !== "/") || url.port === "0") return null;
      const user = decodeURIComponent(url.username);
      if (/[\x00-\x1f\x7f]/.test(user + decodeURIComponent(url.password))) return null;
      return { type, user, host: url.hostname, port: Number(url.port) || (type === "rdp" ? 3389 : 5900),
        hasPassword: !!url.password };
    } catch { return null; }
  }
  const s = text.replace(/^ssh[ \t]+(\S+)[ \t]+-p[ \t]+(\d+)$/i, "$1:$2").replace(/^ssh\s+/i, "");
  const m = s.match(/^(?:([\w.\-]+)@)?([a-zA-Z0-9.\-]+|\[[\da-f:]+\])(?::(\d{1,5}))?$/i);
  if (!m) return null;
  const port = m[3] ? +m[3] : 22;
  if (port < 1 || port > 65535) return null;
  return { type: "ssh", user: m[1] || "", host: m[2], port };
}

function newTabView() {
  const query = S.newQuery.trim().toLowerCase();
  const recents = S.hosts.filter((host) => !query || [host.name, host.user, host.group, host.type, host.sub || ""].join(" ").toLowerCase().includes(query));
  const quickTarget = query && !recents.length ? parseQuickTarget(S.newQuery) : null;
  return `<div class="newtab-view">
    <div class="newtab-search">${I("search", "lg")}<input id="newTabSearch" type="text" name="field" placeholder="${quickPlaceholder}" value="${esc(S.newQuery)}" oninput="A.newTabSearch(this.value)" onkeydown="A.newTabKey(event)" autocomplete="off" spellcheck="false"><kbd>esc</kbd></div>
    <div class="newtab-section"><div class="newtab-heading">快速开始</div><div class="newtab-actions">
      <button class="newtab-action" onclick="A.openLocal(true)"><span class="newtab-action-ico">${I("terminal", "lg")}</span><span><b>Local 终端</b><small>在本机打开 zsh</small></span></button>
      <button class="newtab-action" onclick="A.openWorkspace(true)"><span class="newtab-action-ico">${I("cols", "lg")}</span><span><b>Workspace</b><small>并排连接多台主机</small></span></button>
      <button class="newtab-action" onclick="A.openAgentWorkspaceModal(true)"><span class="newtab-action-ico">${I("nodes", "lg")}</span><span><b>多 Agent 协作</b><small>自由组队原生 CLI · 泳道与替补</small></span></button>
      <button class="newtab-action" onclick="A.newHostModal()"><span class="newtab-action-ico">${I("plus", "lg")}</span><span><b>新建主机</b><small>添加 SSH、VNC 或 RDP</small></span></button>
    </div></div>
    <div class="newtab-section"><div class="newtab-heading">${query ? (quickTarget ? "快速连接未保存主机" : `搜索结果 · ${recents.length}`) : "最近连接"}</div>
      ${recents.length ? `<div class="newtab-recents">${recents.map((host) => `<button class="newtab-host" onclick="A.openHost('${host.id}')">
        <span class="os-ico ${host.os}">${osIco[host.os]}</span><span class="newtab-host-meta"><b>${esc(host.name)}</b><small>${esc(host.sub || `${host.user}@${host.name}:${host.port}`)}</small></span>
        ${host.via ? '<span class="tag tun">隧道</span>' : ""}<span class="newtab-host-arrow">${I("chev", "sm")}</span></button>`).join("")}</div>`
        : quickTarget ? `<div class="newtab-recents"><button class="newtab-host" onclick="A.quickConnectUnsaved()">
        <span class="os-ico unsaved">${osIco[quickTarget.type] || osIco.unsaved}</span><span class="newtab-host-meta"><b>${esc(quickTarget.host)}</b><small>${quickTarget.type.toUpperCase()} ${quickTarget.user ? esc(quickTarget.user) + "@" : ""}${esc(quickTarget.host)}:${quickTarget.port}</small></span>
        <span class="newtab-host-arrow">${I("chev", "sm")}</span></button></div>`
        : `<div class="newtab-empty">${I("search", "xl")}<b>没有匹配的主机</b><span>试试 IP、用户名或主机分组</span><button class="btn sm" onclick="A.clearNewTabSearch()">清除搜索</button></div>`}
    </div>
  </div>`;
}

function appendSeed(sess, lines) { lines.forEach(([t, c]) => sess.lines.push({ text: t, cls: c })); }

function openSSH(host) {
  startSSHFlow(host);
}

function fakeFP(name) {
  let h = 0;
  for (const c of name) h = (h * 31 + c.charCodeAt(0)) >>> 0;
  return "SHA256:" + h.toString(36).padStart(8, "0").slice(0, 8) + "…";
}

function fakeFullFP(name) {
  let h1 = 2166136261, h2 = 1315423911;
  for (const c of name) {
    h1 = Math.imul(h1 ^ c.charCodeAt(0), 16777619) >>> 0;
    h2 = Math.imul(h2 ^ (c.charCodeAt(0) + 7), 2246822519) >>> 0;
  }
  const b = (h1.toString(36) + h2.toString(36) + (h1 ^ h2).toString(36) + (h1 + h2).toString(36)).replace(/[^a-z0-9]/gi, "");
  return (b + "K9mP4xQ7vL2nR8wT5yB1cF6jH3dS0zA").slice(0, 43);
}

function isConnectingTab(tab) {
  return !!tab && (tab.type === "connect" || (tab.type === "remote" && !tab.tunnelReady));
}

function focusConnectInput(tab) {
  if (!isConnectingTab(tab) || S.activeTab !== tab.id) return;
  const scope = isAndroid() ? $("#phone") : $("#window");
  const sel = tab.authStep === "username" ? "#connUserInput" : tab.authStep === "auth" && tab.authMethod === "password" ? "#connPassInput" : null;
  if (!sel) return;
  const el = scope?.querySelector(sel) || $(sel);
  if (el) el.focus();
}

function computeConnectStepper(tab) {
  const isRemote = tab.type === "remote";
  const endIcon = isRemote ? "stepDesktop" : "stepTerm";
  const endTitle = isRemote ? `${tab.host.type.toUpperCase()} 远程桌面` : "SSH 终端";
  const step = tab.authStep || "tcp";
  if (step === "username") {
    return {
      error: false,
      working: false,
      fillPct: 0,
      nodes: [
        { key: "user", icon: "stepUser", state: "active", pulse: false, title: "输入用户名" },
        { key: "term", icon: endIcon, state: "pending", pulse: false, title: endTitle },
      ],
    };
  }
  if (step === "tcp") {
    return {
      error: false,
      working: true,
      fillPct: 18,
      nodes: [
        { key: "plug", icon: "stepPlug", state: "active", pulse: true, title: isRemote && tab.via ? "连接 SSH 跳板机" : "建立 TCP 连接" },
        { key: "term", icon: endIcon, state: "pending", pulse: false, title: endTitle },
      ],
    };
  }
  if (step === "tunnel") {
    return {
      error: false,
      working: true,
      fillPct: 50,
      nodes: [
        { key: "plug", icon: "stepPlug", state: "done", pulse: false, title: "SSH 跳板已连接" },
        { key: "tunnel", icon: "stepTunnel", state: "active", pulse: true, title: "建立回环转发隧道" },
        { key: "term", icon: endIcon, state: "pending", pulse: false, title: endTitle },
      ],
    };
  }
  if (step === "tofu") {
    return {
      error: false,
      working: false,
      fillPct: 50,
      nodes: [
        { key: "plug", icon: "stepPlug", state: "done", pulse: false, title: "TCP 已连接" },
        { key: "tofu", icon: "stepFingerprint", state: "active", pulse: true, title: "核验主机指纹" },
        { key: "term", icon: endIcon, state: "pending", pulse: false, title: endTitle },
      ],
    };
  }
  const nodes = [{ key: "plug", icon: "stepPlug", state: "done", pulse: false, title: isRemote && tab.via ? "SSH 跳板已连接" : "TCP 已连接" }];
  if (isRemote && tab.via) nodes.push({ key: "tunnel", icon: "stepTunnel", state: "done", pulse: false, title: "SSH 隧道已建立" });
  if (tab.hadTofu) nodes.push({ key: "tofu", icon: "stepFingerprint", state: "done", pulse: false, title: "主机指纹已确认" });
  const authIcon = isRemote ? "stepPass" : (tab.needsAuth ? (tab.authMethod === "key" ? "stepKey" : "stepPass") : (tab.host.auth === "password" ? "stepPass" : "stepKey"));
  const attempts = Math.max(1, tab.authAttempt || 1);
  for (let i = 1; i <= attempts; i++) {
    const isLastAttempt = i === attempts;
    const isWorkingNode = isLastAttempt && (step === "verifying" || step === "auto_auth");
    const state = step === "failed" ? "error" : isLastAttempt && step !== "connected" ? "active" : "done";
    nodes.push({ key: `auth-${i}`, icon: authIcon, state, pulse: isWorkingNode, title: `${isRemote ? tab.host.type.toUpperCase() + " 认证" : "身份认证"}${attempts > 1 ? ` #${i}` : ""}` });
  }
  if (step === "failed") {
    nodes.forEach((n) => { n.state = "error"; n.pulse = false; });
    nodes.push({ key: "term", icon: "stepFail", state: "error", pulse: false, title: "连接失败" });
    return { error: true, working: false, fillPct: 100, nodes };
  }
  if (step === "connected") {
    nodes.forEach((n) => { n.state = "done"; n.pulse = false; });
    nodes.push({ key: "term", icon: endIcon, state: "done", pulse: false, pop: true, title: `${endTitle}就绪` });
    return { error: false, working: false, fillPct: 100, nodes };
  }
  nodes.push({ key: "term", icon: endIcon, state: "pending", pulse: false, title: endTitle });
  const fillPct = ((nodes.length - 2) / (nodes.length - 1)) * 100;
  return { error: false, working: step === "verifying" || step === "auto_auth", fillPct, nodes };
}

function patchConnectView(tab) {
  if (!isConnectingTab(tab) || S.activeTab !== tab.id) return;
  const scope = isAndroid() ? $("#phone") : $("#window");
  const panel = scope?.querySelector(".connect-panel");
  if (!panel) return render();
  const stepperEl = panel.querySelector("#connectStepper");
  const bodyEl = panel.querySelector("#connectBody");
  const toggleBtn = panel.querySelector("#connLogToggle");
  const logEl = panel.querySelector("#connectLog");
  if (!stepperEl || !bodyEl) return render();

  const showLogBtn = tab.authStep !== "username";
  if (toggleBtn) {
    toggleBtn.hidden = !showLogBtn;
    toggleBtn.textContent = tab.hideLog ? "Show logs" : "Hide logs";
  }

  const model = computeConnectStepper(tab);
  const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const oldMap = new Map();
  const oldRects = new Map();
  stepperEl.querySelectorAll(".connect-step-node[data-node-key]").forEach((el) => {
    oldMap.set(el.dataset.nodeKey, el);
    if (!reduced) oldRects.set(el.dataset.nodeKey, el.getBoundingClientRect());
  });

  stepperEl.classList.toggle("is-error", model.error);
  stepperEl.classList.toggle("is-working", model.working);
  stepperEl.dataset.nodeCount = String(model.nodes.length);
  const fillEl = stepperEl.querySelector(".connect-stepper-fill");
  if (fillEl) fillEl.style.width = model.fillPct + "%";

  const nextKeys = new Set(model.nodes.map((n) => n.key));
  oldMap.forEach((el, k) => { if (!nextKeys.has(k)) el.remove(); });

  const newEls = [];
  model.nodes.forEach((n, idx) => {
    let el = oldMap.get(n.key);
    const isFresh = !el;
    if (!el) {
      el = document.createElement("div");
      el.dataset.nodeKey = n.key;
    }
    el.style.setProperty("--err-delay", `${idx * 45}ms`);
    el.className = `connect-step-node ${n.state}${n.pulse ? " pulsing" : ""}${isFresh || n.pop ? " node-pop" : ""}`;
    el.title = n.title;
    if (el.dataset.icon !== n.icon) {
      el.dataset.icon = n.icon;
      el.innerHTML = I(n.icon, "sm");
    }
    stepperEl.appendChild(el);
    newEls.push({ el, key: n.key, isFresh });
  });

  if (!reduced) {
    newEls.forEach(({ el, key, isFresh }) => {
      if (isFresh) return;
      const first = oldRects.get(key);
      if (!first) return;
      const last = el.getBoundingClientRect();
      const dx = first.left - last.left;
      if (Math.abs(dx) < 1) return;
      el.style.transition = "none";
      el.style.transform = `translateX(${dx}px)`;
      el.getBoundingClientRect();
      el.style.transition = "transform .3s cubic-bezier(.22, 1, .36, 1), background-color .28s ease var(--err-delay, 0ms), box-shadow .28s ease";
      el.style.transform = "";
      setTimeout(() => { el.style.transition = ""; }, 320);
    });
  }

  bodyEl.innerHTML = connectBodyHTML(tab);
  if (logEl) {
    logEl.hidden = tab.hideLog || tab.authStep === "username";
    if (!logEl.hidden) {
      logEl.innerHTML = (tab.connLines || []).map((l) => `<div>${I(l.ico || "user", "sm")} <span>${esc(l.text || l)}</span></div>`).join("");
    }
  }
  requestAnimationFrame(() => focusConnectInput(tab));
}

function pushConnLog(tab, text, ico = "user") {
  if (!tab.connLines) tab.connLines = [];
  tab.connLines.push({ text, ico });
  if (S.activeTab === tab.id && !tab.hideLog) updateConnectLog(tab);
}

function startSSHFlow(hostObj, existingTab = null) {
  const isSaved = !hostObj.unsaved && !!hostById(hostObj.id);
  const sessionHost = { ...hostObj };
  const needsAuth = !!hostObj.unsaved || !sessionHost.user || sessionHost.auth === "ask";
  const initialStep = !sessionHost.user ? "username" : "tcp";
  const current = existingTab || tabById(S.activeTab);
  const fromNewTab = !existingTab && current?.type === "new";
  const state = {
    type: "connect",
    title: sessionHost.name,
    icon: osIco[sessionHost.os] || osIco.unsaved,
    host: sessionHost,
    savedHostId: isSaved ? hostObj.id : null,
    needsAuth,
    preferNoSave: isSaved && (hostObj.auth === "ask" || !hostObj.user),
    hideLog: true,
    justAdded: !fromNewTab && !existingTab,
    authStep: initialStep,
    authMethod: "password",
    authUser: sessionHost.user || "",
    authPass: "",
    authPassVisible: false,
    authKeyId: sessionHost.keyId || (S.keys[0] ? S.keys[0].id : ""),
    authAttempt: 1,
    authRetryShake: false,
    hadTofu: false,
    splitOpen: false,
    connLines: [],
    stageTimers: [],
  };
  let tab = existingTab;
  let previous = null;
  if (existingTab) {
    (existingTab.stageTimers || []).forEach(clearTimeout);
    Object.assign(existingTab, state, { justAdded: false });
  } else if (fromNewTab) {
    previous = captureViewLayer();
    tab = current;
    Object.assign(tab, state, { justAdded: false });
  } else {
    tab = { id: nid("t"), ...state };
    S.tabs.push(tab);
  }
  if (!existingTab) {
    switchTab(tab.id);
    restoreViewLayer(previous);
  } else {
    render();
  }
  if (initialStep === "username") {
    requestAnimationFrame(() => focusConnectInput(tab));
  } else {
    beginTCPConnect(tab);
  }
}

function beginTCPConnect(tab) {
  (tab.stageTimers || []).forEach(clearTimeout);
  tab.stageTimers = [];
  tab.authStep = "tcp";
  tab.connLines = [];
  patchConnectView(tab);
  pushConnLog(tab, `Resolving ${tab.host.name}…`, "globe");
  tab.stageTimers.push(setTimeout(() => {
    pushConnLog(tab, `Connecting to ${tab.host.name}:${tab.host.port}…`, "plug");
  }, 180));
  tab.stageTimers.push(setTimeout(() => {
    const known = S.known.some((k) => k.host === tab.host.name);
    if (!known) {
      tab.hadTofu = true;
      tab.authStep = "tofu";
      pushConnLog(tab, `Host key fingerprint received (SHA256:${fakeFullFP(tab.host.name).slice(0, 14)}…)`, "fingerprint");
      patchConnectView(tab);
      return;
    }
    pushConnLog(tab, "Host key verified (known_hosts ✓)", "shield");
    proceedAfterHostKey(tab);
  }, 520));
}

function proceedAfterHostKey(tab) {
  if (tab.needsAuth) {
    tab.authStep = "auth";
    tab.authAttempt = 1;
    tab.authRetryShake = false;
    pushConnLog(tab, `Authentication that can continue: publickey,keyboard-interactive,password`, "info");
    patchConnectView(tab);
    return;
  }
  tab.authStep = "auto_auth";
  const keyObj = (tab.host.keyId && S.keys.find((k) => k.id === tab.host.keyId)) || S.keys[0];
  const authLine = tab.host.auth === "password"
    ? "Authenticating using saved password (E2EE)…"
    : `Authenticating using publickey (${keyObj ? keyObj.name : "id_ed25519"}${keyObj && keyObj.bio ? " · Touch ID ✓" : ""})`;
  pushConnLog(tab, "Authentication that can continue: publickey,keyboard-interactive,password", "info");
  pushConnLog(tab, authLine, "key");
  patchConnectView(tab);
  tab.stageTimers.push(setTimeout(() => {
    pushConnLog(tab, tab.host.auth === "password" ? "Authentication succeeded (password)" : "Authentication succeeded (publickey)", "check");
    completeSSHToTerminal(tab);
  }, 620));
}

function completeSSHToTerminal(tab) {
  const host = tab.host;
  pushConnLog(tab, `Authenticated to "${host.name}":"${host.port}"`, "check");
  pushConnLog(tab, "Requesting shell / PTY (xterm-256color)…", "terminal");
  tab.authStep = "connected";
  patchConnectView(tab);
  tab.stageTimers.push(setTimeout(() => {
    tab.type = "term";
    tab.authStep = null;
    tab.sess = newSession(tab.id, { host, local: false });
    appendSeed(tab.sess, MOTD.map((t) => [t, ""]));
    S.logs.unshift({ date: "2026-12-01 " + now(), user: host.user, host: host.name, proto: "SSH", result: "成功", dur: "进行中" });
    if (S.activeTab === tab.id) {
      if (isAndroid()) { render(); focusTerminal(); }
      else { renderTerminalTransition(tab); focusTerminal(); }
    } else if (!isAndroid()) renderTabstrip();
  }, 320));
}

function startQuickTarget(parsed) {
  if (parsed.type !== "ssh") {
    return openRemote({
      id: nid("h"), name: parsed.host, addr: parsed.host, user: parsed.user,
      type: parsed.type, os: parsed.type, port: parsed.port, unsaved: true, auth: "ask",
    }, true, null, parsed.hasPassword);
  }
  startSSHFlow({
    id: nid("h"),
    name: parsed.host,
    user: parsed.user || "",
    port: parsed.port || 22,
    type: "ssh",
    os: "unsaved",
    unsaved: true,
  });
}

function startSSH(host) { startSSHFlow(host); }

function renderTerminalTransition(tab) {
  const body = $("#appBody");
  const content = body.querySelector(".content") || body;
  const previous = document.createElement("div");
  previous.className = "view-layer view-layer-out";
  previous.setAttribute("aria-hidden", "true");
  previous.innerHTML = content.innerHTML;
  [".connect-enter", ".connect-progress-fill", ".connect-node-start .ic", ".connect-node-end", ".connect-log"].forEach((selector) => {
    content.querySelectorAll(selector).forEach((source, index) => {
      const target = previous.querySelectorAll(selector)[index];
      if (!target) return;
      const computed = getComputedStyle(source);
      ["opacity", "transform", "backgroundColor", "color"].forEach((property) => { target.style[property] = computed[property]; });
      target.style.animation = "none";
      target.style.transition = "none";
    });
  });
  tab.termEnter = true;
  render();
  (body.querySelector(".content") || body).prepend(previous);
  setTimeout(() => previous.remove(), 220);
}

const REMOTE_RES_OPTS = [
  ["auto", "自适应（当前窗口最大）"],
  ["1280x720", "1280 × 720 (HD)"],
  ["1440x900", "1440 × 900"],
  ["1920x1080", "1920 × 1080 (FHD)"],
  ["2560x1440", "2560 × 1440 (2K)"],
  ["custom", "自定义分辨率"],
];
const REMOTE_COLOR_OPTS = [
  ["32", "真彩色 (32-bit)"],
  ["24", "增强色 (24-bit)"],
  ["16", "高彩色 (16-bit)"],
  ["8", "低带宽 (8-bit)"],
];
const REMOTE_CLIP_OPTS = [
  ["both", "双向转发 (A↔B)", "A↔B"],
  ["a2b", "本地 → 远端 (A→B)", "A→B"],
  ["b2a", "远端 → 本地 (B→A)", "B→A"],
  ["none", "不转发", "关"],
];

function defaultRemoteCfg(host) {
  const c = (host && host.remoteCfg) || {};
  return {
    resolution: c.resolution || "auto",
    customW: +c.customW || 1600,
    customH: +c.customH || 900,
    colorDepth: String(c.colorDepth || "32"),
    audio: c.audio !== undefined ? !!c.audio : true,
    clipboard: c.clipboard || "both",
    keyPassthrough: c.keyPassthrough !== undefined ? !!c.keyPassthrough : true,
    fsBarPinned: c.fsBarPinned !== undefined ? !!c.fsBarPinned : true,
    fullscreen: false,
    detached: false,
    seamless: false,
    railHelper: false,
    linuxSession: "x11",
    railNote: "# Harbor RemoteApp (RAIL) 演示\n- 当前窗口以无边框原生窗口直接混排在本地桌面\n- 无 Windows 壁纸与任务栏，共享单一 Metal/GL 帧缓冲\n- 支持自由拖动、缩放与 Z-order 层级切换",
    railApps: [
      { id: "ps", name: "Windows PowerShell", short: "PowerShell", ico: "terminal", open: true, x: 110, y: 92, w: 520, h: 330, z: 2 },
      { id: "explorer", name: "文件资源管理器 — projects", short: "资源管理器", ico: "folder", open: true, x: 660, y: 126, w: 410, h: 300, z: 1 },
      { id: "notepad", name: "记事本 — deploy-notes.txt", short: "记事本", ico: "file", open: false, x: 340, y: 210, w: 460, h: 270, z: 3 },
    ],
    winW: 880,
    winH: 560,
    winX: null,
    winY: null,
    fileDrawerOpen: false,
    desktopFiles: [
      { name: "report-2026.xlsx", size: "1.4 MB", time: "今天 10:12" },
      { name: "deploy-bundle.tar.gz", size: "18.6 MB", time: "昨天" },
      { name: "server-notes.md", size: "6.2 KB", time: "昨天" },
    ],
  };
}

function ensureRemoteCfg(tab) {
  if (!tab.remote) tab.remote = defaultRemoteCfg(tab.host);
  return tab.remote;
}

function remoteClipShort(v) {
  const item = REMOTE_CLIP_OPTS.find((x) => x[0] === v);
  return item ? item[2] : "A↔B";
}

function remoteClipFull(v) {
  const item = REMOTE_CLIP_OPTS.find((x) => x[0] === v);
  return item ? item[1] : "双向转发 (A↔B)";
}

function remoteResText(cfg, mode) {
  if (cfg.resolution === "auto") {
    if (mode === true) {
      return `全屏最大 (${window.innerWidth}×${window.innerHeight})`;
    }
    if (mode === "window") {
      const w = Math.max(560, Math.round(cfg.winW || 880));
      const h = Math.max(320, Math.round((cfg.winH || 560) - 38));
      return `窗口最大 (${w}×${h})`;
    }
    const w = Math.max(800, Math.round((($("#appBody")?.clientWidth) || 960)));
    const h = Math.max(480, Math.round((($("#appBody")?.clientHeight) || 600) - 42));
    return `窗口最大 (${w}×${h})`;
  }
  if (cfg.resolution === "custom") return `${cfg.customW}×${cfg.customH}`;
  return cfg.resolution.replace("x", "×");
}

function openRemote(host, morph = false, existingTab = null, hasPassword = false) {
  const via = hostById(host.via);
  const localPort = host.type === "rdp" ? 53389 : 55901;
  const current = existingTab || tabById(S.activeTab);
  const fromNewTab = !existingTab && morph && current?.type === "new";
  const remote = defaultRemoteCfg(host);
  const needsAuth = !hasPassword && (host.auth === "ask" || !host.user);
  const initialStep = !host.user && !(host.unsaved && host.type === "vnc") ? "username" : "tcp";
  const state = {
    type: "remote",
    title: host.name,
    icon: osIco[host.os],
    host: { ...host },
    savedHostId: hostById(host.id) ? host.id : null,
    via,
    localPort,
    tunnelReady: false,
    remote,
    needsAuth,
    preferNoSave: host.auth === "ask" || !host.user,
    hideLog: true,
    authStep: initialStep,
    authMethod: "password",
    authUser: host.user || "",
    authPass: "",
    authPassVisible: false,
    authAttempt: 1,
    authRetryShake: false,
    splitOpen: false,
    connLines: [],
    stageTimers: [],
  };
  let tab = existingTab;
  let previous = null;
  if (existingTab) {
    (existingTab.stageTimers || []).forEach(clearTimeout);
    Object.assign(existingTab, state, { justAdded: false });
  } else if (fromNewTab) {
    previous = captureViewLayer();
    tab = current;
    Object.assign(tab, state, { justAdded: false });
  } else {
    tab = { id: nid("t"), ...state, justAdded: true };
    S.tabs.push(tab);
  }
  if (!existingTab) {
    switchTab(tab.id);
    restoreViewLayer(previous);
  } else {
    render();
  }
  if (initialStep === "username") {
    requestAnimationFrame(() => focusConnectInput(tab));
  } else {
    beginRemoteConnect(tab);
  }
}

function beginRemoteConnect(tab) {
  (tab.stageTimers || []).forEach(clearTimeout);
  tab.stageTimers = [];
  const h = tab.host;
  const proto = h.type.toUpperCase();
  tab.authStep = "tcp";
  tab.connLines = [];
  patchConnectView(tab);
  if (tab.via) {
    pushConnLog(tab, `建立 SSH 连接 ${tab.via.user}@${tab.via.name}…`, "plug");
    tab.stageTimers.push(setTimeout(() => {
      pushConnLog(tab, "publickey 认证成功", "key");
      tab.authStep = "tunnel";
      pushConnLog(tab, `开通 Local 转发 127.0.0.1:${tab.localPort} → 127.0.0.1:${h.port}（目标回环）…`, "fwd");
      patchConnectView(tab);
    }, 420));
    tab.stageTimers.push(setTimeout(() => {
      proceedRemoteAuth(tab);
    }, 900));
  } else {
    pushConnLog(tab, `正在连接 ${h.addr || h.name}:${h.port}…`, "plug");
    tab.stageTimers.push(setTimeout(() => {
      pushConnLog(tab, `${proto} 传输通道已建立`, "check");
      proceedRemoteAuth(tab);
    }, 480));
  }
}

function proceedRemoteAuth(tab) {
  const proto = tab.host.type.toUpperCase();
  if (tab.needsAuth) {
    tab.authStep = "auth";
    tab.authAttempt = 1;
    tab.authRetryShake = false;
    pushConnLog(tab, `${proto} 协商 / 等待密码认证…`, "info");
    patchConnectView(tab);
    return;
  }
  tab.authStep = "auto_auth";
  pushConnLog(tab, `${proto} 握手中（${tab.host.type === "rdp" ? "NLA / CredSSP" : "Tight / ZRLE"}）…`, "key");
  patchConnectView(tab);
  tab.stageTimers.push(setTimeout(() => {
    pushConnLog(tab, `${proto} 认证成功`, "check");
    completeRemoteToDesktop(tab);
  }, 560));
}

function completeRemoteToDesktop(tab) {
  const h = tab.host;
  pushConnLog(tab, `正在初始化 ${h.type.toUpperCase()} 桌面会话…`, "monitor");
  tab.authStep = "connected";
  patchConnectView(tab);
  tab.stageTimers.push(setTimeout(() => {
    tab.tunnelReady = true;
    tab.authStep = null;
    S.logs.unshift({ date: "2026-12-02 " + now(), user: h.user || "—", host: h.name, proto: h.type.toUpperCase() + (tab.via ? "/Tunnel" : ""), result: "成功", dur: "进行中" });
    if (S.activeTab === tab.id) render();
    else if (!isAndroid()) renderTabstrip();
  }, 320));
}

function ensureWorkspaceLayout(tab) {
  if (!tab || tab.type !== "workspace") return;
  if (!tab.panes || !tab.panes.length) return;
  if (tab.mesh && tab.mesh.enabled) {
    if (!Array.isArray(tab.mesh.openPaneIds)) {
      const first = tab.panes.find((p) => !p.picking && !(p.agent && p.agent.standby));
      tab.mesh.openPaneIds = first ? [first.id] : [];
      tab.layout = first ? { type: "leaf", paneId: first.id } : null;
    }
    return;
  }
  if (!tab.layout) {
    if (tab.panes.length === 1) tab.layout = { type: "leaf", paneId: tab.panes[0].id };
    else tab.layout = { type: "split", dir: "h", ratio: 0.5, a: { type: "leaf", paneId: tab.panes[0].id }, b: { type: "leaf", paneId: tab.panes[1].id } };
  }
  if (tab.focused >= tab.panes.length) tab.focused = Math.max(0, tab.panes.length - 1);
}

function splitTreeInsert(node, targetPaneId, dir, newPaneId, before = false) {
  if (!node) return node;
  if (node.type === "leaf") {
    if (node.paneId !== targetPaneId) return node;
    const fresh = { type: "leaf", paneId: newPaneId };
    return {
      type: "split",
      id: nid("sp"),
      dir,
      ratio: 0.5,
      a: before ? fresh : node,
      b: before ? node : fresh,
    };
  }
  return { ...node, a: splitTreeInsert(node.a, targetPaneId, dir, newPaneId, before), b: splitTreeInsert(node.b, targetPaneId, dir, newPaneId, before) };
}

function splitTreeSwap(node, idA, idB) {
  if (!node) return node;
  if (node.type === "leaf") {
    if (node.paneId === idA) return { ...node, paneId: idB };
    if (node.paneId === idB) return { ...node, paneId: idA };
    return node;
  }
  return { ...node, a: splitTreeSwap(node.a, idA, idB), b: splitTreeSwap(node.b, idA, idB) };
}

function splitTreeReplace(node, targetPaneId, newPaneId) {
  if (!node) return node;
  if (node.type === "leaf") return node.paneId === targetPaneId ? { ...node, paneId: newPaneId } : node;
  return { ...node, a: splitTreeReplace(node.a, targetPaneId, newPaneId), b: splitTreeReplace(node.b, targetPaneId, newPaneId) };
}

function splitTreeIds(node, out = []) {
  if (!node) return out;
  if (node.type === "leaf") { if (node.paneId) out.push(node.paneId); return out; }
  splitTreeIds(node.a, out);
  splitTreeIds(node.b, out);
  return out;
}

function demoteWorkspaceIfSingle(tab) {
  if (!tab || tab.type !== "workspace" || !tab.panes || tab.panes.length !== 1) return;
  const sole = tab.panes[0];
  if (sole.picking) return;
  sole.tabId = tab.id;
  sole.broadcastMuted = false;
  tab.type = "term";
  tab.sess = sole;
  tab.title = sole.local ? "Local" : sole.host.name;
  tab.icon = sole.local ? osIco.local : (osIco[sole.host.os] || I("server"));
  tab.panes = null;
  tab.layout = null;
  tab.broadcast = false;
}

function splitTreeRemove(node, targetPaneId) {
  if (!node) return null;
  if (node.type === "leaf") return node.paneId === targetPaneId ? null : node;
  const a = splitTreeRemove(node.a, targetPaneId);
  const b = splitTreeRemove(node.b, targetPaneId);
  if (!a) return b;
  if (!b) return a;
  return { ...node, a, b };
}

function findSplitNode(node, splitId) {
  if (!node || node.type === "leaf") return null;
  if (node.id === splitId) return node;
  return findSplitNode(node.a, splitId) || findSplitNode(node.b, splitId);
}

function openWorkspace(morph = false) {
  const current = tabById(S.activeTab);
  const fromNewTab = morph && current?.type === "new";
  const tab = fromNewTab ? current : { id: nid("t"), type: "workspace", title: "Workspace", icon: I("cols"), focused: 0, broadcast: false, workspaceEnter: true };
  let previous = null;
  if (fromNewTab) {
    previous = captureViewLayer();
    Object.assign(tab, { type: "workspace", title: "Workspace", icon: I("cols"), focused: 0, broadcast: false, workspaceEnter: true, justAdded: false });
  } else S.tabs.push(tab);
  const h1 = hostById("h2"), h2 = hostById("h3");
  const p1 = newSession(tab.id, { host: h1, local: false });
  const p2 = newSession(tab.id, { host: h2, local: false });
  tab.panes = [p1, p2];
  tab.panes.forEach((p) => appendSeed(p, MOTD.map((t) => [t, ""])));
  tab.layout = { type: "split", id: nid("sp"), dir: "h", ratio: 0.5, a: { type: "leaf", paneId: p1.id }, b: { type: "leaf", paneId: p2.id } };
  switchTab(tab.id);
  restoreViewLayer(previous);
}

/* ---------- share (FR-12) ---------- */
function openShareModal(tabId) {
  const tab = tabById(tabId);
  const sess = tab.sess || tab.panes[tab.focused];
  const m = $("#modalRoot");
  m.hidden = false;
  const renderShare = () => {
    m.innerHTML = `<div class="modal"><div class="modal-head"><h3>${I("broadcast", "sm")} 共享 Console ${sess.shared ? '<span class="pill on"><span class="dot"></span>共享中</span>' : ""}</h3>
      <button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
      <div class="modal-body">
      <div class="check-row"><div class="cr-label"><b>开启云端共享</b><span class="cr-sub">经 Relay 端到端加密转发，服务端零知识无法解密画面</span></div>
        <label class="switch"><input type="checkbox" name="opt" ${sess.shared ? "checked" : ""} onchange="A.toggleShare('${sess.id}','${tabId}',this.checked)"><span class="sl"></span></label></div>
      ${sess.shared ? `
      <div class="field"><label>参与权限</label>
        <div class="modal-seg" role="radiogroup" aria-label="参与权限">
          <button type="button" class="${sess.shareMode === "view" ? "active" : ""}" onclick="A.shareMode('${sess.id}','view')">仅观看（只读）</button>
          <button type="button" class="${sess.shareMode === "collab" ? "active" : ""}" onclick="A.shareMode('${sess.id}','collab')">可协作输入</button>
        </div></div>
      <div class="modal-sec-label">邀请加入</div>
      <div class="field"><label>配对码（30 分钟内有效 · PAKE 密钥交换）</label>
        <div class="codebox"><span style="font-size:17px;letter-spacing:5px;font-weight:700">482 913</span><button class="btn sm" onclick="A.copyLink(this)">复制</button></div></div>
      <div class="field"><label>共享链接（同账号设备自动发现）</label>
        <div class="codebox"><span>harbor://share/${sess.id.toUpperCase()}#k=9f2e…</span><button class="btn sm" onclick="A.copyLink(this)">复制</button></div></div>
      <div class="modal-sec-label">已加入参与者 (${sess.participants.length})</div>
      <div>
        ${sess.participants.map((p) => `<div class="participant"><span>${p.ico}</span><span>${esc(p.name)}</span>
          <span class="pill ${p.perm === "collab" ? "on" : "off"}">${p.perm === "collab" ? "可输入" : "只读"}</span><span class="spacer"></span>
          <button class="btn sm danger" onclick="A.kick('${sess.id}','${p.id}','${tabId}')">移除</button></div>`).join("") || `<div style="color:var(--text-3);font-size:12.5px;padding:4px 0">等待设备加入…（同账号的 ${isAndroid() ? "Nian-MacBook Pro" : "Pixel 8"} 将在几秒后发现此会话）</div>`}
      </div>
      <div class="hintbox">所有者关闭 App 或断线时共享自动结束；Tab 上的蓝点常亮表示正在共享。</div>
      ` : `<div class="hintbox">开启后可在 Android / 其它 Mac 上实时观看或接管本会话，多端同屏。画面与输入全程端到端加密。</div>`}
      </div>
      <div class="modal-foot">${sess.shared ? `<button class="btn danger" onclick="A.stopShare('${sess.id}','${tabId}')">停止共享</button><span class="spacer"></span>` : ""}
      <button class="btn primary" onclick="A.closeModal()">完成</button></div></div>`;
  };
  m._renderShare = renderShare;
  renderShare();
}

function findSess(sid) {
  for (const t of S.tabs) {
    if (t.sess && t.sess.id === sid) return t.sess;
    if (t.panes) { const p = t.panes.find((x) => x.id === sid); if (p) return p; }
  }
  return null;
}

/* ---------- render: tabstrip ---------- */
function renderTabstrip() {
  if (isAndroid()) return;
  const strip = $("#tabstrip");
  const animationToken = String((Number(strip.dataset.animationToken) || 0) + 1);
  strip.dataset.animationToken = animationToken;
  const previous = new Map([...strip.querySelectorAll(".tab")].map((el) => {
    const style = getComputedStyle(el);
    return [el.dataset.tabId, { width: el.getBoundingClientRect().width, paddingLeft: style.paddingLeft, paddingRight: style.paddingRight, gap: style.gap }];
  }));
  strip.innerHTML = S.tabs.map((t) => {
    const active = S.activeTab === t.id;
    const renaming = S.renamingTabId === t.id;
    const isTerm = t.type === "term" || t.type === "workspace" || t.type === "connect";
    const sess = t.sess || (t.panes && t.panes[0]);
    const sharing = sess && sess.shared || (t.panes && t.panes.some((p) => p.shared));
    const dot = sharing ? "share" : t.dot;
    const actions = !renaming && active && t.type === "term" && sess ? `<span class="tab-actions">
      ${sess.ended ? `<button class="tab-action" type="button" title="重新连接" aria-label="重新连接" onclick="event.stopPropagation();A.reconnect('${t.id}')">${I("refresh", "sm")}</button>` : ""}
      <button class="tab-action ${sess.shared ? "share-on" : ""}" type="button" title="共享 Console" aria-label="共享 Console" onclick="event.stopPropagation();A.openShareModal('${t.id}')">${I("broadcast", "sm")}</button>
    </span>` : !renaming && active && t.type === "sftp" ? `<span class="tab-actions">
      <button class="tab-action" type="button" data-sftp-reset title="重置 SFTP：双栏回到选择主机" aria-label="重置 SFTP" onclick="event.stopPropagation();A.sftpReset()">${I("refresh", "sm")}</button>
    </span>` : "";
    const labelHtml = renaming
      ? `<input class="tab-rename-input" type="text" value="${esc(t.title)}" maxlength="40" aria-label="重命名标签页" onclick="event.stopPropagation()" onpointerdown="event.stopPropagation()" onkeydown="A.renameTabKey(event,'${t.id}')" onblur="A.commitRenameTab('${t.id}',this.value)">`
      : `<span class="tab-label">${esc(t.title)}</span>`;
    return `<div class="tab ${isTerm ? "term" : ""} ${active ? "active" : ""} ${renaming ? "renaming" : ""}" data-tab-id="${t.id}" tabindex="0" onclick="A.switchTab('${t.id}')" ondblclick="${t.id !== "vault" && t.id !== "sftp" ? `event.stopPropagation();A.startRenameTab('${t.id}')` : ""}" oncontextmenu="A.tabContextMenu(event,'${t.id}')" onkeydown="if(event.target===this&&(event.key==='Enter'||event.key===' ')){event.preventDefault();A.switchTab('${t.id}')}">
      <span class="t-ico">${t.icon || I("server")}</span>${labelHtml}
      ${dot && !renaming ? `<span class="t-dot ${dot}"></span>` : ""}
      ${actions}
      ${!renaming && t.id !== "vault" && t.id !== "sftp" ? `<span class="t-close" onclick="A.closeTab('${t.id}',event)">${I("x", "sm")}</span>` : ""}
    </div>`;
  }).join("");
  const tabEls = [...strip.querySelectorAll(".tab")];
  const hoveredTabId = strip.dataset.hoveredTab || "";
  tabEls.forEach((el) => {
    el.classList.toggle("actions-visible", el.dataset.tabId === hoveredTabId);
    el.addEventListener("pointerenter", () => {
      strip.dataset.hoveredTab = el.dataset.tabId;
      el.classList.add("actions-visible");
    });
    el.addEventListener("pointerleave", () => {
      if (strip.dataset.hoveredTab === el.dataset.tabId) delete strip.dataset.hoveredTab;
      el.classList.remove("actions-visible");
    });
  });
  const naturalWidth = tabEls.reduce((sum, el) => sum + el.getBoundingClientRect().width, 0) + Math.max(0, tabEls.length - 1) * 6;
  const add = $("#tabAdd");
  const reservedWidth = add.getBoundingClientRect().width + 30;
  const availableWidth = $(".titlebar-right").getBoundingClientRect().left - 10 - strip.getBoundingClientRect().left - reservedWidth;
  const overflow = naturalWidth > availableWidth;
  tabEls.forEach((el) => {
    const tab = tabById(el.dataset.tabId);
    const pinned = tab.id === "vault" || tab.id === "sftp";
    const renaming = S.renamingTabId === tab.id;
    const collapsed = !renaming && !el.classList.contains("active") && (S.prefs.tabMode === "always" || (pinned && S.tabs.length > 2) || (S.prefs.tabMode === "auto" && overflow));
    el.classList.toggle("collapsed", collapsed);
  });
  strip.classList.toggle("compact", tabEls.some((el) => el.classList.contains("collapsed")));
  if (S.renamingTabId) {
    const inp = strip.querySelector(".tab-rename-input");
    if (inp) { inp.focus(); inp.select(); }
  }
  const entering = S.tabs.find((t) => t.justAdded);
  const enteringId = entering?.id;
  const enteringNew = !!entering?.justAdded;
  if (entering) entering.justAdded = false;
  if (matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  const animations = [];
  strip.querySelectorAll(".tab").forEach((el) => {
    if (el.dataset.tabId === S.renamingTabId) return;
    const old = previous.get(el.dataset.tabId);
    const isNew = el.dataset.tabId === enteringId && enteringNew;
    const from = old?.width ?? 0;
    const target = el.getBoundingClientRect().width;
    if (!isNew && old && Math.abs(old.width - target) < 1) return;
    const style = getComputedStyle(el);
    el.style.width = `${target}px`;
    el.style.overflow = "hidden";
    animations.push(el.animate([
      { width: `${from}px`, paddingLeft: isNew ? "0px" : old?.paddingLeft || style.paddingLeft, paddingRight: isNew ? "0px" : old?.paddingRight || style.paddingRight, gap: isNew ? "0px" : old?.gap || style.gap, opacity: isNew ? 0 : 1, transform: isNew ? "translateX(-6px)" : "translateX(0)" },
      { width: `${target}px`, paddingLeft: style.paddingLeft, paddingRight: style.paddingRight, gap: style.gap, opacity: 1, transform: "translateX(0)" },
    ], { duration: isNew ? 300 : 240, easing: "cubic-bezier(.22, 1, .36, 1)" }));
  });
  if (!animations.length) return;
  Promise.allSettled(animations.map((animation) => animation.finished)).then(() => {
    if (strip.dataset.animationToken !== animationToken) return;
    strip.querySelectorAll(".tab").forEach((el) => { el.style.width = ""; el.style.overflow = ""; });
  });
}

/* ---------- render: body ---------- */
function render() {
  if (isAndroid()) return renderAndroid();
  renderTabstrip();
  renderRestoreBanner();
  const body = $("#appBody");
  const tab = tabById(S.activeTab) || S.tabs[0];
  S.activeTab = tab.id;
  if (tab.type === "vault") body.innerHTML = vaultView();
  else if (tab.type === "sftp") body.innerHTML = sftpView();
  else if (tab.type === "new") body.innerHTML = newTabView();
  else if (tab.type === "connect") body.innerHTML = connectView(tab);
  else if (tab.type === "term") {
    const entering = !!tab.termEnter;
    tab.termEnter = false;
    body.innerHTML = termView(tab, entering);
    mountSession(tab.sess);
  }
  else if (tab.type === "workspace") {
    const entering = !!tab.workspaceEnter;
    tab.workspaceEnter = false;
    body.innerHTML = workspaceView(tab, entering);
    tab.panes.forEach(mountSession);
  }
  else if (tab.type === "remote") { body.innerHTML = remoteView(tab); scrollDw(); }
  renderTools();
  S._animTab = false;
  if (S._animSection) {
    S._animSection = false;
    const content = body.querySelector(".content");
    if (content) content.classList.add("sec-enter");
  }
  updateBell();
  renderRemoteFullscreen();
  renderRemoteWindow();
  renderRemoteSeamless();
}

function focusTerminal() {
  const tab = tabById(S.activeTab);
  if (!tab) return;
  const sess = tab.sess || (tab.panes && tab.panes[tab.focused]);
  if (!sess) return;
  const wrap = sessEl(sess);
  if (wrap) { const inp = wrap.querySelector(".term-input"); if (inp && !sess.ended && !sess.busy) inp.focus(); }
}

function setWorkspacePaneFocus(tab, i) {
  if (tab.focused === i) return false;
  const previous = tab.panes[tab.focused];
  const selection = window.getSelection();
  if (previous && selection && !selection.isCollapsed && sessEl(previous)?.contains(selection.anchorNode)) {
    selection.removeAllRanges();
  }
  tab.focused = i;
  if (isAndroid()) return true;
  if (tab.id === S.activeTab && tools.open) renderTools();
  const workspace = $("#appBody .workspace");
  if (!workspace) return true;
  const panes = [...workspace.querySelectorAll(".pane")];
  panes.forEach((pane) => pane.classList.toggle("focused", Number(pane.dataset.paneIdx) === i));
  const status = workspace.parentElement.querySelector(".term-status");
  if (status) status.outerHTML = workspaceStatus(tab);
  clearTimeout(tab.focusPulseTimer);
  panes.forEach((pane) => pane.classList.remove("focus-pulse"));
  const pane = panes.find((p) => Number(p.dataset.paneIdx) === i);
  if (pane && !matchMedia("(prefers-reduced-motion: reduce)").matches) {
    void pane.offsetWidth;
    pane.classList.add("focus-pulse");
    tab.focusPulseTimer = setTimeout(() => pane.classList.remove("focus-pulse"), 420);
  }
  return true;
}

/* ---------- vault ---------- */
const SECTIONS = [
  ["hosts", I("grid"), "Hosts"], ["keychain", I("key"), "Keychain"], ["forwarding", I("fwd"), "Port Forwarding"],
  ["snippets", BRACES, "Snippets"], ["known", I("fingerprint"), "Known Hosts"], ["logs", I("clock"), "Logs"],
  ["shared", I("broadcast"), "共享会话"], ["settings", I("palette"), "外观与终端"], ["account", I("cloud"), "账号与同步"],
];

function vaultView() {
  const sec = S.vaultSection;
  return `<div class="sidebar">
    ${SECTIONS.map(([id, ico, lbl]) => `<button class="side-item ${sec === id ? "active" : ""}" onclick="A.section('${id}')"><span class="s-ico">${ico}</span><span class="lbl s-lbl">${lbl}</span></button>`).join("")}
    <div class="side-bottom"><div class="side-sep"></div>
      <button class="account-chip" onclick="A.section('account')"><span class="avatar">N</span>
        <span class="a-meta"><div class="a-name">nian@harbor.dev</div><div class="a-sub" style="${S.loggedOut ? "color:var(--text-3)" : ""}">${S.loggedOut ? "未登录 · 点击登录" : "● E2EE 同步已开启"}</div></span></button>
    </div></div>
  <div class="content">${vaultSectionView(sec)}</div>`;
}

function vaultSectionView(sec) {
  switch (sec) {
    case "hosts": return hostsView();
    case "sessions": return sessionsView();
    case "keychain": return keychainView();
    case "forwarding": return forwardingView();
    case "snippets": return snippetsView();
    case "known": return knownView();
    case "logs": return logsView();
    case "shared": return sharedView();
    case "settings": return settingsView();
    case "account": return accountView();
  }
}

function filteredHosts() {
  const q = S.filters.hosts.trim().toLowerCase();
  let list = S.hosts.filter((h) =>
    (S.hostTag === "all" || (S.hostTag === "tun" ? !!h.via : h.group === S.hostTag)) &&
    (!q || `${h.name} ${h.user} ${h.group || ""} ${h.type}`.toLowerCase().includes(q)));
  const last = (h) => { const l = S.logs.find((x) => x.host === h.name); return l ? l.date : ""; };
  if (S.hostSort === "name") list = list.slice().sort((a, b) => a.name.localeCompare(b.name));
  if (S.hostSort === "recent") list = list.slice().sort((a, b) => last(b).localeCompare(last(a)));
  if (S.hostSort === "type") list = list.slice().sort((a, b) => a.type.localeCompare(b.type) || a.name.localeCompare(b.name));
  return list;
}

function batchBarHTML() {
  const sel = selectedHostObjs();
  if (!sel.length) return `<div class="batch-bar" id="hostBatchBar" hidden></div>`;
  const termCount = sel.filter((h) => h.type === "ssh" || h.type === "local").length;
  return `<div class="batch-bar" id="hostBatchBar">
    <span class="bb-info"><span class="bb-count">${sel.length}</span> 已选主机</span>
    <span class="bb-sep"></span>
    <button class="btn sm primary" type="button" onclick="A.batchConnectHosts()">${I("plug", "sm")} 批量连接</button>
    ${termCount >= 2 ? `<button class="btn sm" type="button" onclick="A.batchOpenWorkspace()">${I("cols", "sm")} 分屏打开</button>` : ""}
    <button class="btn sm" type="button" onclick="A.batchGroupMenu(event)">${I("tag", "sm")} 移入分组</button>
    <button class="btn sm" type="button" onclick="A.batchDuplicateHosts()">${I("copy", "sm")} 批量复制</button>
    <button class="btn sm danger" type="button" onclick="A.batchDeleteHosts()">${I("trash", "sm")} 批量移除</button>
    <button class="icon-btn bb-close" type="button" title="取消选择 (Esc)" aria-label="取消选择" onclick="A.clearHostSelection()">${I("x", "sm")}</button>
  </div>`;
}

function selectedHostObjs() {
  if (!S.selectedHosts || !S.selectedHosts.length) return [];
  const valid = [];
  const nextIds = [];
  for (const id of S.selectedHosts) {
    const h = hostById(id);
    if (h) { valid.push(h); nextIds.push(id); }
  }
  if (nextIds.length !== S.selectedHosts.length) S.selectedHosts = nextIds;
  return valid;
}

function syncHostSelectionUI() {
  const set = new Set(S.selectedHosts);
  document.querySelectorAll(".host-card[data-host-id], .host-row[data-host-id]").forEach((el) => {
    el.classList.toggle("multi-selected", set.has(el.dataset.hostId));
  });
  const bar = $("#hostBatchBar");
  if (bar) {
    const tmp = document.createElement("div");
    tmp.innerHTML = batchBarHTML();
    const fresh = tmp.firstElementChild;
    if (fresh) bar.replaceWith(fresh);
  }
}

function hostsView() {
  const list = filteredHosts();
  const selSet = new Set(selectedHostObjs().map((h) => h.id));
  const tags = [["all", "全部"], ...S.groups.map((g) => [g, g]), ["tun", "SSH 隧道"]];
  return `<div class="quickbar"><div class="quickbar-inner">
      <input id="quickInput" placeholder="${quickPlaceholder}" autocomplete="off" spellcheck="false" value="${esc(S.filters.hosts)}" oninput="A.filt('hosts',this.value)" onkeydown="A.quickConnect(event)">
      <button class="kbd pal-kbd" onclick="A.palette()" title="全局命令面板">⌘K</button>
      <button class="btn sm" onclick="A.quickConnectBtn()">Connect</button></div></div>
    <div class="toolbar">
      <span class="btn-split"><button class="btn" onclick="A.newHostModal()">${I("plus")} New host</button><button class="btn" onclick="A.newHostMenu(event)">▾</button></span>
      <button class="btn ghost" onclick="A.toastInfo('串口终端为 P2 功能（FR-14）')">${I("plug")} Serial</button>
      <div class="spacer"></div>
      <select class="sortsel" name="sort" onchange="A.hostSortSet(this.value)" title="排序">
        <option value="manual" ${S.hostSort === "manual" ? "selected" : ""}>自定义顺序</option>
        <option value="name" ${S.hostSort === "name" ? "selected" : ""}>按名称</option>
        <option value="recent" ${S.hostSort === "recent" ? "selected" : ""}>按最近连接</option>
        <option value="type" ${S.hostSort === "type" ? "selected" : ""}>按协议</option></select>
      <div class="viewtoggle"><button class="icon-btn ${S.hostView === "grid" ? "on" : ""}" title="卡片视图" onclick="A.hostViewSet('grid')">${I("grid")}</button><button class="icon-btn ${S.hostView === "list" ? "on" : ""}" title="列表视图" onclick="A.hostViewSet('list')">${I("list")}</button></div>
    </div>
    <div class="chiprow">${tags.map(([id, lbl]) => `<button class="chip ${S.hostTag === id ? "on" : ""}" ${id !== "tun" ? `data-group-drop="${esc(id)}"` : ""} onclick="A.hostTagSet('${id}')">${lbl}</button>`).join("")}</div>
    <div class="scroll hosts-scroll"><div class="section-title">Hosts · ${list.length}<span class="host-hint">空白处拖选批量 · 单击详情 · 双击连接 · 右键菜单 · 长按拖拽</span></div>
    ${list.length === 0 ? `<div class="empty" style="padding:36px 0"><div class="e-ico">${I("search", "xl")}</div><div class="e-title">没有匹配的主机</div>
      <div class="e-sub">换个关键词或分组试试，也可以直接新建一台。</div>
      <div style="display:flex;gap:8px;margin-top:6px"><button class="btn sm" onclick="A.filt('hosts','');A.hostTagSet('all')">清除筛选</button><button class="btn sm primary" onclick="A.newHostModal()">New host</button></div></div>`
    : S.hostView === "grid" ? `<div class="card-grid">
      ${list.map((h) => `<div class="host-card ${selSet.has(h.id) ? "multi-selected" : ""}" data-host-id="${h.id}" ondblclick="A.hostCardDblClick('${h.id}')" onclick="A.hostCardClick('${h.id}',event)" oncontextmenu="A.hostContextMenu(event,'${h.id}')" title="单击详情 · 双击连接 · ⌘+单击/空白处拖选多选 · 右键菜单">
        <span class="host-sel-badge" aria-hidden="true">${I("check", "sm")}</span>
        <div class="os-ico ${h.os}">${osIco[h.os]}</div>
        <div style="min-width:0"><div class="h-name">${esc(h.name)}
          ${h.via ? '<span class="tag tun">SSH 隧道</span>' : ""}
          ${h.type === "local" ? '<span class="tag">本地</span>' : ""}</div>
        <div class="h-sub">${esc(h.sub || (h.user ? `${h.type}, ${h.user}` : `${h.type} · 连接时输入`))}${h.group ? ` · ${esc(h.group)}` : ""}</div></div>
        <span class="card-go" onclick="event.stopPropagation();A.openHost('${h.id}')" title="连接">${I("plug", "sm")}</span>
      </div>`).join("")}
    </div>` : `<table class="table">
      <tr><th style="width:34%">名称</th><th>用户</th><th>端口</th><th>协议</th><th>分组</th><th style="width:86px"></th></tr>
      ${list.map((h) => `<tr class="rowlink host-row ${selSet.has(h.id) ? "multi-selected" : ""}" data-host-id="${h.id}" ondblclick="A.hostCardDblClick('${h.id}')" onclick="A.hostCardClick('${h.id}',event)" oncontextmenu="A.hostContextMenu(event,'${h.id}')">
        <td><b><span class="os-ico ${h.os}" style="width:22px;height:22px;border-radius:6px;display:inline-flex;vertical-align:-6px;margin-right:8px">${osIco[h.os]}</span>${esc(h.name)}</b></td>
        <td>${esc(h.user || "—")}</td><td class="mono">${h.port || "—"}</td><td>${h.type.toUpperCase()}</td><td>${h.group ? `<span class="tag">${esc(h.group)}</span>` : "—"}</td>
        <td><button class="btn sm" onclick="event.stopPropagation();A.openHost('${h.id}')">连接</button></td></tr>`).join("")}
    </table>`}</div>
    ${batchBarHTML()}`;
}

function sessionTabs() { return S.tabs.filter((t) => ["term", "workspace", "connect", "remote"].includes(t.type)); }

function sessionState(t) {
  if (t.type === "connect") return "连接中…";
  if (t.type === "remote") return t.tunnelReady ? "远程桌面 · 隧道已建立" : "建立 SSH 隧道…";
  const s = t.sess || (t.panes && t.panes[0]);
  if (!s) return "";
  return s.ended ? "已结束" : s.busy ? "任务运行中" : t.type === "workspace" ? `2 分屏 · ${t.broadcast ? "Broadcast 开" : "独立输入"}` : "空闲 · 等待输入";
}

function sessionsView() {
  const list = sessionTabs();
  return `<div class="toolbar"><span class="btn-split"><button class="btn" onclick="A.openLocal()">${I("terminal")} Local 终端</button><button class="btn" onclick="A.openWorkspace()">${I("cols")} Workspace</button></span><div class="spacer"></div></div>
    <div class="scroll"><div class="section-title">会话</div>
    ${list.length === 0 ? `<div class="empty" style="padding:40px 0"><div class="e-ico">${I("terminal", "xl")}</div><div class="e-title">暂无会话</div>
      <div class="e-sub">从 Hosts 双击主机建立连接，或新建 Local 终端 / Workspace 分屏。</div></div>`
    : `<div class="card-grid">${list.map((t) => {
      const s = t.sess || (t.panes && t.panes[0]);
      const dot = s && s.shared ? "share" : t.dot;
      const osk = t.type === "remote" ? t.host.os : t.local ? "local" : "ubuntu";
      return `<div class="host-card" onclick="A.switchTab('${t.id}')">
        <div class="os-ico ${osk}">${osIco[osk]}</div>
        <div><div class="h-name">${esc(t.title)} ${dot ? `<span class="t-dot ${dot}" style="position:static;display:inline-block"></span>` : ""}
          ${s && s.shared ? '<span class="tag share-tag">共享中</span>' : ""}</div>
        <div class="h-sub">${sessionState(t)}</div></div></div>`;
    }).join("")}</div>`}</div>`;
}

function keychainView() {
  const q = S.filters.keys.trim().toLowerCase();
  const rows = S.keys.filter((k) => !q || `${k.name} ${k.type} ${k.fp}`.toLowerCase().includes(q));
  return `<div class="toolbar">
      <span class="btn-split"><button class="btn" onclick="A.newKeyModal()">${I("plus")} New key</button><button class="btn" onclick="A.keyMenu(event)">▾</button></span>
      <button class="btn ghost" onclick="A.toastInfo('证书导入（P1）')">${I("cert")} Certificate</button>
      <button class="btn ghost" onclick="A.toastInfo('Touch ID / 生物识别解锁已在 macOS 生效')">${I("fingerprint")} Touch ID</button>
      <button class="btn ghost" onclick="A.toastInfo('FIDO2 安全密钥（P1，libfido2）')">${I("fido")} FIDO2</button>
      <div class="spacer"></div><div class="field" style="width:220px"><input type="text" name="field" placeholder="搜索密钥…" value="${esc(S.filters.keys)}" oninput="A.filt('keys',this.value)"></div></div>
    <div class="scroll"><table class="table">
      <tr><th>名称</th><th>类型</th><th>指纹</th><th>生物识别</th><th>被引用</th><th style="width:92px"></th></tr>
      ${rows.length === 0 ? `<tr><td colspan="6" style="text-align:center;color:var(--text-3);padding:26px">无匹配密钥</td></tr>` : rows.map((k) => `<tr><td><b>${I("key")} ${esc(k.name)}</b></td><td>${k.type}</td><td class="mono">${k.fp}</td>
        <td>${k.bio ? '<span class="pill on"><span class="dot"></span>Touch ID</span>' : '<span class="pill off">关闭</span>'}</td><td>${k.used} 台主机</td>
        <td><button class="icon-btn" title="复制公钥" onclick="A.copyPub('${k.id}')">${I("link", "sm")}</button><button class="icon-btn del" title="删除密钥" onclick="A.delKey('${k.id}')">${I("trash", "sm")}</button></td></tr>`).join("")}
    </table>
    <div class="hintbox" style="margin-top:14px">私钥经 Secure Enclave / Android Keystore 包装加密存储，同步走端到端加密（FR-11），服务端零明文。</div></div>`;
}

function forwardingView() {
  const q = S.filters.fwd.trim().toLowerCase();
  const rows = S.forwards.filter((f) => !q || `${f.kind} ${f.bind} ${f.dest} ${f.via}`.toLowerCase().includes(q));
  return `<div class="toolbar"><span class="btn-split"><button class="btn" onclick="A.newForwardModal()">${I("plus")} New forwarding</button><button class="btn" onclick="A.fwdMenu(event)">▾</button></span>
      <div class="spacer"></div><div class="field" style="width:240px"><input type="text" name="field" placeholder="搜索监听 / 目标 / 主机…" value="${esc(S.filters.fwd)}" oninput="A.filt('fwd',this.value)"></div></div>
    <div class="scroll"><table class="table">
      <tr><th style="width:82px">类型</th><th style="width:20%">监听</th><th style="width:22%">目标</th><th>经由 SSH 主机</th><th style="width:88px">流量</th><th style="width:94px">状态</th><th style="width:104px"></th></tr>
      ${rows.length === 0 ? `<tr><td colspan="7" style="text-align:center;color:var(--text-3);padding:26px">无匹配规则</td></tr>` : rows.map((f) => `<tr><td><span class="tag">${f.kind}</span></td><td class="mono">${f.bind}</td><td class="mono">${f.dest}</td>
        <td>${f.via}</td><td>${f.traffic}</td>
        <td><span class="pill ${f.on ? "on" : "off"}"><span class="dot"></span>${f.on ? "监听中" : "已停止"}</span></td>
        <td style="overflow:visible"><div style="display:flex;align-items:center;justify-content:flex-end;gap:6px"><label class="switch"><input type="checkbox" name="opt" ${f.on ? "checked" : ""} onchange="A.toggleForward('${f.id}',this.checked)"><span class="sl"></span></label><button class="icon-btn del" title="删除规则" onclick="A.delForward('${f.id}')">${I("trash", "sm")}</button></div></td></tr>`).join("")}
    </table>
    <div class="hintbox" style="margin-top:14px">VNC / RDP 主机勾选「SSH 隧道」后会自动创建临时 Local 规则：本机随机端口 → 服务器回环 127.0.0.1:3389/5901，桌面会话关闭即拆除（FR-07）。</div></div>`;
}

function snippetsView() {
  const q = S.filters.snip.trim().toLowerCase();
  const rows = S.snippets.filter((s) => !q || `${s.title} ${s.body} ${s.scope}`.toLowerCase().includes(q));
  return `<div class="toolbar"><span class="btn-split"><button class="btn" onclick="A.newSnippetModal()">${I("plus")} New snippet</button><button class="btn" onclick="A.snipMenu(event)">▾</button></span>
      <button class="btn ghost" onclick="A.toastInfo('Shell History：基于 OSC 133 采集，默认不同步（隐私）')">${I("clock")} Shell History</button>
      <div class="spacer"></div><div class="field" style="width:220px"><input type="text" name="field" placeholder="搜索 Snippets…" value="${esc(S.filters.snip)}" oninput="A.filt('snip',this.value)"></div></div>
    <div class="scroll"><div class="list-plain">
      ${rows.length === 0 ? `<div class="empty" style="padding:30px 0"><div class="e-ico">${I("search", "xl")}</div><div class="e-title">无匹配 Snippet</div></div>` : rows.map((s) => `<div class="snippet-card" onclick="A.sendSnippet('${s.id}')" title="点击发送到当前终端">
        <div class="sc-title">${esc(s.title)} <span class="tag">${esc(s.scope)}</span><span class="spacer"></span>
          <button class="icon-btn" title="编辑" onclick="event.stopPropagation();A.editSnippet('${s.id}')">${I("wand", "sm")}</button>
          <button class="icon-btn del" title="删除" onclick="event.stopPropagation();A.delSnippet('${s.id}')">${I("trash", "sm")}</button></div>
        <div class="sc-code">${esc(s.body)}</div></div>`).join("")}
    </div></div>`;
}

function knownView() {
  return isAndroid() ? knownMobileView() : knownDesktopView();
}

function knownMobileView() {
  const q = S.filters.known.trim().toLowerCase();
  const rows = S.known.filter((k) => !q || `${k.host} ${k.kt} ${k.fp}`.toLowerCase().includes(q));
  return `<div class="toolbar"><button class="btn" onclick="A.importKnown()">${I("plus")} Import</button>
      <div class="field" style="flex:1;max-width:300px"><input type="text" name="field" placeholder="搜索主机 / 指纹…" value="${esc(S.filters.known)}" oninput="A.filt('known',this.value)"></div>
      <div class="spacer"></div></div>
    <div class="scroll"><table class="table">
      <tr><th>主机</th><th>密钥类型</th><th>指纹 (SHA256)</th><th>添加时间</th><th style="width:60px"></th></tr>
      ${rows.length === 0 ? `<tr><td colspan="5" style="text-align:center;color:var(--text-3);padding:26px">无匹配条目</td></tr>` : rows.map((k) => `<tr><td><b>${k.host}</b></td><td class="mono">${k.kt}</td><td class="mono">${k.fp}</td><td>${k.added}</td>
        <td><button class="icon-btn del" title="删除条目" onclick="A.delKnown('${k.id}')">${I("trash", "sm")}</button></td></tr>`).join("")}
    </table>
    <div class="hintbox" style="margin-top:14px">首次连接未知主机时会弹出指纹确认（TOFU）；指纹变更会红色告警并阻断连接，防中间人（FR-04）。</div></div>`;
}

function filteredKnownHosts() {
  const q = S.filters.known.trim().toLowerCase();
  const rows = S.known.filter((k) => !q || `${k.host} ${k.kt} ${k.fp} ${k.added}`.toLowerCase().includes(q));
  if (S.knownDateSort) rows.sort((a, b) => a.added.localeCompare(b.added) * (S.knownDateSort === "desc" ? -1 : 1));
  return rows;
}

function knownDesktopView() {
  const rows = filteredKnownHosts();
  const sortTitle = S.knownDateSort === "desc" ? "日期：最新优先" : S.knownDateSort === "asc" ? "日期：最早优先" : "按添加日期排序";
  return `<div class="toolbar known-toolbar"><button class="btn" onclick="A.importKnown()">Import</button>
      <div class="spacer"></div>
      ${S.knownSearchOpen ? `<div class="field known-search"><input id="knownSearch" type="text" data-filt="known" placeholder="搜索主机 / 指纹…" value="${esc(S.filters.known)}" oninput="A.filt('known',this.value)" onkeydown="A.knownSearchKey(event)"></div>` : ""}
      <div class="viewtoggle known-tools">
        <button class="icon-btn ${S.knownSearchOpen ? "on" : ""}" title="${S.knownSearchOpen ? "关闭搜索" : "搜索"}" aria-label="${S.knownSearchOpen ? "关闭搜索" : "搜索"}" onclick="A.knownSearchToggle()">${I("search")}</button>
        <button class="icon-btn ${S.knownView === "grid" ? "on" : ""}" title="${S.knownView === "grid" ? "切换列表视图" : "切换卡片视图"}" aria-label="${S.knownView === "grid" ? "切换列表视图" : "切换卡片视图"}" onclick="A.knownViewToggle()">${I(S.knownView === "grid" ? "grid" : "list")}</button>
        <button class="icon-btn ${S.knownDateSort ? "on" : ""}" title="${sortTitle}" aria-label="${sortTitle}" onclick="A.knownDateSort()">${I("calendar")}</button>
      </div></div>
    <div class="scroll known-scroll"><div class="section-title known-title">Known Hosts</div>
      ${rows.length === 0 ? `<div class="empty" style="padding:36px 0"><div class="e-ico">${I("search", "xl")}</div><div class="e-title">无匹配条目</div>
        <div class="e-sub">换个主机名或指纹关键词试试。</div><button class="btn sm" onclick="A.knownClearFilters()">清除筛选</button></div>`
      : S.knownView === "grid" ? `<div class="card-grid known-grid">
        ${rows.map((k) => `<div class="host-card known-card" onclick="A.knownDetail('${k.id}')" title="查看指纹详情">
          <div class="known-ico">${I("fingerprint")}</div><div class="h-name known-name">${esc(k.host)}</div>
          <button class="icon-btn known-del" title="删除条目" aria-label="删除 ${esc(k.host)}" onclick="event.stopPropagation();A.delKnown('${k.id}')">${I("trash", "sm")}</button>
        </div>`).join("")}
      </div>` : `<table class="table known-table">
        <tr><th style="width:28%">主机</th><th>密钥类型</th><th>指纹 (SHA256)</th><th>添加时间</th><th style="width:92px"></th></tr>
        ${rows.map((k) => `<tr class="rowlink" onclick="A.knownDetail('${k.id}')"><td><b><span class="known-list-ico">${I("fingerprint", "sm")}</span>${esc(k.host)}</b></td>
          <td class="mono">${k.kt}</td><td class="mono">${k.fp}</td><td>${k.added}</td>
          <td><button class="icon-btn" title="复制指纹" onclick="event.stopPropagation();A.copyText('${k.fp}',this)">${I("link", "sm")}</button><button class="icon-btn del" title="删除条目" onclick="event.stopPropagation();A.delKnown('${k.id}')">${I("trash", "sm")}</button></td></tr>`).join("")}
      </table>`}
    </div>`;
}

function logsView() {
  const q = S.filters.logs.trim().toLowerCase();
  let rows = S.logs.map((l, i) => ({ l, i })).filter(({ l }) => !q || `${l.host} ${l.user} ${l.proto} ${l.result}`.toLowerCase().includes(q));
  if (!S.logDesc) rows = rows.slice().reverse();
  return `<div class="toolbar"><div class="field" style="flex:1;max-width:420px"><input type="text" name="field" placeholder="按主机 / 用户 / 结果筛选…" value="${esc(S.filters.logs)}" oninput="A.filt('logs',this.value)"></div>
      <div class="spacer"></div><button class="btn" onclick="A.exportLogs()">${I("download")} 导出 CSV</button></div>
    <div class="scroll"><table class="table">
      <tr><th style="width:176px"><button class="th-sort" onclick="A.logSort()">Date ${S.logDesc ? "↓" : "↑"}</button></th><th style="width:12%">User</th><th>Host</th><th style="width:15%">协议</th><th style="width:104px">结果</th><th style="width:96px">时长</th></tr>
      ${rows.length === 0 ? `<tr><td colspan="6" style="text-align:center;color:var(--text-3);padding:26px">无匹配记录</td></tr>` : rows.map(({ l }) => `<tr><td class="mono">${l.date}</td><td>${l.user}</td><td><b>${l.host}</b></td><td>${l.proto}</td>
        <td><span class="pill ${l.result === "成功" ? "on" : "err"}">${l.result}</span></td><td>${l.dur}</td></tr>`).join("")}
    </table></div>`;
}

function sharedView() {
  const shared = [];
  S.tabs.forEach((t) => {
    (t.panes || [t.sess]).forEach((s) => { if (s && s.shared) shared.push({ t, s }); });
  });
  return `<div class="toolbar"><button class="btn" onclick="A.joinByCode()">${I("link")} 通过配对码加入</button><div class="spacer"></div></div>
    <div class="scroll">
      <div class="section-title">本机正在共享的会话</div>
      ${shared.length === 0 ? `<div class="empty" style="padding:40px 0"><div class="e-ico">${I("broadcast", "xl")}</div><div class="e-title">暂无共享会话</div>
        <div class="e-sub">悬停活动终端 Tab 或 Workspace pane，点击「共享」即可开启多端同屏（FR-12）。同账号其它设备会自动发现。</div></div>`
      : `<div class="card-grid">${shared.map(({ t, s }) => `<div class="host-card" onclick="A.switchTab('${t.id}')">
          <div class="os-ico ubuntu">${I("broadcast")}</div><div><div class="h-name">${esc(t.title)} <span class="tag share-tag">${s.shareMode === "collab" ? "可协作" : "只读"}</span></div>
          <div class="h-sub">${s.participants.length} 个参与者 · E2EE · Relay 零知识</div></div></div>`).join("")}</div>`}
      <div class="section-title" style="margin-top:22px">来自其它设备的共享（同账号自动发现）</div>
      <div class="card-grid"><div class="host-card" onclick="A.joinPeer()">
        <div class="os-ico local">${I("phone")}</div><div><div class="h-name">Pixel 8 · ssh nian@10.88.2.11</div><div class="h-sub">只读 · 3 分钟前开始 · 点击加入观看</div></div></div></div>
    </div>`;
}

function accountView() {
  if (S.loggedOut) return `<div class="scroll" style="padding-top:14px">
    <div class="panel" style="max-width:460px;margin:26px auto">
      <h4>${I("cloud")} 登录 Harbor 账号</h4>
      <div class="p-sub">登录后从云端拉取密文并在本地解密，恢复全部 Vault 与同步。</div>
      <div class="field"><label>邮箱</label><input type="text" name="field" value="nian@harbor.dev"></div>
      <div class="field" style="margin-top:10px"><label>主密码</label><input type="password" name="passphrase" placeholder="经 Argon2id 派生主密钥"></div>
      <div class="field" style="margin-top:10px"><label>TOTP 验证码</label><input type="text" name="field" placeholder="123 456"></div>
      <div style="margin-top:14px;display:flex;gap:9px"><button class="btn primary" onclick="A.login()">${I("lock", "sm")} 登录并同步</button><button class="btn" onclick="A.recoveryModal()">用恢复码恢复</button></div>
      <div class="hintbox" style="margin-top:12px">零知识架构：密码错误则无法解密 Vault，服务端不能帮你重置。</div>
    </div></div>`;
  return `<div class="scroll" style="padding-top:14px">
    <div class="e2ee-banner"><span class="lock">${I("lock", "xl")}</span><div><div class="t1">端到端加密同步已开启 — 服务端零知识</div>
      <div class="t2">主密钥由密码经 Argon2id 派生；Vault 数据在设备端用 XChaCha20-Poly1305 加密后才上传。服务端仅存密文，无法解密任何凭据。</div></div>
      <div style="margin-left:auto"><button class="btn sm" onclick="A.recoveryModal()">恢复码</button></div></div>
    <div class="acct-grid">
      <div class="panel"><h4>${I("user")} 账号</h4>
        <div class="device-row"><span class="avatar" style="width:34px;height:34px;font-size:14px">N</span>
          <div><div class="d-name">nian@harbor.dev</div><div class="d-sub">TOTP 两步验证已开启 · 上次同步 ${now()}</div></div>
          <span class="spacer"></span><button class="btn sm" onclick="A.logoutModal()">退出</button></div>
        <h4 style="margin-top:16px">${I("phone")} 已登录设备</h4>
        ${S.devices.map((d) => `<div class="device-row"><span class="d-ico">${I(d.ico, "lg")}</span>
          <div><div class="d-name">${esc(d.name)} ${d.current ? '<span class="tag">当前</span>' : ""}</div><div class="d-sub">${esc(d.sub)}</div></div>
          <span class="spacer"></span>${d.current ? "" : `<button class="btn sm danger" onclick="A.revokeDevice('${d.id}')">吊销</button>`}</div>`).join("")}
      </div>
      <div class="panel"><h4>${I("cloud")} 同步范围</h4><div class="p-sub">关闭 history 以外的项目默认同步；冲突采用版本向量 + LWW 合并，同字段冲突保留双版本供选择。</div>
        ${Object.entries({ hosts: "主机与分组", keys: "密钥与凭据（E2EE）", snippets: "Snippets", forwards: "端口转发规则", known: "Known Hosts", settings: "外观与设置", history: "Shell History（默认关）" }).map(([k, lbl]) =>
          `<div class="sync-row"><span>${lbl}</span><label class="switch green"><input type="checkbox" name="opt" ${S.sync[k] ? "checked" : ""} onchange="A.toggleSync('${k}',this.checked)"><span class="sl"></span></label></div>`).join("")}
        <div class="hintbox" style="margin-top:12px">新设备登录同账号后自动拉取密文并在本地解密。忘记密码可用 24 词恢复码恢复；两者皆无则数据不可恢复（零知识代价）。</div>
      </div>
    </div></div>`;
}

/* ---------- connect view ---------- */
function connectSplitBtn(tab, submitFn) {
  const open = !!tab.splitOpen;
  const noSavePrimary = !!tab.preferNoSave;
  const mainLabel = noSavePrimary ? "Continue" : "Continue &amp; Save";
  const mainSave = noSavePrimary ? "false" : "true";
  const altLabel = noSavePrimary ? "Continue &amp; Save" : "Continue";
  const altSave = noSavePrimary ? "true" : "false";
  return `<div class="split-btn-wrap ${open ? "open" : ""}" data-split-tab="${tab.id}">
    <div class="split-btn">
      <button class="split-main" type="button" onclick="${submitFn}('${tab.id}',${mainSave})">${mainLabel}</button>
      <button class="split-toggle" type="button" aria-haspopup="menu" aria-expanded="${open}" title="更多连接选项" onclick="event.stopPropagation();A.connToggleSplit('${tab.id}')">${I("chevDown", "sm")}</button>
    </div>
    <div class="split-menu" role="menu">
      <button class="split-item" type="button" role="menuitem" onclick="event.stopPropagation();${submitFn}('${tab.id}',${altSave})">${altLabel}</button>
    </div>
  </div>`;
}

function syncSplitMenu(tab) {
  if (!tab) return;
  document.querySelectorAll(`.split-btn-wrap[data-split-tab="${tab.id}"]`).forEach((wrap) => {
    wrap.classList.toggle("open", !!tab.splitOpen);
    const btn = wrap.querySelector(".split-toggle");
    if (btn) btn.setAttribute("aria-expanded", String(!!tab.splitOpen));
  });
}

function connectBodyHTML(tab) {
  const step = tab.authStep || "tcp";
  if (step === "username") {
    return `<div class="connect-body-in">
      <div class="float-field">
        <label for="connUserInput">Username</label>
        <input id="connUserInput" type="text" name="username" autocomplete="off" spellcheck="false" value="${esc(tab.authUser || "")}" oninput="A.connSetUser('${tab.id}',this.value)" onkeydown="if(event.key==='Enter'){event.preventDefault();A.connSubmitUser('${tab.id}',${!tab.preferNoSave})}">
      </div>
      <div class="connect-auth-actions">
        <button class="btn" type="button" onclick="A.closeTab('${tab.id}')">Close</button>
        <div class="connect-auth-right">
          <button class="btn" type="button" onclick="A.connEditHost('${tab.id}')">Edit</button>
          ${connectSplitBtn(tab, "A.connSubmitUser")}
        </div>
      </div>
    </div>`;
  }
  if (step === "tofu") {
    const fp = fakeFullFP(tab.host.name);
    return `<div class="connect-body-in connect-tofu">
      <div class="tofu-title">Are you sure you want to connect?</div>
      <div class="tofu-desc">The authenticity of <b>${esc(tab.host.name)}</b> can't be established.<br>ECDSA fingerprint is SHA256:</div>
      <div class="tofu-fp mono">${esc(fp)}</div>
      <div class="tofu-desc">Do you want to add it to the list of known hosts?</div>
      <div class="connect-auth-actions">
        <button class="btn" type="button" onclick="A.closeTab('${tab.id}')">Close</button>
        <div class="connect-auth-right">
          <button class="btn" type="button" onclick="A.connTofuDecision('${tab.id}',false)">Continue</button>
          <button class="btn primary" type="button" onclick="A.connTofuDecision('${tab.id}',true)">Add and continue</button>
        </div>
      </div>
    </div>`;
  }
  if (step === "auth") {
    const isRemote = tab.type === "remote";
    const isPass = isRemote || tab.authMethod !== "key";
    const isRetry = (tab.authAttempt || 1) > 1;
    const shakeCls = tab.authRetryShake ? "field-shake" : "";
    tab.authRetryShake = false;
    return `<div class="connect-body-in">
      ${!isRetry && !isRemote ? `<div class="auth-seg" role="tablist" aria-label="认证方式">
        <button class="auth-seg-btn ${isPass ? "active" : ""}" type="button" role="tab" aria-selected="${isPass}" onclick="A.connSetMethod('${tab.id}','password')">${I("lock", "sm")} Password</button>
        <button class="auth-seg-btn ${!isPass ? "active" : ""}" type="button" role="tab" aria-selected="${!isPass}" onclick="A.connSetMethod('${tab.id}','key')">${I("key", "sm")} Public Key</button>
      </div>` : ""}
      ${isPass ? `<div class="float-field has-eye ${shakeCls} ${isRetry ? "is-retry" : ""}">
        <label for="connPassInput">Password:</label>
        <input id="connPassInput" type="${tab.authPassVisible ? "text" : "password"}" name="password" autocomplete="current-password" placeholder="${isRetry ? `密码错误，请重试（第 ${tab.authAttempt}/3 次）` : "输入密码（输入 wrong 可测试重试动画）"}" value="${esc(tab.authPass || "")}" oninput="A.connSetPass('${tab.id}',this.value)" onkeydown="if(event.key==='Enter'){event.preventDefault();A.connSubmitAuth('${tab.id}',${!tab.preferNoSave})}">
        <button class="float-eye" type="button" aria-label="${tab.authPassVisible ? "隐藏密码" : "显示密码"}" onclick="A.connTogglePass('${tab.id}')">${I(tab.authPassVisible ? "eye" : "eyeOff", "sm")}</button>
      </div>` : `<div class="float-field">
        <label for="connKeySelect">Public Key:</label>
        <select id="connKeySelect" name="key" onchange="A.connSetKey('${tab.id}',this.value)">
          ${S.keys.map((k) => `<option value="${k.id}" ${tab.authKeyId === k.id ? "selected" : ""}>${esc(k.name)} · ${esc(k.type)}${k.bio ? " (生物识别)" : ""}</option>`).join("")}
        </select>
      </div>`}
      <div class="connect-auth-actions">
        <button class="btn" type="button" onclick="A.closeTab('${tab.id}')">Close</button>
        <div class="connect-auth-right">
          ${connectSplitBtn(tab, "A.connSubmitAuth")}
        </div>
      </div>
    </div>`;
  }
  if (step === "failed") {
    const isRemote = tab.type === "remote";
    return `<div class="connect-body-in">
      <div class="conn-err-title">Connection failed with connection msg</div>
      <div class="connect-auth-actions" style="margin-top:16px">
        <div class="connect-auth-right">
          <button class="btn" type="button" onclick="A.closeTab('${tab.id}')">Close</button>
          <button class="btn" type="button" onclick="A.connEditHost('${tab.id}')">Edit host</button>
          ${isRemote ? `<button class="btn" type="button" onclick="A.remoteSettings('${tab.id}')">显示与转发</button>` : ""}
        </div>
        <button class="btn primary" type="button" onclick="A.connStartOver('${tab.id}')">Start over</button>
      </div>
    </div>`;
  }
  return `<div class="connect-actions">
    <button class="btn" type="button" onclick="A.closeTab('${tab.id}')">Close</button>
  </div>`;
}

function connectView(tab) {
  const lines = tab.connLines || [];
  const model = computeConnectStepper(tab);
  const showLogBtn = tab.authStep !== "username";
  const logHidden = tab.hideLog || !showLogBtn;
  const isRemote = tab.type === "remote";
  const subText = isRemote
    ? `${tab.host.type.toUpperCase()} · ${tab.via ? "经由 SSH 隧道" : `${tab.host.addr || tab.host.name}:${tab.host.port}`}`
    : `SSH ${tab.host.name}:${tab.host.port}`;
  return `<div class="connect-wrap">
    <div class="connect-panel connect-auth-panel">
      <div class="connect-head connect-enter">
        <div class="os-ico ${tab.host.os}">${osIco[tab.host.os] || osIco.unsaved}</div>
        <div class="connect-identity">
          <div class="h-name">${esc(tab.host.name)}</div>
          <div class="h-sub">${esc(subText)}</div>
        </div>
        <button class="btn sm conn-log-toggle" id="connLogToggle" type="button" ${showLogBtn ? "" : "hidden"} onclick="A.connHideLog('${tab.id}')">${tab.hideLog ? "Show logs" : "Hide logs"}</button>
      </div>
      <div class="connect-stepper ${model.error ? "is-error" : ""} ${model.working ? "is-working" : ""} connect-enter" id="connectStepper" data-node-count="${model.nodes.length}" style="--enter-delay:.04s">
        <div class="connect-stepper-track"><div class="connect-stepper-fill" style="width:${model.fillPct}%"></div></div>
        ${model.nodes.map((n, idx) => `<div class="connect-step-node ${n.state}${n.pulse ? " pulsing" : ""}${n.pop ? " node-pop" : ""}" data-node-key="${n.key}" data-icon="${n.icon}" style="--err-delay:${idx * 45}ms" title="${esc(n.title)}">${I(n.icon, "sm")}</div>`).join("")}
      </div>
      <div id="connectBody">${connectBodyHTML(tab)}</div>
      <div class="connect-log" id="connectLog" ${logHidden ? "hidden" : ""}>${lines.map((l) => `<div>${I(l.ico || "user", "sm")} <span>${esc(l.text || l)}</span></div>`).join("")}</div>
    </div>
  </div>`;
}

function updateConnectLog(tab) {
  const log = $("#connectLog");
  const toggle = $("#connLogToggle");
  if (toggle) toggle.textContent = tab.hideLog ? "Show logs" : "Hide logs";
  if (!log) return;
  log.hidden = tab.hideLog || tab.authStep === "username";
  if (!log.hidden) log.innerHTML = (tab.connLines || []).map((l) => `<div>${I(l.ico || "user", "sm")} <span>${esc(l.text || l)}</span></div>`).join("");
}

/* ---------- terminal view ---------- */
const sshNotices = new WeakMap();
function recoveryHTML(sess) {
  const state = sshNotices.get(sess);
  if (!state || sess.ended) return "";
  const button = (action, label, attrs = "") => `<button type="button" class="btn sm" ${attrs} onclick="event.stopPropagation();A.recoveryAction('${sess.id}','${action}')">${label}</button>`;
  const count = state.count ? `已缓冲 ${state.count} 项输入` : "";
  if (state.failed) return `<div class="ssh-notice failed" role="alert">
    <span>主机不可达或超时 · 检查网络或稍后重试。</span>
    ${button("retry","重新连接")}${button("details","技术详情")}
    ${button("close",I("x","sm"),'aria-label="关闭" title="关闭"')}</div>`;
  if (state.folded) return `<div class="ssh-notice folded">${button("expand",count)}</div>`;
  return `<div class="ssh-notice ${state.connected ? "" : "offline"}" role="status">
    <span>${state.connected ? "标准 SSH 已重连到新 Shell。" : "连接已断开，输入仅保存在本机。"} ${count}</span>
    ${count ? button("send","发送缓冲输入",state.connected ? "" : "disabled") + button("discard","丢弃") : ""}
    ${button("help","会话恢复说明")}${button("close",I("x","sm"),'aria-label="关闭" title="关闭"')}</div>`;
}
function updateRecovery(sess, state) {
  const old = sshNotices.get(sess);
  clearTimeout(old?.timer);
  if (state) sshNotices.set(sess,state);
  else sshNotices.delete(sess);
  const scroll = sessEl(sess);
  if (scroll?.previousElementSibling?.classList.contains("ssh-notice")) scroll.previousElementSibling.remove();
  if (!state) return;
  scroll?.insertAdjacentHTML("beforebegin", recoveryHTML(sess));
  if (state.connected && !state.count) state.timer = setTimeout(() => updateRecovery(sess,null),3000);
}
function termBody(sess) {
  return `${recoveryHTML(sess)}<div class="term-scroll" data-sess="${sess.id}" onclick="A.termClick(event,'${sess.id}')">
    ${sess.lines.map((l) => `<div class="term-line ${l.cls}">${renderTermLineHTML(l, sess.id)}</div>`).join("")}
    <div class="term-inputline" style="display:${sess.busy || sess.ended || sess.readonly ? "none" : "flex"}">
      <span class="term-prompt">${esc(sess.prompt)}</span><input class="term-input" name="cmd" aria-label="终端命令输入" spellcheck="false" autocomplete="off">
    </div></div>`;
}

const AGENT_CLI_BINS = { claude: "claude", codex: "codex", kiro: "kiro", agy: "agy", "agy-cli": "agy", gemini: "gemini" };

function sessionActiveAgentCli(sess) {
  if (!sess || sess.ended || sess.picking) return "";
  const tag = String(sess.runningCliTag || "").trim().toLowerCase();
  if (!tag) return "";
  return AGENT_CLI_BINS[tag] || (typeof CLI_ENGINES !== "undefined" && CLI_ENGINES.some((e) => e.id === tag) ? tag : "");
}

function tabHasActiveAgentCli(tab) {
  if (!tab) return false;
  if (tab.type === "term") return !!sessionActiveAgentCli(tab.sess);
  if (tab.type === "workspace") return (tab.panes || []).some((p) => !!sessionActiveAgentCli(p));
  return false;
}

function syncSessionPromptAndStatus(sess) {
  if (!sess) return;
  const wrap = sessEl(sess);
  const pr = wrap?.querySelector(".term-prompt");
  if (pr) pr.textContent = sess.prompt;
  const tab = tabById(sess.tabId);
  if (!tab) return;
  const view = document.querySelector(`[data-term-tab="${tab.id}"]`);
  const oldStatus = view?.querySelector(":scope > .term-status");
  if (!oldStatus) return;
  const html = tab.type === "term" ? termStatus(tab.sess) : tab.type === "workspace" ? workspaceStatus(tab) : "";
  if (html) oldStatus.outerHTML = html;
}

function termStatus(sess) {
  const activeCli = sessionActiveAgentCli(sess);
  const cliName = activeCli ? cliEngineById(activeCli).name : "";
  return `<div class="term-status" data-status="${sess.id}">
    ${sess.ended ? `<span class="warn">● 会话已结束</span>` : `<span class="ok">● 已连接</span>`}
    <span>xterm-256color</span><span>UTF-8</span>
    ${!sess.local && !sess.ended && !sess.readonly ? `<button class="ws-bc-btn" onclick="A.recoveryDemo(event,'${sess.id}')">重连演示</button>` : ""}
    ${activeCli && !sess.readonly ? `<button class="ws-bc-btn" type="button" data-promote-mesh title="检测到当前终端正在运行 ${esc(cliName)}，保留运行中进程直接开启多 Agent 协作" onclick="A.promoteTermToMesh('${sess.tabId}')">${I("nodes", "sm")} 开启 Agent 协作</button>` : ""}
    ${sess.shared ? `<span style="color:#6cb8ff">${I("broadcast", "sm")} 共享中 · ${sess.participants.length} 人</span>` : ""}
    <span style="margin-left:auto">cat notes.md 预览 Markdown · scrollback 10,000 行</span></div>`;
}

const tools = { open: false, page: "snippets", query: "" };
const toolPages = [["snippets","braces","代码片段"], ["history","clock","命令历史"], ["theme","palette","终端外观"]];
// Preview only. Keep file history separate from the terminal's up-arrow buffer.
const historyAccess = new WeakSet();
function historyFile(sess) {
  return sess.local ? "~/.zsh_history" : "~/.bash_history";
}
function toolHistory(sess) {
  const current = sess?.hist || [];
  if (!historyAccess.has(sess)) return current;
  const sample = sess.local
    ? ["brew list", "git branch", "ls ~/Projects", "npm run build"]
    : ["uname -a", "free -h", "systemctl status nginx", "docker compose ls", "ls /var/log"];
  return [...sample.filter(cmd => !current.includes(cmd)), ...current];
}
function toggleHistoryAccess(sess) {
  if (!sess || sess.ended || sess.picking) return;
  if (historyAccess.delete(sess)) return renderTools();
  const target = sess.local ? "本机 · nian" : [sess.host.user, sess.host.name].filter(Boolean).join("@");
  modal(`<div class="modal" style="width:min(400px,92%)" role="dialog" aria-labelledby="historyTitle">
    <div class="modal-head"><h3 id="historyTitle">允许读取 Shell 历史？</h3>
    <button class="modal-x" onclick="A.closeModal()" aria-label="关闭">${I("x","sm")}</button></div>
    <div class="modal-body"><strong>${esc(target)}</strong><code>${historyFile(sess)}</code>
    <div style="color:var(--text-2);line-height:1.65">历史命令可能包含敏感信息。仅本次会话可见，不同步，可随时撤销。</div>
    <small>原型使用示例数据，不会访问文件。</small></div>
    <div class="modal-foot"><button class="btn" onclick="A.closeModal()">取消</button>
    <button class="btn primary" id="allowHistory">仅本次允许</button></div></div>`);
  $("#allowHistory").onclick = () => {
    closeModal();
    if (sess !== toolsSession() || sess.ended || sess.picking) return;
    historyAccess.add(sess);
    renderTools();
  };
}
function toolsSession() {
  const t = tabById(S.activeTab);
  return t?.sess || t?.panes?.[t.focused];
}

function renderTools() {
  const tab = tabById(S.activeTab);
  const toggle = $("#toolsToggle");
  const available = ["term","workspace"].includes(tab?.type) && !tab.peer && !$("#appBody .is-work-canvas");
  toggle.hidden = !available;
  toggle.innerHTML = I("panel");
  toggle.setAttribute("aria-expanded", String(available && tools.open));
  toggle.onclick = () => {
    tools.open = !tools.open;
    renderTools();
    focusTerminal();
  };
  $("#termTools")?.remove();
  if (!available || !tools.open) return;
  const panel = document.createElement("aside");
  panel.id = "termTools";
  panel.className = "term-view";
  panel.setAttribute("aria-label","终端工具");
  const history = tools.page === "history";
  const theme = tools.page === "theme";
  const sess = toolsSession();
  const allowed = historyAccess.has(sess);
  const accessLabel = allowed ? "撤销 Shell 历史授权" : "授权读取 Shell 历史";
  panel.innerHTML = `<nav aria-label="终端工具">${toolPages.map(([key,icon,title]) =>
    `<button data-page="${key}" aria-label="${title}" title="${title}" aria-pressed="${key === tools.page}">${I(icon)}</button>`).join("")}
    <button data-action="close" title="收起工具栏" aria-label="收起工具栏">${I("x","sm")}</button></nav>
    ${theme ? "" : `<div class="tool-search"><label>${I("search","sm")}<input type="search" value="${esc(tools.query)}" placeholder="搜索${history ? "命令历史" : "代码片段"}"></label>
    ${history ? `<button data-action="access" aria-label="${accessLabel}" title="${accessLabel}" aria-pressed="${allowed}" ${!sess || sess.ended || sess.picking ? "disabled" : ""}>${I(allowed ? "shield" : "lock")}</button>` : `<button data-action="new" title="新建代码片段">${I("plus")}</button>`}</div>`}
    <div class="tool-list"></div>`;
  $("#appBody").append(panel);
  const input = panel.querySelector("input");
  if (input) input.oninput = () => { tools.query = input.value; updateToolRows(); };
  panel.onclick = toolClick;
  panel.onchange = e => {
    if (e.target.matches("select")) { S.prefs.font = e.target.value; applyPrefs(); }
  };
  updateToolRows();
}

function updateToolRows() {
  const list = $("#termTools .tool-list");
  if (!list) return;
  if (tools.page === "theme") {
    list.innerHTML = `<div class="tool-font"><select aria-label="终端字体">${Object.entries(TERM_FONTS).map(([key,f]) =>
      `<option value="${key}" ${key === S.prefs.font ? "selected" : ""}>${f.label.split(/（| \/ /)[0]}</option>`).join("")}</select>
      <button title="减小字号" data-delta="-1">${I("minus","sm")}</button>${S.prefs.fs}<button title="增大字号" data-delta="1">${I("plus","sm")}</button></div>
      <h4>终端主题 · 全部会话</h4>${THEMES.map(([key,title,tag]) => {
        const m = THEME_META[key], chosen = key === S.prefs.theme;
        return `<button class="tool-theme" data-theme="${key}" aria-pressed="${chosen}">
          <code style="background:${m.bg};color:${m.fg}"><b style="color:${m.green}">$</b> ls<br><span style="color:${m.dim}">src/</span> app</code>
          <span>${title}<small>${tag}</small></span>${chosen ? I("check") : ""}</button>`;
      }).join("")}`;
    return;
  }
  const sess = toolsSession();
  const history = tools.page === "history";
  const rows = history ? toolHistory(sess).map(body => ({body})) : S.snippets;
  const match = tools.query.toLowerCase().trim();
  const html = rows.map(({title,body},i) => {
    if (!((title || "") + " " + body).toLowerCase().includes(match)) return "";
    return `<div class="tool-row" data-row="${i}">
      <button data-action="fill" title="填入终端 · ${esc(body)}">${history ? "" : `<strong>${esc(title)}</strong>`}<code>${esc(body)}</code></button>
      <button data-action="${history ? "copy" : "edit"}" title="${history ? "复制" : "编辑"}">${I(history ? "copy" : "wand","sm")}</button>
      <button data-action="${history ? "save" : "run"}" title="${history ? "保存为片段" : "发送并执行"}">${I(history ? "braces" : "play","sm")}</button></div>`;
  });
  const group = (label, items) => {
    const visible = items.filter(Boolean);
    return visible.length ? `<h4>${label}<span>${visible.length}</span></h4>${visible.join("")}` : "";
  };
  const split = rows.length - (sess?.hist?.length || 0);
  const content = history
    ? group("当前会话", html.slice(split).reverse()) +
      (historyAccess.has(sess) ? group(historyFile(sess), html.slice(0, split).reverse()) : "")
    : group("代码片段", html);
  list.innerHTML = content || `<p>${match ? "无匹配结果" : history ? "暂无命令历史" : "暂无代码片段"}</p>`;
}

function toolClick(e) {
  const btn = e.target.closest("button");
  if (!btn) return;
  const {page, action, theme, delta} = btn.dataset;
  if (page) { tools.page = page; tools.query = ""; return renderTools(); }
  if (action === "close") return $("#toolsToggle").click();
  if (theme || delta) {
    if (theme) S.prefs.theme = theme;
    else S.prefs.fs = Math.min(20, Math.max(10, Number(S.prefs.fs) + Number(delta)));
    applyPrefs();
    return updateToolRows();
  }
  if (action === "new") return A.newSnippetModal();
  if (action === "access") return toggleHistoryAccess(toolsSession());
  const i = Number(btn.closest("[data-row]").dataset.row);
  const sess = toolsSession();
  const tab = tabById(S.activeTab);
  const snippet = S.snippets[i];
  const body = tools.page === "history" ? toolHistory(sess)[i] : snippet.body;
  if (action === "edit") return A.editSnippet(snippet.id);
  if (action === "copy") return copyText(body);
  if (action === "save") {
    A.newSnippetModal();
    $("#nsBody").value = body;
    return;
  }
  if (!sess || sess.picking || sess.ended || sess.busy) return toastInfo("当前终端不可输入");
  const targets = tab.broadcast && !sess.broadcastMuted ? workspaceBroadcastTargets(tab) : [sess];
  if (targets.length > 1 && !confirm(`向 ${targets.length} 个分屏${action === "run" ? "发送并执行" : "填入"}这条命令？`)) return;
  if (action === "run") {
    if (targets.length === 1) return A.sendSnippet(snippet.id);
    let cmd = body;
    for (const token of new Set(body.match(/\{\{\w+\}\}/g))) {
      const value = prompt(token);
      if (value === null) return;
      cmd = cmd.replaceAll(token, () => value);
    }
    targets.forEach(s => { if (!s.busy) runCommand(s, cmd); });
  } else {
    const input = sessEl(sess)?.querySelector(".term-input");
    if (!input) return;
    input.value = body;
    mirrorBroadcastInput(sess, body);
  }
  focusTerminal();
}

function termView(tab, entering = false) {
  const peer = tab.peer ? `<div class="peer-banner">${I("phone", "sm")} 正在观看 Pixel 8 的会话 · 只读 · E2EE Relay<span class="spacer"></span><button class="tbtn" onclick="A.closeTab('${tab.id}')">离开</button></div>` : "";
  const lazy = lazyRestoreBarHTML(tab);
  return `<div class="term-view ${entering ? "view-enter" : ""}" data-term-tab="${tab.id}">${peer}${lazy}${mdPillHTML(tab.sess)}${termBody(tab.sess)}${termStatus(tab.sess)}${mdDrawerHTML(tab)}${fileDropOverlayHTML(tab, null)}${dropXferPillHTML(tab, null)}</div>`;
}

function workspaceBroadcastTargets(tab) {
  if (!tab || tab.type !== "workspace" || !tab.broadcast) return [];
  return tab.panes.filter((p) => !p.picking && !p.broadcastMuted && !p.ended);
}

function paneHostPickerHTML(tab, p, i) {
  const targets = [
    { id: "h4", name: "Local · zsh", sub: "本机终端", os: "local", ico: osIco.local },
    ...S.hosts.filter((h) => h.type === "ssh").map((h) => ({ id: h.id, name: h.name, sub: `ssh · ${h.user || "连接时输入"}`, os: h.os, ico: osIco[h.os] })),
  ];
  return `<div class="pane-picker" onclick="event.stopPropagation()">
    <div class="pp-title">选择要连接到此分屏的主机</div>
    <div class="pp-list">
      ${targets.map((t) => `<button type="button" class="pp-item" onclick="A.pickPaneHost('${tab.id}',${i},'${t.id}')">
        <span class="os-ico ${t.os}" style="width:24px;height:24px;border-radius:6px">${t.ico}</span>
        <span class="pp-meta"><b>${esc(t.name)}</b><small>${esc(t.sub)}</small></span>
      </button>`).join("")}
    </div>
  </div>`;
}

function renderWorkspacePane(tab, p, i) {
  const bcActive = tab.broadcast && !p.picking && !p.broadcastMuted && !p.ended;
  const bcMuted = tab.broadcast && !p.picking && !!p.broadcastMuted;
  const meshOn = !!(tab.mesh && tab.mesh.enabled && !p.picking);
  const ag = meshOn ? ensurePaneAgent(p, i) : null;
  const engShort = ag ? cliEngineById(ag.engine).name.replace(" CLI", "").replace(" Code", "") : "";
  const pending = meshOn && tab.mesh.pending && tab.mesh.pending[p.id];
  const backupPane = meshOn ? findStandbyFor(tab, ag.id) : null;
  const pState = p.blocked ? "blocked" : (p.busy || p.stalled) ? "busy" : "idle";
  const pStateTip = p.blocked ? "等待确认 (blocked)" : p.stalled ? "进度受阻 (stalled)" : p.busy ? "执行中 (working)" : "空闲就绪 (idle)";
  const hostTitle = p.picking ? "新建分屏 · 选择主机" : (p.local ? "Local · zsh" : `${p.host.name} · ssh, ${p.host.user || "root"}`);
  const headIcon = p.picking ? I("plus", "sm") : (p.local ? I("terminal", "sm") : I("ubuntu", "sm"));
  return `<div class="pane ${tab.focused === i ? "focused" : ""} ${bcActive ? "broadcast" : ""} ${bcMuted ? "broadcast-muted" : ""} ${p.blocked ? "mesh-blocked" : (pending || p.stalled) ? "mesh-awaiting" : ""}" data-pane-idx="${i}" data-pane-id="${p.id}" data-ws-tab="${tab.id}" style="--pane-index:${i}" onclick="A.focusPane('${tab.id}',${i})">
    <div class="pane-head" title="${meshOn ? "拖动标题栏可调整分屏位置，或拖回左侧编队树最小化" : "拖动标题栏可调整分屏位置，拖到顶部标签栏可移出为独立 Tab"}">
      ${meshOn ? `<button class="pane-role-btn role-${ag.stance || "peer"}" type="button" title="点击配置 @${esc(ag.id)}（${esc(ag.cliLabel)} · ${esc(ag.cwd)}${ag.bridge === "ssh-r" ? " · SSH -R" : ""}）" onclick="event.stopPropagation();A.meshAgentModal('${tab.id}',${i})"><span class="pane-idle-dot ${pState}" title="${pStateTip}"></span>@${esc(ag.id)}</button>
      <span class="pane-model-tag" title="${esc(ag.cliLabel)} · ${esc(ag.cwd)}${ag.bridge === "ssh-r" ? " · SSH -R" : ""}">${esc(engShort)}${ag.roleTitle ? ` · ${esc(ag.roleTitle)}` : ""}</span>` : `<span class="ph-title">${headIcon} ${esc(hostTitle)}</span>`}
      ${meshOn && backupPane ? `<button class="pane-standby-btn ${p.stalled ? "urgent" : ""}" type="button" title="平时待命不占分屏；点击立即由替补 @${esc(backupPane.agent.id)}（${esc(backupPane.agent.cliLabel)}）原位接棒继续" onclick="event.stopPropagation();A.meshSwapStandby('${tab.id}','${esc(ag.id)}','${esc(backupPane.agent.id)}')">${p.stalled ? `${I("bolt", "sm")} 切替补 @` : "备:@"}${esc(backupPane.agent.id)}</button>` : ""}
      ${meshOn && !backupPane && ag.replacedId ? `<button class="pane-standby-btn" type="button" title="当前由替补接棒运行，点击可切回原角色 @${esc(ag.replacedId)}" onclick="event.stopPropagation();A.meshSwapStandby('${tab.id}','${esc(ag.id)}','${esc(ag.replacedId)}')">接棒 @${esc(ag.replacedId)}</button>` : ""}
      ${meshOn && p.blocked ? `<button class="pane-blocked-btn" type="button" title="检测到终端卡在交互确认提示 (blocked)，点击立即放行 (y)" onclick="event.stopPropagation();A.meshUnblockPane('${tab.id}',${i})">等待确认 (y/N)</button>` : ""}
      ${!p.blocked && !p.stalled && pending ? `<button class="pane-handoff-btn" type="button" title="PTY 空闲就绪 (idle) · 点击向此终端写入极短 PTY 提示句（长内容走 /tmp/harbor-board/ 文件读取）" onclick="event.stopPropagation();A.meshWakePane('${tab.id}',${i})">${I("bolt", "sm")} ${esc(pending.label || "唤醒回应")}</button>` : ""}
      ${tab.broadcast && !p.picking ? `<button class="bc-pill ${p.broadcastMuted ? "muted" : "on"}" type="button" title="${p.broadcastMuted ? "点击恢复接收键盘广播" : "点击排除此分屏（不接收广播）"}" onclick="event.stopPropagation();A.togglePaneBroadcast('${tab.id}',${i})">${p.broadcastMuted ? "已排除" : "● 广播中"}</button>` : ""}
      <span class="spacer"></span>
      <span class="pane-act-group ${meshOn ? "has-win-ctl" : ""}">
        ${!p.picking ? `<button class="pane-act ${p.shared ? "share-on" : ""}" type="button" title="共享 Console" aria-label="共享 Console" onclick="event.stopPropagation();A.openShareModal('${tab.id}')">${I("broadcast", "sm")}</button>
        <button class="pane-act ${p.watch ? "on" : ""}" type="button" title="会话监控" aria-label="会话监控" onclick="event.stopPropagation();A.watchModal('${p.id}','${tab.id}')">${I("eye", "sm")}</button>
        ${p.ended ? `<button class="pane-act" type="button" title="重新连接" aria-label="重新连接" onclick="event.stopPropagation();A.reconnectPane('${tab.id}',${i})">${I("refresh", "sm")}</button>` : ""}` : ""}
        ${!meshOn && tab.panes.length > 1 ? `<button class="pane-act pane-act-close" type="button" title="关闭此分屏" aria-label="关闭此分屏" onclick="event.stopPropagation();A.closePane('${tab.id}',${i})">${I("x", "sm")}</button>` : ""}
      </span>
      ${meshOn ? `<span class="pane-win-ctl">
        <button class="pane-act pane-act-min" type="button" title="最小化到左侧编队树（Agent 继续在后台运行）" aria-label="最小化到左侧" onclick="event.stopPropagation();A.meshMinimizePane('${tab.id}','${p.id}')">${I("minus", "sm")}</button>
        <button class="pane-act pane-act-close" type="button" title="退出并删除此 Agent" aria-label="退出并删除 Agent" onclick="event.stopPropagation();A.meshDeleteAgent('${tab.id}','${p.id}')">${I("x", "sm")}</button>
      </span>` : ""}
    </div>
    ${!p.picking ? mdPillHTML(p) : ""}
    ${p.picking ? paneHostPickerHTML(tab, p, i) : `${termBody(p)}${fileDropOverlayHTML(tab, p.id)}${dropXferPillHTML(tab, p.id)}`}
  </div>`;
}

function renderSplitNode(tab, node) {
  if (!node) return "";
  if (node.type === "leaf") {
    const idx = tab.panes.findIndex((p) => p.id === node.paneId);
    if (idx < 0) return "";
    return renderWorkspacePane(tab, tab.panes[idx], idx);
  }
  const pctA = Math.round((node.ratio || 0.5) * 1000) / 10;
  const pctB = Math.round((100 - pctA) * 10) / 10;
  return `<div class="split-group split-${node.dir}" data-split-id="${node.id}">
    <div class="split-child" style="flex: 0 0 calc(${pctA}% - 3px)">${renderSplitNode(tab, node.a)}</div>
    <div class="split-resizer ${node.dir}" data-resize-tab="${tab.id}" data-resize-split="${node.id}" data-resize-dir="${node.dir}" title="拖动调整分屏比例 · 双击恢复 50%" ondblclick="A.resetSplitRatio('${tab.id}','${node.id}')"></div>
    <div class="split-child" style="flex: 0 0 calc(${pctB}% - 3px)">${renderSplitNode(tab, node.b)}</div>
  </div>`;
}

function workspaceStatus(tab) {
  const focused = tab.panes[tab.focused] || tab.panes[0];
  const liveCount = tab.panes.filter((p) => !p.picking && !p.ended && !(p.agent && p.agent.standby)).length;
  const standbyCount = tab.panes.filter((p) => !p.picking && p.agent && p.agent.standby).length;
  const visCount = visibleWorkspacePanes(tab).length;
  const bcCount = workspaceBroadcastTargets(tab).length;
  const meshOn = !!(tab.mesh && tab.mesh.enabled);
  const showMeshBtn = meshOn || tabHasActiveAgentCli(tab);
  return `<div class="term-status ws-status" data-status="${focused ? focused.id : ""}">
    <button class="ws-bc-btn ${tab.broadcast ? "on" : ""}" type="button" title="切换键盘输入广播 (⌘⇧B)" onclick="A.toggleBroadcast('${tab.id}')">
      ${I("broadcast", "sm")} ${tab.broadcast ? `键盘广播中 · ${bcCount}/${liveCount} 屏` : "键盘广播：关"}
    </button>
    ${showMeshBtn ? `<button class="ws-bc-btn ${meshOn ? "on" : ""}" type="button" title="开启或关闭 Workspace 异构多 Agent 协作模式（FR-23，仅在检测到受支持 Agent CLI 或已开启协作时显示）" onclick="A.toggleWorkspaceMesh('${tab.id}')">
      ${I("nodes", "sm")} ${meshOn ? "Agent 协作：开" : "Agent 协作：关"}
    </button>` : ""}
    ${meshOn ? "" : `<span class="ws-sep"></span>
    <span class="ws-presets">
      <button class="ws-mini-btn" type="button" title="向右分屏 (⌘D)" onclick="A.splitPane('${tab.id}',${tab.focused},'h')">${I("cols", "sm")} 向右分屏</button>
      <button class="ws-mini-btn" type="button" title="向下分屏 (⌘⇧D)" onclick="A.splitPane('${tab.id}',${tab.focused},'v')">${I("rows", "sm")} 向下分屏</button>
      <button class="ws-mini-btn" type="button" title="一键 2×2 四宫格布局" onclick="A.applyWorkspacePreset('${tab.id}','grid4')">${I("grid", "sm")} 2×2</button>
    </span>`}
    <span style="margin-left:auto">${meshOn
      ? (tab.mesh.viewMode === "canvas"
        ? `${liveCount} 位团队成员 · ${(tab.mesh.lanes || []).length} 项工作 · 拖拽排布或从端口连线 · ⌘/Ctrl Z 撤销`
        : `${liveCount} 活跃${standbyCount ? ` + ${standbyCount} 替补` : ""} · 当前 ${visCount} 屏 · 点左树切屏或拖入拼屏 · — 最小化 / × 退出删除`)
      : `${tab.panes.length} 分屏 · ⌘D / ⌘⇧D 分屏 · ⌘⇧B 广播`}</span>
  </div>`;
}

function workspaceMinimizedHTML(tab) {
  const liveCount = (tab.panes || []).filter((p) => !p.picking && !(p.agent && p.agent.standby)).length;
  if (!liveCount) {
    return `<div class="ws-empty-stage">
      <div class="ws-empty-ico">${I("nodes", "lg")}</div>
      <b>当前编队暂无活跃 Agent</b>
      <span>点击下方按钮或左侧编队树底部「+ 添加 Agent」随时启动新的原生终端成员。</span>
      <button class="mesh-btn primary" type="button" onclick="A.meshAddAgentModal('${tab.id}')">${I("plus", "sm")} 添加 Agent</button>
    </div>`;
  }
  return `<div class="ws-empty-stage">
    <div class="ws-empty-ico">${I("nodes", "lg")}</div>
    <b>已最小化到左侧编队树（${liveCount} 位仍在后台 PTY 运行）</b>
    <span>点击左侧任意成员全宽打开，或直接将左侧成员拖入此处自由拼屏。</span>
  </div>`;
}

function workspaceView(tab, entering = false) {
  ensureWorkspaceLayout(tab);
  const meshOn = !!(tab.mesh && tab.mesh.enabled);
  const isCanvas = meshOn && tab.mesh.viewMode === "canvas";
  const bodyHTML = tab.layout ? renderSplitNode(tab, tab.layout) : (meshOn ? workspaceMinimizedHTML(tab) : "");
  return `<div class="term-view${isCanvas ? " is-work-canvas" : ""}" data-term-tab="${tab.id}">
    ${lazyRestoreBarHTML(tab)}
    <div class="ws-stage">
      ${isCanvas ? "" : meshSidebarHTML(tab)}
      ${isCanvas
        ? workflowCanvasHTML(tab)
        : `<div class="workspace ${entering ? "workspace-enter" : ""}" data-ws-canvas="${tab.id}">${bodyHTML}</div>`}
      ${isCanvas ? "" : boardDrawerHTML(tab)}
    </div>${workspaceStatus(tab)}${mdDrawerHTML(tab)}</div>`;
}

function mirrorBroadcastInput(sess, val) {
  const tab = tabById(sess.tabId);
  if (!tab || tab.type !== "workspace" || !tab.broadcast || sess.broadcastMuted) return;
  workspaceBroadcastTargets(tab).forEach((p) => {
    if (p === sess || p.busy) return;
    const otherWrap = sessEl(p);
    const otherInp = otherWrap && otherWrap.querySelector(".term-input");
    if (otherInp && otherInp.value !== val) otherInp.value = val;
  });
}

function mountSession(sess) {
  if (!sess || sess.picking) return;
  const wrap = sessEl(sess);
  if (!wrap) return;
  const inp = wrap.querySelector(".term-input");
  wrap.scrollTop = wrap.scrollHeight;
  if (!inp) return;
  inp.addEventListener("input", () => {
    mirrorBroadcastInput(sess, inp.value);
  });
  inp.addEventListener("keydown", (e) => {
    const tab = tabById(sess.tabId);
    const isBc = tab && tab.type === "workspace" && tab.broadcast && !sess.broadcastMuted;
    const targets = isBc ? workspaceBroadcastTargets(tab) : [sess];
    if (isAndroid() && S.aCtrl) {
      S.aCtrl = false; refreshKeybar();
      const k = e.key.toLowerCase();
      if (k === "c") { e.preventDefault(); targets.forEach((p) => { if (p.busy) interruptSession(p); else appendLine(p, "^C", "dim"); }); return; }
      if (k === "d") { e.preventDefault(); targets.forEach((p) => endSession(p)); return; }
      if (k === "l") { e.preventDefault(); targets.forEach((p) => runCommand(p, "clear")); return; }
    }
    if (e.key === "c" && e.ctrlKey) {
      if (targets.some((p) => p.busy)) {
        e.preventDefault();
        targets.forEach((p) => { if (p.busy) interruptSession(p); else appendLine(p, "^C", "dim"); });
        return;
      }
    }
    if (e.key === "Enter") {
      const v = inp.value; inp.value = "";
      if (isBc) {
        targets.forEach((p) => {
          const w = sessEl(p);
          const iEl = w && w.querySelector(".term-input");
          if (iEl) iEl.value = "";
          if (!p.ended && !p.busy) runCommand(p, v);
        });
      } else {
        runCommand(sess, v);
      }
    } else if (e.key === "ArrowUp") {
      e.preventDefault();
      if (sess.histIdx > 0) { sess.histIdx--; inp.value = sess.hist[sess.histIdx] || ""; mirrorBroadcastInput(sess, inp.value); }
    } else if (e.key === "ArrowDown") {
      e.preventDefault();
      if (sess.histIdx < sess.hist.length) { sess.histIdx++; inp.value = sess.hist[sess.histIdx] || ""; mirrorBroadcastInput(sess, inp.value); }
    } else if (e.key === "l" && e.ctrlKey) {
      e.preventDefault();
      targets.forEach((p) => { if (!p.ended && !p.busy) runCommand(p, "clear"); });
    }
  });
}

/* ---------- remote (VNC/RDP) ---------- */
function remoteDesktopCanvas(tab, mode) {
  const h = tab.host;
  const isRdp = h.type === "rdp";
  const cfg = ensureRemoteCfg(tab);
  const prompt = isRdp ? "PS C:\\Users\\nian> " : "nian@lab:~$ ";
  const bodyHtml = tab.rout.map((l) => esc(l)).join("<br>") + (tab.rout.length ? "<br>" : "") +
    esc(prompt) + esc(tab.rbuf.slice(0, tab.rpos)) + '<span class="rcur">█</span>' + esc(tab.rbuf.slice(tab.rpos));
  let resStyle = "";
  let fitMax = cfg.resolution === "auto";
  if (!fitMax) {
    const [rw, rh] = cfg.resolution === "custom" ? [cfg.customW, cfg.customH] : cfg.resolution.split("x").map(Number);
    resStyle = `style="aspect-ratio:${rw}/${rh}"`;
  }
  const dwId = mode === true ? "dwBodyFs" : mode === "window" ? "dwBodyWin" : "dwBody";
  return `<div class="desktop-wrap ${fitMax ? "fit-max" : ""}" data-remote-tab="${tab.id}" tabindex="0" onkeydown="A.remoteKey(event,'${tab.id}')" title="点击桌面后可直接键入命令">
    <div class="desktop ${isRdp ? "" : "vnc"} ${fitMax ? "fit-max" : ""}" data-depth="${esc(cfg.colorDepth)}" ${resStyle}>
      <div class="desk-area">
        <div class="desk-icon" style="left:3%;top:5%" ondblclick="A.toastInfo('回收站已打开（演示）')"><span class="di">${I("trash", "lg")}</span>回收站</div>
        <div class="desk-icon" style="left:3%;top:26%" ondblclick="A.toastInfo('projects 已打开（演示）')"><span class="di">${I("folder", "lg")}</span>projects</div>
        <div class="desk-icon" style="left:3%;top:47%" ondblclick="A.toastInfo('此电脑已打开（演示）')"><span class="di">${I("monitor", "lg")}</span>此电脑</div>
        <div class="desk-icon desk-file-icon" style="left:3%;top:68%" title="${isRdp ? (cfg.railHelper ? "L2 Helper：双击或拖出到本地 Finder" : "L1 原生：双击模拟 Ctrl+C 经 MS-RDPECLIP 传回本地") : "VNC：双击打开 SFTP 远端桌面抽屉拉回本地"}" ondblclick="A.remotePullDemoFile('${tab.id}','report-2026.xlsx')"><span class="di">${I("file", "lg")}</span>report-2026.xlsx</div>
        <div class="desk-win"><div class="dw-head">${isRdp ? `${I("win", "sm")} Windows PowerShell` : `${I("terminal", "sm")} xterm — lab`}<span style="margin-left:auto">— ▢ ✕</span></div>
          <div class="dw-body" id="${dwId}">${bodyHtml}</div></div>
        ${tab.startMenu ? `<div class="start-menu">${[["电源", I("plug")], ["设置", I("wand")], ["文件资源管理器", I("folder")], [isRdp ? "PowerShell" : "xterm", I("terminal")]].map(([n, ic]) => `<button onclick="A.toastInfo('${n} 已打开（演示）');A.remoteKeyBtn('${tab.id}','esc')">${ic} ${n}</button>`).join("")}</div>` : ""}
      </div>
      <div class="desk-taskbar"><span class="tb-start" style="cursor:pointer" onclick="A.remoteKeyBtn('${tab.id}','win')">${isRdp ? I("win") : I("asterisk")}</span><span>${I("search")}</span><span>${I("folder")}</span><span>${I("globe")}</span><span class="spacer"></span><span>ENG</span><span>${I(cfg.audio ? "volume" : "volumeOff", "sm")}</span><span>${I("wifi")} ${I("battery")}</span><span>${now()}</span></div>
    </div>
  </div>`;
}

function remoteView(tab) {
  const h = tab.host;
  if (!tab.tunnelReady) return connectView(tab);
  const isRdp = h.type === "rdp";
  if (!tab.rout) {
    tab.rout = isRdp
      ? ["PS C:\\Users\\nian> Get-Service sshd", "", "Status   Name    DisplayName", "------   ----    -----------", "Running  sshd    OpenSSH SSH Server", ""]
      : ["nian@lab:~$ systemctl status vncserver", "● vncserver@:1.service - TigerVNC", "   Active: active (running)", "   Listen: 127.0.0.1:5901 (loopback only)"];
    tab.rbuf = ""; tab.rpos = 0; tab.rhist = []; tab.rhi = 0; tab.rmod = null; tab.startMenu = false;
  }
  const cfg = ensureRemoteCfg(tab);
  if (cfg.fullscreen) {
    return `<div class="remote-view remote-popout-placeholder">
      <div class="empty" style="color:#9fb0cc"><div class="e-ico" style="background:#1a2338;color:#6cb8ff">${I("monitor", "lg")}</div>
      <div class="e-title" style="color:#e8eefc">${esc(h.name)} 已跳出全屏显示</div>
      <div class="e-sub" style="color:#8b96ad">当前会话正在独立全屏窗口中运行（${esc(remoteResText(cfg, true))} · ${esc(cfg.colorDepth)}-bit）</div>
      <div class="remote-popout-actions">
        <button class="btn primary" onclick="A.remoteToggleFullscreen('${tab.id}')">${I("shrink", "sm")} 返回窗口内显示</button>
        <button class="btn" onclick="A.remoteSwitchToWindow('${tab.id}')">${I("extWin", "sm")} 切为独立窗口</button>
      </div></div>
    </div>`;
  }
  if (cfg.seamless && !isAndroid()) {
    const openCount = (cfg.railApps || []).filter((a) => a.open).length;
    const platNote = S.mode === "linux"
      ? `Linux GTK4 (${cfg.linuxSession.toUpperCase()}) · .desktop 入口集成`
      : `macOS AppKit/Metal · Dock 轻量代理包`;
    const tierNote = cfg.railHelper ? "L2 轻量 Harbor Helper（已自动枚举应用）" : "L1 零 Agent 原生 RAIL（MS-RDPERP）";
    return `<div class="remote-view remote-popout-placeholder">
      <div class="empty" style="color:#9fb0cc"><div class="e-ico" style="background:#1a2338;color:#6cb8ff">${I("grid", "lg")}</div>
      <div class="e-title" style="color:#e8eefc">${esc(h.name)} 已进入融合窗口模式（RAIL）</div>
      <div class="e-sub" style="color:#8b96ad">${platNote} · ${tierNote} · 当前 ${openCount} 个无边框应用窗口悬浮运行中</div>
      <div class="remote-popout-actions">
        <button class="btn primary" onclick="A.remoteToggleSeamless('${tab.id}')">${I("shrink", "sm")} 退出融合收回 Tab</button>
        <button class="btn" onclick="A.remoteSwitchToWindow('${tab.id}')">${I("extWin", "sm")} 切为独立窗口</button>
        <button class="btn" onclick="A.remoteToggleFullscreen('${tab.id}')">${I("focus", "sm")} 切换全屏</button>
        <button class="btn" onclick="A.railSetupModal('${tab.id}')">${I("sliders", "sm")} L1/L2 服务端配置</button>
      </div></div>
    </div>`;
  }
  if (cfg.detached && !isAndroid()) {
    const resizeHint = cfg.resolution === "auto"
      ? (isRdp ? "拖拽动态分辨率（MS-RDPEDISP）" : "GPU 硬件等比缩放")
      : `固定分辨率 · GPU 等比缩放`;
    return `<div class="remote-view remote-popout-placeholder">
      <div class="empty" style="color:#9fb0cc"><div class="e-ico" style="background:#1a2338;color:#6cb8ff">${I("extWin", "lg")}</div>
      <div class="e-title" style="color:#e8eefc">${esc(h.name)} 已在独立窗口运行</div>
      <div class="e-sub" style="color:#8b96ad">单桌面精简顶栏（隐藏冗余标签栏）· ${esc(remoteResText(cfg, "window"))} · ${resizeHint} · ${cfg.keyPassthrough ? "键盘透传已开" : "宿主快捷键优先"}</div>
      <div class="remote-popout-actions">
        <button class="btn primary" onclick="A.remoteToggleDetached('${tab.id}')">${I("shrink", "sm")} 收回至当前 Tab</button>
        <button class="btn" onclick="A.remoteToggleFullscreen('${tab.id}')">${I("focus", "sm")} 切换全屏</button>
        <button class="btn" onclick="A.closeTab('${tab.id}')">断开会话</button>
      </div></div>
    </div>`;
  }
  const shortRoute = tab.via ? `${esc(tab.via.name)} 隧道` : `${h.type.toUpperCase()} · ${esc(h.addr || h.name)}`;
  const fullRoute = tab.via
    ? `经由 ${tab.via.user}@${tab.via.name} 隧道 · 127.0.0.1:${tab.localPort} → 127.0.0.1:${h.port}`
    : `${h.type.toUpperCase()} · ${h.addr || h.name}:${h.port}`;
  const fwdTitle = isRdp
    ? `声音：${cfg.audio ? "开" : "静音"} · 剪贴板：${remoteClipFull(cfg.clipboard)} · 键盘透传：${cfg.keyPassthrough ? "开" : "关"}`
    : `剪贴板（纯文本）：${remoteClipFull(cfg.clipboard)} · 键盘透传：${cfg.keyPassthrough ? "开" : "关"}`;
  const viewTitle = isRdp
    ? "切换显示模式（Tab 内嵌 / 独立窗口 / 融合模式 / 全屏）"
    : "切换显示模式（Tab 内嵌 / 独立窗口 / 全屏）";
  return `<div class="remote-view">
    ${lazyRestoreBarHTML(tab)}
    <div class="tunnel-banner">${I("lock", "sm")} <span class="tb-route" title="${esc(fullRoute)}">${shortRoute}</span>
      <span class="spacer"></span>
      ${tab.rmod ? `<span class="pill on"><span class="dot"></span>${tab.rmod.toUpperCase()}</span>` : ""}
      <button class="tbtn r-pop-btn" data-rm-menu="${tab.id}:display" type="button" title="分辨率：${esc(remoteResText(cfg, false))} · 色深：${esc(cfg.colorDepth)}-bit" onclick="A.remoteMenu(event,'${tab.id}','display')">${I("monitor", "sm")} <span>画面</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn r-pop-btn" data-rm-menu="${tab.id}:forward" type="button" title="${esc(fwdTitle)}" onclick="A.remoteMenu(event,'${tab.id}','forward')">${I("sliders", "sm")} <span>转发</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn r-pop-btn" data-rm-menu="${tab.id}:view" type="button" title="${viewTitle}" onclick="A.remoteMenu(event,'${tab.id}','view')">${I("extWin", "sm")} <span>视图</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn" type="button" onclick="A.closeTab('${tab.id}')">断开</button></div>
    ${remoteDesktopCanvas(tab, false)}
    ${remoteFileDrawerHTML(tab)}
    ${fileDropOverlayHTML(tab, null)}
    ${dropXferPillHTML(tab, null)}
    <div class="virtual-keys"><span class="vk-label">辅助键：</span>
      ${[["esc", "Esc"], ["ctrl", "Ctrl"], ["alt", "Alt"], ["win", "⊞ Win"], ["tab", "Tab"], ["back", "⌫"], ["up", "↑"], ["down", "↓"], ["left", "←"], ["right", "→"], ["enter", "⏎"]].map(([k, l]) => `<button class="vk ${tab.rmod === k ? "on" : ""}" onclick="A.remoteKeyBtn('${tab.id}','${k}')">${l}</button>`).join("")}
      <span style="color:#64718c;font-size:11px;margin-left:auto">单指=移动/点击 · 双指=缩放 · 长按=右键</span></div>
  </div>`;
}

let _fsHideTimer = null;
let _fsLastY = 999;
function setFsBarRevealed(on) {
  const shell = $("#remoteFullscreenRoot .remote-fs-shell");
  if (shell) shell.classList.toggle("fs-bar-revealed", !!on);
}
function scheduleFsBarHide(delay = 280) {
  clearTimeout(_fsHideTimer);
  _fsHideTimer = setTimeout(() => {
    const fsTab = S.tabs.find((t) => t.type === "remote" && t.tunnelReady && t.remote && t.remote.fullscreen);
    if (!fsTab || fsTab.remote.fsBarPinned) return;
    if ($("#ctxMenu") || !$("#modalRoot").hidden) return;
    if (_fsLastY <= 66) return;
    setFsBarRevealed(false);
  }, delay);
}
function wireRemoteFsEvents(root) {
  if (root._fsWired) return;
  root._fsWired = true;
  root.addEventListener("pointermove", (ev) => {
    _fsLastY = ev.clientY;
    const fsTab = S.tabs.find((t) => t.type === "remote" && t.tunnelReady && t.remote && t.remote.fullscreen);
    if (!fsTab || fsTab.remote.fsBarPinned) return;
    const shell = root.querySelector(".remote-fs-shell");
    if (!shell) return;
    const revealed = shell.classList.contains("fs-bar-revealed");
    const keepOpen = !!$("#ctxMenu") || !$("#modalRoot").hidden;
    const nearTop = ev.clientY <= 16;
    const overBar = !!ev.target.closest(".remote-fs-bar") || ev.clientY <= 66;
    if (nearTop || keepOpen || (revealed && overBar)) {
      clearTimeout(_fsHideTimer);
      if (!revealed) setFsBarRevealed(true);
    } else if (revealed) {
      scheduleFsBarHide(260);
    }
  });
  root.addEventListener("pointerleave", () => {
    _fsLastY = 999;
    scheduleFsBarHide(260);
  });
}

function renderRemoteFullscreen() {
  let root = $("#remoteFullscreenRoot");
  const fsTab = S.tabs.find((t) => t.type === "remote" && t.tunnelReady && t.remote && t.remote.fullscreen);
  document.body.classList.toggle("remote-fs-open", !!fsTab);
  if (!fsTab) {
    clearTimeout(_fsHideTimer);
    if (root) { root.hidden = true; root.innerHTML = ""; }
    return;
  }
  const wasHidden = !root || root.hidden;
  const wasRevealed = !!root?.querySelector(".remote-fs-shell.fs-bar-revealed");
  if (!root) {
    root = document.createElement("div");
    root.id = "remoteFullscreenRoot";
    root.className = "remote-fs-root";
    document.body.appendChild(root);
  }
  wireRemoteFsEvents(root);
  const cfg = ensureRemoteCfg(fsTab);
  const pinned = cfg.fsBarPinned !== false;
  const keepRevealed = !pinned && (wasRevealed || !!fsTab._fsKeepRevealOnce);
  fsTab._fsKeepRevealOnce = false;
  root.hidden = false;
  root.classList.toggle("rfs-enter", wasHidden);
  root.innerHTML = `<div class="remote-fs-shell ${pinned ? "" : "fs-bar-autohide"} ${keepRevealed ? "fs-bar-revealed" : ""}">
    <div class="remote-fs-hotspot" aria-hidden="true"><span class="rfs-notch"></span></div>
    <div class="remote-fs-bar">
      <button class="tbtn rfs-pin ${pinned ? "on" : ""}" type="button" aria-pressed="${pinned}" title="${pinned ? "悬浮条已置顶 · 点击切换为自动隐藏（鼠标移至顶部显示）" : "自动隐藏中（鼠标移至顶部唤出）· 点击置顶常驻"}" onclick="A.remoteToggleFsPin('${fsTab.id}')">${I(pinned ? "pin" : "pinOff", "sm")} ${pinned ? "置顶" : "自动隐藏"}</button>
      <span class="rfs-sep"></span>
      <span class="rfs-host">${osIco[fsTab.host.os]} <b>${esc(fsTab.host.name)}</b></span>
      <span class="rfs-sep"></span>
      <button class="tbtn r-pop-btn" data-rm-menu="${fsTab.id}:display" type="button" title="分辨率：${esc(remoteResText(cfg, true))} · 色深：${esc(cfg.colorDepth)}-bit" onclick="A.remoteMenu(event,'${fsTab.id}','display')">${I("monitor", "sm")} <span>画面</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn r-pop-btn" data-rm-menu="${fsTab.id}:forward" type="button" title="${fsTab.host.type === "rdp" ? `声音：${cfg.audio ? "开" : "静音"} · 剪贴板：${esc(remoteClipFull(cfg.clipboard))}` : `剪贴板（纯文本）：${esc(remoteClipFull(cfg.clipboard))}`} · 键盘透传：${cfg.keyPassthrough ? "开" : "关"}" onclick="A.remoteMenu(event,'${fsTab.id}','forward')">${I("sliders", "sm")} <span>转发</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn r-pop-btn" data-rm-menu="${fsTab.id}:view" type="button" title="切换显示模式" onclick="A.remoteMenu(event,'${fsTab.id}','view')">${I("extWin", "sm")} <span>视图</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn rfs-exit" type="button" onclick="A.remoteToggleFullscreen('${fsTab.id}')">${I("shrink", "sm")} 退出全屏</button>
    </div>
    ${remoteDesktopCanvas(fsTab, true)}
    ${remoteFileDrawerHTML(fsTab)}
    ${fileDropOverlayHTML(fsTab, null)}
    ${dropXferPillHTML(fsTab, null)}
  </div>`;
  const dw = $("#dwBodyFs");
  if (dw) dw.scrollTop = dw.scrollHeight;
}

let _rwResizeTimer = null;
function clampRemoteWinBounds(cfg) {
  const maxW = Math.max(600, window.innerWidth - 36);
  const maxH = Math.max(400, window.innerHeight - 36);
  cfg.winW = Math.min(maxW, Math.max(560, Math.round(cfg.winW || 880)));
  cfg.winH = Math.min(maxH, Math.max(360, Math.round(cfg.winH || 560)));
  if (cfg.winX === null || cfg.winY === null) {
    cfg.winX = Math.max(18, Math.round((window.innerWidth - cfg.winW) / 2 + 24));
    cfg.winY = Math.max(18, Math.round((window.innerHeight - cfg.winH) / 2 + 12));
  }
  cfg.winX = Math.min(Math.max(10, cfg.winX), Math.max(10, window.innerWidth - cfg.winW - 10));
  cfg.winY = Math.min(Math.max(10, cfg.winY), Math.max(10, window.innerHeight - cfg.winH - 10));
}

function wireRemoteWinEvents(winEl, tab) {
  const cfg = ensureRemoteCfg(tab);
  const isRdp = tab.host.type === "rdp";
  const dragHandle = winEl.querySelector(".remote-win-drag");
  if (dragHandle) {
    dragHandle.addEventListener("pointerdown", (e) => {
      if (e.button !== 0) return;
      e.preventDefault();
      const sx = e.clientX, sy = e.clientY;
      const ox = cfg.winX, oy = cfg.winY;
      winEl.classList.add("rw-dragging");
      const onMove = (ev) => {
        cfg.winX = Math.min(Math.max(10, ox + (ev.clientX - sx)), Math.max(10, window.innerWidth - cfg.winW - 10));
        cfg.winY = Math.min(Math.max(10, oy + (ev.clientY - sy)), Math.max(10, window.innerHeight - cfg.winH - 10));
        winEl.style.left = cfg.winX + "px";
        winEl.style.top = cfg.winY + "px";
      };
      const onUp = () => {
        winEl.classList.remove("rw-dragging");
        window.removeEventListener("pointermove", onMove);
        window.removeEventListener("pointerup", onUp);
      };
      window.addEventListener("pointermove", onMove);
      window.addEventListener("pointerup", onUp);
    });
  }
  winEl.querySelectorAll("[data-rw-resize]").forEach((handle) => {
    handle.addEventListener("pointerdown", (e) => {
      if (e.button !== 0) return;
      e.preventDefault();
      e.stopPropagation();
      const dir = handle.dataset.rwResize;
      const sx = e.clientX, sy = e.clientY;
      const ow = cfg.winW, oh = cfg.winH;
      const hud = winEl.querySelector(".rw-resize-hud");
      const displayBtn = winEl.querySelector('[data-rm-menu$=":display"]');
      winEl.classList.add("rw-dragging");
      const onMove = (ev) => {
        if (dir === "e" || dir === "se") {
          cfg.winW = Math.min(Math.max(560, ow + (ev.clientX - sx)), window.innerWidth - cfg.winX - 10);
          winEl.style.width = cfg.winW + "px";
        }
        if (dir === "s" || dir === "se") {
          cfg.winH = Math.min(Math.max(360, oh + (ev.clientY - sy)), window.innerHeight - cfg.winY - 10);
          winEl.style.height = cfg.winH + "px";
        }
        const cw = Math.round(cfg.winW);
        const ch = Math.max(320, Math.round(cfg.winH - 38));
        if (hud) {
          hud.hidden = false;
          hud.textContent = cfg.resolution === "auto"
            ? (isRdp ? `MS-RDPEDISP 动态重绘 · ${cw}×${ch}` : `GPU 硬件等比缩放 · ${cw}×${ch}`)
            : `固定 ${remoteResText(cfg, "window")} · GPU 等比缩放`;
        }
        clearTimeout(_rwResizeTimer);
        _rwResizeTimer = setTimeout(() => {
          if (displayBtn) displayBtn.title = `分辨率：${remoteResText(cfg, "window")} · 色深：${cfg.colorDepth}-bit`;
        }, 180);
      };
      const onUp = () => {
        winEl.classList.remove("rw-dragging");
        window.removeEventListener("pointermove", onMove);
        window.removeEventListener("pointerup", onUp);
        clearTimeout(_rwResizeTimer);
        if (displayBtn) displayBtn.title = `分辨率：${remoteResText(cfg, "window")} · 色深：${cfg.colorDepth}-bit`;
        setTimeout(() => { if (hud) hud.hidden = true; }, 320);
      };
      window.addEventListener("pointermove", onMove);
      window.addEventListener("pointerup", onUp);
    });
  });
}

function renderRemoteWindow() {
  let root = $("#remoteWindowRoot");
  const winTab = !isAndroid() && S.tabs.find((t) => t.type === "remote" && t.tunnelReady && t.remote && t.remote.detached && !t.remote.fullscreen);
  document.body.classList.toggle("remote-win-open", !!winTab);
  if (!winTab) {
    clearTimeout(_rwResizeTimer);
    if (root) { root.hidden = true; root.innerHTML = ""; }
    return;
  }
  const wasHidden = !root || root.hidden;
  if (!root) {
    root = document.createElement("div");
    root.id = "remoteWindowRoot";
    root.className = "remote-win-root";
    document.body.appendChild(root);
  }
  const cfg = ensureRemoteCfg(winTab);
  clampRemoteWinBounds(cfg);
  root.hidden = false;
  root.innerHTML = `<div class="remote-win ${S.mode === "linux" ? "is-linux" : ""} ${wasHidden ? "rw-enter" : ""}" style="left:${cfg.winX}px;top:${cfg.winY}px;width:${cfg.winW}px;height:${cfg.winH}px">
    <div class="remote-win-bar">
      <div class="traffic">
        <span class="tl red" title="收回至主窗口 Tab（不断线）" onclick="A.remoteToggleDetached('${winTab.id}')"></span>
        <span class="tl yellow" title="收回至主窗口 Tab" onclick="A.remoteToggleDetached('${winTab.id}')"></span>
        <span class="tl green" title="切换独立全屏" onclick="A.remoteToggleFullscreen('${winTab.id}')"></span>
      </div>
      <div class="remote-win-drag" title="拖动移动独立窗口">${osIco[winTab.host.os]} <b>${esc(winTab.title)}</b><span class="remote-win-tag">独立窗口</span></div>
      <span class="spacer"></span>
      <button class="tbtn r-pop-btn" data-rm-menu="${winTab.id}:display" type="button" title="分辨率：${esc(remoteResText(cfg, "window"))} · 色深：${esc(cfg.colorDepth)}-bit" onclick="A.remoteMenu(event,'${winTab.id}','display')">${I("monitor", "sm")} <span>画面</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn r-pop-btn" data-rm-menu="${winTab.id}:forward" type="button" title="${winTab.host.type === "rdp" ? `声音：${cfg.audio ? "开" : "静音"} · 剪贴板：${esc(remoteClipFull(cfg.clipboard))}` : `剪贴板（纯文本）：${esc(remoteClipFull(cfg.clipboard))}`} · 键盘透传：${cfg.keyPassthrough ? "开" : "关"}" onclick="A.remoteMenu(event,'${winTab.id}','forward')">${I("sliders", "sm")} <span>转发</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn r-pop-btn" data-rm-menu="${winTab.id}:view" type="button" title="切换显示模式" onclick="A.remoteMenu(event,'${winTab.id}','view')">${I("extWin", "sm")} <span>视图</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn" type="button" title="收回至主窗口原 Tab（不断线）" onclick="A.remoteToggleDetached('${winTab.id}')">${I("shrink", "sm")} 收回</button>
      <span class="rw-gtk">
        <button type="button" title="收回至主窗口 Tab" onclick="A.remoteToggleDetached('${winTab.id}')">–</button>
        <button type="button" title="切换独立全屏" onclick="A.remoteToggleFullscreen('${winTab.id}')">▢</button>
        <button type="button" title="收回至主窗口 Tab（不断线）" onclick="A.remoteToggleDetached('${winTab.id}')">✕</button>
      </span>
    </div>
    <div class="remote-win-body">
      ${remoteDesktopCanvas(winTab, "window")}
      ${remoteFileDrawerHTML(winTab)}
      ${fileDropOverlayHTML(winTab, null)}
      ${dropXferPillHTML(winTab, null)}
      <div class="rw-resize-hud" hidden></div>
    </div>
    <div class="rw-resize-e" data-rw-resize="e" title="拖动调整宽度"></div>
    <div class="rw-resize-s" data-rw-resize="s" title="拖动调整高度"></div>
    <div class="rw-resize-se" data-rw-resize="se" title="拖动缩放独立窗口（自动防抖重绘分辨率）"></div>
  </div>`;
  const winEl = root.querySelector(".remote-win");
  if (winEl) wireRemoteWinEvents(winEl, winTab);
  const dw = $("#dwBodyWin");
  if (dw) dw.scrollTop = dw.scrollHeight;
}

const RAIL_ALLOWLIST_CMD = `Start-Process reg -Verb RunAs -ArgumentList 'add "HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Terminal Server\\TSAppAllowList" /v fDisabledAllowList /t REG_DWORD /d 1 /f'`;

function wireRailWinEvents(root, tab) {
  const cfg = ensureRemoteCfg(tab);
  root.querySelectorAll(".rail-app-win[data-rail-app]").forEach((winEl) => {
    const appId = winEl.dataset.railApp;
    const app = (cfg.railApps || []).find((a) => a.id === appId);
    if (!app) return;
    const bringFront = () => {
      const maxZ = Math.max(1, ...(cfg.railApps || []).map((a) => a.z || 1));
      if ((app.z || 1) < maxZ) {
        app.z = maxZ + 1;
        winEl.style.zIndex = String(app.z);
      }
      root.querySelectorAll(".rail-app-win").forEach((el) => el.classList.toggle("active", el === winEl));
    };
    winEl.addEventListener("pointerdown", bringFront);
    const head = winEl.querySelector(".rail-app-head");
    if (head) {
      head.addEventListener("pointerdown", (e) => {
        if (e.button !== 0 || e.target.closest("button")) return;
        e.preventDefault();
        bringFront();
        const sx = e.clientX, sy = e.clientY, ox = app.x, oy = app.y;
        const onMove = (ev) => {
          app.x = Math.min(Math.max(8, ox + (ev.clientX - sx)), Math.max(8, window.innerWidth - app.w - 8));
          app.y = Math.min(Math.max(58, oy + (ev.clientY - sy)), Math.max(58, window.innerHeight - app.h - 8));
          winEl.style.left = app.x + "px";
          winEl.style.top = app.y + "px";
        };
        const onUp = () => {
          window.removeEventListener("pointermove", onMove);
          window.removeEventListener("pointerup", onUp);
        };
        window.addEventListener("pointermove", onMove);
        window.addEventListener("pointerup", onUp);
      });
    }
    const rz = winEl.querySelector(".rw-resize-se");
    if (rz) {
      rz.addEventListener("pointerdown", (e) => {
        if (e.button !== 0) return;
        e.preventDefault();
        e.stopPropagation();
        bringFront();
        const sx = e.clientX, sy = e.clientY, ow = app.w, oh = app.h;
        const onMove = (ev) => {
          app.w = Math.min(Math.max(340, ow + (ev.clientX - sx)), window.innerWidth - app.x - 8);
          app.h = Math.min(Math.max(220, oh + (ev.clientY - sy)), window.innerHeight - app.y - 8);
          winEl.style.width = app.w + "px";
          winEl.style.height = app.h + "px";
        };
        const onUp = () => {
          window.removeEventListener("pointermove", onMove);
          window.removeEventListener("pointerup", onUp);
        };
        window.addEventListener("pointermove", onMove);
        window.addEventListener("pointerup", onUp);
      });
    }
  });
}

function renderRemoteSeamless() {
  let root = $("#remoteRailRoot");
  const railTab = !isAndroid() && S.tabs.find((t) => t.type === "remote" && t.tunnelReady && t.remote && t.remote.seamless && !t.remote.fullscreen);
  document.body.classList.toggle("remote-rail-open", !!railTab);
  if (!railTab) {
    if (root) { root.hidden = true; root.innerHTML = ""; }
    return;
  }
  if (!root) {
    root = document.createElement("div");
    root.id = "remoteRailRoot";
    root.className = "remote-rail-root";
    document.body.appendChild(root);
  }
  const cfg = ensureRemoteCfg(railTab);
  const apps = cfg.railApps || [];
  const topZ = Math.max(1, ...apps.filter((a) => a.open).map((a) => a.z || 1));
  const prompt = "PS C:\\Users\\nian> ";
  const psHtml = (railTab.rout || []).map((l) => esc(l)).join("<br>") + ((railTab.rout || []).length ? "<br>" : "") +
    esc(prompt) + esc((railTab.rbuf || "").slice(0, railTab.rpos || 0)) + '<span class="rcur">█</span>' + esc((railTab.rbuf || "").slice(railTab.rpos || 0));
  const platBadge = S.mode === "linux"
    ? `Linux X11 · .desktop`
    : `macOS Metal · Dock 代理`;
  root.hidden = false;
  root.innerHTML = `
    <div class="rail-dock-bar">
      <span class="rail-badge" title="${cfg.railHelper ? "L2 轻量 Harbor Helper" : "L1 零 Agent 原生 RAIL"} · ${platBadge}">${I("win", "sm")} RAIL · ${esc(railTab.title)}</span>
      <span class="rfs-sep"></span>
      ${apps.map((a) => `<button class="rail-app-pill ${a.open ? "open" : ""}" type="button" onclick="A.railToggleApp('${railTab.id}','${a.id}')">${I(a.ico, "sm")} ${esc(a.short)}${a.open ? '<span class="rail-dot"></span>' : ""}</button>`).join("")}
      <span class="rfs-sep"></span>
      ${S.mode === "linux" ? `<button class="tbtn" type="button" title="模拟切换到 Linux Wayland 会话（自动降级为独立窗口）" onclick="A.railTestWaylandFallback('${railTab.id}')">Wayland 降级</button>` : ""}
      <button class="tbtn r-pop-btn" data-rm-menu="${railTab.id}:view" type="button" title="切换显示模式" onclick="A.remoteMenu(event,'${railTab.id}','view')">${I("extWin", "sm")} <span>视图</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn" type="button" title="查看 L1 白名单一键修复与 L2 Harbor Helper 配置" onclick="A.railSetupModal('${railTab.id}')">${I("sliders", "sm")} 配置</button>
      <button class="tbtn rfs-exit" type="button" onclick="A.remoteToggleSeamless('${railTab.id}')">${I("shrink", "sm")} 退出融合</button>
    </div>
    ${apps.filter((a) => a.open).map((a) => {
      const left = Math.min(Math.max(8, a.x), Math.max(8, window.innerWidth - a.w - 8));
      const top = Math.min(Math.max(58, a.y), Math.max(58, window.innerHeight - a.h - 8));
      const body = a.id === "ps"
        ? `<div class="rail-ps-body desktop-wrap" data-remote-tab="${railTab.id}" id="dwBodyRail" tabindex="0" onkeydown="A.remoteKey(event,'${railTab.id}')" title="点击即可直接在融合窗口内输入 PowerShell 命令">${psHtml}</div>`
        : a.id === "explorer"
          ? `<div class="rail-exp-body">
              <div class="rail-exp-path">${I("folder", "sm")} C:\\Users\\nian\\projects</div>
              <div class="rail-exp-list">
                <div class="rail-exp-row" ondblclick="A.railOpenApp('${railTab.id}','notepad')">${I("file", "sm")} <span>deploy-notes.txt</span><span class="meta">2.4 KB · 双击用记事本打开</span></div>
                <div class="rail-exp-row" ondblclick="A.toastInfo('已通过剪贴板/RAIL 通道复制路径')">${I("folder", "sm")} <span>harbor-core</span><span class="meta">文件夹 · 今天</span></div>
                <div class="rail-exp-row" ondblclick="A.toastInfo('已在远端 Windows 打开 docker-compose.yml（演示）')">${I("file", "sm")} <span>docker-compose.yml</span><span class="meta">1.8 KB · 昨天</span></div>
                <div class="rail-exp-row" ondblclick="A.railOpenApp('${railTab.id}','ps')">${I("terminal", "sm")} <span>start-tunnel.ps1</span><span class="meta">PowerShell 脚本</span></div>
              </div>
            </div>`
          : `<textarea class="rail-note-body" oninput="A.railEditNote('${railTab.id}',this.value)">${esc(cfg.railNote || "")}</textarea>`;
      return `<div class="rail-app-win ${(a.z || 1) === topZ ? "active" : ""}" data-rail-app="${a.id}" style="left:${left}px;top:${top}px;width:${a.w}px;height:${a.h}px;z-index:${a.z || 1}">
        <div class="rail-app-head">
          ${I(a.ico, "sm")} <span>${esc(a.name)}</span>
          <span class="rail-win-tag">RAIL</span>
          <div class="rail-app-ctrls">
            <button type="button" title="最小化到融合启动条" onclick="A.railCloseApp('${railTab.id}','${a.id}')">–</button>
            <button type="button" class="close" title="关闭此远端应用窗口" onclick="A.railCloseApp('${railTab.id}','${a.id}')">✕</button>
          </div>
        </div>
        <div class="rail-app-body">${body}</div>
        <div class="rw-resize-se" title="拖动调整此远端应用窗口大小"></div>
      </div>`;
    }).join("")}
  `;
  wireRailWinEvents(root, railTab);
  const dw = $("#dwBodyRail");
  if (dw) dw.scrollTop = dw.scrollHeight;
}

function remoteCustomResModal(tid) {
  const tab = tabById(tid);
  if (!tab || tab.type !== "remote") return;
  const cfg = ensureRemoteCfg(tab);
  modal(`<div class="modal" style="width:min(380px,92%)"><div class="modal-head"><h3>${I("monitor")} 自定义分辨率</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
    <div class="modal-body">
      <div class="field-row">
        <div class="field"><label>宽度 (px)</label><input type="number" id="rmCustomW" min="640" max="5120" value="${cfg.customW}"></div>
        <div class="field"><label>高度 (px)</label><input type="number" id="rmCustomH" min="480" max="2880" value="${cfg.customH}"></div>
      </div>
    </div>
    <div class="modal-foot">
      <button class="btn" type="button" onclick="A.closeModal()">取消</button>
      <button class="btn primary" type="button" onclick="A.remoteApplyCustomRes('${tid}')">应用分辨率</button>
    </div></div>`);
  setTimeout(() => { const i = $("#rmCustomW"); if (i) { i.focus(); i.select(); } }, 20);
}

function remoteSettingsModal(tid) {
  const tab = tabById(tid);
  if (!tab || tab.type !== "remote") return;
  const cfg = ensureRemoteCfg(tab);
  const isRdp = tab.host.type === "rdp";
  modal(`<div class="modal"><div class="modal-head"><h3>${I("sliders", "sm")} 显示与转发 · ${esc(tab.host.name)}</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
    <div class="modal-body">
      <div class="field"><label>${isRdp ? "显示分辨率（默认当前窗口最大）" : "显示分辨率（不支持动态调窗时自动 GPU 等比缩放）"}</label>
        <select id="rmRes" name="opt" onchange="A.remoteSetOpt('${tid}','resolution',this.value)">
          ${REMOTE_RES_OPTS.map(([v, l]) => `<option value="${v}" ${cfg.resolution === v ? "selected" : ""}>${l}</option>`).join("")}
        </select>
      </div>
      <div id="rmCustomRow" class="field-row" style="display:${cfg.resolution === "custom" ? "flex" : "none"}">
        <div class="field"><label>宽度 (px)</label><input type="number" id="rmCustomW" min="640" max="5120" value="${cfg.customW}" onchange="A.remoteSetCustomRes('${tid}')"></div>
        <div class="field"><label>高度 (px)</label><input type="number" id="rmCustomH" min="480" max="2880" value="${cfg.customH}" onchange="A.remoteSetCustomRes('${tid}')"></div>
      </div>
      ${isRdp ? `<div class="check-row"><div class="cr-label"><b>声音转发</b><span class="cr-sub">开启后将远端桌面音频实时转发到本机播放</span></div>
        <label class="switch green"><input type="checkbox" name="opt" ${cfg.audio ? "checked" : ""} onchange="A.remoteSetOpt('${tid}','audio',this.checked)"><span class="sl"></span></label>
      </div>` : ""}
      <div class="field"><label>${isRdp ? "剪贴板转发方向" : "剪贴板转发方向（VNC 仅支持纯文本）"}</label>
        <div class="clip-dir-grid" role="radiogroup" aria-label="剪贴板转发方向">
          ${REMOTE_CLIP_OPTS.map(([v, l]) => `<button type="button" class="clip-dir-btn ${cfg.clipboard === v ? "active" : ""}" onclick="A.remoteSetOpt('${tid}','clipboard','${v}')">${l}</button>`).join("")}
        </div>
      </div>
      <div class="modal-sec-label">画质与带宽</div>
      <div class="field"><label>颜色质量</label>
        <select id="rmColor" name="opt" onchange="A.remoteSetOpt('${tid}','colorDepth',this.value)">
          ${REMOTE_COLOR_OPTS.filter(([v]) => isRdp || v !== "24").map(([v, l]) => `<option value="${v}" ${cfg.colorDepth === v ? "selected" : ""}>${l}</option>`).join("")}
        </select>
      </div>
      <div class="hintbox">以上设置即时生效于当前会话；点击左下角「存为主机默认」可随账号经 E2EE 同步。</div>
    </div>
    <div class="modal-foot">
      <button class="btn" type="button" onclick="A.remoteSaveDefaults('${tid}')">存为主机默认</button>
      <span class="spacer"></span>
      <button class="btn primary" type="button" onclick="A.closeModal()">完成</button>
    </div></div>`);
}

function scrollDw() {
  ["#dwBody", "#dwBodyWin", "#dwBodyFs", "#dwBodyRail"].forEach((sel) => {
    const dw = $(sel);
    if (dw) dw.scrollTop = dw.scrollHeight;
  });
}

function remoteExec(t) {
  const cmd = t.rbuf.trim();
  const isRdp = t.host.type === "rdp";
  const prompt = isRdp ? "PS C:\\Users\\nian> " : "nian@lab:~$ ";
  t.rout.push(prompt + t.rbuf);
  if (cmd) {
    t.rhist.push(cmd); t.rhi = t.rhist.length;
    const c = cmd.toLowerCase();
    if (c === "get-service sshd" || c === "systemctl status vncserver") t.rout.push("Running  ✓  (loopback only)");
    else if (c === "ls" || c === "dir") t.rout.push("projects  deploy  notes.md  app.tar.gz");
    else if (c === "clear" || c === "cls") t.rout = [];
    else if (c.startsWith("echo ")) t.rout.push(cmd.slice(5));
    else if (c === "whoami") t.rout.push("nian");
    else t.rout.push(isRdp ? `'${cmd}' 不是内部或外部命令，也不是可运行的程序` : `${cmd.split(" ")[0]}: command not found`);
  }
  t.rbuf = ""; t.rpos = 0; t.startMenu = false;
}

/* ---------- SFTP ---------- */
const SUBFILES = [
  ["..", "", "--", "folder"], ["server.c", "Nov 17, 8:12 PM", "46 KB", "text"],
  ["vt.c", "Nov 16, 4:02 PM", "31 KB", "text"], ["share.c", "Nov 17, 9:41 PM", "18 KB", "text"],
  ["Makefile", "Nov 12, 10:08 AM", "3 KB", "text"], ["build", "Nov 17, 9:44 PM", "--", "folder"],
  ["harbor_core", "Nov 17, 9:44 PM", "2.1 MB", "archive"], ["tests.log", "Nov 17, 9:45 PM", "64 KB", "text"],
];

function ensureSftp() {
  if (!S.sftp.pickFilter) S.sftp.pickFilter = { left: "", right: "" };
  if (!S.sftp.pending || typeof S.sftp.pending !== "object" || "side" in S.sftp.pending) {
    S.sftp.pending = { left: null, right: null };
  }
  if (S.sftp.files) return;
  S.sftp.files = { left: FILES.map((f) => f.slice()), right: FILES.map((f) => f.slice()) };
  S.sftp.sub = { left: SUBFILES.map((f) => f.slice()), right: SUBFILES.map((f) => f.slice()) };
  S.sftp.path = { left: ["home", "nian"], right: ["Users", "nian"] };
  S.sftp.fwdStack = { left: [], right: [] };
  S.sftp.filter = { left: "", right: "" };
  S.sftp.filterOpen = { left: false, right: false };
  S.sftp.showDot = { left: true, right: true };
  S.sftp.all = { left: false, right: false };
}

function sftpList(side) {
  ensureSftp();
  return S.sftp.path[side].length > 2 ? S.sftp.sub[side] : S.sftp.files[side];
}

function sftpFiles(side) {
  let list = sftpList(side);
  if (!S.sftp.showDot[side]) list = list.filter((f) => !f[0].startsWith("."));
  const q = S.sftp.filter[side].trim().toLowerCase();
  if (q) list = list.filter((f) => f[0].toLowerCase().includes(q));
  return list;
}

function parseSize(s) {
  const m = /([\d.]+)\s*(KB|MB|GB)/.exec(s || "");
  if (!m) return 0.01;
  const v = +m[1];
  return m[2] === "GB" ? v * 1024 : m[2] === "MB" ? v : v / 1024;
}

function xferBarHTML() {
  if (!S.transfers.length) return "";
  const act = S.transfers.filter((t) => t.state === "run");
  const paused = S.transfers.filter((t) => t.state === "paused");
  const done = S.transfers.filter((t) => t.state === "done" || t.state === "cancel").slice(-3);
  return `<div class="xfer-head">${I("fwd", "sm")} 传输队列 · ${act.length} 进行中<span class="spacer"></span>
    ${done.length ? `<button class="btn sm ghost" onclick="A.xferClear()">清除已完成</button>` : ""}</div>` +
    [...act, ...paused, ...done].map((t) => `<div class="xfer ${t.state}" data-xfer="${t.id}">
      <span class="x-ico">${I({run:"refresh", paused:"clock", done:"check", cancel:"x"}[t.state], "sm")}</span>
      <span class="x-name mono">${esc(t.name)}</span>
      <span class="x-dir">${t.from === "left" ? "→" : "←"} ${esc(t.toName)}</span>
      <span class="x-track"><span class="x-fill" style="width:${t.pct}%"></span></span>
      <span class="x-pct mono">${t.state === "run" ? `${t.pct}% · ${t.speed}` : t.state === "paused" ? "已暂停" : t.state === "done" ? "完成" : "已取消"}</span>
      ${t.resumable && t.state === "run" ? `<button class="btn sm" onclick="A.xferPause('${t.id}')">暂停</button>` : ""}
      ${t.state === "paused" ? `<button class="btn sm" onclick="A.xferRemove('${t.id}')">移除</button>
        <button class="btn sm ghost" onclick="A.xferResume('${t.id}')">继续</button>` : ""}
      ${t.state === "run" ? `<button class="icon-btn" title="取消传输" onclick="A.xferCancel('${t.id}')">${I("x", "sm")}</button>` : ""}
    </div>`).join("");
}

function renderXfer() { document.querySelectorAll("#xferBar").forEach((b) => (b.innerHTML = xferBarHTML())); }

function pickTransferTarget(from, name, to) {
  const src = S.sftp[from];
  const opts = [["local", "Local · /Users/nian", osIco.local], ...S.hosts.filter((h) => h.type === "ssh" && h.id !== src).map((h) => [h.id, h.name, osIco[h.os]])];
  modal(`<div class="modal"><div class="modal-head"><h3>${I("plug")} 传输 ${esc(name)} 到…</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
    <div class="modal-body"><div class="select-host-list">
      ${opts.map(([id, lbl, ico]) => `<div class="select-host-item" onclick="A.xferTarget('${from}','${esc(name)}','${to}','${id}')"><div class="os-ico ${id === "local" ? "local" : "ubuntu"}">${ico}</div><div><div class="h-name">${esc(lbl)}</div><div class="h-sub">${id === "local" ? "本机文件系统" : "SSH · SFTP 子系统"}</div></div></div>`).join("")}
    </div></div></div>`);
}

function startTransfer(from, name) {
  ensureSftp();
  const to = from === "left" ? "right" : "left";
  if (!S.sftp[to]) return pickTransferTarget(from, name, to);
  const entry = sftpList(from).find((f) => f[0] === name);
  if (!entry || entry[3] === "folder") return;
  const existing = S.transfers.find((t) => ["run", "paused"].includes(t.state) && t.name === name && t.from === from);
  if (existing) return toastInfo(existing.state === "paused" ? `${name} 已暂停，请在队列中继续` : `${name} 已在传输中`);
  const sizeMB = parseSize(entry[2]);
  const t = { id: nid("x"), name, from, to, toName: S.sftp[to] === "local" ? "Local" : hostById(S.sftp[to]).name, pct: 0, state: "run", speed: "0 MB/s" };
  t.source = S.sftp[from];
  t.destination = S.sftp[to];
  t.resumable = (t.source === "local") !== (t.destination === "local");
  const target = sftpList(to);
  S.transfers.push(t);
  const dur = Math.max(1400, Math.min(9000, sizeMB * 22));
  const step = 100 / (dur / 120);
  t.tick = () => {
    if (t.state !== "run") return;
    t.pct = Math.min(100, Math.round(t.pct + step * (0.7 + Math.random() * 0.6)));
    t.speed = ((sizeMB / (dur / 1000)) * (0.8 + Math.random() * 0.4)).toFixed(1) + " MB/s";
    if (t.pct >= 100) {
      clearInterval(t.timer);
      t.state = "done";
      if (!target.some((f) => f[0] === name)) target.push([name, "Nov 17, " + now(), entry[2], entry[3]]);
      S.logs.unshift({ date: "2026-11-17 " + now(), user: "nian", host: t.toName, proto: "SFTP", result: "成功", dur: Math.round(dur / 1000) + "s" });
      renderXfer(); render();
      notify({ kind: "ok", title: "传输完成", body: `${name} → ${t.toName} · 写临时名后 rename，防半文件`, tabId: "sftp" });
      if (S.activeTab === "sftp") showToast(S.notifications[0]);
      delete t.tick;
    } else {
      const row = document.querySelector(`#xferBar [data-xfer="${t.id}"]`);
      if (row) {
        row.querySelector(".x-fill").style.width = t.pct + "%";
        row.querySelector(".x-pct").textContent = `${t.pct}% · ${t.speed}`;
      }
    }
  };
  t.timer = setInterval(t.tick, 120);
  renderXfer();
}

function sftpView() {
  ensureSftp();
  const pane = (side) => S.sftp.pending[side] ? sftpConnectPanel(S.sftp.pending[side])
    : S.sftp[side] ? sftpBrowser(S.sftp[side], side) : sftpSelectHost(side);
  return `<div class="sftp-col"><div class="sftp-view">
    <div class="sftp-pane">${pane("left")}</div>
    <div class="sftp-pane">${pane("right")}</div>
  </div><div id="xferBar">${xferBarHTML()}</div></div>`;
}

function sftpConnectPanel(p) {
  const isLocal = p.host === "local";
  const h = isLocal ? null : hostById(p.host);
  const lines = p.lines || [];
  return `<div class="connect-wrap">
    <div class="connect-head"><div class="os-ico ${isLocal ? "local" : h.os}">${isLocal ? osIco.local : I("server")}</div>
      <div><div style="font-weight:700">${isLocal ? "Local" : esc(h.name)}</div>
      <div style="color:var(--text-3);font-size:12px">SFTP · ${isLocal ? "本机 loopback" : `SSH ${esc(h.name)}:${h.port}`}</div></div>
      <div style="margin-left:auto"><button class="btn sm" onclick="A.sftpHideLog()">${S.sftp.showLog ? "Hide logs" : "Show logs"}</button></div></div>
    ${S.sftp.showLog ? `<div class="connect-log">${lines.map((l) => `<div>${I("user", "sm")} ${esc(l)}</div>`).join("") || `<div>${I("info", "sm")} 正在建立 SFTP 会话…</div>`}</div>` : ""}
    <div style="max-width:430px;margin:18px auto;display:flex;gap:9px">
      <button class="btn" onclick="A.sftpCancelPending('${p.side}')">Close</button><div style="flex:1"></div>
      <button class="btn primary" onclick="A.sftpStartOver('${p.side}','${p.host}')">Start over</button></div></div>`;
}

function sftpSelectHost(side) {
  ensureSftp();
  const q = S.sftp.pickFilter[side].trim().toLowerCase();
  const targets = [
    { id: "local", name: "Local · /Users/nian", sub: "本机文件系统", os: "local", tag: "本地", ico: osIco.local },
    ...S.hosts.filter((h) => h.type === "ssh").map((h) => ({ id: h.id, name: h.name, sub: `ssh · ${h.user}@${h.name}:${h.port}`, os: h.os, tag: h.group, ico: osIco[h.os] })),
  ];
  const visible = targets.filter((t) => !q || `${t.name} ${t.sub} ${t.tag || ""}`.toLowerCase().includes(q));
  return `<div class="sftp-pick">
    <div class="sftp-head sftp-pick-head"><div class="sftp-pick-ico">${I("plus", "sm")}</div><b>选择主机 · ${side === "left" ? "左栏" : "右栏"}</b><span class="spacer"></span></div>
    <div class="sftp-pick-search">${I("search", "md")}<input type="text" name="sftp-pick-${side}" data-filt="sftp-pick-${side}" placeholder="搜索主机 / 用户 / 分组…" value="${esc(S.sftp.pickFilter[side])}" oninput="A.sftpPickFilter('${side}',this.value)"><span class="sftp-pick-count">${visible.length}/${targets.length}</span>${q ? `<button class="sftp-pick-clear" title="清除过滤" onclick="A.sftpPickFilter('${side}','')">${I("x", "sm")}</button>` : ""}</div>
    <div class="sftp-pick-cols"><span>主机</span><span>分组</span></div>
    <div class="sftp-target-list">
      ${visible.map((t) => `<div class="sftp-target" role="button" tabindex="0" onclick="A.sftpPick('${side}','${t.id}')" onkeydown="if(event.key==='Enter'||event.key===' '){event.preventDefault();A.sftpPick('${side}','${t.id}')}">
        <div class="os-ico ${t.os} sftp-target-ico">${t.ico}</div>
        <div class="sftp-target-meta"><span class="sftp-target-name">${esc(t.name)}</span><span class="sftp-target-sub">${esc(t.sub)}</span></div>
        ${t.tag ? `<span class="tag">${esc(t.tag)}</span>` : ""}<span class="sftp-target-arrow">${I("chev", "sm")}</span></div>`).join("")}
      ${visible.length === 0 ? `<div class="sftp-pick-empty">${I("search", "sm")} 没有匹配的主机<br><span>试试 IP、用户名或分组</span><button class="btn sm ghost" onclick="A.sftpPickFilter('${side}','')">清除过滤</button></div>` : ""}
    </div>
    <div class="sftp-pick-hint">${I("info", "sm")} 选择两端后可双栏互传 · 双击文件开始传输</div>
  </div>`;
}

function sftpBrowser(host, side) {
  ensureSftp();
  const isLocal = host === "local";
  const name = isLocal ? "Local · /Users/nian" : hostById(host).name;
  const list = sftpFiles(side);
  const path = S.sftp.path[side];
  return `<div class="sftp-head"><div class="os-ico ${isLocal ? "local" : "ubuntu"}" style="width:30px;height:30px;font-size:14px">${isLocal ? osIco.local : I("server")}</div>
      <b style="font-size:13.5px">${esc(name)}</b><span class="spacer"></span>
      <button class="btn ghost sm" onclick="A.sftpFilterToggle('${side}')">${I("search", "sm")} Filter</button>
      <button class="btn ghost sm" onclick="A.sftpActions(event,'${side}')">Actions ▾</button></div>
    ${S.sftp.filterOpen[side] ? `<div class="toolbar" style="padding:0 16px 8px"><div class="field" style="flex:1"><input type="text" name="field" data-filt="sftp-${side}" placeholder="过滤文件名…" value="${esc(S.sftp.filter[side])}" oninput="A.sftpFilter('${side}',this.value)"></div></div>` : ""}
    <div class="crumbs"><button class="navbtn" onclick="A.sftpUp('${side}')" title="上级目录">‹</button><button class="navbtn" onclick="A.sftpFwd('${side}')" title="前进" ${S.sftp.fwdStack[side].length ? "" : "disabled"}>›</button>
      ${path.map((p, i) => `<span class="crumb" onclick="A.sftpCrumb('${side}',${i})">${I("folder", "sm")} ${esc(p)}</span>`).join('<span style="color:var(--text-3)">›</span>')}</div>
    <div class="scroll" style="padding:0"><table class="filetable">
      <tr><th>Name</th><th>Date Modified</th><th>Size</th><th>Kind</th></tr>
      ${list.length === 0 ? `<tr><td colspan="4" style="text-align:center;color:var(--text-3);padding:22px">空目录 / 无匹配文件</td></tr>` : list.map(([n, d, s, k], i) => `<tr class="${S.sftp.selected === side + i || S.sftp.all[side] ? "selected" : ""}" onclick="A.sftpSelect('${side}${i}')" ondblclick="A.sftpDbl('${side}','${esc(n)}')">
        <td><span class="f-ico">${k === "folder" ? I("folder", "sm") : I("file", "sm")}</span>${esc(n)}</td><td style="color:var(--text-2)">${d}</td><td>${s}</td><td style="color:var(--text-2)">${k}</td></tr>`).join("")}
    </table></div>`;
}

/* ---------- Android renderers (FR-17) ---------- */
const bellAction = () => `<button class="icon-btn" data-bell title="通知中心">${I("bell", "md")}<span class="badge badge-bell" hidden>0</span></button>`;

function aBar(title, { back = false, dark = false, actions = "" } = {}) {
  return `<div class="a-bar ${dark ? "dark" : ""}">
    ${back ? `<button class="icon-btn" onclick="A.aBack()">${I("back", "md")}</button>` : ""}
    <h2>${title}</h2><span class="spacer"></span>${actions}</div>`;
}

function renderAndroid() {
  $("#pStatus").innerHTML = `<span>${now()}</span><span class="spacer"></span><span style="font-size:11px">5G</span>${I("wifi")}${I("battery")}`;
  const body = $("#phoneBody");
  const tab = tabById(S.activeTab) || S.tabs[0];
  S.activeTab = tab.id;
  if (tab.type === "vault") {
    const sec = S.vaultSection;
    if (sec === "hosts") body.innerHTML = aHosts();
    else if (sec === "sessions") body.innerHTML = aSessions();
    else if (sec === "keychain") body.innerHTML = aKeys();
    else if (sec === "account") body.innerHTML = aMe();
    else body.innerHTML = aSubPage(sec);
  } else if (tab.type === "sftp") {
    ensureSftp();
    const pane = S.sftp.pending.left ? sftpConnectPanel(S.sftp.pending.left)
      : S.sftp.left ? sftpBrowser(S.sftp.left, "left") : sftpSelectHost("left");
    body.innerHTML = aBar("SFTP", { back: true, actions: `<button class="icon-btn" data-sftp-reset onclick="A.sftpReset()" title="重置 SFTP">${I("refresh", "md")}</button>` + bellAction() }) +
      `<div class="a-scroll" style="padding:0;display:flex;flex-direction:column">${pane}<div id="xferBar">${xferBarHTML()}</div></div>`;
  } else if (tab.type === "new") {
    body.innerHTML = aBar("新标签页", { actions: bellAction() }) + `<div class="a-scroll" style="padding:0">${newTabView()}</div>`;
  } else if (tab.type === "connect") {
    body.innerHTML = aBar(esc(tab.host.name), { back: true, actions: bellAction() }) +
      `<div class="a-scroll" style="padding:0">${connectView(tab)}</div>`;
  } else if (tab.type === "term") {
    body.innerHTML = aTerm(tab); mountSession(tab.sess);
  } else if (tab.type === "workspace") {
    const entering = !!tab.workspaceEnter;
    tab.workspaceEnter = false;
    body.innerHTML = aWorkspace(tab, entering); tab.panes.forEach(mountSession);
  } else if (tab.type === "remote") {
    body.innerHTML = aBar(esc(tab.host.name), { back: true, actions: `<button class="icon-btn" onclick="A.remoteSettings('${tab.id}')" title="显示与转发设置">${I("sliders", "md")}</button>` + bellAction() }) +
      `<div class="a-scroll" style="padding:0;background:#10141f">${remoteView(tab)}</div>`;
    scrollDw();
  }
  if (S._animTab || S._animSection) {
    S._animTab = false;
    S._animSection = false;
    const sc = body.querySelector(".a-scroll");
    if (sc) sc.classList.add("sec-enter");
  }
  renderPhoneNav();
  updateBell();
  renderRemoteFullscreen();
  renderRemoteWindow();
  renderRemoteSeamless();
}

function renderPhoneNav() {
  const items = [["hosts", "server", "主机"], ["sessions", "terminal", "会话"], ["keychain", "key", "凭据"], ["account", "user", "我的"]];
  const tab = tabById(S.activeTab);
  let cur = tab && tab.type === "vault" ? S.vaultSection : null;
  if (tab && ["term", "workspace", "connect", "remote", "new"].includes(tab.type)) cur = "sessions";
  $("#phoneNav").innerHTML = items.map(([id, ico, lbl]) =>
    `<button class="${cur === id ? "active" : ""}" onclick="A.section('${id}')">${I(ico)}<span>${lbl}</span></button>`).join("");
}

function aHosts() {
  const list = filteredHosts();
  return `${aBar("主机", { actions: `<button class="icon-btn" onclick="A.palette()" title="命令面板">${I("search", "md")}</button>` + bellAction() + `<button class="icon-btn" onclick="A.newHostModal()" title="新建主机">${I("plus", "md")}</button>` })}
    <div class="a-search">${I("search")}<input name="search" placeholder="搜索主机或 ssh user@host…" value="${esc(S.filters.hosts)}" oninput="A.filt('hosts',this.value)" onkeydown="A.quickConnect(event)"></div>
    <div class="a-scroll">
      <div class="a-sect">全部主机 · ${list.length}</div>
      ${list.length === 0 ? `<div class="empty" style="padding:30px 0"><div class="e-ico">${I("search", "xl")}</div><div class="e-title">没有匹配的主机</div>
        <div class="e-sub">换个关键词试试，或点右下角新建。</div>
        <button class="btn sm" style="margin-top:6px" onclick="A.filt('hosts','')">清除筛选</button></div>`
      : list.map((h) => `<div class="a-host" onclick="A.openHost('${h.id}')">
        <div class="os-ico ${h.os}">${osIco[h.os]}</div>
        <div style="min-width:0"><div class="h-name">${esc(h.name)}
          ${h.via ? '<span class="tag tun">隧道</span>' : ""}${h.type === "local" ? '<span class="tag">本地</span>' : ""}</div>
        <div class="h-sub">${esc(h.sub || (h.user ? `${h.type}, ${h.user}` : `${h.type} · 连接时输入`))}${h.group ? ` · ${esc(h.group)}` : ""}</div></div>
        <button class="icon-btn" style="margin-left:auto;color:var(--text-3)" title="主机详情" onclick="event.stopPropagation();A.hostDrawer('${h.id}')">${I("info", "md")}</button></div>`).join("")}
    </div>
    <button class="a-fab" onclick="A.newHostModal()" title="新建主机">${I("plus")}</button>`;
}

function aSessions() {
  const list = sessionTabs();
  return `${aBar("会话", { actions: bellAction() + `<button class="icon-btn" onclick="A.openNewTab()" title="新建标签页">${I("plus", "md")}</button>` })}
    <div class="a-scroll">
      <div class="a-newrow" style="margin-top:4px">
        <button class="btn" onclick="A.openLocal()">${I("terminal")} Local 终端</button>
        <button class="btn" onclick="A.openWorkspace()">${I("cols")} Workspace</button></div>
      <div class="a-sect">进行中的会话 · ${list.length}</div>
      ${list.length === 0 ? `<div class="empty" style="padding:34px 0"><div class="e-ico">${I("terminal", "xl")}</div>
        <div class="e-title">暂无会话</div><div class="e-sub">到「主机」页点一台服务器，或上方新建 Local 终端。</div></div>`
      : list.map((t) => {
        const s = t.sess || (t.panes && t.panes[0]);
        const dot = s && s.shared ? "share" : t.dot;
        const osk = t.type === "remote" ? t.host.os : t.local ? "local" : "ubuntu";
        return `<div class="a-host" onclick="A.switchTab('${t.id}')">
          <div class="os-ico ${osk}">${osIco[osk]}</div>
          <div><div class="h-name">${esc(t.title)} ${dot ? `<span class="t-dot ${dot}" style="position:static;display:inline-block"></span>` : ""}
            ${s && s.shared ? '<span class="tag share-tag">共享中</span>' : ""}</div>
          <div class="h-sub">${sessionState(t)}</div></div>
          <button class="icon-btn" style="margin-left:auto;color:var(--text-3)" onclick="event.stopPropagation();A.closeTab('${t.id}')" title="关闭会话">${I("x")}</button></div>`;
      }).join("")}
    </div>`;
}

function aKeys() {
  return `${aBar("凭据", { actions: bellAction() + `<button class="icon-btn" onclick="A.newKeyModal()" title="新建密钥">${I("plus", "md")}</button>` })}
    <div class="a-scroll">
      <div class="a-sect">SSH 密钥 · ${S.keys.length}</div>
      ${S.keys.map((k) => `<div class="a-card"><div class="a-row">
        <span class="os-ico generic" style="width:36px;height:36px">${I("key")}</span>
        <div><div class="t1">${esc(k.name)} ${k.bio ? '<span class="pill on"><span class="dot"></span>生物识别</span>' : ""}</div>
        <div class="t2 mono">${k.type} · ${k.fp}</div></div>
        <span class="spacer"></span><span class="t2">${k.used} 台主机</span></div></div>`).join("")}
      <div class="a-sect">认证方式</div>
      <div class="a-card click" onclick="A.toastInfo('BiometricPrompt：签名前需指纹/面容（FR-05）')"><div class="a-row">${I("fingerprint", "lg")}<span class="t1">生物识别解锁</span><span class="spacer"></span><span class="pill on"><span class="dot"></span>已启用</span></div></div>
      <div class="a-card click" onclick="A.toastInfo('FIDO2 安全密钥（P1，libfido2 over NFC/USB）')"><div class="a-row">${I("fido", "lg")}<span class="t1">FIDO2 安全密钥</span><span class="spacer"></span><span class="t2">P1</span></div></div>
      <div class="hintbox">私钥经 Android Keystore 硬件包装存储，仅密文经 E2EE 同步（FR-11），服务端零明文。</div>
    </div>`;
}

function aMe() {
  const links = [
    ["forwarding", I("fwd", "lg"), "端口转发", `${S.forwards.filter((f) => f.on).length} 条监听中`],
    ["snippets", BRACES, "Snippets", `${S.snippets.length} 条`],
    ["known", I("shield", "lg"), "Known Hosts", `${S.known.length} 台`],
    ["logs", I("clock", "lg"), "连接日志", `${S.logs.length} 条记录`],
    ["shared", I("broadcast", "lg"), "共享会话", "多端同屏 · E2EE"],
    ["settings", I("palette", "lg"), "外观与终端", "主题 · 字号 · 行距"],
  ];
  return `${aBar("我的", { actions: bellAction() })}
    <div class="a-scroll">
      <div class="a-card" style="margin-top:4px"><div class="a-row"><span class="avatar" style="width:38px;height:38px;font-size:15px">N</span>
        <div><div class="t1">nian@harbor.dev</div><div class="t2">E2EE 同步已开启 · TOTP 两步验证</div></div>
        <span class="spacer"></span><button class="btn sm" onclick="A.recoveryModal()">恢复码</button></div></div>
      ${links.map(([id, ico, lbl, sub]) => `<div class="a-card click" onclick="A.section('${id}')"><div class="a-row">${ico}
        <div><div class="t1">${lbl}</div><div class="t2">${sub}</div></div>
        <span class="spacer"></span><span class="chev" style="color:var(--text-3)">${I("chev")}</span></div></div>`).join("")}
      ${accountView()}
    </div>`;
}

function aSubPage(sec) {
  const titles = { forwarding: "端口转发", snippets: "Snippets", known: "Known Hosts", logs: "连接日志", shared: "共享会话", settings: "外观与终端" };
  const views = { forwarding: forwardingView, snippets: snippetsView, known: knownView, logs: logsView, shared: sharedView, settings: settingsView };
  return `${aBar(titles[sec] || sec, { back: true, actions: bellAction() })}
    <div class="a-scroll" style="padding:0;display:flex;flex-direction:column">${(views[sec] || (() => ""))()}</div>`;
}

function aKeysBar(sess) {
  return `<div class="a-keys" data-keybar="${sess.id}">
    <button class="vk" onclick="A.aKey('esc')">Esc</button>
    <button class="vk ${S.aCtrl ? "on" : ""}" onclick="A.aKey('ctrl')">Ctrl</button>
    <button class="vk" onclick="A.aKey('alt')">Alt</button>
    <button class="vk" onclick="A.aKey('tab')">Tab</button>
    <button class="vk" onclick="A.aKey('ctrlc')">^C</button>
    <button class="vk" onclick="A.aKey('up')">↑</button>
    <button class="vk" onclick="A.aKey('down')">↓</button>
    <button class="vk" onclick="A.aKey('left')">←</button>
    <button class="vk" onclick="A.aKey('right')">→</button>
    <span class="gap"></span>
    <button class="vk" onclick="A.aKey('kbd')" title="收起/唤起键盘">${I("keyboard")}</button>
  </div>`;
}

function refreshKeybar() {
  document.querySelectorAll(".a-keys").forEach((bar) => {
    const c = bar.querySelector(".vk:nth-child(2)");
    if (c) c.classList.toggle("on", S.aCtrl);
  });
}

function aTerm(tab) {
  const s = tab.sess;
  return `${aBar(s.local ? "Local · zsh" : `${esc(s.host.user)}@${esc(s.host.name)}`, {
    back: true, dark: true, actions: `
    <button class="icon-btn" onclick="A.watchModal('${s.id}','${tab.id}')" title="会话监控">${I("eye", "md")}</button>
    <button class="icon-btn" onclick="A.openShareModal('${tab.id}')" title="共享 Console">${I("broadcast", "md")}</button>
    ${bellAction()}
    <button class="icon-btn" onclick="A.termMore(event,'${tab.id}')" title="更多">${I("more", "md")}</button>` })}
    <div class="term-view">${termBody(s)}${aKeysBar(s)}${termStatus(s)}</div>`;
}

function aWorkspace(tab, entering = false) {
  return `${aBar("Workspace · 2 分屏", {
    back: true, dark: true, actions: `
    <button class="icon-btn" onclick="A.toggleBroadcast('${tab.id}')" title="Broadcast" aria-label="Broadcast" aria-pressed="${tab.broadcast}" style="${tab.broadcast ? "color:#6fe09c" : ""}">${I("broadcast", "md")}</button>
    ${bellAction()}` })}
    <div class="term-view"><div class="workspace ${entering ? "workspace-enter" : ""}">
      ${tab.panes.map((p, i) => `<div class="pane ${tab.focused === i ? "focused" : ""} ${tab.broadcast ? "broadcast" : ""}" style="--pane-index:${i}" onclick="A.focusPane('${tab.id}',${i})">
        <div class="pane-head"><span>${I("ubuntu", "sm")} ${esc(p.host.name)} · ${esc(p.host.user)}</span></div>
        ${termBody(p)}</div>`).join("")}
    </div>${aKeysBar(tab.panes[tab.focused])}${termStatus(tab.panes[tab.focused])}</div>`;
}

/* ---------- modals ---------- */
function modal(html) { const m = $("#modalRoot"); m.hidden = false; m.innerHTML = html; }
function closeModal() { const m = $("#modalRoot"); m.hidden = true; m.innerHTML = ""; m.classList.remove("drawer-mode", "pal-mode"); S.pal = null; }

function newHostModal() { hostForm(null); }

function hostForm(h) {
  const t = h ? h.type : "ssh";
  const rc = defaultRemoteCfg(h);
  const authVal = h ? (h.auth || (t === "ssh" ? "key" : "ask")) : "ask";
  const selectedKeyId = (h && h.keyId) || (S.keys[0] ? S.keys[0].id : "");
  const viaHost = h && h.via ? hostById(h.via) : null;
  const advOpen = !!viaHost || t === "rdp" || t === "vnc";
  modal(`<div class="modal"><div class="modal-head"><h3>${h ? "编辑主机" : "新建主机"}</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
    <div class="modal-body">
      <input type="hidden" id="nhId" value="${h ? h.id : ""}">
      <div class="field-row">
        <div class="field" style="flex:2.2"><label>地址</label><input type="text" id="nhAddr" name="field" placeholder="10.0.0.5 或 host.example.com" value="${h ? esc(h.addr || (h.type === "ssh" ? h.name : "")) : ""}"></div>
        <div class="field" style="flex:.75"><label>端口</label><input type="number" id="nhPort" name="num" value="${h ? h.port : 22}"></div>
        <div class="field" style="flex:.9"><label>协议</label><select id="nhType" name="opt" onchange="A.nhTypeChange()">
          <option value="ssh" ${t === "ssh" ? "selected" : ""}>SSH</option><option value="rdp" ${t === "rdp" ? "selected" : ""}>RDP</option><option value="vnc" ${t === "vnc" ? "selected" : ""}>VNC</option>
          ${t === "local" ? '<option value="local" selected>Local</option>' : ""}</select></div>
      </div>
      <div class="field-row">
        <div class="field"><label>用户名（可选）</label><input type="text" id="nhUser" name="field" placeholder="留空则连接时输入" value="${h ? esc(h.user) : ""}"></div>
        <div class="field"><label>别名（可选）</label><input type="text" id="nhAlias" name="field" placeholder="my-server" value="${h ? esc(h.name) : ""}"></div>
      </div>
      <div id="nhAuthRow" class="modal-stack" style="display:${t === "local" ? "none" : "flex"}">
        <div class="modal-sec-label">身份认证</div>
        <div class="field-row">
          <div class="field"><label>认证方式</label><select id="nhAuth" name="opt" onchange="A.nhAuthChange()">
            <option value="ask" ${authVal === "ask" ? "selected" : ""}>每次连接时输入（不保存）</option>
            <option value="key" ${authVal === "key" ? "selected" : ""} ${t !== "ssh" ? "hidden" : ""}>SSH 密钥（密钥库）</option>
            <option value="password" ${authVal === "password" ? "selected" : ""}>保存密码（加密同步）</option>
          </select></div>
          <div class="field" id="nhKeyField" style="display:${t === "ssh" && authVal === "key" ? "block" : "none"}"><label>选择 SSH 密钥</label>
            <select id="nhKey" name="opt">
              ${S.keys.length ? S.keys.map((k) => `<option value="${k.id}" ${selectedKeyId === k.id ? "selected" : ""}>${esc(k.name)} · ${esc(k.type)}${k.bio ? " (生物识别)" : ""}</option>`).join("") : '<option value="">密钥库暂无密钥</option>'}
            </select>
          </div>
          <div class="field" id="nhPassField" style="display:${authVal === "password" ? "block" : "none"}"><label>密码（可选）</label><input type="password" id="nhPass" name="password" placeholder="留空则连接时输入"></div>
        </div>
      </div>
      <div class="field"><label>分组</label><select id="nhGroup" name="opt"><option value="">未分组</option>${S.groups.map((g) => `<option ${h && h.group === g ? "selected" : ""}>${g}</option>`).join("")}</select></div>
      <div id="nhTunnel" class="modal-stack" style="display:${t === "rdp" || t === "vnc" ? "flex" : "none"}">
        <div class="modal-sec-label">远程桌面默认显示与转发</div>
        <div class="field-row">
          <div class="field" style="flex:1.25"><label>默认分辨率</label><select id="nhRes" name="opt" onchange="$('#nhCustomResRow').style.display=this.value==='custom'?'flex':'none'">
            ${REMOTE_RES_OPTS.map(([v, l]) => `<option value="${v}" ${rc.resolution === v ? "selected" : ""}>${l}</option>`).join("")}</select></div>
          <div class="field" id="nhAudioField" style="display:${t === "rdp" ? "block" : "none"}"><label>声音转发</label><select id="nhAudio" name="opt">
            <option value="on" ${rc.audio ? "selected" : ""}>转发声音</option><option value="off" ${!rc.audio ? "selected" : ""}>不转发</option></select></div>
        </div>
        <div id="nhCustomResRow" class="field-row" style="display:${rc.resolution === "custom" ? "flex" : "none"}">
          <div class="field"><label>自定义宽度 (px)</label><input type="number" id="nhCustomW" min="640" max="5120" value="${rc.customW}"></div>
          <div class="field"><label>自定义高度 (px)</label><input type="number" id="nhCustomH" min="480" max="2880" value="${rc.customH}"></div>
        </div>
        <div class="field-row">
          <div class="field"><label>剪贴板转发</label><select id="nhClip" name="opt">
            ${REMOTE_CLIP_OPTS.map(([v, l]) => `<option value="${v}" ${rc.clipboard === v ? "selected" : ""}>${l}</option>`).join("")}</select></div>
          <div class="field"><label>颜色质量</label><select id="nhColor" name="opt">
            ${REMOTE_COLOR_OPTS.map(([v, l]) => `<option value="${v}" ${rc.colorDepth === v ? "selected" : ""}>${l}</option>`).join("")}</select></div>
        </div>
      </div>
      <details class="modal-adv" id="nhAdvDetails" ${advOpen ? "open" : ""}>
        <summary><span class="adv-left">${I("fwd", "sm")} 高级网络 · 跳板机 / 隧道</span><span class="adv-left"><span class="adv-meta" id="nhAdvMeta">${viaHost ? `经由 ${esc(viaHost.name)}` : "直连"}</span><span class="adv-chev">${I("chevDown", "sm")}</span></span></summary>
        <div class="modal-adv-body">
          <div class="check-row" id="nhTunSwitchRow" style="display:${t === "rdp" || t === "vnc" ? "flex" : "none"}"><div class="cr-label"><b>通过 SSH 隧道连接（回环穿透）</b>
            <span class="cr-sub">目标仅监听 127.0.0.1 时，借下方 SSH 主机自动建立 Local 转发</span></div>
            <label class="switch"><input type="checkbox" name="opt" id="nhTunOn" checked><span class="sl"></span></label></div>
          <div class="field"><label>跳板机 (ProxyJump / 隧道承载主机)</label><select id="nhJump" name="opt" onchange="const m=$('#nhAdvMeta');if(m)m.textContent=this.value==='无'?'直连':'已选跳板'"><option value="无">无（直连）</option>${S.hosts.filter((x) => x.type === "ssh" && (!h || x.id !== h.id)).map((x) => `<option value="${x.id}" ${h && h.via === x.id ? "selected" : ""}>${x.user ? x.user + "@" : ""}${x.name}</option>`).join("")}</select></div>
        </div>
      </details>
      <div class="hintbox">保存后凭据将经 E2EE 同步到你的所有设备（FR-11）。</div>
    </div>
    <div class="modal-foot"><button class="btn" onclick="A.closeModal()">取消</button><button class="btn primary" onclick="A.saveHost()">保存</button></div></div>`);
  if (!h) setTimeout(() => $("#nhAddr")?.focus(), 20);
}

function watchModal(sid, tabId) {
  const sess = findSess(sid);
  modal(`<div class="modal"><div class="modal-head"><h3>${I("eye", "sm")} 会话监控 · ${esc(sess.local ? "Local" : sess.host.name)}</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
    <div class="modal-body">
      <div class="check-row"><div class="cr-label"><b>启用完成监控</b><span class="cr-sub">命中完成信号 → Tab 角标 + 通知中心 + 系统通知</span></div>
        <label class="switch"><input type="checkbox" name="opt" ${sess.watch ? "checked" : ""} onchange="A.setWatch('${sid}',this.checked)"><span class="sl"></span></label></div>
      <div class="check-row"><div class="cr-label"><b>聚焦本 Tab 时免打扰</b><span class="cr-sub">当前正在观看本会话时仅更新角标，不弹系统通知</span></div>
        <label class="switch green"><input type="checkbox" name="opt" checked><span class="sl"></span></label></div>
      <div class="modal-sec-label">完成信号（任一命中即提醒）</div>
      <div>
        ${[["eof", "会话/进程结束（EOF）", "最强信号"], ["ai", "AI CLI 输出预设", "Claude Code / Codex / aider / 编译 / pytest"], ["osc133", "OSC 133 shell 集成", "含退出码，可区分成败"], ["idle", "空闲启发式（输出≥10s 后静默≥5s）", "低频兜底信号，置信度较低，默认关"]].map(([k, t, sub], idx, arr) =>
          `<div class="check-row" style="padding:7px 0;${idx < arr.length - 1 ? "border-bottom:1px solid var(--line-soft)" : ""}"><div class="cr-label"><span>${t}</span><span class="cr-sub">${sub}</span></div>
           <label class="switch green"><input type="checkbox" name="opt" ${sess.watchCfg[k] ? "checked" : ""} onchange="A.setWatchCfg('${sid}','${k}',this.checked)"><span class="sl"></span></label></div>`).join("")}
      </div>
      <details class="modal-adv">
        <summary><span class="adv-left">${I("sliders", "sm")} 高级 · 自定义正则规则</span><span class="adv-chev">${I("chevDown", "sm")}</span></summary>
        <div class="modal-adv-body">
          <div class="field"><label>匹配正则（命中后需光标处于输入态）</label>
            <textarea name="rule" rows="2" placeholder="例：Task completed|Build succeeded|✔ All tests passed"></textarea></div>
          <div class="hintbox">规则测试器可验证样例输出是否误报（FR-13 验收 6）；通知正文可配为「仅主机名」防敏感输出外显。</div>
        </div>
      </details>
    </div>
    <div class="modal-foot"><button class="btn" onclick="A.testRule()">规则测试器</button><span class="spacer"></span><button class="btn primary" onclick="A.closeModal()">完成</button></div></div>`);
}

function recoveryModal() {
  modal(`<div class="modal"><div class="modal-head"><h3>恢复码</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
    <div class="modal-body">
      <div class="hintbox">忘记密码时，恢复码是找回 Vault 的唯一途径（服务端零知识，无法帮你重置）。请离线抄写保存。</div>
      <div class="fingerprint-art" style="font-size:12.5px;line-height:2">harbor maple tunnel velvet cipher anchor<br>quartz relay socket beacon velvet harbor<br>falcon cipher meadow tunnel anchor quartz<br>socket beacon maple falcon meadow velvet</div>
    </div><div class="modal-foot"><button class="btn" onclick="A.toastInfo('已复制到剪贴板（演示）')">复制</button><button class="btn primary" onclick="A.closeModal()">我已保存</button></div></div>`);
}

/* ---------- toast info helper ---------- */
function toastInfo(msg) {
  showToast({ kind: "info", title: "Harbor", body: msg, tabId: null });
}

/* ---------- global actions ---------- */
const SUB_SECTIONS = ["forwarding", "snippets", "known", "logs", "shared", "settings"];
window.A = {
  switchTab, closeTab, closeModal, toastInfo, openHost, openLocal, openWorkspace, openNewTab, setTabMode, setMode,
  section(id) {
    if (!tabById("vault")) S.tabs = [
      { id: "vault", type: "vault", title: "Vault", icon: I("server") },
      { id: "sftp", type: "sftp", title: "SFTP", icon: I("folder") },
    ];
    if (isAndroid()) {
      const t = tabById(S.activeTab);
      if (SUB_SECTIONS.includes(id)) S.aPrev = t && t.type === "vault" ? S.vaultSection : "sessions";
    }
    if (S.activeTab !== "vault" || S.vaultSection !== id) S._animSection = true;
    S.activeTab = "vault";
    S.vaultSection = id;
    render();
  },
  aBack() {
    if (!tabById("vault")) S.tabs = [
      { id: "vault", type: "vault", title: "Vault", icon: I("server") },
      { id: "sftp", type: "sftp", title: "SFTP", icon: I("folder") },
    ];
    S._animSection = true;
    const t = tabById(S.activeTab);
    if (t && t.type === "vault") S.vaultSection = S.aPrev || "account";
    else { S.activeTab = "vault"; S.vaultSection = "sessions"; }
    render();
  },
  aKey(k) {
    const tab = tabById(S.activeTab);
    const sess = tab && (tab.sess || (tab.panes && tab.panes[tab.focused]));
    if (!sess) return;
    if (k === "ctrl") { S.aCtrl = !S.aCtrl; refreshKeybar(); return; }
    if (k === "ctrlc") { if (sess.busy) interruptSession(sess); else appendLine(sess, "^C", "dim"); return; }
    const wrap = sessEl(sess);
    const inp = wrap && wrap.querySelector(".term-input");
    if (k === "kbd") { if (inp) inp.focus(); return; }
    if (k === "esc") { toastInfo("Esc 已发送（演示）"); return; }
    if (k === "alt") { toastInfo("Alt 组合键：先按 Alt 再按字母（演示）"); return; }
    if (k === "tab") { if (inp) { inp.value += "  "; inp.focus(); } return; }
    if (k === "up" || k === "down") {
      if (!inp) return;
      if (k === "up" && sess.histIdx > 0) { sess.histIdx--; inp.value = sess.hist[sess.histIdx] || ""; }
      if (k === "down" && sess.histIdx < sess.hist.length) { sess.histIdx++; inp.value = sess.hist[sess.histIdx] || ""; }
      inp.focus(); return;
    }
    if (inp) inp.focus();
  },
  termMore(ev, tid) {
    ev.stopPropagation();
    const t = tabById(tid);
    const s = t.sess || (t.panes && t.panes[t.focused]);
    showMenu(ev.clientX, ev.clientY, [
      ["会话监控设置", () => watchModal(s.id, tid)],
      ["共享 Console", () => openShareModal(tid)],
      ["外观与终端", () => A.section("settings")],
      ["—"],
      [s && s.ended ? "重新连接" : "断开会话", () => { if (s && s.ended) A.reconnect(tid); else closeTab(tid); }, false, !(s && s.ended)],
    ]);
  },
  quickConnect(ev) {
    if (ev.key !== "Enter") return;
    const v = ev.target.value.trim();
    if (!v) return;
    const lower = v.toLowerCase();
    const hasExplicitTarget = v.includes("@") || v.includes(":") || /^ssh\s+/i.test(v);
    const found = S.hosts.find((h) => h.name.toLowerCase() === lower || (!hasExplicitTarget && h.name.toLowerCase().includes(lower)));
    if (found) {
      ev.target.value = "";
      S.filters.hosts = "";
      return openHost(found.id);
    }
    const parsed = parseQuickTarget(v);
    if (parsed) {
      ev.target.value = "";
      S.filters.hosts = "";
      startQuickTarget(parsed);
    } else toastInfo(quickFormat);
  },
  quickConnectBtn() { const i = $("#quickInput"); A.quickConnect({ key: "Enter", target: i }); },
  quickConnectUnsaved() {
    const parsed = parseQuickTarget(S.newQuery);
    if (!parsed) return toastInfo(quickFormat);
    S.newQuery = "";
    startQuickTarget(parsed);
  },
  newHostModal, newHostMenu(ev) {
    ev.stopPropagation();
    showMenu(ev.clientX, ev.clientY, [
      ["从 ~/.ssh/config 导入", () => {
        [["web-01.prod", "deploy"], ["db-01.prod", "admin"]].forEach(([name, user]) => {
          if (!S.hosts.some((h) => h.name === name)) S.hosts.push({ id: nid("h"), name, user, port: 22, type: "ssh", os: "ubuntu", group: "prod" });
        });
        render();
        toastInfo("已导入 2 台主机（含 ProxyJump / IdentityFile 映射），E2EE 同步中");
      }],
      ["新建分组…", () => promptModal("新建分组", "分组名称", "", (v) => {
        v = v.trim();
        if (!v) return;
        if (!S.groups.includes(v)) S.groups.push(v);
        render();
        toastInfo(`分组「${v}」已创建，可在主机编辑中选用`);
      })],
      ["导出主机 JSON", () => { download("harbor-hosts.json", JSON.stringify(S.hosts, null, 2), "application/json"); toastInfo("主机清单已导出（不含私钥）"); }],
    ]);
  },
  nhAuthChange() {
    const t = $("#nhType")?.value || "ssh";
    const a = $("#nhAuth")?.value || "ask";
    if ($("#nhKeyField")) $("#nhKeyField").style.display = t === "ssh" && a === "key" ? "block" : "none";
    if ($("#nhPassField")) $("#nhPassField").style.display = a === "password" ? "block" : "none";
  },
  nhTypeChange() {
    const t = $("#nhType").value;
    const isRemote = t === "rdp" || t === "vnc";
    if ($("#nhTunnel")) $("#nhTunnel").style.display = isRemote ? "flex" : "none";
    if ($("#nhAudioField")) $("#nhAudioField").style.display = t === "rdp" ? "block" : "none";
    if ($("#nhTunSwitchRow")) $("#nhTunSwitchRow").style.display = isRemote ? "flex" : "none";
    if ($("#nhAdvDetails") && isRemote) $("#nhAdvDetails").open = true;
    if ($("#nhAuthRow")) $("#nhAuthRow").style.display = t === "local" ? "none" : "flex";
    const keyOpt = $("#nhAuth")?.querySelector('option[value="key"]');
    if (keyOpt) keyOpt.hidden = t !== "ssh";
    if (t !== "ssh" && $("#nhAuth")?.value === "key") $("#nhAuth").value = "ask";
    A.nhAuthChange();
    $("#nhPort").value = t === "rdp" ? 3389 : t === "vnc" ? 5901 : t === "local" ? 0 : 22;
    if (isRemote && !$("#nhAddr").value.trim()) $("#nhAddr").value = "127.0.0.1";
  },
  saveHost() {
    const t = $("#nhType").value;
    const id = $("#nhId").value;
    const alias = $("#nhAlias").value.trim();
    const addr = $("#nhAddr").value.trim() || (t === "ssh" ? "10.0.0.5" : "127.0.0.1");
    const port = +$("#nhPort").value || (t === "rdp" ? 3389 : t === "vnc" ? 5901 : 22);
    const user = $("#nhUser").value.trim();
    const auth = t === "local" ? undefined : ($("#nhAuth")?.value || "ask");
    const keyId = t === "ssh" && auth === "key" ? ($("#nhKey")?.value || undefined) : undefined;
    const group = $("#nhGroup").value;
    const jump = $("#nhJump").value;
    const tun = (t === "rdp" || t === "vnc") && $("#nhTunOn").checked && jump !== "无";
    const remoteCfg = (t === "rdp" || t === "vnc") ? {
      resolution: $("#nhRes")?.value || "auto",
      customW: Math.max(640, +($("#nhCustomW")?.value || 1600)),
      customH: Math.max(480, +($("#nhCustomH")?.value || 900)),
      colorDepth: $("#nhColor")?.value || "32",
      audio: t === "rdp" ? ($("#nhAudio")?.value || "on") === "on" : false,
      clipboard: $("#nhClip")?.value || "both",
    } : undefined;
    const name = alias || addr;
    const sub = t === "local" ? "本机 shell · zsh" : tun ? `${t} · 经由 ${hostById(jump).name} 隧道` : t !== "ssh" ? (user ? `${t}, ${user}` : `${t} · 连接时输入`) : undefined;
    if (id && hostById(id)) {
      const h = hostById(id);
      Object.assign(h, { name, user, port, type: t, auth, keyId, group: group || undefined, via: tun ? jump : undefined, sub, remoteCfg });
      h.addr = t === "ssh" || t === "local" ? undefined : addr;
      h.os = t === "ssh" ? (h.os === "ubuntu" ? "ubuntu" : "generic") : t;
      closeModal(); render();
      toastInfo(`主机已更新，变更 5s 内经 E2EE 同步到其它设备`);
    } else {
      const h = { id: nid("h"), name, user, port, type: t, auth, keyId, os: t === "ssh" ? "generic" : t, group: group || undefined };
      if (t !== "ssh" && t !== "local") h.addr = addr;
      if (tun) h.via = jump;
      if (sub) h.sub = sub;
      if (remoteCfg) h.remoteCfg = remoteCfg;
      S.hosts.push(h);
      const editTid = A._editingConnectTab;
      A._editingConnectTab = null;
      closeModal();
      if (editTid) {
        const tab = tabById(editTid);
        if (isConnectingTab(tab)) {
          if (h.type === "rdp" || h.type === "vnc") openRemote(h, false, tab);
          else startSSHFlow(h, tab);
          toastInfo(`主机已保存并经 E2EE 同步到 ${Math.max(1, S.devices.length - 1)} 台其它设备`);
          return;
        }
      }
      render();
      toastInfo(`主机已保存并经 E2EE 同步到 ${Math.max(1, S.devices.length - 1)} 台其它设备`);
    }
  },
  newKeyModal() {
    modal(`<div class="modal"><div class="modal-head"><h3>${I("key", "sm")} 新建密钥</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
      <div class="modal-body">
      <div class="field-row">
        <div class="field" style="flex:1.3"><label>密钥名称</label><input type="text" id="nkName" value="id_ed25519_new"></div>
        <div class="field"><label>算法</label><select id="nkType"><option>ED25519</option><option>ECDSA P-256</option><option>RSA 4096</option><option>ED25519-SK (FIDO2)</option></select></div>
      </div>
      <div class="check-row"><div class="cr-label"><b>签名需生物识别</b><span class="cr-sub">macOS Touch ID / Android BiometricPrompt</span></div>
        <label class="switch"><input type="checkbox" name="opt" id="nkBio" checked><span class="sl"></span></label></div>
      <div class="field"><label>Passphrase（可选）</label><input type="password" name="passphrase" placeholder="为私钥添加额外口令保护"></div>
      </div><div class="modal-foot"><button class="btn" onclick="A.closeModal()">取消</button><button class="btn primary" onclick="A.saveKey()">生成密钥</button></div></div>`);
  },
  saveKey() {
    S.keys.push({ id: nid("k"), name: $("#nkName").value || "key", type: $("#nkType").value, fp: "SHA256:" + Math.random().toString(36).slice(2, 8) + "…", bio: $("#nkBio").checked, used: 0 });
    closeModal(); render(); toastInfo("密钥已生成（私钥仅存本机安全存储，密文同步）");
  },
  newForwardModal() {
    const sshHosts = S.hosts.filter((h) => h.type === "ssh");
    modal(`<div class="modal"><div class="modal-head"><h3>${I("fwd", "sm")} 新建端口转发</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
      <div class="modal-body">
      <div class="field-row">
        <div class="field"><label>转发类型</label><select id="nfKind" name="opt" onchange="const d=$('#nfDestRow');if(d)d.style.display=this.value==='Dynamic'?'none':'flex'">
          <option value="Local">Local (-L)</option><option value="Remote">Remote (-R)</option><option value="Dynamic">Dynamic SOCKS5 (-D)</option></select></div>
        <div class="field"><label>经由 SSH 主机</label><select id="nfVia" name="opt">${sshHosts.map((h) => `<option value="${esc(h.name)}">${h.user ? esc(h.user) + "@" : ""}${esc(h.name)}</option>`).join("")}</select></div>
      </div>
      <div class="field-row">
        <div class="field" style="flex:1.7"><label>本机绑定地址</label><input type="text" id="nfBindHost" name="field" value="127.0.0.1"></div>
        <div class="field"><label>监听端口</label><input type="number" id="nfBindPort" name="num" value="15432"></div>
      </div>
      <div class="field-row" id="nfDestRow">
        <div class="field" style="flex:1.7"><label>目标地址</label><input type="text" id="nfDestHost" name="field" value="db.internal"></div>
        <div class="field"><label>目标端口</label><input type="number" id="nfDestPort" name="num" value="5432"></div>
      </div>
      <div class="check-row"><div class="cr-label"><b>随主机连接自动启动</b><span class="cr-sub">连接到承载 SSH 主机时自动拉起此转发规则</span></div><label class="switch green"><input type="checkbox" name="opt" checked><span class="sl"></span></label></div>
      </div><div class="modal-foot"><button class="btn" onclick="A.closeModal()">取消</button>
      <button class="btn primary" onclick="A.saveForward()">保存并启动</button></div></div>`);
  },
  saveForward() {
    const kind = $("#nfKind")?.value || "Local";
    const bind = `${($("#nfBindHost")?.value || "127.0.0.1").trim()}:${($("#nfBindPort")?.value || "15432").trim()}`;
    const dest = kind === "Dynamic" ? "SOCKS5" : `${($("#nfDestHost")?.value || "db.internal").trim()}:${($("#nfDestPort")?.value || "5432").trim()}`;
    const via = $("#nfVia")?.value || "10.88.2.11";
    S.forwards.push({ id: nid("f"), kind, bind, dest, via, on: true, traffic: "0 KB" });
    closeModal(); render();
  },
  toggleForward(id, on) { const f = S.forwards.find((x) => x.id === id); f.on = on; render(); },
  newSnippetModal() {
    modal(`<div class="modal"><div class="modal-head"><h3>${I("braces", "sm")} 新建 Snippet</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
      <div class="modal-body">
      <div class="field-row">
        <div class="field" style="flex:1.6"><label>标题</label><input type="text" id="nsTitle" placeholder="重启服务"></div>
        <div class="field"><label>作用范围</label><select id="nsScope"><option value="全局">全局</option>${S.groups.map((g) => `<option value="分组: ${esc(g)}">分组: ${esc(g)}</option>`).join("")}</select></div>
      </div>
      <div class="field"><label>命令内容（支持 {{变量}} 占位）</label><textarea class="mono" rows="3" id="nsBody" placeholder="sudo systemctl restart {{service}}"></textarea></div>
      </div><div class="modal-foot"><button class="btn" onclick="A.closeModal()">取消</button><button class="btn primary" onclick="A.saveSnippet()">保存</button></div></div>`);
  },
  saveSnippet() {
    const idEl = $("#nsId");
    const title = $("#nsTitle").value || "未命名";
    const body = $("#nsBody").value || "echo hello";
    const scope = $("#nsScope")?.value || "全局";
    if (idEl && idEl.value) {
      const s = S.snippets.find((x) => x.id === idEl.value);
      if (s) { s.title = title; s.body = body; s.scope = scope; }
      closeModal(); render(); toastInfo("Snippet 已更新并同步");
    } else {
      S.snippets.push({ id: nid("s"), title, body, scope });
      closeModal(); render(); toastInfo("Snippet 已保存，5s 内同步到其它设备");
    }
  },
  sendSnippet(id) {
    const s = S.snippets.find((x) => x.id === id);
    const tab = tabById(S.activeTab);
    const sess = tab && (tab.sess || (tab.panes && tab.panes[tab.focused]));
    if (!sess || sess.ended || sess.busy) return toastInfo("请先打开一个终端会话再发送 Snippet");
    let body = s.body;
    const vars = body.match(/\{\{(\w+)\}\}/g);
    if (vars) { const v = prompt(`变量 ${vars[0]} 的值：`, "/var/log/app.log"); if (v === null) return; body = body.replace(/\{\{\w+\}\}/g, v); }
    runCommand(sess, body);
  },
  /* share */
  openShareModal,
  toggleShare(sid, tabId, on) {
    const sess = findSess(sid);
    sess.shared = on;
    const tab = tabById(tabId);
    if (on) {
      sess.participants = [];
      later(sess, () => {
        if (!sess.shared) return;
        const peer = isAndroid()
          ? { id: nid("p"), ico: I("laptop"), name: "Nian-MacBook Pro (macOS)", perm: sess.shareMode }
          : { id: nid("p"), ico: I("phone"), name: "Pixel 8 (Android)", perm: sess.shareMode };
        sess.participants.push(peer);
        notify({ kind: "info", title: `${peer.name.split(" (")[0]} 加入共享`, body: `正在${sess.shareMode === "collab" ? "协作" : "观看"}你的会话（快照已追平）`, tabId });
        if (!$("#modalRoot").hidden && $("#modalRoot")._renderShare) $("#modalRoot")._renderShare();
        if (S.activeTab === tabId) render();
      }, 3500);
    } else sess.participants = [];
    render();
    $("#modalRoot")._renderShare && $("#modalRoot")._renderShare();
  },
  shareMode(sid, mode) { const s = findSess(sid); s.shareMode = mode; s.participants.forEach((p) => (p.perm = mode)); $("#modalRoot")._renderShare(); },
  stopShare(sid, tabId) { const s = findSess(sid); s.shared = false; s.participants = []; closeModal(); render(); toastInfo("共享已停止，所有观看端已断开"); },
  kick(sid, pid, tabId) { const s = findSess(sid); s.participants = s.participants.filter((p) => p.id !== pid); $("#modalRoot")._renderShare(); render(); },
  copyLink(btn) { btn.textContent = "已复制 ✓"; setTimeout(() => (btn.textContent = "复制"), 1500); },
  joinByCode() {
    modal(`<div class="modal"><div class="modal-head"><h3>加入共享会话</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
      <div class="modal-body"><div class="field"><label>配对码</label><input type="text" name="field" placeholder="482 913" style="letter-spacing:4px;font-size:16px"></div>
      <div class="hintbox">配对码通过 PAKE 交换会话密钥，Relay 全程只见密文。新加入者先收全量快照，2s 内追平画面。</div></div>
      <div class="modal-foot"><button class="btn" onclick="A.closeModal()">取消</button><button class="btn primary" onclick="A.closeModal();A.toastInfo('已加入（演示）：快照追平，实时同屏')">加入</button></div></div>`);
  },
  /* watch */
  watchModal,
  setWatch(sid, on) { const s = findSess(sid); s.watch = on; render(); $("#modalRoot")._renderShare = null; A.watchModal(sid, s.tabId); },
  setWatchCfg(sid, k, on) { findSess(sid).watchCfg[k] = on; },
  testRule() { toastInfo("规则测试：样例「✔ Task completed」命中 ✓；流式 token 行不命中 ✓"); },
  /* tab context menu & operations */
  tabContextMenu(ev, tid) {
    const t = tabById(tid);
    if (!t || t.id === "vault" || t.id === "sftp" || t.type === "new") return;
    ev.preventDefault();
    ev.stopPropagation();
    const tabRect = ev.currentTarget?.getBoundingClientRect?.();
    const menuY = tabRect ? Math.max(ev.clientY, tabRect.bottom + 5) : ev.clientY;
    if (t.type === "term" && t.sess && !t.peer) {
      showMenu(ev.clientX, menuY, [
        ["复制窗口", () => A.duplicateTab(tid), false, false, { ico: "copy" }],
        ["复制窗口到新窗口", () => A.duplicateTabToWindow(tid), false, false, { ico: "extWin" }],
        ["—"],
        ["重命名 Tab 名", () => A.startRenameTab(tid), false, false, { ico: "edit" }],
        ["—"],
        ["横排分屏", () => A.splitTermTab(tid, "h"), false, false, { ico: "cols", kbd: "⌘D" }],
        ["竖排分屏", () => A.splitTermTab(tid, "v"), false, false, { ico: "rows", kbd: "⌘⇧D" }],
        ["会话监控配置", () => A.watchModal(t.sess.id, tid), false, false, { ico: "eye", badge: t.sess.watch ? "已开" : "" }],
        ["—"],
        ["关闭", () => A.closeTab(tid), false, true, { ico: "x" }],
      ], "tab-ctx-menu");
      return;
    }
    if (t.type === "remote") {
      const detached = !!(t.remote && t.remote.detached);
      const seamless = !!(t.remote && t.remote.seamless);
      const isRdp = t.host.type === "rdp";
      showMenu(ev.clientX, menuY, [
        [detached ? "收回主窗口" : "移至独立窗口", () => A.remoteToggleDetached(tid), !t.tunnelReady, false, { ico: detached ? "shrink" : "extWin" }],
        ...(isRdp ? [[seamless ? "退出融合模式" : "融合窗口模式 (RAIL)", () => A.remoteToggleSeamless(tid), !t.tunnelReady, false, { ico: "grid" }]] : []),
        ["—"],
        ["重命名 Tab 名", () => A.startRenameTab(tid), false, false, { ico: "edit" }],
        ["—"],
        ["关闭", () => A.closeTab(tid), false, true, { ico: "x" }],
      ], "tab-ctx-menu");
      return;
    }
    if (t.type === "workspace" || t.type === "connect" || t.peer) {
      showMenu(ev.clientX, menuY, [
        ["重命名 Tab 名", () => A.startRenameTab(tid), false, false, { ico: "edit" }],
        ["—"],
        ["关闭", () => A.closeTab(tid), false, true, { ico: "x" }],
      ], "tab-ctx-menu");
    }
  },
  duplicateTab(tid) {
    const idx = S.tabs.findIndex((x) => x.id === tid);
    if (idx < 0) return;
    const t = S.tabs[idx];
    if (t.type !== "term" || !t.sess) return;
    const host = t.sess.host ? { ...t.sess.host } : hostById("h4");
    const isLocal = !!t.sess.local;
    const copy = {
      id: nid("t"),
      type: "term",
      title: t.title,
      customTitle: !!t.customTitle,
      icon: t.icon || (isLocal ? osIco.local : (osIco[host.os] || I("server"))),
      local: isLocal,
      justAdded: true,
      termEnter: true,
    };
    copy.sess = newSession(copy.id, { host, local: isLocal });
    appendSeed(
      copy.sess,
      isLocal
        ? [["Harbor local shell — zsh (login)", "dim"], ["提示: 输入 help 查看演示命令", "dim"]]
        : MOTD.map((line) => [line, ""])
    );
    S.tabs.splice(idx + 1, 0, copy);
    switchTab(copy.id);
    toastInfo(`已复制会话标签页：${copy.title}`);
  },
  duplicateTabToWindow(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "term" || !t.sess) return;
    const host = t.sess.host || hostById("h4");
    const params = new URLSearchParams();
    params.set("dupTitle", t.title);
    if (t.sess.local) params.set("dupHost", "local");
    else if (host && hostById(host.id)) params.set("dupHost", host.id);
    else if (host) {
      params.set("dupHost", "unsaved");
      params.set("dupName", host.name || t.title);
      params.set("dupUser", host.user || "root");
      params.set("dupPort", String(host.port || 22));
    }
    params.set("appTheme", S.prefs.appTheme || "harbor-light");
    params.set("termTheme", S.prefs.theme || "harbor");
    params.set("font", S.prefs.font || "sf");
    params.set("fs", String(S.prefs.fs || 13));
    params.set("lh", String(S.prefs.lh || 1.5));
    const url = `${location.origin}${location.pathname}?${params.toString()}`;
    const win = window.open(url, "_blank", "width=1180,height=780");
    if (win) toastInfo(`已在新窗口打开会话：${t.title}`);
    else toastInfo(`已请求在新窗口打开「${t.title}」（若未弹出请允许浏览器弹窗）`);
  },
  startRenameTab(tid) {
    const t = tabById(tid);
    if (!t || t.id === "vault" || t.id === "sftp") return;
    S.renamingTabId = tid;
    S._renameCancelling = false;
    renderTabstrip();
  },
  renameTabKey(ev, tid) {
    ev.stopPropagation();
    if (ev.key === "Enter") {
      ev.preventDefault();
      A.commitRenameTab(tid, ev.target.value);
    } else if (ev.key === "Escape") {
      ev.preventDefault();
      A.cancelRenameTab();
    }
  },
  commitRenameTab(tid, raw) {
    if (S._renameCancelling || S.renamingTabId !== tid) return;
    const t = tabById(tid);
    S.renamingTabId = null;
    if (t) {
      const next = String(raw || "").trim();
      if (next && next !== t.title) {
        t.title = next;
        t.customTitle = true;
        for(const ws of S.tabs) {
          const panes=[...(ws.panes||[]),...Object.values(ws.mesh?.workScenes||{}).flatMap(scene=>scene.panes||[])];
          for(const p of panes)if(p.agent?.sourceTabId===tid){p.agent.displayName=next;p.adoptedFrom=next;}
        }
      }
    }
    if (tabById(S.activeTab)?.mesh?.enabled) render();
    else renderTabstrip();
  },
  cancelRenameTab() {
    S._renameCancelling = true;
    S.renamingTabId = null;
    renderTabstrip();
    setTimeout(() => { S._renameCancelling = false; }, 0);
  },
  /* workspace */
  splitTermTab(tid, dir = "h") {
    const t = tabById(tid);
    if (!t || t.type !== "term" || !t.sess) return;
    const existing = t.sess;
    const pickerPane = { id: nid("sess"), tabId: t.id, picking: true, lines: [], timers: [] };
    t.type = "workspace";
    t.icon = I("cols");
    if (!t.customTitle) t.title = "Workspace";
    t.sess = null;
    t.panes = [existing, pickerPane];
    t.focused = 1;
    t.broadcast = false;
    t.layout = { type: "split", id: nid("sp"), dir, ratio: 0.5, a: { type: "leaf", paneId: existing.id }, b: { type: "leaf", paneId: pickerPane.id } };
    S.activeTab = tid;
    render();
    toastInfo(`已${dir === "h" ? "横排" : "竖排"}分屏 · 请为新分屏选择主机`);
  },
  splitPane(tid, idx, dir = "h") {
    const t = tabById(tid);
    if (!t || t.type !== "workspace") return;
    ensureWorkspaceLayout(t);
    if (t.panes.length >= 6) { toastInfo("原型最多支持 6 个分屏"); return; }
    const target = t.panes[idx] || t.panes[0];
    if (!target) return;
    const pickerPane = { id: nid("sess"), tabId: t.id, picking: true, lines: [], timers: [] };
    t.panes.push(pickerPane);
    t.layout = splitTreeInsert(t.layout, target.id, dir, pickerPane.id);
    t.focused = t.panes.length - 1;
    render();
  },
  pickPaneHost(tid, idx, hostId) {
    const t = tabById(tid);
    const h = hostById(hostId);
    if (!t || t.type !== "workspace" || !h) return;
    const old = t.panes[idx];
    if (!old) return;
    const sess = newSession(t.id, { host: h, local: h.type === "local" });
    sess.id = old.id;
    appendSeed(sess, h.type === "local" ? [["Harbor Local Shell — zsh 5.9 (macOS arm64)", "dim"], ["~ %", "dim"]] : MOTD.map((x) => [x, ""]));
    t.panes[idx] = sess;
    t.focused = idx;
    render();
    focusTerminal();
    toastInfo(`已在分屏中连接 ${h.name}`);
  },
  closePane(tid, idx) {
    const t = tabById(tid);
    if (!t || t.type !== "workspace" || t.panes.length <= 1) return;
    const removed = t.panes[idx];
    if (!removed) return;
    (removed.timers || []).forEach(clearTimeout);
    t.panes.splice(idx, 1);
    if (t.mesh && t.mesh.enabled) {
      t.mesh.openPaneIds = (t.mesh.openPaneIds || []).filter((id) => id !== removed.id);
      if (removed.agent && removed.agent.id) {
        (t.mesh.lanes || []).forEach((l) => {
          l.memberIds = (l.memberIds || []).filter((mid) => mid !== removed.agent.id);
        });
      }
      rebuildWorkspaceVisibleLayout(t);
    } else {
      t.layout = splitTreeRemove(t.layout, removed.id);
      if (t.focused >= t.panes.length) t.focused = t.panes.length - 1;
      demoteWorkspaceIfSingle(t);
    }
    render();
    focusTerminal();
  },
  movePaneInWorkspace(tid, fromPaneId, targetPaneId, zone) {
    const t = tabById(tid);
    if (!t || t.type !== "workspace" || fromPaneId === targetPaneId) return;
    ensureWorkspaceLayout(t);
    if (zone === "center") {
      t.layout = splitTreeSwap(t.layout, fromPaneId, targetPaneId);
    } else {
      const dir = zone === "left" || zone === "right" ? "h" : "v";
      const before = zone === "left" || zone === "top";
      t.layout = splitTreeRemove(t.layout, fromPaneId);
      t.layout = splitTreeInsert(t.layout, targetPaneId, dir, fromPaneId, before);
    }
    if (t.mesh && t.mesh.enabled) {
      t.mesh.openPaneIds = splitTreeIds(t.layout);
    }
    const idx = t.panes.findIndex((p) => p.id === fromPaneId);
    if (idx >= 0) t.focused = idx;
    render();
    focusTerminal();
    toastInfo(zone === "center" ? "已交换分屏位置" : "已调整分屏布局位置");
  },
  detachPaneToTab(tid, paneId) {
    const t = tabById(tid);
    if (!t || t.type !== "workspace") return;
    const idx = t.panes.findIndex((p) => p.id === paneId);
    if (idx < 0) return;
    const pane = t.panes[idx];
    if (pane.picking) { A.closePane(tid, idx); return; }
    t.panes.splice(idx, 1);
    t.layout = splitTreeRemove(t.layout, paneId);
    if (t.focused >= t.panes.length) t.focused = Math.max(0, t.panes.length - 1);
    demoteWorkspaceIfSingle(t);
    const newTabId = nid("t");
    pane.tabId = newTabId;
    pane.broadcastMuted = false;
    const newTab = {
      id: newTabId,
      type: "term",
      title: pane.local ? "Local" : pane.host.name,
      icon: pane.local ? osIco.local : (osIco[pane.host.os] || I("server")),
      sess: pane,
      justAdded: true,
    };
    S.tabs.push(newTab);
    switchTab(newTab.id);
    toastInfo(`已将 ${newTab.title} 移出 Workspace 为独立标签页`);
  },
  mergeTabIntoTab(srcTabId, dstTabId, targetPaneId = null, zone = "right") {
    const srcTab = tabById(srcTabId);
    const dstTab = tabById(dstTabId);
    if (!srcTab || srcTab.type !== "term" || !srcTab.sess || !dstTab || srcTab.id === dstTab.id) return;
    if (dstTab.type !== "term" && dstTab.type !== "workspace") return;
    const srcIdx = S.tabs.findIndex((x) => x.id === srcTabId);
    if (srcIdx < 0) return;
    const incoming = srcTab.sess;
    S.tabs.splice(srcIdx, 1);
    const dir = zone === "left" || zone === "right" ? "h" : "v";
    const before = zone === "left" || zone === "top";
    if (dstTab.type === "term" && dstTab.sess) {
      const existing = dstTab.sess;
      incoming.tabId = dstTab.id;
      dstTab.type = "workspace";
      dstTab.title = "Workspace";
      dstTab.icon = I("cols");
      dstTab.sess = null;
      dstTab.panes = [existing, incoming];
      dstTab.focused = 1;
      dstTab.broadcast = false;
      dstTab.layout = {
        type: "split",
        id: nid("sp"),
        dir,
        ratio: 0.5,
        a: { type: "leaf", paneId: before ? incoming.id : existing.id },
        b: { type: "leaf", paneId: before ? existing.id : incoming.id },
      };
      S.activeTab = dstTab.id;
      render();
      focusTerminal();
      toastInfo(`已将 ${srcTab.title} 合并组建 Workspace`);
      return;
    }
    if (dstTab.type === "workspace") {
      if (dstTab.mesh && dstTab.mesh.enabled) {
        S.tabs.splice(srcIdx, 0, srcTab);
        A.wfAdoptRunningTab(dstTab.id, srcTabId, "", { type: "stage" });
        S.activeTab = dstTab.id;
        render();
        return;
      }
      ensureWorkspaceLayout(dstTab);
      if (dstTab.panes.length >= 6) {
        S.tabs.splice(srcIdx, 0, srcTab);
        toastInfo("原型最多支持 6 个分屏");
        return;
      }
      incoming.tabId = dstTab.id;
      dstTab.panes.push(incoming);
      const anchorId = targetPaneId || dstTab.panes[0].id;
      dstTab.layout = splitTreeInsert(dstTab.layout, anchorId, dir, incoming.id, before);
      dstTab.focused = dstTab.panes.length - 1;
      S.activeTab = dstTab.id;
      render();
      focusTerminal();
      toastInfo(`已将 ${srcTab.title} 合并加入 Workspace`);
    }
  },
  mergeTabIntoActive(dragTabId, targetPaneId, zone) {
    A.mergeTabIntoTab(dragTabId, S.activeTab, targetPaneId, zone);
  },
  togglePaneBroadcast(tid, idx) {
    const t = tabById(tid);
    if (!t || t.type !== "workspace" || !t.panes[idx]) return;
    const p = t.panes[idx];
    p.broadcastMuted = !p.broadcastMuted;
    render();
    focusTerminal();
    toastInfo(p.broadcastMuted ? `已排除 ${p.host.name}（不再接收键盘广播）` : `已恢复 ${p.host.name} 接收键盘广播`);
  },
  applyWorkspacePreset(tid, preset) {
    const t = tabById(tid);
    if (!t || t.type !== "workspace") return;
    if (preset === "grid4") {
      const defaults = [hostById("h1"), hostById("h2"), hostById("h3"), hostById("h4")];
      while (t.panes.length < 4) {
        const h = defaults[t.panes.length] || hostById("h2");
        const s = newSession(t.id, { host: h, local: h.type === "local" });
        appendSeed(s, h.type === "local" ? [["Harbor Local Shell — zsh 5.9 (macOS arm64)", "dim"]] : MOTD.map((x) => [x, ""]));
        t.panes.push(s);
      }
      const [p0, p1, p2, p3] = t.panes;
      t.panes = [p0, p1, p2, p3];
      t.layout = {
        type: "split", id: nid("sp"), dir: "v", ratio: 0.5,
        a: { type: "split", id: nid("sp"), dir: "h", ratio: 0.5, a: { type: "leaf", paneId: p0.id }, b: { type: "leaf", paneId: p1.id } },
        b: { type: "split", id: nid("sp"), dir: "h", ratio: 0.5, a: { type: "leaf", paneId: p2.id }, b: { type: "leaf", paneId: p3.id } },
      };
      t.focused = 0;
      render();
      focusTerminal();
      toastInfo("已切换为 2×2 四宫格分屏");
    }
  },
  resetSplitRatio(tid, splitId) {
    const t = tabById(tid);
    if (!t || t.type !== "workspace") return;
    const node = findSplitNode(t.layout, splitId);
    if (!node) return;
    node.ratio = 0.5;
    render();
    focusTerminal();
  },
  toggleBroadcast(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "workspace") return;
    t.broadcast = !t.broadcast;
    render();
    focusTerminal();
    const n = workspaceBroadcastTargets(t).length;
    toastInfo(t.broadcast ? `键盘输入广播已开启 · 实时同步至 ${n} 个分屏` : "键盘输入广播已关闭 · 仅当前分屏接收输入");
  },
  focusPane(tid, i) {
    if (S.mdDrawer && S.mdDrawer.tabId === tid && !S.mdDrawer.pinned) A.closeMdDrawer();
    const t = tabById(tid);
    if (t && t.mesh && t.mesh.boardOpen && !t.mesh.boardPinned) { t.mesh.boardOpen = false; mountBoardDrawerInPlace(t); }
    const changed = setWorkspacePaneFocus(t, i);
    if (changed && isAndroid()) render();
    const selection = window.getSelection();
    if (selection && !selection.isCollapsed && sessEl(t.panes[i])?.contains(selection.anchorNode)) return;
    focusTerminal();
  },
  termClick(ev, sid) {
    const s = findSess(sid);
    const tab = tabById(s.tabId);
    if (S.mdDrawer && S.mdDrawer.tabId === tab.id && !S.mdDrawer.pinned) A.closeMdDrawer();
    if (tab.type === "workspace") { A.focusPane(tab.id, tab.panes.indexOf(s)); return; }
    focusTerminal();
  },
  recoveryDemo(ev,sid) {
    const s = findSess(sid);
    showMenu(ev.clientX,ev.clientY,[
      ["断线 · 有缓冲", () => updateRecovery(s,{connected:false,count:2})],
      ["重连失败 · 超时", () => updateRecovery(s,{failed:true,connected:false,count:sshNotices.get(s)?.count || 0})],
      ["重连 · 有缓冲", () => updateRecovery(s,{connected:true,count:2})],
      ["重连 · 无缓冲", () => updateRecovery(s,{connected:true,count:0})]
    ]);
  },
  recoveryAction(sid,action) {
    const s = findSess(sid), state = sshNotices.get(s);
    if (!state) return;
    if (state.failed) {
      if (action === "details") modal(`<div class="modal"><div class="modal-head"><h3>技术详情</h3></div>
        <div class="modal-body">主机不可达或超时。检查网络或稍后重试。<code>SSH connection timed out (ETIMEDOUT)</code></div>
        <div class="modal-foot"><button class="btn" onclick="closeModal()">完成</button></div></div>`);
      if (action === "retry") updateRecovery(s,{connected:true,count:state.count});
      if (action === "close") updateRecovery(s,state.count ? {connected:false,count:state.count} : null);
      return;
    }
    if (action === "help") return modal(`<div class="modal"><div class="modal-body">标准 SSH 重连后新建 Shell，历史输出不代表原进程仍在运行。缓冲输入不会自动发送。</div><div class="modal-foot"><button class="btn" onclick="closeModal()">完成</button></div></div>`);
    if (action === "send") {
      if (!state.connected || !state.count) return;
      return confirmModal("发送缓冲输入？","将模拟向新 Shell 发送缓冲输入。","发送",() => {
        if (sshNotices.get(s) === state) updateRecovery(s,{connected:true,count:0});
      });
    }
    if (action === "discard") updateRecovery(s,{connected:state.connected,count:0});
    if (action === "expand") updateRecovery(s,{...state,folded:false});
    if (action === "close") updateRecovery(s,state.count ? {...state,folded:true} : null);
  },
  reconnect(tid) {
    const t = tabById(tid);
    const old = t.sess;
    t.sess = newSession(tid, { host: old.host, local: old.local });
    if (!old.local) updateRecovery(t.sess,{connected:true,count:0});
    appendSeed(t.sess, [["[重新连接成功 · 指数退避 3 次后恢复]", "dim"], ["提示: 远端会话已丢失，建议在 tmux 内工作以便 attach 恢复", "yellow"], ...MOTD.map((x) => [x, ""])]);
    render(); focusTerminal();
  },
  /* notifications */
  readAll() { S.notifications.forEach((n) => (n.unread = false)); updateBell(); renderNotifPanel(); },
  clearNotifs() { S.notifications = []; updateBell(); renderNotifPanel(); },
  openNotif(id) {
    const n = S.notifications.find((x) => x.id === id);
    n.unread = false; updateBell();
    if (n.tabId && tabById(n.tabId)) switchTab(n.tabId); else renderNotifPanel();
  },
  /* account */
  toggleSync(k, on) { S.sync[k] = on; toastInfo(`同步范围已更新：${k} ${on ? "开启" : "关闭"}（增量推送 ≤5s）`); },
  revokeDevice(id) {
    const d = S.devices.find((x) => x.id === id);
    S.devices = S.devices.filter((x) => x.id !== id);
    render(); toastInfo(`已吊销 ${d.name}：60s 内强制登出并停止同步`);
  },
  recoveryModal,
  /* sftp */
  xferTarget(from, name, to, hostId) {
    S.sftp[to] = hostId;
    closeModal();
    render();
    startTransfer(from, name);
  },
  sftpPick(side, hostId) {
    ensureSftp();
    if (S.sftp.pending[side]) S.sftp.pending[side].timers.forEach(clearTimeout);
    const isLocal = hostId === "local";
    const h = isLocal ? null : hostById(hostId);
    const p = { side, host: hostId, lines: [], timers: [] };
    S.sftp.pending[side] = p;
    S.sftp.selected = null;
    render();
    const stages = isLocal
      ? ["Opening local filesystem (loopback)…", "SFTP ready · /Users/nian"]
      : [`Resolving ${h.name}…`, `Connecting to ${h.name}:${h.port}…`, "Host key verified (known_hosts ✓)", "Authenticating using publickey (id_ed25519)…", "Authentication succeeded", "Opening SFTP channel (subsystem)…"];
    stages.forEach((line, i) => p.timers.push(setTimeout(() => {
      p.lines.push(line);
      if (S.activeTab === "sftp") render();
      if (i === stages.length - 1) p.timers.push(setTimeout(() => {
        if (S.sftp.pending[side] !== p) return;
        S.sftp.pending[side] = null;
        S.sftp[side] = hostId;
        render();
      }, 420));
    }, 260 * (i + 1))));
  },
  sftpCancelPending(side) {
    ensureSftp();
    const sides = side ? [side] : ["left", "right"];
    sides.forEach((s) => {
      if (S.sftp.pending[s]) S.sftp.pending[s].timers.forEach(clearTimeout);
      S.sftp.pending[s] = null;
    });
    render();
  },
  sftpReset() {
    ensureSftp();
    ["left", "right"].forEach((s) => { if (S.sftp.pending[s]) S.sftp.pending[s].timers.forEach(clearTimeout); });
    const running = S.transfers.some((t) => t.state === "run");
    S.transfers.forEach((t) => clearInterval(t.timer));
    S.transfers = [];
    S.sftp = { left: null, right: null, selected: null, pending: { left: null, right: null }, showLog: true };
    ensureSftp();
    renderXfer();
    render();
    const btn = document.querySelector("[data-sftp-reset]");
    if (btn && !matchMedia("(prefers-reduced-motion: reduce)").matches) {
      btn.classList.add("spin");
      setTimeout(() => btn.classList.remove("spin"), 460);
    }
    toastInfo(running ? "SFTP 已重置：双栏回到选择主机，进行中传输已取消" : "SFTP 已重置：双栏回到选择主机");
  },
  sftpHideLog() { S.sftp.showLog = !S.sftp.showLog; render(); },
  sftpStartOver(side = "left", hostId = "h2") { A.sftpCancelPending(side); A.sftpPick(side, hostId); },
  sftpSelect(key) {
    S.sftp.selected = S.sftp.selected === key ? null : key;
    S.sftp.all = { left: false, right: false };
    render();
  },
  sftpDbl(side, name) {
    ensureSftp();
    if (name === "..") return A.sftpUp(side);
    const e = sftpList(side).find((f) => f[0] === name);
    if (e && e[3] === "folder") {
      S.sftp.path[side].push(name);
      S.sftp.fwdStack[side] = [];
      S.sftp.selected = null;
      render();
    } else startTransfer(side, name);
  },
  sftpUp(side) {
    ensureSftp();
    if (S.sftp.path[side].length <= 1) return toastInfo("已到根目录");
    S.sftp.fwdStack[side].push(S.sftp.path[side].pop());
    S.sftp.selected = null;
    render();
  },
  sftpFwd(side) {
    ensureSftp();
    if (!S.sftp.fwdStack[side].length) return;
    S.sftp.path[side].push(S.sftp.fwdStack[side].pop());
    render();
  },
  sftpCrumb(side, i) {
    ensureSftp();
    S.sftp.path[side] = S.sftp.path[side].slice(0, i + 1);
    S.sftp.fwdStack[side] = [];
    S.sftp.selected = null;
    render();
  },
  sftpFilterToggle(side) {
    ensureSftp();
    S.sftp.filterOpen[side] = !S.sftp.filterOpen[side];
    render();
    const i = document.querySelector(`[data-filt="sftp-${side}"]`);
    if (i) i.focus();
  },
  sftpFilter(side, v) { S.sftp.filter[side] = v; renderKeepFocus(); },
  sftpPickFilter(side, v) { ensureSftp(); S.sftp.pickFilter[side] = v; renderKeepFocus(); },
  sftpActions(ev, side) {
    ev.stopPropagation();
    ensureSftp();
    const selKey = S.sftp.selected;
    const hasSel = selKey && selKey.startsWith(side);
    const idx = hasSel ? +selKey.slice(side.length) : -1;
    const entry = hasSel ? sftpFiles(side)[idx] : null;
    const isFolder = entry && entry[3] === "folder";
    showMenu(ev.clientX, ev.clientY, [
      ["Open", () => { if (isFolder) A.sftpDbl(side, entry[0]); else toastInfo(`${entry[0]} 已下载到临时目录并用系统应用打开，保存时提示回传`); }, !entry],
      ["Copy to target pane", () => startTransfer(side, entry[0]), !entry || isFolder],
      ["Rename…", () => A.sftpRename(side, idx), !entry],
      ["Delete…", () => A.sftpDelete(side, idx), !entry, true],
      ["—"],
      ["Refresh", () => { render(); toastInfo("目录已刷新"); }],
      ["New Folder…", () => A.sftpNewFolder(side)],
      [S.sftp.showDot[side] ? "Hide Hidden Files" : "Show Hidden Files", () => { S.sftp.showDot[side] = !S.sftp.showDot[side]; render(); }],
      ["Edit Permissions…", () => A.sftpChmod(side, idx), !entry],
      ["Select All", () => { S.sftp.all[side] = true; render(); }],
      ["—"],
      ["Close Pane", () => { S.sftp[side] = null; S.sftp.selected = null; render(); }, false, true],
    ]);
  },
  sftpRename(side, idx) {
    const entry = sftpFiles(side)[idx];
    if (!entry) return;
    promptModal("重命名", "新文件名", entry[0], (v) => {
      if (!v.trim()) return;
      entry[0] = v.trim();
      S.sftp.selected = null;
      render();
      toastInfo("已重命名（远端 POSIX rename，原子操作）");
    });
  },
  sftpDelete(side, idx) {
    const entry = sftpFiles(side)[idx];
    if (!entry) return;
    confirmModal("删除文件", `确定删除 <b>${esc(entry[0])}</b>？删除后 9 秒内可撤销。`, "删除", () => {
      const list = sftpList(side);
      const i = list.indexOf(entry);
      list.splice(i, 1);
      S.sftp.selected = null;
      render();
      undoToast(`已删除 ${entry[0]}`, () => { list.splice(Math.min(i, list.length), 0, entry); render(); });
    });
  },
  sftpNewFolder(side) {
    promptModal("新建文件夹", "名称", "new-folder", (v) => {
      sftpList(side).push([v.trim() || "new-folder", "Nov 17, " + now(), "--", "folder"]);
      render();
      toastInfo("文件夹已创建");
    });
  },
  sftpChmod(side, idx) {
    const entry = sftpFiles(side)[idx];
    if (!entry) return;
    promptModal("修改权限", "chmod 数值", entry[3] === "folder" ? "755" : "644", (v) => {
      toastInfo(`chmod ${esc(v.trim() || "644")} ${esc(entry[0])} 已应用`);
    });
  },
  xferPause(id) {
    const t = S.transfers.find((x) => x.id === id);
    if (!t?.resumable || t.state !== "run") return;
    clearInterval(t.timer);
    t.state = "paused";
    renderXfer();
  },
  xferResume(id) {
    const t = S.transfers.find((x) => x.id === id);
    if (t?.state !== "paused") return;
    if (S.sftp[t.from] !== t.source || S.sftp[t.to] !== t.destination) return toastInfo("请先在原栏重新连接原主机");
    t.state = "run";
    t.timer = setInterval(t.tick, 120);
    renderXfer();
  },
  xferRemove(id) {
    const t = S.transfers.find((x) => x.id === id);
    if (t?.state !== "paused") return;
    confirmModal("移除续传记录？", `移除 <b>${esc(t.name)}</b> 的记录后无法继续此任务。磁盘上的未完成文件和最终文件均会保留。`, "移除记录", () => {
      if (t.state !== "paused") return;
      S.transfers = S.transfers.filter((x) => x !== t);
      renderXfer();
    });
  },
  xferCancel(id) {
    const t = S.transfers.find((x) => x.id === id);
    if (!t || t.state !== "run") return;
    clearInterval(t.timer);
    t.state = "cancel";
    delete t.tick;
    renderXfer();
  },
  xferClear() { S.transfers = S.transfers.filter((t) => t.state === "run" || t.state === "paused"); renderXfer(); },
};

/* ---------- dropdown menu ---------- */
let _ctxHostId = null;
let _ctxHostBatch = false;
let _ctxRemoteKey = null;
function showMenu(x, y, items, extraCls = "", mountRoot = null) {
  closeMenu();
  const fsOpen = document.body.classList.contains("remote-fs-open") && $("#remoteFullscreenRoot");
  const root = mountRoot || (fsOpen ? $("#remoteFullscreenRoot") : (isAndroid() ? $("#phone") : $("#window")));
  const rect = root.getBoundingClientRect();
  const m = document.createElement("div");
  m.className = extraCls ? `menu ${extraCls}` : "menu"; m.id = "ctxMenu";
  items.forEach((it) => {
    if (it[0] === "—") { const s = document.createElement("div"); s.className = "sep"; m.appendChild(s); return; }
    if (it[0] === "#HEAD") { const hd = document.createElement("div"); hd.className = "menu-head"; hd.textContent = it[1]; m.appendChild(hd); return; }
    const b = document.createElement("button");
    b.type = "button";
    const opts = it[4] || {};
    if (opts.ico || opts.kbd || opts.keycap || opts.badge || opts.checked) {
      b.innerHTML = `${opts.ico ? `<span class="m-ico">${I(opts.ico, "sm")}</span>` : ""}<span class="m-lbl">${esc(it[0])}</span>${opts.badge ? `<span class="m-badge">${esc(opts.badge)}</span>` : ""}${opts.keycap ? `<span class="m-keycap">${esc(opts.keycap)}</span>` : ""}${opts.kbd ? `<span class="m-kbd">${esc(opts.kbd)}</span>` : ""}${opts.checked ? `<span class="m-check">${I("check", "sm")}</span>` : ""}`;
    } else {
      b.textContent = it[0];
    }
    if (opts.checked) b.classList.add("is-checked");
    if (it[2]) b.disabled = true;
    if (it[3]) b.classList.add("red");
    b.onclick = (ev) => { ev.stopPropagation(); closeMenu(); it[1] && it[1](); };
    m.appendChild(b);
  });
  m.style.visibility = "hidden";
  root.appendChild(m);
  const mw = m.offsetWidth || 224;
  const mh = m.offsetHeight || items.length * 36;
  m.style.left = Math.max(8, Math.min(x - rect.left, rect.width - mw - 10)) + "px";
  m.style.top = Math.max(8, Math.min(y - rect.top, rect.height - mh - 10)) + "px";
  m.style.visibility = "";
  setTimeout(() => document.addEventListener("click", closeMenu, { once: true }), 0);
}
function closeMenu() {
  const m = $("#ctxMenu");
  if (m) m.remove();
  _ctxHostId = null;
  _ctxHostBatch = false;
  _ctxRemoteKey = null;
  document.querySelectorAll(".host-card.ctx-active, .host-row.ctx-active").forEach((el) => el.classList.remove("ctx-active"));
  document.querySelectorAll(".r-pop-btn.open").forEach((el) => el.classList.remove("open"));
  if (document.body.classList.contains("remote-fs-open")) scheduleFsBarHide(280);
}

/* ---------- static wiring ---------- */
document.addEventListener("click", (e) => {
  if (!e.target.closest(".split-btn-wrap")) {
    const cur = tabById(S.activeTab);
    if (cur && cur.splitOpen) { cur.splitOpen = false; syncSplitMenu(cur); }
  }
  const b = e.target.closest("[data-bell]");
  if (!b) return;
  e.stopPropagation();
  const p = $("#notifPanel");
  p.hidden = !p.hidden;
  if (!p.hidden) renderNotifPanel();
});
$("#bellBtn").insertAdjacentHTML("afterbegin", I("bell", "md"));
$("#tabAdd").addEventListener("click", (e) => {
  e.stopPropagation();
  openNewTab();
});
document.querySelectorAll("#modeSwitch button").forEach((b) => b.addEventListener("click", () => setMode(b.dataset.mode)));
$("#modalRoot").addEventListener("click", (e) => { if (e.target === $("#modalRoot")) closeModal(); });
document.addEventListener("pointerdown", (e) => {
  const resizer = e.target.closest(".split-resizer");
  if (!resizer || e.button !== 0) return;
  e.preventDefault();
  const tid = resizer.dataset.resizeTab;
  const splitId = resizer.dataset.resizeSplit;
  const dir = resizer.dataset.resizeDir;
  const tab = tabById(tid);
  const node = tab && findSplitNode(tab.layout, splitId);
  const group = resizer.closest(".split-group");
  if (!node || !group) return;
  const rect = group.getBoundingClientRect();
  const children = [...group.children].filter((el) => el.classList.contains("split-child"));
  resizer.classList.add("dragging");
  document.body.classList.add(dir === "h" ? "resizing-h" : "resizing-v");
  const onMove = (ev) => {
    const raw = dir === "h" ? (ev.clientX - rect.left) / rect.width : (ev.clientY - rect.top) / rect.height;
    node.ratio = Math.min(0.82, Math.max(0.18, raw));
    const pctA = Math.round(node.ratio * 1000) / 10;
    const pctB = Math.round((100 - pctA) * 10) / 10;
    if (children[0]) children[0].style.flex = `0 0 calc(${pctA}% - 3px)`;
    if (children[1]) children[1].style.flex = `0 0 calc(${pctB}% - 3px)`;
  };
  const onUp = () => {
    resizer.classList.remove("dragging");
    document.body.classList.remove("resizing-h", "resizing-v");
    window.removeEventListener("pointermove", onMove);
    window.removeEventListener("pointerup", onUp);
  };
  window.addEventListener("pointermove", onMove);
  window.addEventListener("pointerup", onUp);
});

/* ---------- Workspace pane drag-dock & Tab <-> Workspace drag merge/detach ---------- */
function computeDockZone(rect, x, y, allowCenter) {
  const nx = (x - rect.left) / Math.max(1, rect.width);
  const ny = (y - rect.top) / Math.max(1, rect.height);
  if (allowCenter && nx > 0.28 && nx < 0.72 && ny > 0.28 && ny < 0.72) return "center";
  const dL = nx, dR = 1 - nx, dT = ny, dB = 1 - ny;
  const m = Math.min(dL, dR, dT, dB);
  if (m === dL) return "left";
  if (m === dR) return "right";
  if (m === dT) return "top";
  return "bottom";
}

function showPaneDropOverlay(targetEl, zone) {
  let ov = $("#paneDropOverlay");
  if (!targetEl || !zone) {
    if (ov) ov.remove();
    return;
  }
  if (!ov) {
    ov = document.createElement("div");
    ov.id = "paneDropOverlay";
    ov.className = "pane-drop-overlay";
    document.body.appendChild(ov);
  }
  const r = targetEl.getBoundingClientRect();
  let l = r.left, t = r.top, w = r.width, h = r.height;
  if (zone === "left") w = r.width / 2;
  else if (zone === "right") { l = r.left + r.width / 2; w = r.width / 2; }
  else if (zone === "top") h = r.height / 2;
  else if (zone === "bottom") { t = r.top + r.height / 2; h = r.height / 2; }
  ov.style.left = (l + 3) + "px";
  ov.style.top = (t + 3) + "px";
  ov.style.width = Math.max(0, w - 6) + "px";
  ov.style.height = Math.max(0, h - 6) + "px";
  ov.dataset.zone = zone;
}

let _treeDragSuppress = false;
let _wfDragSuppress = false;

function closeWfCardPop() {
  document.getElementById("wfCardPop")?.remove();
  document.querySelectorAll(".wfa-pill.open, .wfs-loop-btn.open").forEach((el) => el.classList.remove("open"));
}

function clearWfDropHighlights() {
  document.querySelectorAll(".drop-over, .drop-adopt").forEach((el) => {
    el.classList.remove("drop-over", "drop-adopt");
  });
}

function resolveWfDropAtPoint(clientX, clientY, excludePrimaryId = "") {
  clearWfDropHighlights();
  const hit = document.elementFromPoint(clientX, clientY);
  if (!hit) return null;
  const sbEl = hit.closest('[data-wf-drop="standby"]');
  if (sbEl && (!excludePrimaryId || sbEl.dataset.primaryId !== excludePrimaryId)) {
    sbEl.classList.add("drop-over");
    return { type: "standby", primaryId: sbEl.dataset.primaryId, hint: `松开设为 @${sbEl.dataset.primaryId} 的待命替补` };
  }
  const nsEl = hit.closest('[data-wf-drop="new-stage"]');
  if (nsEl) {
    nsEl.classList.add("drop-over");
    return { type: "new-stage", insertAt: Number(nsEl.dataset.insertAt || 0), hint: "松开在此插入新阶段并放入" };
  }
  const stEl = hit.closest('[data-wf-drop="stage"]');
  if (stEl) {
    stEl.classList.add("drop-over");
    return { type: "stage", laneId: stEl.dataset.laneId, hint: `松开放入「${stEl.dataset.laneName || "此阶段"}」` };
  }
  const ltEl = hit.closest('.mt-group[data-tree-group]');
  if (ltEl && ltEl.dataset.treeGroup && !ltEl.dataset.treeGroup.startsWith("__")) {
    ltEl.classList.add("drop-adopt");
    return { type: "stage", laneId: ltEl.dataset.treeGroup, hint: "松开放入左侧对应流程阶段" };
  }
  return null;
}

document.addEventListener("pointerdown", (e) => {
  if (!e.target.closest("#wfCardPop, [data-card-cli], [data-card-model], [data-loop-trigger]")) {
    closeWfCardPop();
  }
  if (e.button !== 0 || isAndroid()) return;
  // 1) Dragging a workspace pane header -> dock/swap inside workspace, minimize to left tree (if mesh), OR detach to top tabstrip
  const paneHead = e.target.closest(".pane-head");
  if (paneHead && !e.target.closest("button")) {
    const paneEl = paneHead.closest(".pane[data-pane-id]");
    if (!paneEl) return;
    const tid = paneEl.dataset.wsTab;
    const paneId = paneEl.dataset.paneId;
    const tab = tabById(tid);
    const pane = tab && tab.panes && tab.panes.find((p) => p.id === paneId);
    if (!tab || !pane) return;
    const meshOn = !!(tab.mesh && tab.mesh.enabled);
    const startX = e.clientX, startY = e.clientY;
    let active = false, ghost = null, detachReady = false, minimizeReady = false, targetPaneId = null, dropZone = null;
    const label = pane.agent ? `@${pane.agent.id}` : (pane.picking ? "空白分屏" : (pane.local ? "Local · zsh" : pane.host.name));
    const defaultHint = meshOn ? "拖到其他分屏调整位置 · 拖回左侧编队树最小化" : "拖到其他分屏调整位置 · 拖到顶部标签栏移出";

    const onMove = (ev) => {
      if (!active) {
        if (Math.hypot(ev.clientX - startX, ev.clientY - startY) < 8) return;
        active = true;
        document.body.classList.add("pane-dragging");
        paneEl.classList.add("pane-src-dragging");
        ghost = document.createElement("div");
        ghost.className = "pane-drag-ghost";
        ghost.innerHTML = `${I("cols", "sm")} <div><b>${esc(label)}</b><small>${defaultHint}</small></div>`;
        document.body.appendChild(ghost);
      }
      ghost.style.left = (ev.clientX + 12) + "px";
      ghost.style.top = (ev.clientY - 16) + "px";
      const hint = ghost.querySelector("small");
      const sidebar = meshOn ? document.querySelector(`[data-mesh-sidebar="${tid}"]`) : null;
      const sbRect = sidebar ? sidebar.getBoundingClientRect() : null;
      if (sbRect && ev.clientX >= sbRect.left && ev.clientX <= sbRect.right + 6 && ev.clientY >= sbRect.top && ev.clientY <= sbRect.bottom) {
        minimizeReady = true; detachReady = false; targetPaneId = null; dropZone = null;
        showPaneDropOverlay(null, null);
        $(".titlebar")?.classList.remove("tab-drop-active");
        sidebar.classList.add("drop-minimize");
        if (hint) hint.textContent = "松开最小化到左侧编队树（继续后台运行）";
        return;
      }
      minimizeReady = false;
      if (sidebar) sidebar.classList.remove("drop-minimize");
      const titlebar = $(".titlebar");
      const tbRect = titlebar ? titlebar.getBoundingClientRect() : null;
      if (!meshOn && tbRect && ev.clientY <= tbRect.bottom + 8 && ev.clientX >= tbRect.left && ev.clientX <= tbRect.right) {
        detachReady = true; targetPaneId = null; dropZone = null;
        showPaneDropOverlay(null, null);
        titlebar.classList.add("tab-drop-active");
        if (hint) hint.textContent = "松开移出 Workspace 为独立标签页";
        return;
      }
      detachReady = false;
      if (titlebar) titlebar.classList.remove("tab-drop-active");
      const hit = document.elementFromPoint(ev.clientX, ev.clientY);
      const targetEl = hit && hit.closest(".pane[data-pane-id]");
      if (targetEl && targetEl.dataset.paneId !== paneId && targetEl.dataset.wsTab === tid) {
        const zone = computeDockZone(targetEl.getBoundingClientRect(), ev.clientX, ev.clientY, true);
        targetPaneId = targetEl.dataset.paneId;
        dropZone = zone;
        showPaneDropOverlay(targetEl, zone);
        const zLbl = { left: "停靠到左侧", right: "停靠到右侧", top: "停靠到上方", bottom: "停靠到下方", center: "交换两个分屏位置" }[zone];
        if (hint) hint.textContent = zLbl;
      } else {
        targetPaneId = null; dropZone = null;
        showPaneDropOverlay(null, null);
        if (hint) hint.textContent = defaultHint;
      }
    };
    const cleanup = () => {
      window.removeEventListener("pointermove", onMove);
      window.removeEventListener("pointerup", onUp);
      window.removeEventListener("pointercancel", onCancel);
      document.body.classList.remove("pane-dragging");
      paneEl.classList.remove("pane-src-dragging");
      $(".titlebar")?.classList.remove("tab-drop-active");
      document.querySelector(`[data-mesh-sidebar="${tid}"]`)?.classList.remove("drop-minimize");
      showPaneDropOverlay(null, null);
      if (ghost) ghost.remove();
    };
    const onUp = () => {
      cleanup();
      if (!active) return;
      if (minimizeReady) A.meshMinimizePane(tid, paneId);
      else if (detachReady) A.detachPaneToTab(tid, paneId);
      else if (targetPaneId && dropZone) A.movePaneInWorkspace(tid, paneId, targetPaneId, dropZone);
    };
    const onCancel = () => cleanup();
    window.addEventListener("pointermove", onMove);
    window.addEventListener("pointerup", onUp);
    window.addEventListener("pointercancel", onCancel);
    return;
  }

  // 1b) Dragging any member from the left vertical tree (or collapsed rail) -> drop onto center workspace to split/dock freely
  const treeItem = e.target.closest(".mt-item[data-tree-pane], .mt-rail-dot[data-tree-pane]");
  if (treeItem && !(treeItem.classList.contains("mt-item") && e.target.closest("button"))) {
    const tid = treeItem.dataset.treeTab;
    const paneId = treeItem.dataset.treePane;
    const tab = tabById(tid);
    const pane = tab && tab.panes && tab.panes.find((p) => p.id === paneId);
    if (!tab || !tab.mesh || !tab.mesh.enabled || !pane) return;
    const ag = pane.agent || { id: "agent", roleTitle: "" };
    const startX = e.clientX, startY = e.clientY;
    let active = false, ghost = null, targetPaneId = null, dropZone = null;

    const onMove = (ev) => {
      if (!active) {
        if (Math.hypot(ev.clientX - startX, ev.clientY - startY) < 7) return;
        active = true;
        _treeDragSuppress = true;
        document.body.classList.add("pane-dragging");
        treeItem.classList.add("mt-src-dragging");
        ghost = document.createElement("div");
        ghost.className = "pane-drag-ghost";
        ghost.innerHTML = `${I("cols", "sm")} <div><b>@${esc(ag.id)}</b><small>拖到右侧终端区自由拼屏（左 / 右 / 上 / 下 / 替换）</small></div>`;
        document.body.appendChild(ghost);
      }
      ghost.style.left = (ev.clientX + 12) + "px";
      ghost.style.top = (ev.clientY - 16) + "px";
      const hint = ghost.querySelector("small");
      const hit = document.elementFromPoint(ev.clientX, ev.clientY);
      const targetEl = hit && hit.closest(".pane[data-pane-id]");
      if (targetEl && targetEl.dataset.wsTab === tid && targetEl.dataset.paneId !== paneId) {
        const zone = computeDockZone(targetEl.getBoundingClientRect(), ev.clientX, ev.clientY, true);
        targetPaneId = targetEl.dataset.paneId;
        dropZone = zone;
        showPaneDropOverlay(targetEl, zone);
        const zLbl = { left: "停靠到左侧分屏", right: "停靠到右侧分屏", top: "停靠到上方分屏", bottom: "停靠到下方分屏", center: "替换此终端（原终端最小化到左侧）" }[zone];
        if (hint) hint.textContent = zLbl;
      } else {
        const wsCanvas = hit && hit.closest(`.workspace[data-ws-canvas="${tid}"]`);
        if (wsCanvas && !tab.layout) {
          targetPaneId = null;
          dropZone = "empty";
          showPaneDropOverlay(wsCanvas, "center");
          if (hint) hint.textContent = `松开在此展开 @${ag.id} 全宽终端`;
        } else {
          targetPaneId = null;
          dropZone = null;
          showPaneDropOverlay(null, null);
          if (hint) hint.textContent = "拖到右侧终端区自由拼屏（左 / 右 / 上 / 下 / 替换）";
        }
      }
    };
    const cleanup = () => {
      window.removeEventListener("pointermove", onMove);
      window.removeEventListener("pointerup", onUp);
      window.removeEventListener("pointercancel", onCancel);
      document.body.classList.remove("pane-dragging");
      treeItem.classList.remove("mt-src-dragging");
      showPaneDropOverlay(null, null);
      if (ghost) ghost.remove();
      if (active) setTimeout(() => { _treeDragSuppress = false; }, 0);
    };
    const onUp = () => {
      const didDrop = active && dropZone;
      const tId = targetPaneId, z = dropZone;
      cleanup();
      if (didDrop) A.meshDropPane(tid, paneId, tId, z);
    };
    const onCancel = () => cleanup();
    window.addEventListener("pointermove", onMove);
    window.addEventListener("pointerup", onUp);
    window.addEventListener("pointercancel", onCancel);
    return;
  }

  // 1c) Dragging on Visual Workflow Canvas: CLI blocks, Running Tab chips, or Agent/Standby cards
  const wfDragEl = e.target.closest("[data-wf-drag]");
  if (wfDragEl) {
    const kind = wfDragEl.dataset.wfDrag;
    if (e.target.closest(".work-person-remove")) return;
    if (kind === "agent" && !wfDragEl.dataset.workRoster && !wfDragEl.dataset.workNodeMember && e.target.closest("button, input, select, textarea")) return;
    const tid = wfDragEl.dataset.wfTab;
    const tab = tabById(tid);
    if (!tab || !tab.mesh || !tab.mesh.enabled) return;
    const cliId = wfDragEl.dataset.cliId || "";
    const srcTabId = wfDragEl.dataset.srcTab || "";
    const srcPaneId = wfDragEl.dataset.srcPane || "";
    const srcLaneId = wfDragEl.dataset.srcLane || "";
    const paneId = wfDragEl.dataset.paneId || "";
    const movingPane = paneId ? (tab.panes || []).find((x) => x.id === paneId) : null;
    const excludePrimaryId = movingPane && movingPane.agent ? movingPane.agent.id : "";
    const dragLabel = kind === "cli"
      ? `${cliEngineById(cliId).name.replace(" CLI", "")} 积木`
      : kind === "tab"
        ? (wfDragEl.dataset.dragTitle || "运行中终端 Tab")
        : (tab.mesh.workDesign && movingPane?.agent ? agentDisplayName(movingPane.agent) : `@${excludePrimaryId || "agent"}`);
    const defaultHint = tab.mesh.workDesign
      ? (srcLaneId ? "拖到其他工作节点移动（按住 Alt 同时保留原工作）" : "拖到一项工作上，安排这位成员参与")
      : "拖入任意阶段框、连线 + 号，或拖到成员卡底设为替补";
    const startX = e.clientX, startY = e.clientY;
    let active = false, ghost = null, wfDrop = null, lastAlt = false;

    const onMove = (ev) => {
      lastAlt = !!ev.altKey;
      if (!active) {
        if (Math.hypot(ev.clientX - startX, ev.clientY - startY) < 6) return;
        active = true;
        _wfDragSuppress = true;
        closeWfCardPop();
        document.body.classList.add("pane-dragging");
        wfDragEl.classList.add("src-dragging");
        ghost = document.createElement("div");
        ghost.className = "pane-drag-ghost";
        const avatarLead = tab.mesh.workDesign && movingPane?.agent ? workAvatarHTML(movingPane, "", true) : I("nodes", "sm");
        ghost.innerHTML = `${avatarLead} <div><b>${esc(dragLabel)}</b><small>${defaultHint}</small></div>`;
        document.body.appendChild(ghost);
      }
      ghost.style.left = (ev.clientX + 12) + "px";
      ghost.style.top = (ev.clientY - 16) + "px";
      wfDrop = resolveWfDropAtPoint(ev.clientX, ev.clientY, excludePrimaryId);
      if (srcLaneId && wfDrop && wfDrop.type === "stage" && wfDrop.laneId === srcLaneId) {
        clearWfDropHighlights();
        wfDrop = null;
      }
      const hint = ghost.querySelector("small");
      if (hint) {
        if (srcLaneId && wfDrop && wfDrop.type === "stage") {
          const dstName = tab.mesh.lanes?.find((l) => l.id === wfDrop.laneId)?.name || "目标工作";
          hint.textContent = ev.altKey ? `松开同时加入「${dstName}」` : `松开移至「${dstName}」（按住 Alt 复制）`;
        } else {
          hint.textContent = wfDrop ? wfDrop.hint : defaultHint;
        }
      }
    };
    const cleanup = () => {
      window.removeEventListener("pointermove", onMove);
      window.removeEventListener("pointerup", onUp);
      window.removeEventListener("pointercancel", onCancel);
      document.body.classList.remove("pane-dragging");
      wfDragEl.classList.remove("src-dragging");
      clearWfDropHighlights();
      if (ghost) ghost.remove();
      if (active) setTimeout(() => { _wfDragSuppress = false; }, 0);
    };
    const onUp = (ev) => {
      const target = active ? wfDrop : null;
      const copy = !!(ev?.altKey || lastAlt);
      cleanup();
      if (target) {
        A.wfHandleCanvasDrop(tid, { kind, cliId, srcTabId, srcPaneId, srcLaneId, paneId, copy }, target);
      }
    };
    const onCancel = () => cleanup();
    window.addEventListener("pointermove", onMove);
    window.addEventListener("pointerup", onUp);
    window.addEventListener("pointercancel", onCancel);
    return;
  }

  // 1d) Dragging a connected RDP/VNC tab out of the titlebar -> detach into PD-style independent window
  const remoteTabEl = e.target.closest(".tab[data-tab-id]:not(.term)");
  if (remoteTabEl && !e.target.closest(".t-close, .tab-action, .tab-rename-input")) {
    const srcTabId = remoteTabEl.dataset.tabId;
    const srcTab = tabById(srcTabId);
    if (srcTab && srcTab.type === "remote" && srcTab.tunnelReady && !srcTab.remote?.detached) {
      const startX = e.clientX, startY = e.clientY;
      let active = false, ghost = null, readyDetach = false;
      const onMove = (ev) => {
        if (!active) {
          if (Math.hypot(ev.clientX - startX, ev.clientY - startY) < 12) return;
          active = true;
          _tabDragSuppress = true;
          document.body.classList.add("pane-dragging");
          remoteTabEl.classList.add("tab-src-dragging");
          ghost = document.createElement("div");
          ghost.className = "pane-drag-ghost";
          ghost.innerHTML = `${I("extWin", "sm")} <div><b>${esc(srcTab.title)}</b><small>向下拖出顶栏以独立窗口打开</small></div>`;
          document.body.appendChild(ghost);
        }
        ghost.style.left = (ev.clientX + 12) + "px";
        ghost.style.top = (ev.clientY - 16) + "px";
        const barRect = $(".titlebar")?.getBoundingClientRect();
        readyDetach = barRect ? (ev.clientY > barRect.bottom + 32 || ev.clientY < barRect.top - 24) : Math.abs(ev.clientY - startY) > 42;
        const hint = ghost.querySelector("small");
        if (hint) hint.textContent = readyDetach ? "松开以类 PD 独立精简窗口打开（隐藏标签栏）" : "继续拖离顶栏以独立窗口打开";
      };
      const cleanup = () => {
        window.removeEventListener("pointermove", onMove);
        window.removeEventListener("pointerup", onUp);
        window.removeEventListener("pointercancel", onCancel);
        document.body.classList.remove("pane-dragging");
        remoteTabEl.classList.remove("tab-src-dragging");
        if (ghost) ghost.remove();
        if (active) setTimeout(() => { _tabDragSuppress = false; }, 120);
      };
      const onUp = () => {
        const shouldDetach = active && readyDetach;
        cleanup();
        if (shouldDetach) A.remoteToggleDetached(srcTabId);
      };
      const onCancel = () => cleanup();
      window.addEventListener("pointermove", onMove);
      window.addEventListener("pointerup", onUp);
      window.addEventListener("pointercancel", onCancel);
      return;
    }
  }

  // 2) Dragging any single-host terminal tab -> drop onto another term/workspace tab, Visual Workflow Canvas, OR active view
  const tabEl = e.target.closest(".tab.term[data-tab-id]");
  if (tabEl && !e.target.closest(".t-close, .tab-action, .tab-rename-input")) {
    const srcTabId = tabEl.dataset.tabId;
    const srcTab = tabById(srcTabId);
    if (!srcTab || srcTab.type !== "term" || !srcTab.sess) return;
    const hasMergePeer = S.tabs.some((x) => x.id !== srcTabId && (x.type === "term" || x.type === "workspace"));
    if (!hasMergePeer) return;
    const startX = e.clientX, startY = e.clientY;
    let active = false, ghost = null, mergeTabId = null, targetPaneId = null, dropZone = null, wfDrop = null;

    const clearTabMergeHover = () => document.querySelectorAll(".tab.tab-merge-hover").forEach((el) => el.classList.remove("tab-merge-hover"));

    const onMove = (ev) => {
      if (!active) {
        if (Math.hypot(ev.clientX - startX, ev.clientY - startY) < 10) return;
        active = true;
        _tabDragSuppress = true;
        document.body.classList.add("pane-dragging");
        tabEl.classList.add("tab-src-dragging");
        ghost = document.createElement("div");
        ghost.className = "pane-drag-ghost";
        ghost.innerHTML = `${I("cols", "sm")} <div><b>${esc(srcTab.title)}</b><small>拖入协作流程阶段、替补槽或其他终端合并</small></div>`;
        document.body.appendChild(ghost);
      }
      ghost.style.left = (ev.clientX + 12) + "px";
      ghost.style.top = (ev.clientY - 16) + "px";
      const hint = ghost.querySelector("small");
      clearTabMergeHover();
      clearWfDropHighlights();
      mergeTabId = null; targetPaneId = null; dropZone = null; wfDrop = null;

      const hit = document.elementFromPoint(ev.clientX, ev.clientY);
      const hoverTabEl = hit && hit.closest(".tab.term[data-tab-id]");
      if (hoverTabEl && hoverTabEl.dataset.tabId !== srcTabId) {
        const hoverTab = tabById(hoverTabEl.dataset.tabId);
        if (hoverTab && (hoverTab.type === "term" || hoverTab.type === "workspace")) {
          mergeTabId = hoverTab.id;
          hoverTabEl.classList.add("tab-merge-hover");
          showPaneDropOverlay(null, null);
          if (hint) hint.textContent = hoverTab.type === "workspace" ? `松开将运行中终端拉入「${hoverTab.title}」` : `松开与「${hoverTab.title}」合并为 Workspace`;
          return;
        }
      }

      const dstTab = tabById(S.activeTab);
      if (dstTab && srcTabId !== dstTab.id && dstTab.type === "workspace" && dstTab.mesh && dstTab.mesh.enabled) {
        const meshTarget = resolveWfDropAtPoint(ev.clientX, ev.clientY, "");
        if (meshTarget) {
          wfDrop = meshTarget;
          showPaneDropOverlay(null, null);
          if (hint) hint.textContent = `接入运行中终端：${meshTarget.hint}`;
          return;
        }
      }

      if (dstTab && srcTabId !== dstTab.id && (dstTab.type === "term" || dstTab.type === "workspace")) {
        const targetPane = hit && hit.closest(".pane[data-pane-id]");
        const targetTerm = hit && hit.closest(".term-view[data-term-tab]");
        const targetEl = targetPane || targetTerm;
        if (targetEl) {
          const zone = computeDockZone(targetEl.getBoundingClientRect(), ev.clientX, ev.clientY, false);
          targetPaneId = targetPane ? targetPane.dataset.paneId : null;
          dropZone = zone;
          showPaneDropOverlay(targetEl, zone);
          const zLbl = { left: "停靠到左侧组建 Workspace", right: "停靠到右侧组建 Workspace", top: "停靠到上方组建 Workspace", bottom: "停靠到下方组建 Workspace" }[zone];
          if (hint) hint.textContent = zLbl;
          return;
        }
      }
      showPaneDropOverlay(null, null);
      if (hint) hint.textContent = "拖入协作流程阶段、替补槽或其他终端合并";
    };
    const cleanup = () => {
      window.removeEventListener("pointermove", onMove);
      window.removeEventListener("pointerup", onUp);
      window.removeEventListener("pointercancel", onCancel);
      document.body.classList.remove("pane-dragging");
      tabEl.classList.remove("tab-src-dragging");
      clearTabMergeHover();
      clearWfDropHighlights();
      showPaneDropOverlay(null, null);
      if (ghost) ghost.remove();
      if (active) setTimeout(() => { _tabDragSuppress = false; }, 120);
    };
    const onUp = () => {
      const meshDst = wfDrop;
      cleanup();
      if (!active) return;
      if (meshDst && S.activeTab) A.wfAdoptRunningTab(S.activeTab, srcTabId, "", meshDst);
      else if (mergeTabId) A.mergeTabIntoTab(srcTabId, mergeTabId, null, "right");
      else if (dropZone) A.mergeTabIntoActive(srcTabId, targetPaneId, dropZone);
    };
    const onCancel = () => cleanup();
    window.addEventListener("pointermove", onMove);
    window.addEventListener("pointerup", onUp);
    window.addEventListener("pointercancel", onCancel);
  }
});

document.addEventListener("keydown", (e) => {
  if (e.key === "Escape" && document.getElementById("wfCardPop")) {
    e.preventDefault();
    closeWfCardPop();
    return;
  }
  if ((_ctxHostId || _ctxHostBatch) && !e.metaKey && !e.ctrlKey && !e.altKey) {
    const tag = (e.target && e.target.tagName) || "";
    if (tag !== "INPUT" && tag !== "TEXTAREA" && tag !== "SELECT") {
      if (e.key === "Enter") {
        e.preventDefault();
        const batch = _ctxHostBatch;
        const id = _ctxHostId;
        closeMenu();
        if (batch) A.batchConnectHosts();
        else if (id) A.openHost(id);
        return;
      }
      if (!(_ctxHostBatch) && _ctxHostId && e.key.toLowerCase() === "e") { e.preventDefault(); const id = _ctxHostId; closeMenu(); A.editHostModal(id); return; }
    }
  }
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "a" && !isAndroid() && S.activeTab === "vault" && S.vaultSection === "hosts" && $("#modalRoot").hidden) {
    const tag = (e.target && e.target.tagName) || "";
    if (tag !== "INPUT" && tag !== "TEXTAREA" && tag !== "SELECT") {
      e.preventDefault();
      S.selectedHosts = filteredHosts().map((h) => h.id);
      syncHostSelectionUI();
      return;
    }
  }
  const remoteWrap = document.activeElement?.closest?.(".desktop-wrap[data-remote-tab]");
  const remoteFocusedTab = remoteWrap ? tabById(remoteWrap.dataset.remoteTab) : null;
  const remotePassthrough = !!(remoteFocusedTab && remoteFocusedTab.type === "remote" && remoteFocusedTab.remote?.keyPassthrough);
  if (remotePassthrough && (e.metaKey || e.ctrlKey) && ["k", "t", "d", "b", "m"].includes(e.key.toLowerCase())) {
    e.preventDefault();
    return;
  }
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") { e.preventDefault(); if (S.pal) closeModal(); else palette(); return; }
  if ((e.metaKey || e.ctrlKey) && e.shiftKey && e.key.toLowerCase() === "t" && !isAndroid()) { e.preventDefault(); A.reopenClosedTab(); return; }
  if ((e.metaKey || e.ctrlKey) && !e.shiftKey && e.key.toLowerCase() === "t" && !isAndroid()) { e.preventDefault(); openNewTab(); }
  if (e.metaKey && e.key.toLowerCase() === "d" && !isAndroid()) {
    const cur = tabById(S.activeTab);
    if (cur && cur.type === "term") { e.preventDefault(); A.splitTermTab(cur.id, e.shiftKey ? "v" : "h"); return; }
    if (cur && cur.type === "workspace") { e.preventDefault(); A.splitPane(cur.id, cur.focused, e.shiftKey ? "v" : "h"); return; }
  }
  if ((e.metaKey || e.ctrlKey) && e.shiftKey && e.key.toLowerCase() === "b") {
    const cur = tabById(S.activeTab);
    if (cur && cur.type === "workspace") { e.preventDefault(); A.toggleBroadcast(cur.id); return; }
  }
  if ((e.metaKey || e.ctrlKey) && e.shiftKey && e.key.toLowerCase() === "m") {
    const cur = tabById(S.activeTab);
    const activeSess = cur && (cur.type === "term" ? cur.sess : cur.type === "workspace" ? cur.panes[cur.focused] : null);
    if (S.mdDrawer && S.mdDrawer.tabId === cur?.id) { e.preventDefault(); A.closeMdDrawer(); return; }
    if (activeSess && activeSess.mdOffer) { e.preventDefault(); A.openMdDrawer(activeSess.id); return; }
  }
  if (e.key === "Escape") {
    if (S.dropPreview) {
      A.dismissDropPreview();
      return;
    }
    if (S.mdDrawer && $("#modalRoot").hidden && !$("#ctxMenu")) {
      A.closeMdDrawer();
      return;
    }
    const fsTab = S.tabs.find((t) => t.type === "remote" && t.remote && t.remote.fullscreen);
    if (fsTab && $("#modalRoot").hidden && !$("#ctxMenu")) {
      A.remoteToggleFullscreen(fsTab.id);
      return;
    }
    const cur = tabById(S.activeTab);
    if (cur && cur.splitOpen) { cur.splitOpen = false; syncSplitMenu(cur); }
    const hadOverlay = !$("#modalRoot").hidden || !$("#notifPanel").hidden || !!$("#ctxMenu");
    closeModal(); closeNotifPanel(); closeMenu();
    if (!hadOverlay && S.selectedHosts.length) A.clearHostSelection();
  }
});
document.addEventListener("fullscreenchange", () => {
  if (!document.fullscreenElement) {
    const fsTab = S.tabs.find((t) => t.type === "remote" && t.remote && t.remote.fullscreen);
    if (fsTab) { fsTab.remote.fullscreen = false; render(); }
  }
});

/* ---------- appearance & terminal settings (FR-15 / FR-21) ---------- */
const APP_THEMES = [
  { id: "harbor-light", name: "Harbor 经典", tag: "默认 · 海港青", bar: "#18272f", tab: "#263a45", termTab: "#1a4050", termBorder: "rgba(64,196,224,.45)", side: "#f7fafb", main: "#eff4f5", card: "#ffffff", accent: "#0d7a9e", txt: "#16242c" },
  { id: "nordic-mist", name: "极地白霜", tag: "全浅色", bar: "#e3eaf2", tab: "#ffffff", termTab: "#f2f7ff", termBorder: "rgba(37,99,235,.32)", side: "#fafcff", main: "#f3f6fa", card: "#ffffff", accent: "#2563eb", txt: "#141e30" },
  { id: "warm-sand", name: "暖砂纸韵", tag: "暖浅色", bar: "#2a231f", tab: "#403630", termTab: "#4d3527", termBorder: "rgba(235,134,80,.42)", side: "#faf6f0", main: "#f3ede4", card: "#fffdf9", accent: "#c8622e", txt: "#26201b" },
  { id: "midnight-slate", name: "午夜深蓝", tag: "暗色", bar: "#0c1220", tab: "#1b2640", termTab: "#172e54", termBorder: "rgba(77,150,255,.45)", side: "#0f1524", main: "#131a2b", card: "#1a2338", accent: "#3b8bff", txt: "#e7eefb" },
  { id: "graphite-pro", name: "石墨极客", tag: "暗灰", bar: "#111216", tab: "#23252f", termTab: "#252642", termBorder: "rgba(124,131,255,.45)", side: "#131519", main: "#17191e", card: "#20232b", accent: "#6b72ff", txt: "#eceef4" },
  { id: "forest-night", name: "松林夜色", tag: "护眼暗绿", bar: "#0b1411", tab: "#192b24", termTab: "#143629", termBorder: "rgba(52,211,153,.45)", side: "#0d1713", main: "#111d18", card: "#172720", accent: "#1eb880", txt: "#e4f2ec" },
];
const TERM_FONTS = {
  sf: { label: "SF Mono / JetBrains Mono（默认）", stack: '"SF Mono", "JetBrains Mono", ui-monospace, Menlo, Consolas, monospace' },
  menlo: { label: "Menlo / Monaco（经典紧凑）", stack: 'Menlo, Monaco, "Cascadia Mono", Consolas, monospace' },
  fira: { label: "Fira Code（等宽代码）", stack: '"Fira Code", "SF Mono", ui-monospace, Menlo, monospace' },
  system: { label: "系统等宽（ui-monospace）", stack: 'ui-monospace, "Cascadia Code", "DejaVu Sans Mono", monospace' },
};
const THEMES = [
  ["harbor", "Harbor 柔雾", "默认护眼"],
  ["nord", "Nord 极夜", "低反差"],
  ["catppuccin", "Catppuccin 摩卡", "柔和粉彩"],
  ["gruvbox", "Gruvbox 暖棕", "零蓝光"],
  ["everforest", "Everforest 森雾", "长看护眼"],
  ["solarized", "Solarized 暗青", "等明度"],
  ["paper-warm", "暖羊皮纸", "浅色护眼"],
  ["light", "晨雾浅灰", "柔浅色"],
];
const THEME_META = {
  harbor: { bg: "#162028", fg: "#cad6de", bright: "#e2ecef", green: "#5ec49e", dim: "#7a909e" },
  nord: { bg: "#2e3440", fg: "#d8dee9", bright: "#eceff4", green: "#a3be8c", dim: "#7b88a1" },
  catppuccin: { bg: "#1e1e2e", fg: "#cdd6f4", bright: "#e4e9fc", green: "#a6e3a1", dim: "#7f849c" },
  gruvbox: { bg: "#282828", fg: "#d4be98", bright: "#ebdbb2", green: "#a9b665", dim: "#928374" },
  everforest: { bg: "#272e33", fg: "#d3c6aa", bright: "#e4dcc8", green: "#a7c080", dim: "#859289" },
  solarized: { bg: "#002b36", fg: "#93a1a1", bright: "#eee8d5", green: "#859900", dim: "#657b83" },
  "paper-warm": { bg: "#fdf6e3", fg: "#586e75", bright: "#073642", green: "#5f8700", dim: "#93a1a1" },
  light: { bg: "#f2f5f7", fg: "#334155", bright: "#0f172a", green: "#1f845a", dim: "#7c8b9c" },
};
const swatch = (id) => (THEME_META[id] || THEME_META.harbor).green;

function applyPrefs() {
  document.documentElement.style.setProperty("--term-fs", S.prefs.fs + "px");
  document.documentElement.style.setProperty("--term-lh", String(S.prefs.lh));
  const f = TERM_FONTS[S.prefs.font] || TERM_FONTS.sf;
  document.documentElement.style.setProperty("--term-font", f.stack);
  document.body.dataset.termTheme = S.prefs.theme;
  document.body.dataset.appTheme = S.prefs.appTheme || "harbor-light";
}

function settingsView() {
  const p = S.prefs;
  const curApp = p.appTheme || "harbor-light";
  return `<div class="scroll" style="padding-top:14px">
    <div class="panel" style="margin-bottom:14px"><h4>${I("palette")} 软件外观主题</h4><div class="p-sub">作用于整个应用界面（标题栏、侧栏、卡片、弹窗、SFTP 与移动端），与终端配色相互独立，支持 E2EE 跨端同步。</div>
      <div class="app-theme-grid">${APP_THEMES.map((t) => `
        <button class="app-theme-card ${curApp === t.id ? "on" : ""}" type="button" onclick="A.setPref('appTheme','${t.id}')">
          <span class="atc-win">
            <span class="atc-bar" style="background:${t.bar}">
              <span class="atc-dot" style="background:#ff5f57"></span><span class="atc-dot" style="background:#febc2e"></span><span class="atc-dot" style="background:#28c840"></span>
              <span class="atc-tab" style="background:${t.tab}"></span>
              <span class="atc-tab-term" style="background:${t.termTab};border-color:${t.termBorder}"></span>
            </span>
            <span class="atc-body">
              <span class="atc-side" style="background:${t.side}">
                <span class="atc-sline" style="background:${t.accent};width:85%"></span>
                <span class="atc-sline" style="background:${t.txt};width:70%;opacity:.25"></span>
                <span class="atc-sline" style="background:${t.txt};width:78%;opacity:.25"></span>
              </span>
              <span class="atc-main" style="background:${t.main}">
                <span class="atc-card" style="background:${t.card}"><span class="atc-ico" style="background:${t.accent}"></span><span class="atc-txt" style="background:${t.txt}"></span></span>
                <span class="atc-card" style="background:${t.card}"><span class="atc-ico" style="background:#e95420"></span><span class="atc-txt" style="background:${t.txt}"></span></span>
                <span class="atc-card" style="background:${t.card}"><span class="atc-ico" style="background:#22a06b"></span><span class="atc-txt" style="background:${t.txt}"></span></span>
                <span class="atc-card" style="background:${t.card}"><span class="atc-ico" style="background:#f0a13a"></span><span class="atc-txt" style="background:${t.txt}"></span></span>
              </span>
            </span>
          </span>
          <span class="atc-meta"><span class="atc-name">${t.name} ${curApp === t.id ? I("check", "sm") : ""}</span><span class="atc-tag">${t.tag}</span></span>
        </button>`).join("")}
      </div>
    </div>
    <div class="set-grid">
      <div class="panel"><h4>${I("terminal")} 终端主题与排版</h4><div class="p-sub">低反差护眼调色，正文柔和不刺眼；实时应用到所有会话与分屏，经 E2EE 跨端同步。</div>
        <div class="theme-grid">${THEMES.map(([id, lbl, tag]) => { const m = THEME_META[id]; return `
          <button class="theme-card ${p.theme === id ? "on" : ""}" type="button" onclick="A.setPref('theme','${id}')">
            <span class="theme-prev" style="background:${m.bg}">
              <span><span style="color:${m.green}">nian@host:~$</span> <span style="color:${m.bright}">ai-task</span></span>
              <span style="color:${m.fg}">Reading 42 files · src/vt.c</span>
              <span style="color:${m.green}">✔ Task completed (6.1s)</span>
            </span>
            <span class="tc-meta"><span class="tc-name">${lbl} ${p.theme === id ? I("check", "sm") : ""}</span><span class="tc-tag">${tag}</span></span></button>`; }).join("")}
        </div>
        <div class="field" style="margin-top:16px"><label for="termFont">终端字体</label>
          <select id="termFont" name="termFont" onchange="A.setPref('font',this.value)">${Object.entries(TERM_FONTS).map(([id, f]) => `<option value="${id}" ${(p.font || "sf") === id ? "selected" : ""}>${f.label}</option>`).join("")}</select></div>
        <div class="field" style="margin-top:12px"><label for="tabMode">标签栏显示</label>
          <select id="tabMode" name="tabMode" aria-describedby="tabModeHint" onchange="A.setTabMode(this.value)">${Object.entries(TAB_MODE_LABELS).map(([mode, label]) => `<option value="${mode}" ${p.tabMode === mode ? "selected" : ""}>${label}</option>`).join("")}</select>
          <div class="cr-sub" id="tabModeHint" style="margin-top:6px">Vault / SFTP 在多标签时始终缩为图标，其余标签按此策略显示。</div></div>
        <div class="slider-row"><label>字号 <b id="fsVal">${p.fs} px</b></label>
          <input type="range" name="fs" min="10" max="20" step="1" value="${p.fs}" oninput="A.setPref('fs',+this.value)"></div>
        <div class="slider-row"><label>行距 <b id="lhVal">${(+p.lh).toFixed(1)}</b></label>
          <input type="range" name="lh" min="1.2" max="2" step="0.1" value="${p.lh}" oninput="A.setPref('lh',+this.value)"></div>
        <div class="check-row" style="margin-top:16px"><div class="cr-label"><span>Autocomplete <span class="beta" style="border-color:var(--line);color:var(--text-3)">BETA</span></span><span class="cr-sub">基于 Shell History 的本地补全，历史不出设备</span></div>
          <label class="switch green"><input type="checkbox" name="opt" ${p.autocomplete ? "checked" : ""} onchange="A.setPref('autocomplete',this.checked)"><span class="sl"></span></label></div>
        <div class="field" style="margin-top:16px"><label for="startupPolicy">退出与启动恢复策略（FR-24）</label>
          <select id="startupPolicy" name="startupPolicy" onchange="A.setPref('startupPolicy',this.value)">
            <option value="ask" ${(p.startupPolicy || "ask") === "ask" ? "selected" : ""}>每次退出时询问（推荐 · 记住上次勾选）</option>
            <option value="restore" ${p.startupPolicy === "restore" ? "selected" : ""}>始终自动恢复上次窗口与分屏布局</option>
            <option value="clean" ${p.startupPolicy === "clean" ? "selected" : ""}>始终打开干净的 Vault 工作台</option>
          </select>
          <div class="cr-sub" style="margin-top:6px">仅保存布局与主机元数据，严禁落盘明文终端输出与凭据；异常崩溃一律在顶部弹恢复横幅，绝不自动直连防循环。</div></div>
        <div class="check-row" style="margin-top:10px"><div class="cr-label"><span>Linux 关闭窗口最小化到托盘</span><span class="cr-sub">启用时 Linux 点窗口 ✕ 仅收至托盘保活，真正退出时才触发退出确认（FR-16）</span></div>
          <label class="switch green"><input type="checkbox" name="opt" ${p.linuxTrayMinimize !== false ? "checked" : ""} onchange="A.setPref('linuxTrayMinimize',this.checked)"><span class="sl"></span></label></div>
        <div class="field" style="margin-top:16px"><label for="sshDropMode">文件拖拽行为（FR-25 · 支持直接拖入本机文件）</label>
          <select id="sshDropMode" name="sshDropMode" onchange="A.setPref('sshDropMode',this.value)">
            <option value="dual" ${(p.sshDropMode || "dual") === "dual" ? "selected" : ""}>SSH 双区落点（左上传到远端目录 / 右仅插文件名 · 推荐）</option>
            <option value="upload" ${p.sshDropMode === "upload" ? "selected" : ""}>SSH 始终直接上传（按住 ⌥/Alt 改插文件名）</option>
            <option value="filename" ${p.sshDropMode === "filename" ? "selected" : ""}>SSH 始终插入文件名（按住 ⌥/Alt 改上传）</option>
          </select>
          <div class="cr-sub" style="margin-top:6px">Local 终端始终直接插入转义路径（按住 ⌥/Alt 仅插文件名）；RDP 走 L1 剪贴板/L2 Helper 双向拖放；VNC 借道 SSH/SFTP。</div></div>
        <div class="check-row" style="margin-top:10px"><div class="cr-label"><span>SSH 拖入上传后自动插入远端路径</span><span class="cr-sub">例如先敲 <code>tar -xzf </code> 再拖包上传，完成后自动补全远端文件路径</span></div>
          <label class="switch green"><input type="checkbox" name="opt" ${p.sshDropAutoInsert ? "checked" : ""} onchange="A.setPref('sshDropAutoInsert',this.checked)"><span class="sl"></span></label></div>
        <div style="margin-top:12px;display:flex;flex-wrap:wrap;gap:8px">
          <button class="btn sm" type="button" onclick="A.demoFileDrop()">${I("folder", "sm")} 演练文件拖拽落区</button>
          <button class="btn sm" type="button" onclick="A.reopenClosedTab()">${I("refresh", "sm")} 重开刚关闭 (${S.closedTabs.length}) · ⌘⇧T</button>
          <button class="btn sm" type="button" onclick="A.requestQuit('menu')">${I("plug", "sm")} 体验退出确认框</button>
          <button class="btn sm" type="button" onclick="A.simulateCrashRestart()">${I("info", "sm")} 模拟异常崩溃重启</button>
          <button class="btn sm" type="button" onclick="A.resetPrefs()">${I("refresh", "sm")} 恢复默认</button>
        </div>
      </div>
      <div class="panel"><h4>${I("terminal")} 实时预览</h4><div class="p-sub">拖动左侧滑杆 / 切换终端主题与字体，立即生效。</div>
        <div class="term-view pref-preview">
          <div class="term-toolbar"><span class="tt-title">${I("ubuntu")} ssh nian@10.88.2.11</span><div class="spacer"></div><button class="tbtn on">${I("eye")} 监控 开</button></div>
          <div class="term-scroll">
            <div class="term-line dim">Welcome to Ubuntu 24.04.4 LTS (GNU/Linux 7.0.0 x86_64)</div>
            <div class="term-line"><span class="term-prompt">nian@10.88.2.11:~$ </span><span class="term-line white" style="display:inline">ai-task</span></div>
            <div class="term-line">projects/  deploy/  src/server.c  docker-compose.yml</div>
            <div class="term-line dim">⠸ Applying edits to src/server.c · 128 tests passed</div>
            <div class="term-line ok">✔ Task completed — 3 files changed, tests green. (6.1s)</div>
            <div class="term-inputline"><span class="term-prompt">nian@10.88.2.11:~$ </span><span class="rcur" style="color:var(--t-green,#5ec49e)">█</span></div>
          </div>
          <div class="term-status"><span class="ok">● 已连接</span><span>xterm-256color</span><span style="margin-left:auto">scrollback 10,000 行</span></div>
        </div>
        <div class="hintbox" style="margin-top:12px">外观设置属于同步范围「外观与设置」（FR-11）；字号 / 行距 / 字体 / 主题在 macOS · Linux · Android 三端一致。</div>
      </div>
    </div></div>`;
}

/* ---------- focus-preserving render & undo ---------- */
function renderKeepFocus() {
  const a = document.activeElement;
  let key = null, sel = null;
  if (a && (a.tagName === "INPUT" || a.tagName === "TEXTAREA" || a.tagName === "SELECT")) {
    key = a.id ? "#" + a.id : a.dataset.filt ? `[data-filt="${a.dataset.filt}"]` : a.placeholder ? `[placeholder="${CSS.escape(a.placeholder)}"]` : null;
    if (typeof a.selectionStart === "number") sel = [a.selectionStart, a.selectionEnd];
  }
  render();
  if (key) {
    const scope = isAndroid() ? $("#phone") : $("#window");
    const el = scope?.querySelector(key) || document.querySelector(key);
    if (el) { el.focus(); if (sel && el.setSelectionRange) { try { el.setSelectionRange(sel[0], sel[1]); } catch (e) {} } }
  }
}

function undoToast(body, fn) {
  showToast({ kind: "info", title: "Harbor", body, tabId: null, action: { label: "撤销", fn } });
}

function confirmModal(title, body, okLabel, fn) {
  A._confirmFn = fn;
  modal(`<div class="modal" style="width:min(420px,92%)"><div class="modal-head"><h3>${title}</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
    <div class="modal-body"><div style="font-size:13px;line-height:1.7;color:var(--text-2)">${body}</div></div>
    <div class="modal-foot"><button class="btn" onclick="A.closeModal()">取消</button><button class="btn danger" onclick="A.confirmOk()">${okLabel}</button></div></div>`);
}

function promptModal(title, label, value, fn) {
  A._promptFn = fn;
  modal(`<div class="modal" style="width:min(420px,92%)"><div class="modal-head"><h3>${title}</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
    <div class="modal-body"><div class="field"><label>${label}</label><input type="text" id="pmVal" name="field" value="${esc(value)}" onkeydown="if(event.key==='Enter')A.promptOk()"></div></div>
    <div class="modal-foot"><button class="btn" onclick="A.closeModal()">取消</button><button class="btn primary" onclick="A.promptOk()">确定</button></div></div>`);
  const i = $("#pmVal");
  if (i) { i.focus(); i.select(); }
}

function download(name, text, mime = "text/plain") {
  const blob = new Blob([text], { type: mime + ";charset=utf-8" });
  const a = document.createElement("a");
  a.href = URL.createObjectURL(blob);
  a.download = name;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 4000);
}

function openTeamVault() {
  const vaults = [{ name:"Harbor", items:["team-admin-key · SSH 密钥"], members:["demo-owner · 管理员","demo-viewer · 只读"] }];
  let vault = vaults[0];
  const code = "DEMO-" + "HarborTeam".repeat(40);
  modal(`<div class="modal team-vault">
    <div class="modal-head"><h3>${I("key","sm")} 团队共享凭据库</h3><button class="modal-x" aria-label="关闭" onclick="A.closeModal()">${I("x","sm")}</button></div>
    <div class="modal-body"></div><div class="modal-foot"><button class="btn" onclick="A.closeModal()">关闭</button></div></div>`);
  const body = $(".team-vault .modal-body");
  function row(text = "") {
    const r = document.createElement("div");
    r.className = "team-row";
    if (text) r.innerHTML = `<span>${esc(text)}</span>`;
    body.append(r);
    return r;
  }
  function button(parent, title, fn, style = "") {
    const b = document.createElement("button");
    b.className = "btn sm " + style;
    b.textContent = title;
    b.onclick = () => fn(b);
    parent.append(b);
  }
  function edit(title, label, value, save, options = {}) {
    body.innerHTML = `<strong>${esc(title)}</strong>
      ${label ? '<label class="field"><span>'+esc(label)+'</span><input type="text" required></label>' : ""}
      ${options.member ? '<label class="field">权限<select><option>只读</option><option>可编辑</option></select></label>' : ""}`;
    const input = body.querySelector("input");
    if (input) { input.value = value; input.readOnly = !!options.copy; input.focus(); }
    const actions = row();
    button(actions,"取消",() => list());
    button(actions,options.action || "保存",b => {
      if (input && !input.reportValidity()) return;
      if (options.copy) return copyText(input.value,b);
      save(input?.value.trim(),body.querySelector("select")?.value);
      if (!options.join) list("已保存");
    },options.danger ? "danger" : "primary");
  }
  function remove(title, fn) {
    edit(title,null,"",fn,{danger:true,action:"确认"});
  }
  function list(message = "") {
    body.replaceChildren();
    const top = row();
    const picker = document.createElement("select");
    picker.setAttribute("aria-label","团队库");
    vaults.forEach(v => picker.add(new Option(v.name)));
    picker.selectedIndex = vaults.indexOf(vault);
    picker.onchange = () => { vault = vaults[picker.selectedIndex]; list(); };
    top.append(picker);
    button(top,"新建",() => edit("新建团队库","名称","",name => {
      vault = {name,items:[],members:["demo-owner · 管理员"]};
      vaults.push(vault);
    }),"primary");
    button(top,"加入",() => edit("核对管理员身份","加入码",code,() =>
      edit("等待管理员授权","加入请求码",code+"-request",null,{copy:true,action:"复制请求码"}),
      {join:true,action:"确认身份并加入"}));
    button(top,"刷新",() => list("已刷新"));
    if (message) row(message).classList.add("team-success");
    if (!vault) return;
    const info = row(vault.name+" · 管理员");
    button(info,"复制加入码",b => copyText(code,b));
    button(info,"修改库名称",() => edit("修改库名称","名称",vault.name,name => vault.name=name));
    const creds = row("凭据");
    creds.classList.add("team-section");
    button(creds,"新建密码凭据",() => edit("新建密码凭据","名称","",name => vault.items.push(name+" · 密码")),"primary");
    button(creds,"发布本地凭据",() => edit("发布示例凭据快照","本地凭据","demo-key",name => vault.items.push(name+" · SSH 密钥")));
    if (!vault.items.length) row("暂无共享凭据");
    vault.items.forEach((item,i) => {
      const r = row(item);
      button(r,"编辑",() => edit("修改凭据名称","名称",item.split(" · ")[0],v => vault.items[i]=v+item.slice(item.lastIndexOf(" · "))));
      button(r,"删除",() => remove("删除此团队凭据？已有引用将失效。",() => vault.items.splice(i,1)),"danger");
    });
    const members = row("成员");
    members.classList.add("team-section");
    button(members,"添加或调整成员",() => edit("请核对成员账号及公钥指纹","成员请求码",code+"-request",(_,role) => {
      vault.members[1]="demo-viewer · "+role;
    },{member:true,action:"确认身份并授权"}));
    vault.members.forEach((m,i) => {
      const r = row(m);
      if (i) button(r,"移除",() => remove("移除此成员并轮换共享密钥？",() => vault.members.splice(i,1)),"danger");
    });
    const bottom = row();
    bottom.classList.add("team-section");
    button(bottom,"删除团队库",() => remove("删除此团队库？所有成员将失去后续访问。",() => {
      vaults.splice(vaults.indexOf(vault),1);
      vault = vaults[0];
    }),"danger");
  }
  list();
}

function copyText(text, btn) {
  const done = () => {
    if (btn) { const old = btn.textContent; btn.textContent = "已复制 ✓"; setTimeout(() => (btn.textContent = old), 1400); }
    else toastInfo("已复制到剪贴板");
  };
  const fallback = () => {
    const ta = document.createElement("textarea");
    ta.value = text; ta.style.position = "fixed"; ta.style.opacity = "0";
    document.body.appendChild(ta); ta.select();
    try { document.execCommand("copy"); done(); } catch (e) { toastInfo("复制失败，请手动选择复制"); }
    ta.remove();
  };
  if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(text).then(done, fallback);
  else fallback();
}

/* ---------- host click/dblclick & long-press drag reorder/group ---------- */
let _hostClickTimer = null;
let _hostDragSuppress = false;
let _hostDrag = null;

function clearHostDragIndicators() {
  document.querySelectorAll(".chip.drop-hover").forEach((el) => el.classList.remove("drop-hover"));
  document.querySelectorAll(".drag-over-before, .drag-over-after").forEach((el) => el.classList.remove("drag-over-before", "drag-over-after"));
}

function flipMoveHostSlot(container, dragEl, refNode) {
  if (!container || !dragEl) return false;
  if (dragEl === refNode || dragEl.nextSibling === refNode) return false;
  const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const items = [...container.children].filter((el) => el.dataset && el.dataset.hostId);
  const firstRects = reduced ? null : new Map(items.map((el) => [el, el.getBoundingClientRect()]));
  container.insertBefore(dragEl, refNode);
  if (!reduced) {
    items.forEach((el) => {
      if (el === dragEl) return;
      const first = firstRects.get(el);
      const last = el.getBoundingClientRect();
      const dx = first.left - last.left;
      const dy = first.top - last.top;
      if (Math.abs(dx) < 1 && Math.abs(dy) < 1) return;
      el.style.transition = "none";
      el.style.transform = `translate(${dx}px, ${dy}px)`;
      el.getBoundingClientRect();
      el.style.transition = "transform .2s cubic-bezier(.22, 1, .36, 1)";
      el.style.transform = "";
      setTimeout(() => { el.style.transition = ""; }, 220);
    });
  }
  return true;
}

function finishHostDrag(commit) {
  const d = _hostDrag;
  if (!d) return;
  _hostDrag = null;
  clearTimeout(d.timer);
  window.removeEventListener("pointermove", onHostDragMove);
  window.removeEventListener("pointerup", onHostDragUp);
  window.removeEventListener("pointercancel", onHostDragCancel);
  clearHostDragIndicators();
  document.body.classList.remove("host-dragging");
  if (d.el) d.el.classList.remove("dragging");
  if (d.ghost) d.ghost.remove();
  if (!d.active) return;
  setTimeout(() => { _hostDragSuppress = false; }, 120);
  if (!commit) {
    if (d.reordered) render();
    return;
  }
  const h = hostById(d.id);
  if (!h) return;
  if (d.dropChip) {
    if (d.dropChip === "all") {
      if (h.group) {
        const old = h.group;
        h.group = undefined;
        render();
        toastInfo(`已将 ${h.name} 移出分组「${old}」（解除分组）`);
        return;
      }
    } else if (h.group !== d.dropChip) {
      h.group = d.dropChip;
      render();
      toastInfo(`已将 ${h.name} 移入分组「${d.dropChip}」`);
      return;
    }
    if (d.reordered) render();
    return;
  }
  if (d.reordered && d.container) {
    const newIds = [...d.container.querySelectorAll("[data-host-id]")].map((el) => el.dataset.hostId);
    const changed = newIds.some((id, idx) => id !== d.origOrder[idx]);
    if (changed) {
      const idSet = new Set(newIds);
      const ordered = newIds.map((id) => hostById(id)).filter(Boolean);
      const rest = S.hosts.filter((x) => !idSet.has(x.id));
      S.hosts = [...ordered, ...rest];
      S.hostSort = "manual";
      render();
      toastInfo(`已调整 ${h.name} 的顺序`);
    }
  }
}

function onHostDragMove(e) {
  const d = _hostDrag;
  if (!d) return;
  if (!d.active) {
    if (Math.hypot(e.clientX - d.startX, e.clientY - d.startY) > 8) finishHostDrag(false);
    return;
  }
  d.ghost.style.left = (e.clientX + 12) + "px";
  d.ghost.style.top = (e.clientY - 18) + "px";
  clearHostDragIndicators();
  d.dropChip = null;
  const hit = document.elementFromPoint(e.clientX, e.clientY);
  const chip = hit && hit.closest(".chip[data-group-drop]");
  const badge = d.ghost.querySelector(".ghost-hint");
  if (chip) {
    const g = chip.dataset.groupDrop;
    d.dropChip = g;
    chip.classList.add("drop-hover");
    const h = hostById(d.id);
    if (badge) {
      if (g === "all") badge.textContent = h && h.group ? `移出分组「${h.group}」（解除分组）` : "当前未分组";
      else badge.textContent = h && h.group === g ? `已在分组「${g}」` : `移入分组「${g}」`;
    }
    return;
  }
  const target = hit && hit.closest("[data-host-id]");
  if (target && target !== d.el && target.parentElement === d.container) {
    if (Date.now() - (d.lastFlipAt || 0) >= 160) {
      const rect = target.getBoundingClientRect();
      const isRow = target.classList.contains("host-row");
      const after = isRow ? e.clientY > rect.top + rect.height / 2 : e.clientX > rect.left + rect.width / 2;
      const refNode = after ? target.nextSibling : target;
      if (flipMoveHostSlot(d.container, d.el, refNode)) {
        d.reordered = true;
        d.lastFlipAt = Date.now();
      }
    }
    if (badge) badge.textContent = "已实时预览新位置 · 松开确认";
    return;
  }
  if (badge) badge.textContent = d.reordered ? "松开确认当前位置" : "拖到主机排序 · 拖到分组归类";
}

function onHostDragUp() { finishHostDrag(true); }
function onHostDragCancel() { finishHostDrag(false); }

document.addEventListener("pointerdown", (e) => {
  if (e.button !== 0 || isAndroid()) return;
  // Blank-space marquee drag selection inside Vault -> Hosts
  const scrollEl = e.target.closest(".hosts-scroll");
  if (scrollEl && !e.target.closest("[data-host-id], button, input, select, a, .batch-bar, .menu")) {
    const startX = e.clientX, startY = e.clientY;
    const additive = e.shiftKey || e.metaKey || e.ctrlKey;
    const baseSet = additive ? new Set(S.selectedHosts) : new Set();
    let active = false, box = null;
    const bounds = scrollEl.getBoundingClientRect();

    const onMove = (ev) => {
      if (!active) {
        if (Math.hypot(ev.clientX - startX, ev.clientY - startY) < 5) return;
        active = true;
        closeMenu();
        document.body.classList.add("host-selecting");
        box = document.createElement("div");
        box.className = "host-marquee";
        document.body.appendChild(box);
      }
      const curX = Math.max(bounds.left, Math.min(ev.clientX, bounds.right));
      const curY = Math.max(bounds.top, Math.min(ev.clientY, bounds.bottom));
      const sx = Math.max(bounds.left, Math.min(startX, bounds.right));
      const sy = Math.max(bounds.top, Math.min(startY, bounds.bottom));
      const x1 = Math.min(sx, curX), y1 = Math.min(sy, curY);
      const x2 = Math.max(sx, curX), y2 = Math.max(sy, curY);
      box.style.left = x1 + "px";
      box.style.top = y1 + "px";
      box.style.width = (x2 - x1) + "px";
      box.style.height = (y2 - y1) + "px";

      const next = new Set(baseSet);
      scrollEl.querySelectorAll("[data-host-id]").forEach((el) => {
        const r = el.getBoundingClientRect();
        if (r.left < x2 && r.right > x1 && r.top < y2 && r.bottom > y1) {
          next.add(el.dataset.hostId);
        }
      });
      S.selectedHosts = [...next];
      syncHostSelectionUI();
    };
    const cleanup = (clearIfClick) => {
      window.removeEventListener("pointermove", onMove);
      window.removeEventListener("pointerup", onUp);
      window.removeEventListener("pointercancel", onCancel);
      document.body.classList.remove("host-selecting");
      if (box) box.remove();
      if (clearIfClick && !active && !additive && S.selectedHosts.length) {
        S.selectedHosts = [];
        syncHostSelectionUI();
      }
    };
    const onUp = () => cleanup(true);
    const onCancel = () => cleanup(false);
    window.addEventListener("pointermove", onMove);
    window.addEventListener("pointerup", onUp);
    window.addEventListener("pointercancel", onCancel);
    return;
  }
  if (e.target.closest(".card-go, button, input, select")) return;
  const card = e.target.closest("[data-host-id]");
  if (!card) return;
  const id = card.dataset.hostId;
  const h = hostById(id);
  if (!h) return;
  const container = card.parentElement;
  const origOrder = [...container.querySelectorAll("[data-host-id]")].map((el) => el.dataset.hostId);
  const startX = e.clientX, startY = e.clientY;
  const d = { id, el: card, container, origOrder, startX, startY, active: false, reordered: false, ghost: null, dropChip: null, timer: null };
  d.timer = setTimeout(() => {
    if (_hostDrag !== d) return;
    d.active = true;
    _hostDragSuppress = true;
    clearTimeout(_hostClickTimer);
    _hostClickTimer = null;
    document.body.classList.add("host-dragging");
    card.classList.add("dragging");
    const g = document.createElement("div");
    g.className = "host-drag-ghost";
    g.innerHTML = `<div class="os-ico ${h.os}" style="width:26px;height:26px;border-radius:7px">${osIco[h.os]}</div>
      <div><div class="ghost-name">${esc(h.name)}</div><div class="ghost-hint">拖到主机排序 · 拖到分组归类</div></div>`;
    g.style.left = (startX + 12) + "px";
    g.style.top = (startY - 18) + "px";
    document.body.appendChild(g);
    d.ghost = g;
  }, 250);
  _hostDrag = d;
  window.addEventListener("pointermove", onHostDragMove);
  window.addEventListener("pointerup", onHostDragUp);
  window.addEventListener("pointercancel", onHostDragCancel);
});

/* ---------- host detail drawer (FR-18) ---------- */
function hostDrawer(id) {
  const h = hostById(id);
  if (!h) return;
  const last = S.logs.find((l) => l.host === h.name);
  const via = h.via ? hostById(h.via) : null;
  const keyObj = (h.keyId && S.keys.find((k) => k.id === h.keyId)) || S.keys[0];
  const rows = [
    ["地址", `${h.addr || h.name}${h.port ? `:${h.port}` : ""}`],
    ["用户名", h.user || "连接时输入（未保存）"],
    ["认证", h.auth === "ask" ? "每次连接时输入（不保存）" : h.auth === "password" ? "保存密码（加密同步）" : h.type === "ssh" ? `SSH 密钥 · ${keyObj ? keyObj.name : "id_ed25519"}${keyObj && keyObj.bio ? " · 生物识别" : ""}` : h.type === "local" ? "本机用户" : "NLA / 密码"],
    ["协议", h.type.toUpperCase()],
    ["分组", h.group || "未分组"],
    ["跳板 / 隧道", via ? `${via.user}@${via.name} → 127.0.0.1:${h.port}` : "直连"],
    ["最近连接", last ? `${last.date} · ${last.result}` : "尚未连接"],
  ];
  $("#modalRoot").classList.add("drawer-mode");
  modal(`<div class="modal drawer">
    <div class="modal-head"><h3 style="display:flex;align-items:center;gap:10px"><span class="os-ico ${h.os}" style="width:32px;height:32px;border-radius:9px">${osIco[h.os]}</span>${esc(h.name)}</h3>
      <button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
    <div class="modal-body">
      <div style="display:flex;gap:6px;flex-wrap:wrap">${h.via ? '<span class="tag tun">SSH 隧道</span>' : ""}${h.group ? `<span class="tag">${esc(h.group)}</span>` : ""}${h.type === "local" ? '<span class="tag">本地</span>' : ""}<span class="tag share-tag">E2EE 已同步</span></div>
      <div class="drawer-rows">${rows.map(([k, v]) => `<div class="dr-row"><span class="dr-k">${k}</span><span class="dr-v mono">${esc(String(v))}</span></div>`).join("")}</div>
      ${h.type === "ssh" ? `<div class="hintbox">主机指纹 ${fakeFP(h.name)} · 详见 Known Hosts；凭据变更 5s 内同步到其它设备。</div>` : ""}
    </div>
    <div class="modal-foot drawer-foot">
      <button class="btn primary" onclick="A.closeModal();A.openHost('${h.id}')">${I("plug", "sm")} 连接</button>
      <button class="btn" onclick="A.editHostModal('${h.id}')">编辑</button>
      <button class="btn" onclick="A.duplicateHost('${h.id}')">复制</button>
      <span style="flex:1"></span>
      <button class="btn danger" title="删除主机" onclick="A.deleteHost('${h.id}')">${I("trash", "sm")}</button>
    </div></div>`);
}

/* ---------- command palette (FR-20) ---------- */
function palItems() {
  const q = (S.pal ? S.pal.q : "").trim().toLowerCase();
  const items = [];
  S.hosts.forEach((h) => items.push({ ico: osIco[h.os], title: h.name, sub: `连接 · ${h.type.toUpperCase()}${h.user ? " " + h.user : ""}`, kw: `${h.name} ${h.user} ${h.group || ""}`, fn: () => openHost(h.id) }));
  SECTIONS.forEach(([id, ico, lbl]) => items.push({ ico, title: lbl, sub: "Vault 页面", kw: lbl + " " + id, fn: () => A.section(id) }));
  S.snippets.forEach((s) => items.push({ ico: BRACES, title: s.title, sub: "发送 Snippet", kw: s.title + " " + s.body, fn: () => A.sendSnippet(s.id) }));
  [
    ["Local 终端", I("terminal"), () => openLocal()],
    ["Workspace 分屏", I("cols"), () => openWorkspace()],
    ["多 Agent 协作工作区", I("nodes"), () => A.openAgentWorkspaceModal()],
    ["演练文件拖拽（SSH 双区落点 / RDP·VNC 双向传文件）", I("folder"), () => A.demoFileDrop()],
    [S.closedTabs.length ? `重新打开上次关闭的标签页 · ${S.closedTabs[S.closedTabs.length - 1].title} (⌘⇧T)` : "重新打开上次关闭的标签页 (⌘⇧T)", I("refresh"), () => A.reopenClosedTab()],
    ["退出 Harbor（含下次恢复勾选）", I("plug"), () => A.requestQuit("menu")],
    ["模拟异常崩溃并重启（恢复横幅演示）", I("info"), () => A.simulateCrashRestart()],
    ["导出连接日志 CSV", I("clock"), () => A.exportLogs()],
    ["外观与终端", I("palette"), () => A.section("settings")],
  ]
    .forEach(([title, ico, fn]) => items.push({ ico, title, sub: "命令", kw: title + " reopen restore quit crash 恢复 退出 崩溃", fn }));
  return items.filter((it) => !q || (it.title + " " + it.kw).toLowerCase().includes(q)).slice(0, 9);
}

function palette() {
  S.pal = { q: "", idx: 0 };
  const m = $("#modalRoot");
  m.hidden = false;
  m.classList.add("pal-mode");
  m.innerHTML = `<div class="pal-box"><div class="pal-input">${I("search")}<input data-filt="pal" name="field" placeholder="搜索主机、页面、Snippet 或命令…" oninput="A.palInput(this.value)" onkeydown="A.palKey(event)"><span class="kbd">esc</span></div>
    <div class="pal-list" id="palList"></div></div>`;
  renderPalList();
  m.querySelector("input").focus();
}

function renderPalList() {
  const items = palItems();
  if (S.pal.idx >= items.length) S.pal.idx = Math.max(0, items.length - 1);
  const el = $("#palList");
  if (!el) return;
  el.innerHTML = items.length
    ? items.map((it, i) => `<div class="pal-item ${i === S.pal.idx ? "on" : ""}" onclick="A.palRun(${i})" onmousemove="A.palHover(${i})"><span class="pi-ico">${it.ico}</span><span class="pi-title">${esc(it.title)}</span><span class="pi-sub">${esc(it.sub)}</span>${i === S.pal.idx ? '<span class="kbd">⏎</span>' : ""}</div>`).join("")
    : `<div class="pal-empty">无匹配结果 — 试试主机名或「日志」</div>`;
}

/* ---------- extended actions ---------- */
Object.assign(A, {
  /* filters / sort / view */
  filt(k, v) { S.filters[k] = v; if (k === "hosts") { const vis = new Set(filteredHosts().map((h) => h.id)); S.selectedHosts = S.selectedHosts.filter((id) => vis.has(id)); } renderKeepFocus(); },
  hostSortSet(v) { S.hostSort = v; renderKeepFocus(); },
  hostViewSet(v) { S.hostView = v; render(); },
  hostTagSet(v) { S.hostTag = v; const vis = new Set(filteredHosts().map((h) => h.id)); S.selectedHosts = S.selectedHosts.filter((id) => vis.has(id)); renderKeepFocus(); },
  knownViewToggle() { S.knownView = S.knownView === "grid" ? "list" : "grid"; render(); },
  knownSearchToggle() {
    S.knownSearchOpen = !S.knownSearchOpen;
    if (!S.knownSearchOpen) S.filters.known = "";
    render();
    if (S.knownSearchOpen) { const input = $("#knownSearch"); if (input) input.focus(); }
  },
  knownSearchKey(ev) {
    if (ev.key !== "Escape") return;
    ev.preventDefault();
    S.knownSearchOpen = false;
    S.filters.known = "";
    render();
  },
  knownDateSort() { S.knownDateSort = S.knownDateSort === "" ? "desc" : S.knownDateSort === "desc" ? "asc" : ""; render(); },
  knownClearFilters() { S.filters.known = ""; S.knownDateSort = ""; render(); },
  logSort() { S.logDesc = !S.logDesc; renderKeepFocus(); },
  /* hosts CRUD */
  hostDrawer,
  clearHostSelection() {
    S.selectedHosts = [];
    syncHostSelectionUI();
  },
  hostCardClick(id, ev) {
    if (_hostDragSuppress) { _hostDragSuppress = false; return; }
    if (ev && (ev.metaKey || ev.ctrlKey || ev.shiftKey)) {
      ev.preventDefault();
      clearTimeout(_hostClickTimer);
      _hostClickTimer = null;
      const idx = S.selectedHosts.indexOf(id);
      if (idx >= 0) S.selectedHosts.splice(idx, 1);
      else S.selectedHosts.push(id);
      syncHostSelectionUI();
      return;
    }
    if (S.selectedHosts.length) {
      S.selectedHosts = [];
      syncHostSelectionUI();
    }
    clearTimeout(_hostClickTimer);
    _hostClickTimer = setTimeout(() => { _hostClickTimer = null; hostDrawer(id); }, 220);
  },
  hostCardDblClick(id) {
    clearTimeout(_hostClickTimer);
    _hostClickTimer = null;
    if (_hostDragSuppress) { _hostDragSuppress = false; return; }
    openHost(id);
  },
  hostContextMenu(ev, id) {
    const h = hostById(id);
    if (!h) return;
    ev.preventDefault();
    ev.stopPropagation();
    clearTimeout(_hostClickTimer);
    _hostClickTimer = null;
    const cardEl = ev.currentTarget;
    const cardRect = cardEl?.getBoundingClientRect?.();
    const menuX = cardRect && cardEl.classList.contains("host-card")
      ? Math.max(cardRect.left + 14, Math.min(ev.clientX - 24, cardRect.right - 120))
      : ev.clientX;
    const menuY = cardRect && cardEl.classList.contains("host-card")
      ? cardRect.bottom - 5
      : ev.clientY;
    const sel = selectedHostObjs();
    if (sel.length > 1 && S.selectedHosts.includes(id)) {
      const termCount = sel.filter((x) => x.type === "ssh" || x.type === "local").length;
      const items = [
        ["#HEAD", `已选 ${sel.length} 台主机`],
        ["批量连接", () => A.batchConnectHosts(), false, false, { ico: "plug", keycap: "↵" }],
        ...(termCount >= 2 ? [["分屏打开", () => A.batchOpenWorkspace(), false, false, { ico: "cols" }]] : []),
        ["移入分组", () => A.batchGroupModal(), false, false, { ico: "tag" }],
        ["批量复制", () => A.batchDuplicateHosts(), false, false, { ico: "copy" }],
        ["—"],
        ["批量移除", () => A.batchDeleteHosts(), false, true, { ico: "trash" }],
      ];
      showMenu(menuX, menuY, items, "host-ctx-menu");
      _ctxHostBatch = true;
      return;
    }
    if (S.selectedHosts.length) {
      S.selectedHosts = [];
      syncHostSelectionUI();
    }
    showMenu(menuX, menuY, [
      ["快速连接", () => A.openHost(id), false, false, { ico: "plug", keycap: "↵" }],
      ["编辑主机", () => A.editHostModal(id), false, false, { ico: "edit", keycap: "E" }],
      ["复制主机", () => A.duplicateHost(id), false, false, { ico: "copy" }],
      ["—"],
      ["移除主机", () => A.deleteHost(id), false, true, { ico: "trash" }],
    ], "host-ctx-menu");
    _ctxHostId = id;
    if (cardEl) cardEl.classList.add("ctx-active");
  },
  batchConnectHosts() {
    const sel = selectedHostObjs();
    if (!sel.length) return;
    S.selectedHosts = [];
    sel.forEach((h) => openHost(h.id));
    toastInfo(`已批量连接 ${sel.length} 台主机`);
  },
  batchOpenWorkspace() {
    const targets = selectedHostObjs().filter((h) => h.type === "ssh" || h.type === "local").slice(0, 6);
    if (targets.length < 2) { toastInfo("请至少选择 2 台 SSH / Local 主机以分屏打开"); return; }
    S.selectedHosts = [];
    const tab = { id: nid("t"), type: "workspace", title: `Workspace (${targets.length})`, icon: I("cols"), focused: 0, broadcast: false, workspaceEnter: true, justAdded: true };
    const panes = targets.map((h) => {
      const isLocal = h.type === "local";
      const p = newSession(tab.id, { host: { ...h }, local: isLocal });
      appendSeed(p, isLocal ? [["Harbor local shell — zsh (login)", "dim"], ["提示: 输入 help 查看演示命令", "dim"]] : MOTD.map((t) => [t, ""]));
      return p;
    });
    const buildTree = (ids, depth = 0) => {
      if (ids.length === 1) return { type: "leaf", paneId: ids[0] };
      const mid = Math.ceil(ids.length / 2);
      const dir = depth % 2 === 0 ? "h" : "v";
      return { type: "split", id: nid("sp"), dir, ratio: 0.5, a: buildTree(ids.slice(0, mid), depth + 1), b: buildTree(ids.slice(mid), depth + 1) };
    };
    tab.panes = panes;
    tab.layout = buildTree(panes.map((p) => p.id), 0);
    S.tabs.push(tab);
    switchTab(tab.id);
    toastInfo(`已将 ${targets.length} 台主机组为分屏 Workspace`);
  },
  batchApplyGroup(groupName) {
    const sel = selectedHostObjs();
    if (!sel.length) return;
    if (groupName) {
      if (!S.groups.includes(groupName)) S.groups.push(groupName);
      sel.forEach((h) => { h.group = groupName; });
      toastInfo(`已将 ${sel.length} 台主机移入分组「${groupName}」`);
    } else {
      sel.forEach((h) => { delete h.group; });
      toastInfo(`已将 ${sel.length} 台主机移出分组`);
    }
    S.selectedHosts = [];
    render();
  },
  batchGroupMenu(ev) {
    ev.stopPropagation();
    const sel = selectedHostObjs();
    if (!sel.length) return;
    const rect = ev.currentTarget.getBoundingClientRect();
    const items = [
      ["#HEAD", `将 ${sel.length} 台主机移入分组`],
      ...S.groups.map((g) => [g, () => A.batchApplyGroup(g), false, false, { ico: "tag" }]),
      ["—"],
      ["新建分组…", () => promptModal("新建分组", "分组名称", "", (v) => { const n = v.trim(); if (n) A.batchApplyGroup(n); }), false, false, { ico: "plus" }],
      ["移出分组", () => A.batchApplyGroup(""), false, false, { ico: "x" }],
    ];
    showMenu(rect.left, rect.top - (items.length * 34 + 16), items, "host-ctx-menu");
  },
  batchGroupModal() {
    const sel = selectedHostObjs();
    if (!sel.length) return;
    modal(`<div class="modal" style="width:min(400px,92%)"><div class="modal-head"><h3>移入分组（${sel.length} 台主机）</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
      <div class="modal-body">
        <div class="field"><label>选择或输入分组名称</label><input id="bgInput" type="text" list="bgList" placeholder="留空表示移出分组" value="${esc(S.groups[0] || "")}">
        <datalist id="bgList">${S.groups.map((g) => `<option value="${esc(g)}">`).join("")}</datalist></div>
        <div style="display:flex;gap:6px;flex-wrap:wrap">${S.groups.map((g) => `<button class="chip" type="button" onclick="$('#bgInput').value='${esc(g)}'">${esc(g)}</button>`).join("")}</div>
      </div>
      <div class="modal-foot"><button class="btn" onclick="A.closeModal()">取消</button><button class="btn primary" onclick="const v=$('#bgInput').value.trim();A.closeModal();A.batchApplyGroup(v)">确定</button></div></div>`);
    setTimeout(() => { const i = $("#bgInput"); if (i) { i.focus(); i.select(); } }, 20);
  },
  batchDuplicateHosts() {
    const sel = selectedHostObjs();
    if (!sel.length) return;
    const added = [];
    sel.forEach((h) => {
      const copy = { ...h, id: nid("h"), name: h.name + " (副本)" };
      S.hosts.push(copy);
      added.push(copy.id);
    });
    S.selectedHosts = added;
    render();
    toastInfo(`已批量复制 ${sel.length} 台主机`);
  },
  batchDeleteHosts() {
    const sel = selectedHostObjs();
    if (!sel.length) return;
    const ids = new Set(sel.map((h) => h.id));
    confirmModal("批量移除主机", `确定移除已选的 <b>${sel.length} 台主机</b>？其凭据将从所有设备移除。删除后 9 秒内可撤销。`, "批量移除", () => {
      const removed = [];
      for (let i = S.hosts.length - 1; i >= 0; i--) {
        if (ids.has(S.hosts[i].id)) {
          removed.unshift({ idx: i, host: S.hosts[i] });
          S.hosts.splice(i, 1);
        }
      }
      S.tabs = S.tabs.filter((t) => !(t.host && ids.has(t.host.id)) && !(t.sess && t.sess.host && ids.has(t.sess.host.id)) && !(t.panes && t.panes.some((p) => p.host && ids.has(p.host.id))));
      if (!tabById(S.activeTab)) S.activeTab = "vault";
      S.selectedHosts = [];
      closeModal(); render();
      undoToast(`已批量移除 ${removed.length} 台主机`, () => {
        removed.forEach(({ idx, host }) => S.hosts.splice(Math.min(idx, S.hosts.length), 0, host));
        render();
      });
    });
  },
  editHostModal(id) { const h = hostById(id); if (h) hostForm(h); },
  duplicateHost(id) {
    const h = hostById(id);
    if (!h) return;
    S.hosts.push({ ...h, id: nid("h"), name: h.name + " (副本)" });
    closeModal(); render();
    toastInfo(`已复制为「${h.name} (副本)」，可继续编辑`);
  },
  deleteHost(id) {
    const h = hostById(id);
    if (!h) return;
    confirmModal("删除主机", `确定删除 <b>${esc(h.name)}</b>？其凭据将从所有设备移除。删除后 9 秒内可撤销。`, "删除", () => {
      const idx = S.hosts.indexOf(h);
      S.hosts.splice(idx, 1);
      S.tabs = S.tabs.filter((t) => !(t.host && t.host.id === id) && !(t.sess && t.sess.host && t.sess.host.id === id) && !(t.panes && t.panes.some((p) => p.host && p.host.id === id)));
      if (!tabById(S.activeTab)) S.activeTab = "vault";
      closeModal(); render();
      undoToast(`已删除主机 ${h.name}`, () => { S.hosts.splice(Math.min(idx, S.hosts.length), 0, h); render(); });
    });
  },
  confirmOk() { const fn = A._confirmFn; A._confirmFn = null; closeModal(); if (fn) fn(); },
  promptOk() { const fn = A._promptFn; A._promptFn = null; const v = $("#pmVal") ? $("#pmVal").value : ""; closeModal(); if (fn) fn(v); },
  copyText,
  trustHost(id) {
    const h = hostById(id);
    if (!h) return;
    S.known.push({ id: nid("n"), host: h.name, kt: "ssh-ed25519", fp: fakeFP(h.name), added: "2026-11-17" });
    closeModal();
    startSSH(h, true);
    toastInfo("指纹已写入 known_hosts 并经 E2EE 同步");
  },
  /* keychain / forwarding / snippets / known CRUD */
  keyMenu(ev) {
    ev.stopPropagation();
    showMenu(ev.clientX, ev.clientY, [
      ["生成新密钥", () => A.newKeyModal()],
      ["团队共享凭据库…", () => openTeamVault()],
      ["导入私钥…", () => promptModal("导入私钥", "粘贴 PEM / OpenSSH 私钥", "", (v) => {
        if (!v.trim()) return;
        S.keys.push({ id: nid("k"), name: "imported_" + (S.keys.length + 1), type: "ED25519", fp: "SHA256:" + Math.random().toString(36).slice(2, 8) + "…", bio: false, used: 0 });
        render();
        toastInfo("私钥已导入本机安全存储（仅密文同步，服务端零明文）");
      })],
      ["导出全部公钥", () => { download("harbor_pubkeys.txt", S.keys.map((k) => `# ${k.name}\nssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI${k.id} harbor`).join("\n")); toastInfo("公钥已导出（私钥永不导出）"); }],
    ]);
  },
  copyPub(id) { const k = S.keys.find((x) => x.id === id); if (k) copyText(`ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI${k.id} harbor:${k.name}`); },
  delKey(id) {
    const k = S.keys.find((x) => x.id === id);
    if (!k) return;
    confirmModal("删除密钥", `确定删除 <b>${esc(k.name)}</b>？${k.used ? `仍有 ${k.used} 台主机引用此密钥，删除后将改用密码认证。` : ""}删除后 9 秒内可撤销。`, "删除", () => {
      const idx = S.keys.indexOf(k);
      S.keys.splice(idx, 1);
      render();
      undoToast(`已删除密钥 ${k.name}`, () => { S.keys.splice(Math.min(idx, S.keys.length), 0, k); render(); });
    });
  },
  fwdMenu(ev) {
    ev.stopPropagation();
    showMenu(ev.clientX, ev.clientY, [
      ["新建规则", () => A.newForwardModal()],
      ["全部启动", () => { S.forwards.forEach((f) => (f.on = true)); render(); toastInfo("全部转发规则已启动"); }],
      ["全部停止", () => { S.forwards.forEach((f) => (f.on = false)); render(); toastInfo("全部转发规则已停止"); }],
      ["导出规则 JSON", () => { download("harbor-forwards.json", JSON.stringify(S.forwards, null, 2), "application/json"); toastInfo("转发规则已导出"); }],
    ]);
  },
  delForward(id) {
    const f = S.forwards.find((x) => x.id === id);
    if (!f) return;
    confirmModal("删除转发规则", `确定删除 <b>${esc(f.bind)} → ${esc(f.dest)}</b>？监听将立即停止。删除后 9 秒内可撤销。`, "删除", () => {
      const idx = S.forwards.indexOf(f);
      S.forwards.splice(idx, 1);
      render();
      undoToast(`已删除规则 ${f.bind}`, () => { S.forwards.splice(Math.min(idx, S.forwards.length), 0, f); render(); });
    });
  },
  snipMenu(ev) {
    ev.stopPropagation();
    showMenu(ev.clientX, ev.clientY, [
      ["新建 Snippet", () => A.newSnippetModal()],
      ["导入 JSON…", () => promptModal("导入 Snippets", "粘贴 JSON 数组 [{title, body}]", "", (v) => {
        try {
          const arr = JSON.parse(v);
          let n = 0;
          (Array.isArray(arr) ? arr : [arr]).forEach((s) => { if (s && s.title && s.body) { S.snippets.push({ id: nid("s"), title: String(s.title), body: String(s.body), scope: "导入" }); n++; } });
          render();
          toastInfo(n ? `已导入 ${n} 条 Snippet` : "未识别到有效条目");
        } catch (e) { toastInfo("JSON 解析失败，请检查格式"); }
      })],
      ["导出 JSON", () => { download("harbor-snippets.json", JSON.stringify(S.snippets.map(({ title, body, scope }) => ({ title, body, scope })), null, 2), "application/json"); toastInfo("Snippets 已导出"); }],
    ]);
  },
  editSnippet(id) {
    const s = S.snippets.find((x) => x.id === id);
    if (!s) return;
    modal(`<div class="modal"><div class="modal-head"><h3>${I("braces", "sm")} 编辑 Snippet</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
      <div class="modal-body"><input type="hidden" id="nsId" value="${s.id}">
      <div class="field-row">
        <div class="field" style="flex:1.6"><label>标题</label><input type="text" id="nsTitle" name="field" value="${esc(s.title)}"></div>
        <div class="field"><label>作用范围</label><select id="nsScope"><option value="全局" ${s.scope === "全局" ? "selected" : ""}>全局</option>${S.groups.map((g) => `<option value="分组: ${esc(g)}" ${s.scope === `分组: ${g}` ? "selected" : ""}>分组: ${esc(g)}</option>`).join("")}</select></div>
      </div>
      <div class="field"><label>命令内容（支持 {{变量}} 占位）</label><textarea class="mono" rows="3" id="nsBody" name="field">${esc(s.body)}</textarea></div>
      </div><div class="modal-foot"><button class="btn" onclick="A.closeModal()">取消</button><button class="btn primary" onclick="A.saveSnippet()">保存</button></div></div>`);
  },
  delSnippet(id) {
    const s = S.snippets.find((x) => x.id === id);
    if (!s) return;
    confirmModal("删除 Snippet", `确定删除 <b>${esc(s.title)}</b>？删除后 9 秒内可撤销。`, "删除", () => {
      const idx = S.snippets.indexOf(s);
      S.snippets.splice(idx, 1);
      render();
      undoToast(`已删除 Snippet「${s.title}」`, () => { S.snippets.splice(Math.min(idx, S.snippets.length), 0, s); render(); });
    });
  },
  knownDetail(id) {
    const k = S.known.find((x) => x.id === id);
    if (!k) return;
    modal(`<div class="modal"><div class="modal-head"><h3>${I("fingerprint", "md")} Known Host</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
      <div class="modal-body"><div class="drawer-rows">
        <div class="dr-row"><span class="dr-k">主机</span><span class="dr-v"><b>${esc(k.host)}</b></span></div>
        <div class="dr-row"><span class="dr-k">指纹 (SHA256)</span><span class="dr-v mono">${esc(k.fp)}</span></div>
        <div class="dr-row"><span class="dr-k">密钥类型</span><span class="dr-v mono">${esc(k.kt)}</span></div>
        <div class="dr-row"><span class="dr-k">状态</span><span class="dr-v"><span class="pill on"><span class="dot"></span>已信任</span></span></div>
        <div class="dr-row"><span class="dr-k">添加时间</span><span class="dr-v">${k.added}</span></div>
        <div class="dr-row"><span class="dr-k">云同步</span><span class="dr-v">${S.sync.known ? "已开启 · E2EE" : "未开启"}</span></div>
      </div><div class="hintbox">指纹变更会触发安全告警并阻断连接；删除后下次连接将重新进行 TOFU 确认。</div></div>
      <div class="modal-foot"><button class="btn danger" onclick="A.delKnown('${k.id}')">${I("trash", "sm")} 删除</button><span class="spacer"></span><button class="btn" onclick="A.copyText('${esc(k.fp)}',this)">复制指纹</button><button class="btn primary" onclick="A.closeModal()">完成</button></div></div>`);
  },
  importKnown() {
    promptModal("导入 known_hosts", "每行：host keytype base64…", "", (v) => {
      let n = 0;
      v.split("\n").forEach((line) => {
        const parts = line.trim().split(/\s+/);
        if (parts.length >= 3 && !S.known.some((k) => k.host === parts[0])) {
          S.known.push({ id: nid("n"), host: parts[0], kt: parts[1], fp: fakeFP(parts[0]), added: "2026-11-17" });
          n++;
        }
      });
      render();
      toastInfo(n ? `已导入 ${n} 条 known_hosts 记录` : "未识别到新条目（已存在的会跳过）");
    });
  },
  delKnown(id) {
    const k = S.known.find((x) => x.id === id);
    if (!k) return;
    confirmModal("删除 Known Host", `确定删除 <b>${esc(k.host)}</b> 的指纹记录？下次连接将重新走 TOFU 指纹确认。`, "删除", () => {
      const idx = S.known.indexOf(k);
      S.known.splice(idx, 1);
      render();
      undoToast(`已删除 ${k.host} 的指纹记录`, () => { S.known.splice(Math.min(idx, S.known.length), 0, k); render(); });
    });
  },
  exportLogs() {
    const csv = ["date,user,host,proto,result,duration", ...S.logs.map((l) => [l.date, l.user, l.host, l.proto, l.result, l.dur].map((x) => `"${String(x).replace(/"/g, '""')}"`).join(","))].join("\n");
    download("harbor-logs.csv", csv, "text/csv");
    toastInfo(`已导出 ${S.logs.length} 条连接日志（CSV）`);
  },
  /* new tab */
  newTabSearch(value) { S.newQuery = value; renderKeepFocus(); },
  clearNewTabSearch() {
    S.newQuery = "";
    render();
    requestAnimationFrame(() => $("#newTabSearch")?.focus());
  },
  newTabKey(event) {
    if (event.key === "Escape") {
      event.preventDefault();
      event.stopPropagation();
      A.clearNewTabSearch();
    } else if (event.key === "Enter") {
      event.preventDefault();
      const query = S.newQuery.trim().toLowerCase();
      const host = S.hosts.find((item) => [item.name, item.user, item.group, item.type, item.sub || ""].join(" ").toLowerCase().includes(query));
      if (host) return A.openHost(host.id);
      if (query) A.quickConnectUnsaved();
    }
  },
  /* connect view */
  connHideLog(tid) {
    const t = tabById(tid);
    if (!isConnectingTab(t)) return;
    t.hideLog = !t.hideLog;
    if (S.activeTab === tid) updateConnectLog(t);
  },
  connSetUser(tid, v) { const t = tabById(tid); if (t) t.authUser = v; },
  connSetPass(tid, v) { const t = tabById(tid); if (t) t.authPass = v; },
  connSetKey(tid, v) { const t = tabById(tid); if (t) t.authKeyId = v; },
  connTogglePass(tid) {
    const t = tabById(tid);
    if (!t) return;
    t.authPassVisible = !t.authPassVisible;
    patchConnectView(t);
  },
  connToggleSplit(tid) {
    const t = tabById(tid);
    if (!t) return;
    t.splitOpen = !t.splitOpen;
    syncSplitMenu(t);
  },
  connSetMethod(tid, m) {
    const t = tabById(tid);
    if (!t || t.authMethod === m) return;
    t.authMethod = m;
    t.splitOpen = false;
    patchConnectView(t);
  },
  connEditHost(tid) {
    const t = tabById(tid);
    if (!t) return;
    t.splitOpen = false;
    A._editingConnectTab = tid;
    hostForm({ ...t.host, id: t.savedHostId || "", user: (t.authUser || t.host.user || "").trim() });
  },
  connSubmitUser(tid, save) {
    const t = tabById(tid);
    if (!isConnectingTab(t)) return;
    const u = (t.authUser || "").trim();
    if (!u) {
      toastInfo("请输入用户名");
      focusConnectInput(t);
      return;
    }
    t.host.user = u;
    t.authUser = u;
    t.saveRequested = !!save;
    t.preferNoSave = !save;
    t.splitOpen = false;
    if (t.type === "remote") beginRemoteConnect(t);
    else beginTCPConnect(t);
  },
  connTofuDecision(tid, add) {
    const t = tabById(tid);
    if (!t || t.type !== "connect") return;
    if (add && !S.known.some((k) => k.host === t.host.name)) {
      S.known.push({ id: nid("n"), host: t.host.name, kt: "ecdsa-sha2-nistp256", fp: `SHA256:${fakeFullFP(t.host.name).slice(0, 12)}…`, added: "2026-12-01" });
      pushConnLog(t, `Host key added to known_hosts (${t.host.name})`, "shield");
      toastInfo("主机指纹已加入 Known Hosts 并经 E2EE 同步");
    } else {
      pushConnLog(t, "Host key accepted for this session only", "shield");
    }
    proceedAfterHostKey(t);
  },
  connStartOver(tid) {
    const t = tabById(tid);
    if (!isConnectingTab(t)) return;
    if (t.type === "remote") openRemote({ ...t.host }, false, t);
    else startSSHFlow({ ...t.host }, t);
  },
  connSubmitAuth(tid, save) {
    const t = tabById(tid);
    if (!isConnectingTab(t)) return;
    const isRemote = t.type === "remote";
    if ((isRemote || t.authMethod !== "key") && !t.authPass) {
      toastInfo("请输入密码");
      focusConnectInput(t);
      return;
    }
    if (!isRemote && t.authMethod === "key" && !t.authKeyId) {
      toastInfo("请选择一个密钥");
      return;
    }
    t.splitOpen = false;
    t.authStep = "verifying";
    const keyObj = S.keys.find((k) => k.id === t.authKeyId);
    const methodLabel = isRemote ? `${t.host.type.toUpperCase()} credentials` : (t.authMethod === "key" ? `publickey (${keyObj ? keyObj.name : "id_ed25519"})` : "password method");
    pushConnLog(t, `Authenticating using ${methodLabel}`, !isRemote && t.authMethod === "key" ? "key" : "user");
    patchConnectView(t);

    const isWrong = (isRemote || t.authMethod !== "key") && ["wrong", "err", "error", "111", "000"].includes(t.authPass.trim().toLowerCase());
    t.stageTimers.push(setTimeout(() => {
      if (isWrong) {
        pushConnLog(t, `Authentication failed (${isRemote ? t.host.type.toUpperCase() : "password"})`, "x");
        pushConnLog(t, "Partial success: no", "info");
        if ((t.authAttempt || 1) < 3) {
          t.authAttempt = (t.authAttempt || 1) + 1;
          t.authPass = "";
          t.authRetryShake = true;
          t.authStep = "auth";
          patchConnectView(t);
        } else {
          pushConnLog(t, isRemote ? `${t.host.type.toUpperCase()} authentication rejected` : "Authentication that can continue: gssapi-with-mic,publickey,password", "info");
          pushConnLog(t, "No more authentication methods to try", "x");
          t.authStep = "failed";
          t.hideLog = false;
          S.logs.unshift({ date: "2026-12-02 " + now(), user: t.host.user || "—", host: t.host.name, proto: t.host.type.toUpperCase(), result: "失败", dur: "0s" });
          patchConnectView(t);
        }
        return;
      }
      if (save) {
        const existing = t.savedHostId ? hostById(t.savedHostId) : null;
        if (existing) {
          existing.user = t.host.user;
          existing.auth = isRemote ? "password" : t.authMethod;
          if (!isRemote && t.authMethod === "key") existing.keyId = t.authKeyId;
          toastInfo(`已更新主机 ${existing.name} 账号与认证方式并经 E2EE 同步`);
        } else if (t.host.unsaved) {
          t.host.unsaved = false;
          t.host.os = "generic";
          t.host.auth = t.authMethod;
          if (t.authMethod === "key") t.host.keyId = t.authKeyId;
          if (!hostById(t.host.id)) S.hosts.push(t.host);
          if (!S.known.some((k) => k.host === t.host.name)) {
            S.known.push({ id: nid("n"), host: t.host.name, kt: "ssh-ed25519", fp: fakeFP(t.host.name), added: "2026-12-02" });
          }
          t.icon = osIco.generic;
          toastInfo(`已保存主机 ${t.host.name} 并经 E2EE 同步`);
        }
      }
      pushConnLog(t, `Authentication succeeded (${isRemote ? t.host.type.toUpperCase() : (t.authMethod === "key" ? "publickey" : "password")})`, "check");
      if (isRemote) completeRemoteToDesktop(t);
      else completeSSHToTerminal(t);
    }, 720));
  },
  /* workspace */
  reconnectPane(tid, i) {
    const t = tabById(tid);
    const old = t.panes[i];
    const np = newSession(tid, { host: old.host, local: false });
    appendSeed(np, [["[重新连接成功 · 指数退避 3 次后恢复]", "dim"], ...MOTD.map((x) => [x, ""])]);
    t.panes[i] = np;
    render(); focusTerminal();
    updateRecovery(np,{connected:true,count:0});
  },
  /* prefs */
  setPref(k, v) {
    S.prefs[k] = v;
    applyPrefs();
    if (k === "fs") { const e = $("#fsVal"); if (e) e.textContent = v + " px"; return; }
    if (k === "lh") { const e = $("#lhVal"); if (e) e.textContent = (+v).toFixed(1); return; }
    renderKeepFocus();
  },
  resetPrefs() {
    S.prefs = {
      appTheme: "harbor-light", theme: "harbor", font: "sf", fs: 13, lh: 1.5,
      autocomplete: false, tabMode: "auto",
      startupPolicy: "ask", rememberRestoreOnQuit: true, linuxTrayMinimize: true,
      sshDropMode: "dual", sshDropAutoInsert: false,
    };
    applyPrefs(); render();
    toastInfo("外观与启动设置已恢复默认");
  },
  /* palette */
  palette,
  palInput(v) { if (!S.pal) return; S.pal.q = v; S.pal.idx = 0; renderPalList(); },
  palHover(i) { if (S.pal && S.pal.idx !== i) { S.pal.idx = i; renderPalList(); } },
  palKey(e) {
    if (!S.pal) return;
    const n = palItems().length;
    if (e.key === "ArrowDown") { e.preventDefault(); S.pal.idx = n ? (S.pal.idx + 1) % n : 0; renderPalList(); }
    else if (e.key === "ArrowUp") { e.preventDefault(); S.pal.idx = n ? (S.pal.idx - 1 + n) % n : 0; renderPalList(); }
    else if (e.key === "Enter") { e.preventDefault(); A.palRun(S.pal.idx); }
    else if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); closeModal(); }
  },
  palRun(i) { const it = palItems()[i]; closeModal(); if (it) it.fn(); },
  /* remote desktop */
  remoteSettings(tid) { remoteSettingsModal(tid); },
  remoteMenu(ev, tid, kind) {
    ev.stopPropagation();
    const t = tabById(tid);
    if (!t || t.type !== "remote") return;
    const key = `${tid}:${kind}`;
    if (_ctxRemoteKey === key) { closeMenu(); return; }
    const cfg = ensureRemoteCfg(t);
    const btn = ev.currentTarget;
    const rect = btn.getBoundingClientRect();
    const viewMode = cfg.fullscreen ? true : cfg.detached ? "window" : false;
    const isRdp = t.host.type === "rdp";
    let items = [];
    if (kind === "display") {
      items = [
        ["#HEAD", isRdp ? `当前：${remoteResText(cfg, viewMode)} · ${cfg.colorDepth}-bit` : `当前：${remoteResText(cfg, viewMode)}（不支持动态调窗时走 GPU 缩放）`],
        ...REMOTE_RES_OPTS.filter(([v]) => v !== "custom").map(([v, l]) => [
          l, () => A.remoteSetOpt(tid, "resolution", v), false, false, { checked: cfg.resolution === v },
        ]),
        ["自定义分辨率…", () => remoteCustomResModal(tid), false, false, {
          ico: "sliders",
          checked: cfg.resolution === "custom",
          kbd: cfg.resolution === "custom" ? `${cfg.customW}×${cfg.customH}` : "",
        }],
        ["—"],
        ["#HEAD", "颜色质量"],
        ...REMOTE_COLOR_OPTS.filter(([v]) => isRdp || v !== "24").map(([v, l]) => [
          l, () => A.remoteSetOpt(tid, "colorDepth", v), false, false, { checked: cfg.colorDepth === v },
        ]),
        ["—"],
        ["存为主机默认", () => A.remoteSaveDefaults(tid), false, false, { ico: "check" }],
      ];
    } else if (kind === "forward") {
      items = [
        ["#HEAD", isRdp ? "声音与键盘" : "键盘输入"],
        ...(isRdp ? [["声音转发", () => A.remoteToggleAudio(tid), false, false, { ico: cfg.audio ? "volume" : "volumeOff", checked: cfg.audio, kbd: cfg.audio ? "已开" : "静音" }]] : []),
        ["键盘透传", () => A.remoteToggleKeyPassthrough(tid), false, false, { ico: "keyboard", checked: cfg.keyPassthrough, kbd: cfg.keyPassthrough ? "远端优先" : "宿主优先" }],
        ["—"],
        ["#HEAD", isRdp ? "剪贴板转发方向" : "剪贴板转发方向（VNC 仅纯文本）"],
        ...REMOTE_CLIP_OPTS.map(([v, l]) => [
          l, () => A.remoteSetOpt(tid, "clipboard", v), false, false, { checked: cfg.clipboard === v },
        ]),
        ["—"],
        ["#HEAD", isRdp ? (cfg.railHelper ? "文件传输（L2 Helper 真双向）" : "文件传输（L1 原生 RDP）") : "文件传输（借道 SSH / SFTP）"],
        ["拖入文件到远端（演示/选文件）", () => A.demoFileDrop(tid), false, false, { ico: "folder" }],
        [isRdp ? "远端桌面文件（拉回本地）" : "远端桌面文件抽屉 (~/Desktop)", () => A.remoteToggleFileDrawer(tid), false, false, { ico: "file", checked: !!cfg.fileDrawerOpen, kbd: isRdp ? (cfg.railHelper ? "L2 拖出" : "剪贴板") : (t.via ? "SFTP" : "需绑SSH") }],
        ...(isRdp ? [
          ["—"],
          ["RAIL 分级配置 (L1/L2)…", () => A.railSetupModal(tid), false, false, { ico: "grid" }],
        ] : []),
      ];
    } else if (kind === "view") {
      const inTab = !cfg.detached && !cfg.seamless && !cfg.fullscreen;
      items = [
        ["#HEAD", "显示模式"],
        ["Tab 内嵌", () => A.remoteSetViewMode(tid, "tab"), false, false, { ico: "monitor", checked: inTab }],
        ["独立窗口（类 PD）", () => A.remoteSetViewMode(tid, "window"), false, false, { ico: "extWin", checked: !!cfg.detached }],
        ...(isRdp ? [["融合窗口（RAIL）", () => A.remoteSetViewMode(tid, "seamless"), false, false, { ico: "grid", checked: !!cfg.seamless, kbd: "无壁纸" }]] : []),
        ["独立全屏", () => A.remoteSetViewMode(tid, "fullscreen"), false, false, { ico: "focus", checked: !!cfg.fullscreen, kbd: "Esc 退出" }],
      ];
    } else if (kind === "res") {
      items = [
        ["#HEAD", "显示分辨率"],
        ...REMOTE_RES_OPTS.filter(([v]) => v !== "custom").map(([v, l]) => [
          l, () => A.remoteSetOpt(tid, "resolution", v), false, false, { checked: cfg.resolution === v },
        ]),
        ["—"],
        ["自定义分辨率…", () => remoteCustomResModal(tid), false, false, {
          ico: "sliders",
          checked: cfg.resolution === "custom",
          kbd: cfg.resolution === "custom" ? `${cfg.customW}×${cfg.customH}` : "",
        }],
        ["—"],
        ["存为主机默认", () => A.remoteSaveDefaults(tid), false, false, { ico: "check" }],
      ];
    } else if (kind === "color") {
      items = [
        ["#HEAD", "颜色质量"],
        ...REMOTE_COLOR_OPTS.map(([v, l]) => [
          l, () => A.remoteSetOpt(tid, "colorDepth", v), false, false, { checked: cfg.colorDepth === v },
        ]),
      ];
    } else if (kind === "clip") {
      items = [
        ["#HEAD", "剪贴板转发方向"],
        ...REMOTE_CLIP_OPTS.map(([v, l]) => [
          l, () => A.remoteSetOpt(tid, "clipboard", v), false, false, { checked: cfg.clipboard === v },
        ]),
      ];
    }
    showMenu(rect.left, rect.bottom + 6, items, "tab-ctx-menu remote-ctx-menu");
    _ctxRemoteKey = key;
    btn.classList.add("open");
  },
  remoteApplyCustomRes(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "remote") return;
    const cfg = ensureRemoteCfg(t);
    cfg.resolution = "custom";
    cfg.customW = Math.min(5120, Math.max(640, +($("#rmCustomW")?.value || 1600)));
    cfg.customH = Math.min(2880, Math.max(480, +($("#rmCustomH")?.value || 900)));
    closeModal();
    render();
  },
  remoteSetOpt(tid, k, v) {
    const t = tabById(tid);
    if (!t || t.type !== "remote") return;
    const cfg = ensureRemoteCfg(t);
    cfg[k] = v;
    if (k === "resolution") {
      const row = $("#rmCustomRow");
      if (row) row.style.display = v === "custom" ? "flex" : "none";
    } else if (k === "clipboard") {
      document.querySelectorAll(".clip-dir-btn").forEach((b, idx) => b.classList.toggle("active", REMOTE_CLIP_OPTS[idx]?.[0] === v));
    }
    render();
  },
  remoteSetCustomRes(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "remote") return;
    const cfg = ensureRemoteCfg(t);
    cfg.customW = Math.min(5120, Math.max(640, +($("#rmCustomW")?.value || 1600)));
    cfg.customH = Math.min(2880, Math.max(480, +($("#rmCustomH")?.value || 900)));
    render();
  },
  remoteToggleAudio(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "remote") return;
    const cfg = ensureRemoteCfg(t);
    cfg.audio = !cfg.audio;
    render();
  },
  remoteSetViewMode(tid, mode) {
    const t = tabById(tid);
    if (!t || t.type !== "remote" || !t.tunnelReady) return;
    const cfg = ensureRemoteCfg(t);
    if (mode === "tab") {
      cfg.detached = false;
      cfg.seamless = false;
      if (cfg.fullscreen) {
        cfg.fullscreen = false;
        if (document.fullscreenElement) document.exitFullscreen?.().catch(() => {});
      }
      render();
    } else if (mode === "window") {
      A.remoteSwitchToWindow(tid);
    } else if (mode === "seamless") {
      if (!cfg.seamless) A.remoteToggleSeamless(tid);
    } else if (mode === "fullscreen") {
      if (!cfg.fullscreen) A.remoteToggleFullscreen(tid);
    }
  },
  remoteToggleKeyPassthrough(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "remote") return;
    const cfg = ensureRemoteCfg(t);
    cfg.keyPassthrough = !cfg.keyPassthrough;
    render();
  },
  remoteToggleDetached(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "remote" || !t.tunnelReady) return;
    const cfg = ensureRemoteCfg(t);
    if (cfg.fullscreen) {
      cfg.fullscreen = false;
      if (document.fullscreenElement) document.exitFullscreen?.().catch(() => {});
    }
    cfg.seamless = false;
    cfg.detached = !cfg.detached;
    if (cfg.detached) {
      S.tabs.forEach((other) => {
        if (other !== t && other.type === "remote" && other.remote?.detached) other.remote.detached = false;
      });
    }
    render();
  },
  remoteSwitchToWindow(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "remote" || !t.tunnelReady) return;
    const cfg = ensureRemoteCfg(t);
    cfg.fullscreen = false;
    cfg.seamless = false;
    cfg.detached = true;
    if (document.fullscreenElement) document.exitFullscreen?.().catch(() => {});
    render();
  },
  remoteToggleSeamless(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "remote" || !t.tunnelReady) return;
    const cfg = ensureRemoteCfg(t);
    if (t.host.type !== "rdp") {
      cfg.fullscreen = false;
      cfg.seamless = false;
      cfg.detached = true;
      render();
      toastInfo("VNC 不支持 RDP RAIL 融合通道（L3），已自动降级为独立窗口模式");
      return;
    }
    if (cfg.fullscreen) {
      cfg.fullscreen = false;
      if (document.fullscreenElement) document.exitFullscreen?.().catch(() => {});
    }
    cfg.detached = false;
    cfg.seamless = !cfg.seamless;
    if (cfg.seamless) {
      S.tabs.forEach((other) => {
        if (other !== t && other.type === "remote" && other.remote) {
          other.remote.seamless = false;
          other.remote.detached = false;
        }
      });
      if ((cfg.railApps || []).every((a) => !a.open) && cfg.railApps?.[0]) cfg.railApps[0].open = true;
    }
    render();
  },
  railToggleApp(tid, appId) {
    const t = tabById(tid);
    if (!t || !t.remote) return;
    const app = (t.remote.railApps || []).find((a) => a.id === appId);
    if (!app) return;
    const maxZ = Math.max(1, ...(t.remote.railApps || []).map((a) => a.z || 1));
    app.open = !app.open;
    if (app.open) app.z = maxZ + 1;
    renderRemoteSeamless();
  },
  railOpenApp(tid, appId) {
    const t = tabById(tid);
    if (!t || !t.remote) return;
    const app = (t.remote.railApps || []).find((a) => a.id === appId);
    if (!app) return;
    const maxZ = Math.max(1, ...(t.remote.railApps || []).map((a) => a.z || 1));
    app.open = true;
    app.z = maxZ + 1;
    renderRemoteSeamless();
  },
  railCloseApp(tid, appId) {
    const t = tabById(tid);
    if (!t || !t.remote) return;
    const app = (t.remote.railApps || []).find((a) => a.id === appId);
    if (!app) return;
    app.open = false;
    render();
  },
  railEditNote(tid, val) {
    const t = tabById(tid);
    if (t && t.remote) t.remote.railNote = val;
  },
  railTestWaylandFallback(tid) {
    const t = tabById(tid);
    if (!t || !t.remote) return;
    t.remote.seamless = false;
    t.remote.detached = true;
    render();
    toastInfo("检测到 Linux Wayland 会话（不支持客户端全局窗口定位），已自动降级为独立窗口模式");
  },
  railSetupModal(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "remote") return;
    const cfg = ensureRemoteCfg(t);
    modal(`<div class="modal" style="width:min(540px,94%)"><div class="modal-head"><h3>${I("grid", "sm")} 融合窗口（RAIL）分级配置 · ${esc(t.host.name)}</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
      <div class="modal-body" style="display:flex;flex-direction:column;gap:12px">
        <div class="rail-diag-box">
          <b>L1 · 零 Agent 原生 RAIL（Windows 10/11 Pro / Server 首选）</b>
          <span>若 Windows Pro 首次启动独立应用返回 <code>RAIL_EXEC_E_NOT_IN_ALLOWLIST</code>，在远端管理员 PowerShell 运行以下单行命令即可永久放行：</span>
          <pre class="rail-cmd-pre">${esc(RAIL_ALLOWLIST_CMD)}</pre>
          <div style="display:flex;gap:8px;flex-wrap:wrap">
            <button class="btn sm" type="button" onclick="A.railCopyAllowListCmd()">${I("clipboard", "sm")} 一键复制命令</button>
            ${t.via ? `<button class="btn sm primary" type="button" onclick="A.railRunSshFix('${tid}')">${I("terminal", "sm")} 经 SSH (${esc(t.via.name)}) 自动配置</button>` : ""}
          </div>
        </div>
        <div class="rail-diag-box">
          <div class="check-row" style="padding:0;border:none">
            <div class="cr-label"><b>L2 · 启用轻量 Harbor Helper Agent（可选）</b><span>不负责视频编码，仅自动放行白名单、枚举远端已安装软件与高清图标同步至本地启动器（macOS Dock 代理 / Linux X11 .desktop）。</span></div>
            <label class="switch"><input type="checkbox" ${cfg.railHelper ? "checked" : ""} onchange="A.railToggleHelper('${tid}',this.checked)"><span class="sl"></span></label>
          </div>
        </div>
        <div class="rail-diag-box">
          <b>L3 · 跨平台与不支持主机优雅降级</b>
          <span>• Windows 家庭版 / Linux xrdp / VNC：自动回退为「独立窗口模式（整桌）」并提示原因。<br>• 客户端差异：macOS 走 AppKit/Metal（单帧缓冲脏矩形重绘）+ Dock 代理包；Linux X11 完整支持并生成 <code>.desktop</code>，Wayland 自动降级为独立窗口。</span>
        </div>
      </div>
      <div class="modal-foot"><button class="btn primary" type="button" onclick="A.closeModal()">完成</button></div></div>`);
  },
  railCopyAllowListCmd() {
    navigator.clipboard?.writeText?.(RAIL_ALLOWLIST_CMD).catch(() => {});
    toastInfo("已复制 Windows RemoteApp 白名单放行命令");
  },
  railRunSshFix(tid) {
    const t = tabById(tid);
    closeModal();
    toastInfo(`已通过 SSH 通道（${t?.via?.name || "隧道"}）写入 TSAppAllowList 并生效`);
  },
  railToggleHelper(tid, on) {
    const t = tabById(tid);
    if (!t || !t.remote) return;
    t.remote.railHelper = !!on;
    render();
    toastInfo(on ? "已启用 L2 轻量 Harbor Helper：已同步远端应用列表与图标" : "已切回 L1 零 Agent 原生 RAIL 模式");
  },
  remoteToggleFullscreen(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "remote") return;
    const cfg = ensureRemoteCfg(t);
    cfg.fullscreen = !cfg.fullscreen;
    if (cfg.fullscreen) { cfg.detached = false; cfg.seamless = false; }
    render();
    if (cfg.fullscreen) {
      const root = $("#remoteFullscreenRoot");
      if (root && root.requestFullscreen) root.requestFullscreen().catch(() => {});
    } else {
      if (document.fullscreenElement) document.exitFullscreen?.().catch(() => {});
    }
  },
  remoteToggleFsPin(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "remote") return;
    const cfg = ensureRemoteCfg(t);
    cfg.fsBarPinned = !cfg.fsBarPinned;
    if (!cfg.fsBarPinned) t._fsKeepRevealOnce = true;
    renderRemoteFullscreen();
    if (!cfg.fsBarPinned && _fsLastY > 66) scheduleFsBarHide(320);
  },
  remoteSaveDefaults(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "remote") return;
    const cfg = ensureRemoteCfg(t);
    t.host.remoteCfg = {
      resolution: cfg.resolution,
      customW: cfg.customW,
      customH: cfg.customH,
      colorDepth: cfg.colorDepth,
      audio: cfg.audio,
      clipboard: cfg.clipboard,
      keyPassthrough: cfg.keyPassthrough,
      fsBarPinned: cfg.fsBarPinned,
    };
    closeModal();
    toastInfo(`已将当前显示与转发配置保存为 ${t.host.name} 默认值（E2EE 同步）`);
  },
  rdpQuality(tid, v) {
    const t = tabById(tid);
    if (!t) return;
    t.quality = v;
    render();
    toastInfo(`画质：${v} · ${v === "流畅" ? "30 fps · 低带宽优先" : v === "高清" ? "60 fps · 无损优先" : "自适应 30–60 fps"}`);
  },
  remoteKeyBtn(tid, k) {
    const t = tabById(tid);
    if (!t || !t.rout) return;
    if (k === "win") t.startMenu = !t.startMenu;
    else if (k === "esc") { t.startMenu = false; t.rmod = null; }
    else if (k === "ctrl" || k === "alt") t.rmod = t.rmod === k ? null : k;
    else if (k === "tab") { t.rbuf = t.rbuf.endsWith("Get-") ? t.rbuf.slice(0, -4) + "Get-Service" : t.rbuf + "  "; t.rpos = t.rbuf.length; }
    else if (k === "back") { if (t.rpos > 0) { t.rbuf = t.rbuf.slice(0, t.rpos - 1) + t.rbuf.slice(t.rpos); t.rpos--; } }
    else if (k === "left") t.rpos = Math.max(0, t.rpos - 1);
    else if (k === "right") t.rpos = Math.min(t.rbuf.length, t.rpos + 1);
    else if (k === "up" || k === "down") {
      if (t.rhist.length) {
        t.rhi = k === "up" ? Math.max(0, t.rhi - 1) : Math.min(t.rhist.length, t.rhi + 1);
        t.rbuf = t.rhist[t.rhi] || "";
        t.rpos = t.rbuf.length;
      }
    } else if (k === "enter") remoteExec(t);
    render(); scrollDw();
  },
  remoteKey(e, tid) {
    const t = tabById(tid);
    if (!t || !t.rout) return;
    const map = { Enter: "enter", Backspace: "back", Tab: "tab", Escape: "esc", ArrowUp: "up", ArrowDown: "down", ArrowLeft: "left", ArrowRight: "right" };
    if (map[e.key]) { e.preventDefault(); A.remoteKeyBtn(tid, map[e.key]); return; }
    if (e.key.length === 1 && !e.metaKey && !e.ctrlKey && !e.altKey) {
      e.preventDefault();
      if (t.rmod === "ctrl" && e.key.toLowerCase() === "c") { t.rout.push("^C"); t.rmod = null; t.rbuf = ""; t.rpos = 0; }
      else { t.rbuf = t.rbuf.slice(0, t.rpos) + e.key + t.rbuf.slice(t.rpos); t.rpos++; }
      render(); scrollDw();
    }
  },
  /* share peer / account */
  joinPeer() {
    const host = hostById("h2");
    const tab = { id: nid("t"), type: "term", title: "Pixel 8 · 共享", icon: I("phone"), peer: true };
    const sess = newSession(tab.id, { host, local: false });
    sess.readonly = true;
    tab.sess = sess;
    appendSeed(sess, [["[已加入 Pixel 8 的共享会话 · 只读 · 快照 2s 内追平]", "cyan"], ...MOTD.map((t) => [t, ""])]);
    S.tabs.push(tab);
    switchTab(tab.id);
    [["nian@10.88.2.11:~$ docker ps", "white", 1400], ["CONTAINER ID   IMAGE        STATUS", "dim", 2100], ["a1b2c3d4e5f6   nginx:1.27   Up 3 hours", "", 2400], ["nian@10.88.2.11:~$ tail -n 2 /var/log/app.log", "white", 3600], ["[INFO] request handled in 12ms", "dim", 4300], ["[INFO] worker pool healthy", "dim", 4600]]
      .forEach(([txt, cls, ms]) => later(sess, () => appendLine(sess, txt, cls), ms));
  },
  logoutModal() {
    modal(`<div class="modal" style="width:min(440px,92%)"><div class="modal-head"><h3>退出登录</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
      <div class="modal-body"><div class="hintbox">退出后停止同步。云端密文保留；本地 Vault 可选择保留或擦除（擦除后需重新登录解密拉取）。</div></div>
      <div class="modal-foot"><button class="btn" onclick="A.closeModal()">取消</button>
        <button class="btn" onclick="A.doLogout(false)">保留本地退出</button>
        <button class="btn danger" onclick="A.doLogout(true)">擦除并退出</button></div></div>`);
  },
  doLogout(wipe) {
    S.loggedOut = true;
    if (wipe) {
      S._cloud = { hosts: S.hosts, keys: S.keys, forwards: S.forwards, snippets: S.snippets, known: S.known };
      S.hosts = S.hosts.filter((h) => h.type === "local");
      S.keys = []; S.forwards = []; S.snippets = []; S.known = [];
      S.tabs = S.tabs.filter((t) => t.type === "vault" || t.type === "sftp");
      S.sftp.left = null; S.sftp.right = null; S.sftp.pending = null;
    }
    closeModal();
    S.activeTab = "vault";
    S.vaultSection = "account";
    render();
    toastInfo(wipe ? "已退出：本地 Vault 已擦除，云端密文保留" : "已退出：本地 Vault 保留，同步已暂停");
  },
  login() {
    S.loggedOut = false;
    if (S._cloud) { Object.assign(S, S._cloud); S._cloud = null; }
    render();
    toastInfo("登录成功：密文已拉取并在本地解密，E2EE 同步恢复");
  },
});

/* ============================================================================
 * FR-22: 终端 Markdown 非侵入式阅读预览
 * ============================================================================ */
const DEMO_MD_FILES = {
  "notes.md": `# Harbor v1.4 发布与运维检查单

> **零侵入原则**：终端流始终保持 100% 纯文本原样，仅在右下角浮出轻量阅读胶囊（\`⌘⇧M\`）。

## 1. 本次变更清单

- [x] **SSH 握手步进器**：原位 FLIP 动画 + 行内 TOFU 指纹确认
- [x] **RDP/VNC 顶栏合一**：单项静默切换，全屏悬浮条支持置顶与自动隐藏
- [x] **弹窗高频优先重排**：固定页眉页脚 + 独立滚动 + 低频跳板机折叠
- [ ] 灰度验证 \`harbor-relay\` 10k 并发长连接内存水位

## 2. 集群节点状态

| 节点 | 角色 | 协议 | 延迟 |
| :--- | :--- | :--- | :--- |
| \`10.88.2.11\` | prod-web-01 | SSH / SFTP | 14 ms |
| \`10.87.102.179\` | lab-bastion | SSH Tunnel | 9 ms |
| \`home-win\` | dev-desktop | RDP / Tunnel | 18 ms |

## 3. 快速验证命令

\`\`\`bash
# 验证服务健康度与监听端口
systemctl status harbor-relay --no-pager
ss -tlnp | grep 8443
\`\`\`
`,
  "PLAN.md": `# T-12 跨仓鉴权改造契约（api-gateway ↔ auth-service）

> 由 \`@architect (Claude Opus 4.6)\` 起草，交 \`@coder-b (Codex high)\` 实现并由 \`@auditor-c (Kiro)\` 独立审计。

## 1. 接口契约

| 字段 | 类型 | 说明 |
| :--- | :--- | :--- |
| \`access_token\` | \`string (JWT)\` | 有效期 15 分钟，\`kid\` 轮换 |
| \`refresh_token\` | \`string\` | 单次使用，轮换后**立即吊销旧 family** |
| \`clock_skew_sec\` | \`number\` | 校验宽容度固定 \`30\` 秒 |

## 2. 验收标准

- [x] 接口响应兼容现有移动端客户端
- [ ] 旧 Refresh Token 重放必须返回 \`401 TOKEN_REUSED\` 并吊销整组会话
- [ ] 单元测试覆盖率 ≥ 90%，零回归失败

\`\`\`ts
// auth-service/src/auth/jwt.ts
export async function rotateRefreshToken(tokenId: string) {
  const family = await revokeOldTokenAndIssueNext(tokenId);
  return { accessToken: signAccess(family), refreshToken: family.next };
}
\`\`\`
`,
  "DECISION.md": `# 协作裁决记录（DECISION.md）

> 由 Harbor 共享协作板自动生成并同步至 \`/tmp/harbor-board/\`，全体成员按本裁决执行。

## 1. 最终采纳方案

- **裁决方式**：多数决（\`2:1\`，无 \`critical\` 级安全/资金硬伤）
- **选定方案**：**方案 B — DB \`token_family\` 版本号 + 本地 LRU 热点缓存**
- **共同共识**：Access Token \`15m\` + 数据库 \`CAS\` 原子轮换 + \`30s clockSkew\`

## 2. 少数派保留意见（Dissent）

| 成员 | 风险备注 | 后续缓解预案 |
| :--- | :--- | :--- |
| \`@claude-arch\` | 多节点水平扩容时本地 LRU 存在 \`15~30s\` 吊销窗口 | 抽象 \`RevocationStore\` 接口，扩容至多节点时再无缝切 Redis |
`,
  "README.md": `# Harbor Core

轻量原生跨端 SSH / 远程桌面 / AI CLI 工作台（macOS · Linux · Android）。

## 核心特性

- **C11 共享内核**：\`libssh2\` + VT 状态机 + \`libsodium\` E2EE Vault
- **FR-13 会话完成监控**：OSC 133 + AI CLI 输出预设 + 空闲启发式
- **FR-22 非侵入 Markdown 预览**：\`cat *.md\` 原文不动，侧边抽屉随时阅读
- **FR-23 Workspace 多 Agent 协作**：支持异构 CLI 派单、实现、独立审计与返工熔断
`,
};

let _mdCodeSnippets = [];

function renderMdInline(str) {
  return esc(str)
    .replace(/`([^`]+)`/g, "<code>$1</code>")
    .replace(/\*\*([^*]+)\*\*/g, "<b>$1</b>");
}

function renderMarkdownHTML(raw) {
  _mdCodeSnippets = [];
  const lines = String(raw || "").replace(/\r\n/g, "\n").split("\n");
  const out = [];
  let i = 0;
  while (i < lines.length) {
    const line = lines[i];
    if (!line.trim()) { i++; continue; }
    // Fenced code block
    const fence = /^```(\w*)\s*$/.exec(line.trim());
    if (fence) {
      const lang = fence[1] || "text";
      const buf = [];
      i++;
      while (i < lines.length && !/^```\s*$/.test(lines[i].trim())) { buf.push(lines[i]); i++; }
      if (i < lines.length) i++;
      const idx = _mdCodeSnippets.push(buf.join("\n")) - 1;
      out.push(`<div class="md-codebox"><div class="md-codebox-head"><span>${esc(lang)}</span><button class="btn sm ghost" type="button" onclick="A.copyMdCode(${idx},this)">复制</button></div><pre>${esc(buf.join("\n"))}</pre></div>`);
      continue;
    }
    // Headings
    const h = /^(#{1,3})\s+(.*)$/.exec(line);
    if (h) {
      const lvl = h[1].length;
      out.push(`<h${lvl}>${renderMdInline(h[2])}</h${lvl}>`);
      i++;
      continue;
    }
    // Blockquote
    if (/^>\s?/.test(line)) {
      const bq = [];
      while (i < lines.length && /^>\s?/.test(lines[i])) { bq.push(lines[i].replace(/^>\s?/, "")); i++; }
      out.push(`<blockquote>${bq.map(renderMdInline).join("<br>")}</blockquote>`);
      continue;
    }
    // GFM Table
    if (line.includes("|") && i + 1 < lines.length && /^\s*\|?[\s:-]+\|[\s|:-]*$/.test(lines[i + 1])) {
      const parseRow = (r) => r.trim().replace(/^\|/, "").replace(/\|$/, "").split("|").map((c) => c.trim());
      const headers = parseRow(line);
      i += 2;
      const bodyRows = [];
      while (i < lines.length && lines[i].includes("|") && lines[i].trim()) { bodyRows.push(parseRow(lines[i])); i++; }
      out.push(`<table class="md-table"><thead><tr>${headers.map((c) => `<th>${renderMdInline(c)}</th>`).join("")}</tr></thead><tbody>${bodyRows.map((r) => `<tr>${r.map((c) => `<td>${renderMdInline(c)}</td>`).join("")}</tr>`).join("")}</tbody></table>`);
      continue;
    }
    // Unordered / task list
    if (/^\s*[-*]\s+/.test(line)) {
      const items = [];
      while (i < lines.length && /^\s*[-*]\s+/.test(lines[i])) {
        const txt = lines[i].replace(/^\s*[-*]\s+/, "");
        const task = /^\[( |x|X)\]\s+(.*)$/.exec(txt);
        if (task) {
          const chk = task[1].toLowerCase() === "x";
          items.push(`<li class="md-task"><span class="md-task-box ${chk ? "checked" : ""}">${chk ? "✓" : ""}</span><span>${renderMdInline(task[2])}</span></li>`);
        } else {
          items.push(`<li>${renderMdInline(txt)}</li>`);
        }
        i++;
      }
      out.push(`<ul>${items.join("")}</ul>`);
      continue;
    }
    // Ordered list
    if (/^\s*\d+\.\s+/.test(line)) {
      const items = [];
      while (i < lines.length && /^\s*\d+\.\s+/.test(lines[i])) {
        items.push(`<li>${renderMdInline(lines[i].replace(/^\s*\d+\.\s+/, ""))}</li>`);
        i++;
      }
      out.push(`<ol>${items.join("")}</ol>`);
      continue;
    }
    // Paragraph
    const para = [line];
    i++;
    while (i < lines.length && lines[i].trim() && !/^(#{1,3}\s|>|```|\s*[-*]\s|\s*\d+\.\s)/.test(lines[i])) {
      para.push(lines[i]);
      i++;
    }
    out.push(`<p>${para.map(renderMdInline).join("<br>")}</p>`);
  }
  return out.join("");
}

function mdPillHTML(sess) {
  if (!sess || !sess.mdOffer || sess.mdOffer.dismissed) return "";
  return `<div class="md-pill" data-md-pill="${sess.id}">
    <button class="md-pill-btn" type="button" title="在右侧抽屉预览 Markdown（不修改终端输出）" onclick="event.stopPropagation();A.openMdDrawer('${sess.id}')">
      ${I("file", "sm")}<span>${esc(sess.mdOffer.title)} · 预览</span><span class="md-pill-kbd">⌘⇧M</span>
    </button>
    <button class="md-pill-x" type="button" title="收起提示" aria-label="收起提示" onclick="event.stopPropagation();A.dismissMdPill('${sess.id}')">${I("x", "sm")}</button>
  </div>`;
}

function mdDrawerInnerHTML(d) {
  const lineCount = String(d.raw || "").split("\n").length;
  return `<div class="md-drawer-head">
      <div class="md-drawer-title">${I("file", "sm")}<b>${esc(d.title)}</b><span class="md-drawer-meta">OSC 133 · 只读预览</span></div>
      <div class="md-seg" role="tablist">
        <button type="button" class="${d.mode === "render" ? "active" : ""}" onclick="A.setMdDrawerMode('render')">渲染</button>
        <button type="button" class="${d.mode === "raw" ? "active" : ""}" onclick="A.setMdDrawerMode('raw')">Raw</button>
      </div>
      <button class="md-pin-btn ${d.pinned ? "pinned" : ""}" type="button" title="${d.pinned ? "已置顶（点击取消置顶，之后点击左侧终端将自动收起）" : "置顶阅读器（未置顶时点击左侧终端自动收起）"}" aria-label="${d.pinned ? "取消置顶" : "置顶阅读器"}" aria-pressed="${d.pinned ? "true" : "false"}" onclick="A.toggleMdPin()">${I("pin", "sm")}</button>
      <button class="modal-x" type="button" title="关闭预览 (Esc)" onclick="A.closeMdDrawer()">${I("x", "sm")}</button>
    </div>
    <div class="md-drawer-body">
      ${d.mode === "raw" ? `<pre class="md-raw">${esc(d.raw)}</pre>` : `<div class="md-render">${renderMarkdownHTML(d.raw)}</div>`}
    </div>
    <div class="md-drawer-foot">
      <span>${d.pinned ? "已置顶 · 点击左侧终端保持展开" : "未置顶 · 点击左侧终端自动收起"} · ${lineCount} 行</span>
      <button class="btn sm" type="button" onclick="A.copyMdRaw(this)">${I("copy", "sm")} 复制原文</button>
    </div>`;
}

function mdDrawerHTML(tab) {
  if (!S.mdDrawer || S.mdDrawer.tabId !== tab.id) return "";
  return `<aside class="md-drawer" data-md-drawer onclick="event.stopPropagation()">${mdDrawerInnerHTML(S.mdDrawer)}</aside>`;
}

function mountMdDrawerInPlace(tab) {
  const view = document.querySelector(`[data-term-tab="${tab.id}"]`);
  if (!view) { render(); return; }
  const existing = view.querySelector("[data-md-drawer]");
  if (!S.mdDrawer || S.mdDrawer.tabId !== tab.id) {
    if (existing) existing.remove();
    return;
  }
  if (existing) existing.innerHTML = mdDrawerInnerHTML(S.mdDrawer);
  else view.insertAdjacentHTML("beforeend", mdDrawerHTML(tab));
}

function syncMdOverlay(sess) {
  const wrap = sessEl(sess);
  if (!wrap) return;
  const hostBox = wrap.closest(".pane") || wrap.closest(".term-view");
  if (!hostBox) return;
  const old = hostBox.querySelector(`[data-md-pill="${sess.id}"]`);
  if (old) old.remove();
  const html = mdPillHTML(sess);
  if (html) hostBox.insertAdjacentHTML("afterbegin", html);
}

function offerMarkdownPreview(sess, title, raw) {
  sess.mdOffer = { title, raw, dismissed: false };
  syncMdOverlay(sess);
}

/* ============================================================================
 * FR-23: Workspace 异构多 Agent 协作工作区（动态 N 成员 · 真实 CLI · 共享讨论板）
 * ============================================================================ */
const CLI_ENGINES = [
  { id: "claude", name: "Claude Code", bin: "claude", defaultModel: "opus-4.6" },
  { id: "codex", name: "Codex CLI", bin: "codex", defaultModel: "gpt-5.4 · high" },
  { id: "kiro", name: "Kiro CLI", bin: "kiro", defaultModel: "xhigh" },
  { id: "agy", name: "agy-cli", bin: "agy", defaultModel: "pro" },
  { id: "gemini", name: "Gemini CLI", bin: "gemini", defaultModel: "2.5-pro" },
  { id: "custom", name: "自定义 CLI 命令", bin: "my-agent", defaultModel: "default" },
];

const STANCE_LABELS = {
  peer: "平级协作者",
  lead: "协调 / 拆解",
  coder: "实现 / 返工",
  qa: "测试 / 联调",
  auditor: "独立审计",
};

const LANE_LABELS = {
  dev: "开发组",
  qa: "测试与审计",
};

function defaultLaneForStance(stance) {
  return stance === "qa" || stance === "auditor" ? "qa" : "dev";
}

const STANCE_DEFAULTS = {
  peer: {
    roleTitle: "平级 · 方案与架构讨论",
    prompt: "作为平级协作者加入共享讨论板，围绕当前需求独立核查本仓库代码、提出方案或质疑他人观点，通过 harbor board post 自由讨论，达成一致时调用 agree 收敛共识。",
  },
  lead: {
    roleTitle: "协调 / 需求拆解",
    prompt: "负责拆解需求与跨仓接口契约并写入共享讨论板，明确验收标准与分工边界；跟踪实现与审计进度，在出现分歧或熔断时主持收敛并验收合并。",
  },
  coder: {
    roleTitle: "实现 / 定点返工",
    prompt: "按共享讨论板中的契约在当前仓库实现代码与单元测试，提交时附带 commit SHA、Diff 摘要与自测结果；收到审计打回时按 file:line 清单逐项定点返工后重新提交。",
  },
  qa: {
    roleTitle: "集成测试与回归验证",
    prompt: "在独立测试仓库运行端到端与联调回归测试；发现失败用例时通过 harbor board post 输出最小复现步骤与报错堆栈通知对应研发修复，全绿后调用 agree 放行。",
  },
  auditor: {
    roleTitle: "独立审计（只读）",
    prompt: "以只读视角独立审查实现 Diff、契约一致性、安全边界与测试覆盖；发现问题时调用 harbor board reject 输出带 file:line 与严重级别的定位清单打回返工，全部通过后调用 agree 放行。",
  },
};

function findStandbyFor(tab, agentId) {
  if (!tab || !tab.panes) return null;
  return tab.panes.find((p) => !p.picking && p.agent && p.agent.standby && p.agent.standbyFor === agentId) || null;
}

function laneMembers(tab, lane) {
  if (!tab || !lane) return [];
  const ids = new Set(lane.memberIds || []);
  return tab.panes.filter((p) => !p.picking && !(p.agent && p.agent.standby) && p.agent && ids.has(p.agent.id));
}

function visibleWorkspacePanes(tab) {
  if (!tab || !tab.panes) return [];
  const active = tab.panes.filter((p) => p.picking || !(p.agent && p.agent.standby));
  if (!tab.mesh || !tab.mesh.enabled) return active;
  if (!Array.isArray(tab.mesh.openPaneIds)) {
    const fallback = active[0] ? [active[0]] : [];
    tab.mesh.openPaneIds = fallback.map((p) => p.id);
    return fallback;
  }
  const activeMap = new Map(active.map((p) => [p.id, p]));
  const ids = tab.mesh.openPaneIds.filter((id) => activeMap.has(id));
  tab.mesh.openPaneIds = ids;
  return ids.map((id) => activeMap.get(id));
}

function rebuildWorkspaceVisibleLayout(tab) {
  const vis = visibleWorkspacePanes(tab);
  if (!vis.length) {
    tab.layout = null;
    tab.focused = -1;
    return;
  }
  const preferVertical = !!(tab.mesh && tab.mesh.enabled && vis.length === 2 && tab.mesh.boardOpen && tab.mesh.boardPinned);
  tab.layout = buildBalancedSplitLayout(vis, preferVertical);
  if (!vis.some((p) => p === tab.panes[tab.focused])) {
    tab.focused = tab.panes.indexOf(vis[0]);
  }
}

function cliEngineById(id) {
  return CLI_ENGINES.find((e) => e.id === id) || CLI_ENGINES[0];
}

const CLI_MODELS = {
  claude: ["opus-4.6", "sonnet-4.6", "haiku-4.5"],
  codex: ["gpt-5.4", "gpt-5.3-codex", "o4-mini"],
  kiro: ["kiro-pro", "kiro-fast"],
  agy: ["pro", "flash", "neon"],
  gemini: ["2.5-pro", "2.5-flash"],
  custom: ["default"],
};

const THINKING_EFFORTS = [
  { id: "off", label: "Off / 默认" },
  { id: "low", label: "Low" },
  { id: "medium", label: "Medium" },
  { id: "high", label: "High" },
  { id: "xhigh", label: "Extra High" },
];

function modelsForEngine(engId) {
  const base = CLI_MODELS[engId] || ["default"];
  const extra = (S.customModels && S.customModels[engId]) || [];
  return [...new Set([...base, ...extra])];
}

function splitModelEffort(raw, engId) {
  const str = String(raw || "").trim();
  const knownEffs = new Set(["off", "low", "medium", "high", "xhigh"]);
  if (str.includes("·")) {
    const [m, e] = str.split(/\s*·\s*/);
    const eff = (e || "high").toLowerCase();
    return { modelName: m || modelsForEngine(engId)[0], effort: knownEffs.has(eff) ? eff : "high" };
  }
  if (knownEffs.has(str.toLowerCase())) {
    return { modelName: modelsForEngine(engId)[0], effort: str.toLowerCase() };
  }
  return { modelName: str || modelsForEngine(engId)[0], effort: engId === "kiro" ? "xhigh" : "high" };
}

function formatModelEffort(modelName, effort) {
  const m = String(modelName || "").trim() || "default";
  return effort && effort !== "off" ? `${m} · ${effort}` : m;
}

function effortLabel(eff) {
  return (THINKING_EFFORTS.find((x) => x.id === eff) || THINKING_EFFORTS[3]).label;
}

const ROLE_TAGS = [
  { id: "lead", label: "拆解", stance: "lead", prompt: "负责拆解需求与跨仓接口契约并写入共享讨论板，明确验收标准与前后端分工边界；跟踪进度并主持验收合并。" },
  { id: "fe", label: "前端", stance: "coder", prompt: "独立承接前端页面、交互状态与接口对接代码，完成后在联调阶段与后端对齐请求契约、鉴权头与错误态。" },
  { id: "be", label: "后端", stance: "coder", prompt: "独立承接后端服务接口、状态机、幂等锁与单元测试实现，在联调阶段与前端及其他后端对齐数据契约与并发回调。" },
  { id: "joint", label: "联调", stance: "coder", prompt: "跨端汇合联调 API 请求/响应结构、状态流转与异常回滚，发现契约不一致即时修复并复测。" },
  { id: "qa", label: "测试", stance: "qa", prompt: "在测试环境运行端到端与联调回归用例；失败时输出最小复现步骤与堆栈通知对应研发修复，全绿后 agree 放行。" },
  { id: "audit", label: "审计", stance: "auditor", prompt: "以只读视角独立审查实现 Diff、资金/安全边界与并发竞态；发现硬伤调用 reject 附带 file:line 打回返工。" },
  { id: "peer", label: "讨论", stance: "peer", prompt: "与同工作区平级成员独立核查代码与边界、提出方案并以 blocker/nit 交锋收敛。" },
];

function roleTagMeta(tagId) {
  if (!tagId) return ROLE_TAGS[6];
  const found = ROLE_TAGS.find((r) => r.id === tagId || r.label === tagId);
  return found || { id: "peer", label: String(tagId).slice(0, 4), stance: "coder", prompt: STANCE_DEFAULTS.coder.prompt };
}

function inferRoleTagId(ag) {
  if (ag?.roleTag) return ag.roleTag;
  const hay = `${ag?.roleTitle || ""} ${ag?.id || ""}`;
  if (/前端|fe\b|web/i.test(hay)) return "fe";
  if (/后端|be\d*\b|订单|支付|api|srv|server/i.test(hay)) return "be";
  if (/联调|joint/i.test(hay)) return "joint";
  if (/测试|qa\b|e2e/i.test(hay)) return "qa";
  if (/审计|aud/i.test(hay)) return "audit";
  if (/拆解|拆分|lead|架构主责/i.test(hay)) return "lead";
  if (ag?.stance === "lead") return "lead";
  if (ag?.stance === "qa") return "qa";
  if (ag?.stance === "auditor") return "audit";
  if (ag?.stance === "coder") return "be";
  return "peer";
}

function sanitizeAgentAlias(raw) {
  return String(raw || "")
    .trim()
    .replace(/^@+/, "")
    .replace(/[\s/\\]+/g, "-")
    .replace(/[^\w\u4e00-\u9fff.-]/g, "");
}

function buildCliLaunchCmd(ag, tabId) {
  const eng = cliEngineById(ag.engine);
  const sock = ag.bridge === "ssh-r" ? "/tmp/harbor-ssh.sock" : "/tmp/harbor.sock";
  const envPrefix = `HARBOR_AGENT=${ag.id} HARBOR_SOCK=${sock} HARBOR_BOARD_DIR=/tmp/harbor-board/${tabId}`;
  if (ag.engine === "custom") {
    const cmdStr = String(ag.customBin || "").trim() || "my-agent --interactive";
    return `${envPrefix} ${cmdStr}`;
  }
  const { modelName, effort } = splitModelEffort(ag.model || eng.defaultModel, ag.engine);
  const hasEff = effort && effort !== "off";
  if (ag.engine === "claude") {
    return `${envPrefix} claude --model ${modelName}${hasEff ? ` --thinking ${effort}` : ""}`;
  }
  if (ag.engine === "codex") {
    return `${envPrefix} codex -m ${modelName}${hasEff ? ` -c reasoning_effort=${effort}` : ""}`;
  }
  if (ag.engine === "kiro") {
    return `${envPrefix} kiro --model ${modelName}${hasEff ? ` --thinking ${effort}` : ""}`;
  }
  if (ag.engine === "agy") {
    return `${envPrefix} agy --model ${modelName}${hasEff ? ` --effort ${effort}` : ""}`;
  }
  if (ag.engine === "gemini") {
    return `${envPrefix} gemini -m ${modelName}${hasEff ? ` --thinking-level ${effort}` : ""}`;
  }
  return `${envPrefix} ${ag.customBin || eng.bin}`;
}

function makeCliLabel(ag) {
  const eng = cliEngineById(ag.engine);
  if (ag.engine === "custom") {
    const cmdStr = String(ag.customBin || "").trim();
    return cmdStr ? `自定义 · ${cmdStr.split(/\s+/)[0]}` : "自定义 CLI";
  }
  return ag.model ? `${eng.name.replace(" CLI", "")} · ${ag.model}` : eng.name;
}

function buildBalancedSplitLayout(panes, preferVertical = false) {
  if (!panes.length) return null;
  if (panes.length === 1) return { type: "leaf", paneId: panes[0].id };
  if (panes.length === 2) {
    return { type: "split", id: nid("sp"), dir: preferVertical ? "v" : "h", ratio: 0.5, a: { type: "leaf", paneId: panes[0].id }, b: { type: "leaf", paneId: panes[1].id } };
  }
  if (panes.length === 3) {
    return {
      type: "split", id: nid("sp"), dir: "h", ratio: 0.333,
      a: { type: "leaf", paneId: panes[0].id },
      b: { type: "split", id: nid("sp"), dir: "h", ratio: 0.5, a: { type: "leaf", paneId: panes[1].id }, b: { type: "leaf", paneId: panes[2].id } },
    };
  }
  if (panes.length === 4) {
    return {
      type: "split", id: nid("sp"), dir: "v", ratio: 0.5,
      a: { type: "split", id: nid("sp"), dir: "h", ratio: 0.5, a: { type: "leaf", paneId: panes[0].id }, b: { type: "leaf", paneId: panes[1].id } },
      b: { type: "split", id: nid("sp"), dir: "h", ratio: 0.5, a: { type: "leaf", paneId: panes[2].id }, b: { type: "leaf", paneId: panes[3].id } },
    };
  }
  const mid = Math.ceil(panes.length / 2);
  return {
    type: "split", id: nid("sp"), dir: "v", ratio: 0.5,
    a: buildBalancedSplitLayout(panes.slice(0, mid)),
    b: buildBalancedSplitLayout(panes.slice(mid)),
  };
}

function ensurePaneAgent(p, idx) {
  if (!p.agent) {
    const engines = ["claude", "codex", "kiro", "agy", "gemini"];
    const eng = cliEngineById(engines[idx % engines.length]);
    p.agent = {
      id: `agent-${idx + 1}`,
      engine: eng.id,
      model: eng.defaultModel,
      cliLabel: `${eng.name.replace(" CLI", "")} · ${eng.defaultModel}`,
      stance: "peer",
      roleTitle: "平级协作者",
      cwd: p.local ? "~/workspace" : `/home/${p.host?.user || "nian"}/repo`,
      bridge: p.local ? "local" : "ssh-r",
      prompt: "与同工作区其他成员通过共享讨论板自由沟通、核查代码并收敛方案。",
    };
  }
  return p.agent;
}

function ensureWorkspaceMesh(tab) {
  if (!tab.mesh) {
    tab.mesh = {
      enabled: false,
      mode: "peer",
      topic: "Refresh Token 轮换与跨仓鉴权方案",
      autoWake: false,
      boardOpen: false,
      boardPinned: true,
      sidebarCollapsed: false,
      collapsedGroups: {},
      openPaneIds: [],
      lanes: [],
      round: 0,
      maxRounds: 4,
      status: "idle", // idle | discussing | consensus | rejected | escalated | approved
      stepIdx: 0,
      pending: {}, // { [paneId]: { label, msgId, kind } }
      messages: [],
    };
  }
  return tab.mesh;
}

function seedAgentPane(tab, p, ag) {
  const launch = buildCliLaunchCmd(ag, tab.id);
  const protoNote = ag.bridge === "ssh-r"
    ? "纯终端 PTY · SSH -R 自动映射本机 Socket + /tmp/harbor-board/ 按需同步（零 MCP，不污染业务仓库）"
    : "纯终端 PTY · 本机 /tmp/harbor-board/ + 本地 Socket CLI（零 MCP，不动 OAuth，各机器路径独立）";
  p.prompt = p.local ? `nian@local:${ag.cwd}$ ` : `${p.host?.user || "nian"}@${p.host?.name || "ssh"}:${ag.cwd}$ `;
  p.lines = [];
  appendSeed(p, [
    [`$ ${launch}`, "white"],
    [`[${ag.cliLabel}] ${protoNote}`, "dim"],
    [`角色定位：${ag.roleTitle}（${STANCE_LABELS[ag.stance] || "自定义"}）· 输入 cat PLAN.md 可查看契约`, "cyan"],
    ["● PTY 空闲就绪 (idle) · 三态监控：idle / working / blocked", "ok"],
  ]);
  p.lines[2].mdLinks = true;
}

function createAgentPane(tab, cfg) {
  const isLocal = !cfg.hostId || cfg.hostId === "local";
  const host = isLocal ? { name: "Local" } : (hostById(cfg.hostId) || S.hosts.find((h) => h.type === "ssh") || { name: "10.87.102.179", user: "root" });
  const p = newSession(tab.id, { host, local: isLocal });
  p.agent = {
    id: cfg.id,
    engine: cfg.engine,
    model: cfg.model,
    cliLabel: makeCliLabel(cfg),
    stance: cfg.stance || "peer",
    roleTag: cfg.roleTag || inferRoleTagId(cfg),
    roleTitle: cfg.roleTitle || "平级协作者",
    lane: cfg.lane || defaultLaneForStance(cfg.stance),
    standby: !!cfg.standby,
    standbyFor: cfg.standbyFor || "",
    replacedId: cfg.replacedId || "",
    cwd: cfg.cwd || (isLocal ? "~/repos/project" : "/srv/app"),
    bridge: isLocal ? "local" : "ssh-r",
    prompt: cfg.prompt || "",
    customBin: cfg.customBin || "",
  };
  if (p.agent.standby) {
    p.prompt = p.local ? `nian@local:${p.agent.cwd}$ ` : `${host.user || "nian"}@${host.name}:${p.agent.cwd}$ `;
    p.lines = [
      { text: `[Standby 待命] @${p.agent.id}（${p.agent.cliLabel}）配置为 @${p.agent.standbyFor} 的后备替补`, cls: "dim" },
      { text: "平时不启动进程、不占分屏与额度；触发切替补时将自动接管工作目录、分支与讨论板上下文。", cls: "dim" },
    ];
  } else {
    seedAgentPane(tab, p, p.agent);
  }
  return p;
}

const CONV_POLICIES = {
  majority: { label: "多数决（高危一票否决）", short: "多数决·高危否决", desc: "奇数人有多数派且无高危安全硬伤时优先胜出，少数意见写入备注" },
  unanimous: { label: "全票一致", short: "全票一致", desc: "所有成员均需 agree 才放行，任一 blocker 触发打回或人工仲裁" },
  human: { label: "始终交人拍板", short: "始终交人", desc: "AI 摊平共识与分歧对比，达轮次上限一律由你最终拍板" },
};

const WORKFLOW_PRESETS = [
  { id: "peer", title: "平级方案讨论", count: "3 人", ico: "nodes", flow: "架构 ↔ 性能 ↔ 安全 → 拍板", desc: "多模型独立提案、blocker 交锋，支持多数决或熔断拍板。", defaultPolicy: "majority", defaultRounds: 2, placeholder: "如：Refresh Token 轮换与跨仓鉴权方案" },
  { id: "audit", title: "写代码 + 独立审计", count: "3 人", ico: "shield", flow: "拆解 → 实现 → 独立审计 ↺", desc: "拆解派单，写完自动独立审计，不通过定点打回返工。", defaultPolicy: "unanimous", defaultRounds: 2, placeholder: "如：跨仓鉴权模块实现与安全审计" },
  { id: "team8", title: "8 人全链路编队", count: "7+1 备", ico: "grid", flow: "A拆 → B/C/D(备E) → F测 → G/H双审", desc: "大型多仓并行开发，含替补接棒、QA 与双平级审计。", defaultPolicy: "unanimous", defaultRounds: 3, placeholder: "如：订单支付系统并发与幂等重构" },
  { id: "blank", title: "空白自由组队", count: "2 人起", ico: "plus", flow: "成员 1 ↔ 成员 2（+ 随时加人）", desc: "最轻起步，进入后按需极简添加任意角色与自定义分组。", defaultPolicy: "majority", defaultRounds: 2, placeholder: "如：自由协作工作区" },
];

const SIMPLE_ROLES = [
  { id: "peer", title: "平级讨论", sub: "自由互辩", slug: "peer" },
  { id: "lead", title: "需求拆解", sub: "拆单验收", slug: "lead" },
  { id: "coder", title: "写代码", sub: "实现返工", slug: "dev" },
  { id: "qa", title: "测试 QA", sub: "联调回归", slug: "qa" },
  { id: "auditor", title: "独立审计", sub: "只读审查", slug: "audit" },
];

let _wfDraft = { mode: "peer", policy: "majority", maxRounds: 2, topic: "", morph: false };
let _agentDraft = null;

function initMeshPreset(tab, mode, opts = {}) {
  const ssh1 = hostById("h2") || S.hosts.find((h) => h.type === "ssh");
  const remoteHost = hostById("h3") || ssh1;
  const presetMeta = WORKFLOW_PRESETS.find((w) => w.id === mode) || WORKFLOW_PRESETS[0];
  const m = ensureWorkspaceMesh(tab);
  m.enabled = true;
  m.mode = mode;
  m.policy = opts.policy || presetMeta.defaultPolicy || "majority";
  m.stepIdx = 0;
  m.round = 0;
  m.pending = {};
  m.status = "idle";
  m.deadlock = null;
  m.refereeNote = null;
  m.decisionSummary = "";
  m.boardOpen = true;
  m.boardPinned = true;
  m.sidebarCollapsed = false;
  m.collapsedGroups = {};
  m.openPaneIds = [];
  m.lanes = [];
  m.gear = (mode === "peer" || mode === "peer2" || mode === "blank") ? "peer" : "pipeline";
  m.viewMode = opts.viewMode || "terminal";
  m.expandedCards = {};

  if (mode === "blank" || mode === "peer2") {
    tab.title = mode === "peer2" ? "Agent 协作 · 双人互辩" : "Agent 协作";
    m.topic = mode === "peer2" ? "技术选型与边界对碰" : "自由协作工作区";
    m.maxRounds = 2;
    const cfgs = [
      { id: "claude-1", engine: "claude", model: "opus-4.6 · high", stance: "peer", roleTitle: "架构视角", hostId: "local", cwd: "~/repos/project-a", prompt: STANCE_DEFAULTS.peer.prompt },
      { id: "codex-2", engine: "codex", model: "gpt-5.4 · high", stance: "peer", roleTitle: "实现视角", hostId: "local", cwd: "~/repos/project-b", prompt: STANCE_DEFAULTS.peer.prompt },
    ];
    tab.panes = cfgs.map((c) => createAgentPane(tab, c));
    m.lanes = [
      { id: "l-peer", name: "平级讨论", relation: "debate", handoff: "", rejectTo: "", memberIds: ["claude-1", "codex-2"] },
    ];
    m.messages = [
      { id: nid("m"), time: now(), from: "Harbor", fromCli: "协作就绪", to: "@all", kind: "human", tag: "圆桌讨论", text: "双模型平级圆桌已就绪：无上下游层级，可直接开聊互辩，也可随时打开「编排」画布拖入更多 CLI 或已运行终端 Tab。" },
    ];
  } else if (mode === "pipe2") {
    tab.title = "Agent 协作 · 双阶流水线";
    m.topic = "特性实现与交叉审查";
    m.maxRounds = 2;
    const cfgs = [
      { id: "claude-dev", engine: "claude", model: "sonnet-4.6 · high", stance: "coder", roleTitle: "开发实现", hostId: "local", cwd: "~/repos/app", prompt: STANCE_DEFAULTS.coder.prompt },
      { id: "codex-rev", engine: "codex", model: "gpt-5.4 · high", stance: "auditor", roleTitle: "测试与审查", hostId: "local", cwd: "~/repos/app", prompt: STANCE_DEFAULTS.auditor.prompt },
    ];
    tab.panes = cfgs.map((c) => createAgentPane(tab, c));
    m.lanes = [
      { id: "l-1", name: "开发实现", relation: "parallel", handoff: "提交审查", rejectTo: "", memberIds: ["claude-dev"] },
      { id: "l-2", name: "测试审查", relation: "debate", handoff: "", rejectTo: "l-1", memberIds: ["codex-rev"] },
    ];
    m.messages = [
      { id: nid("m"), time: now(), from: "Harbor", fromCli: "流水线就绪", to: "@all", kind: "human", tag: "研发流水线", text: "2 阶段流水线已就绪：可在画布点连线「+」插阶段、拖入 CLI 积木或已在运行的终端 Tab。" },
    ];
  } else if (mode === "peer") {
    tab.title = "Agent 协作 · 方案讨论";
    m.topic = "Refresh Token 轮换与跨仓鉴权方案";
    m.maxRounds = 2;
    const cfgs = [
      {
        id: "claude-arch", engine: "claude", model: "opus-4.6", stance: "peer", roleTitle: "架构与边界",
        hostId: "local", cwd: "~/repos/api-gateway",
        prompt: "与同工作区所有平级 Agent 开展有限轮次讨论：第 1 轮盲发独立提案，第 2 轮标注 blocker/nit 聚焦分歧，全员无 blocker 时 agree 提前结束。",
      },
      {
        id: "codex-sys", engine: "codex", model: "gpt-5.4 · high", stance: "peer", roleTitle: "性能与实现",
        hostId: remoteHost ? remoteHost.id : "local", cwd: "~/repos/auth-service",
        prompt: "与同工作区平级 Agent 互辩实现成本、延迟与运维依赖，使用 blocker/nit 分级表态并参与收敛。",
      },
      {
        id: "kiro-sec", engine: "kiro", model: "xhigh", stance: "peer", roleTitle: "安全与风控",
        hostId: "local", cwd: "~/repos/auth-service",
        prompt: "从安全重放攻击、时钟偏移与并发竞态角度参与平级讨论，区分阻塞硬伤（blocker）与非阻塞建议（nit）。",
      },
    ];
    tab.panes = cfgs.map((c) => createAgentPane(tab, c));
    m.lanes = [
      { id: "l-peer", name: "平级讨论", relation: "debate", handoff: "", rejectTo: "", memberIds: ["claude-arch", "codex-sys", "kiro-sec"] },
    ];
    m.messages = [
      {
        id: nid("m"), time: now(), from: "你（人类）", fromCli: "发起需求 · 上限 2 轮", to: "@all", kind: "human", tag: "需求发起",
        text: "请 3 位平级成员讨论「Refresh Token 轮换与跨仓鉴权」方案（上限 2 轮）：第 1 轮各自独立提案防从众，第 2 轮强制以 blocker/nit 交锋；达上限仍僵持将自动熔断转人工对比拍板。",
        refs: ["PLAN.md"],
      },
    ];
    tab.panes.forEach((p) => { m.pending[p.id] = { label: "第 1 轮提案", kind: "peer" }; });
  } else if (mode === "team8") {
    tab.title = "Agent 协作 · 订单支付";
    m.topic = "订单支付重构";
    m.maxRounds = 3;
    const cfgs = [
      { id: "A-lead", engine: "claude", model: "opus-4.6", stance: "lead", roleTag: "lead", roleTitle: "需求拆分", hostId: "local", cwd: "~/repos/spec", prompt: STANCE_DEFAULTS.lead.prompt },
      { id: "B-fe", engine: "agy", model: "pro", stance: "coder", roleTag: "fe", roleTitle: "前端实现", hostId: "local", cwd: "~/repos/web-app", prompt: "独立承接前端结算页实现与状态管理；开发完在「前后端联调」阶段与 @C-be1、@D-be2 汇合联调接口契约。" },
      { id: "C-be1", engine: "codex", model: "gpt-5.4 · high", stance: "coder", roleTag: "be", roleTitle: "订单后端", hostId: ssh1 ? ssh1.id : "local", cwd: "/srv/order-svc", prompt: "独立承接订单服务状态机改造；开发完与前端 @B-fe 及支付后端 @D-be2 汇合联调，再提测审计。" },
      { id: "D-be2", engine: "codex", model: "gpt-5.4 · high", stance: "coder", roleTag: "be", roleTitle: "支付后端", hostId: remoteHost ? remoteHost.id : "local", cwd: "/srv/pay-svc", prompt: "独立承接支付服务幂等与并发锁改造（配后端预备 @E-bak）；开发完与 @B-fe/@C-be1 共同联调回调链路。" },
      { id: "E-bak", engine: "claude", model: "sonnet-4.6", stance: "coder", roleTag: "be", roleTitle: "后端预备", hostId: remoteHost ? remoteHost.id : "local", cwd: "/srv/pay-svc", standby: true, standbyFor: "D-be2", prompt: "作为支付后端 @D-be2 的后备替补，平时待命不占屏；接棒后自动继承 feat/pay-v2 分支继续并行开发与前后端联调。" },
      { id: "F-qa", engine: "gemini", model: "2.5-pro", stance: "qa", roleTag: "qa", roleTitle: "集成测试", hostId: "local", cwd: "~/repos/e2e-tests", prompt: STANCE_DEFAULTS.qa.prompt },
      { id: "G-aud1", engine: "kiro", model: "xhigh", stance: "auditor", roleTag: "audit", roleTitle: "平级审计 #1", hostId: "local", cwd: "~/repos/pay-svc", prompt: "与 @H-aud2 平级共同审计同一份提交，重点核查幂等性与资金安全边界，双人全票 agree 才放行。" },
      { id: "H-aud2", engine: "codex", model: "gpt-5.4 · xhigh", stance: "auditor", roleTag: "audit", roleTitle: "平级审计 #2", hostId: "local", cwd: "~/repos/pay-svc", prompt: "与 @G-aud1 平级共同审计同一份提交，重点核查并发锁、性能与回滚路径，双人全票 agree 才放行。" },
    ];
    tab.panes = cfgs.map((c) => createAgentPane(tab, c));
    m.lanes = [
      { id: "l-lead", name: "需求拆解", relation: "parallel", handoff: "派发并行", rejectTo: "", memberIds: ["A-lead"] },
      { id: "l-dev", name: "并行开发", relation: "parallel", handoff: "汇合联调", rejectTo: "", memberIds: ["B-fe", "C-be1", "D-be2"] },
      {
        id: "l-joint",
        name: "前后端联调",
        relation: "joint",
        handoff: "提测验收",
        rejectTo: "",
        stagePrompt: "1 前端 (@B-fe) 与 2 后端 (@C-be1/@D-be2) 复用各自终端汇合联调 API 契约、状态流转与支付幂等回调",
        stageNotes: {
          "B-fe": "前端结算页对接订单与支付 API",
          "C-be1": "联调订单状态流转与超时对账接口",
          "D-be2": "联调支付幂等锁与异步回调签名",
        },
        memberIds: ["B-fe", "C-be1", "D-be2"],
      },
      { id: "l-qa", name: "集成测试", relation: "parallel", handoff: "提交审计", rejectTo: "", memberIds: ["F-qa"] },
      { id: "l-aud", name: "双平级审计", relation: "debate", handoff: "", rejectTo: "l-dev", memberIds: ["G-aud1", "H-aud2"] },
    ];
    m.messages = [
      {
        id: nid("m"), time: now(), from: "你（人类）", fromCli: "工作区启动", to: "@all", kind: "human", tag: "已就绪",
        text: "8 人 5 阶段研发链路已就绪：① 需求拆解 → ② 并行开发（1 前端 + 2 后端 + 1 后端预备 @E-bak）→ ③ 前后端联调（1 前端 ↔ 2 后端复用终端汇合联调）→ ④ 集成测试 → ⑤ 双平级审计 ↺ 打回并行开发。",
        refs: ["PLAN.md"],
      },
    ];
  } else {
    tab.title = "Agent 协作 · 鉴权审计";
    m.topic = "跨仓鉴权实现与审计";
    m.maxRounds = 2;
    const cfgs = [
      {
        id: "claude-lead", engine: "claude", model: "opus-4.6", stance: "lead", roleTitle: "拆解验收",
        hostId: "local", cwd: "~/repos/api-gateway",
        prompt: "拆解需求与跨仓接口契约，派发实现并验收审计通过后的结果。",
      },
      {
        id: "codex-coder", engine: "codex", model: "gpt-5.4 · high", stance: "coder", roleTitle: "实现返工",
        hostId: remoteHost ? remoteHost.id : "local", cwd: "~/repos/auth-service",
        prompt: "按契约实现代码与单测；收到审计打回时针对定位问题逐项返工并重新提交。",
      },
      {
        id: "kiro-auditor", engine: "kiro", model: "xhigh", stance: "auditor", roleTitle: "独立审计",
        hostId: "local", cwd: "~/repos/auth-service",
        prompt: "只读审计实现 Diff；若发现漏洞调用 reject 列出 file:line 打回返工，全部通过后调用 agree。",
      },
    ];
    tab.panes = cfgs.map((c) => createAgentPane(tab, c));
    m.lanes = [
      { id: "l-lead", name: "需求拆解", relation: "parallel", handoff: "派单实现", rejectTo: "", memberIds: ["claude-lead"] },
      { id: "l-code", name: "编码实现", relation: "parallel", handoff: "提交审计", rejectTo: "", memberIds: ["codex-coder"] },
      { id: "l-aud", name: "独立审计", relation: "debate", handoff: "", rejectTo: "l-code", memberIds: ["kiro-auditor"] },
    ];
    m.messages = [
      {
        id: nid("m"), time: now(), from: "你（人类）", fromCli: "工作区规则", to: "@all", kind: "human", tag: "已就绪",
        text: "按 PLAN.md 实施改造：@claude-lead 拆解派单 → @codex-coder 在远端 SSH 实现 → @kiro-auditor 独立审计，不通过自动打回返工（上限 2 轮熔断）。",
        refs: ["PLAN.md"],
      },
    ];
  }
  if (opts.maxRounds) m.maxRounds = opts.maxRounds;
  if (opts.topic && opts.topic.trim()) {
    m.topic = opts.topic.trim();
    tab.title = `Agent 协作 · ${m.topic.slice(0, 10)}`;
    if (m.messages[0]) {
      m.messages[0].text = `围绕「${m.topic}」启动协作（策略：${(CONV_POLICIES[m.policy] || CONV_POLICIES.majority).label} · 上限 ${m.maxRounds} 轮）。` + m.messages[0].text;
    }
  }
  ensureWorkflowGroups(tab);
  const firstActive = tab.panes.find((p) => !p.picking && !(p.agent && p.agent.standby));
  m.openPaneIds = firstActive ? [firstActive.id] : [];
  rebuildWorkspaceVisibleLayout(tab);
  tab.focused = firstActive ? tab.panes.indexOf(firstActive) : 0;
}

function openAgentWorkspaceModal(morph = false) {
  openAgentWorkspace(morph, "peer", { viewMode: "canvas" });
}

function openAgentWorkspace(morph = false, mode = "team8", opts = {}) {
  const current = tabById(S.activeTab);
  const fromNewTab = morph && current?.type === "new";
  const tab = fromNewTab ? current : { id: nid("t"), type: "workspace", title: "Agent 协作", icon: I("nodes"), focused: 0, broadcast: false, workspaceEnter: true };
  let previous = null;
  if (fromNewTab) {
    previous = captureViewLayer();
    Object.assign(tab, { type: "workspace", title: "Agent 协作", icon: I("nodes"), focused: 0, broadcast: false, workspaceEnter: true, justAdded: false });
  } else S.tabs.push(tab);

  initMeshPreset(tab, mode, opts);
  switchTab(tab.id);
  restoreViewLayer(previous);
}

function meshSidebarHTML(tab) {
  if (!tab || tab.type !== "workspace" || !tab.mesh || !tab.mesh.enabled) return "";
  const m = tab.mesh;
  const allPanes = tab.panes.filter((p) => !p.picking);
  const livePanes = allPanes.filter((p) => !(p.agent && p.agent.standby));
  const visPanes = visibleWorkspacePanes(tab);
  const openSet = new Set(visPanes.map((p) => p.id));

  if (m.sidebarCollapsed) {
    return `<aside class="mesh-sidebar collapsed" data-mesh-sidebar="${tab.id}">
      <div class="mt-head">
        <button class="mt-ico-btn" type="button" title="展开左侧编队树" aria-label="展开左侧编队树" onclick="A.meshToggleSidebar('${tab.id}')">${I("panel", "sm")}</button>
      </div>
      <div class="mt-rail">
        ${livePanes.map((p, idx) => {
          const ag = ensurePaneAgent(p, idx);
          const pend = m.pending && m.pending[p.id];
          const cls = p.blocked ? "blocked" : (p.busy || p.stalled || pend) ? "busy" : "";
          const headPart = ag.id.split("-")[0];
          const code = (ag.id.includes("-") && headPart.length <= 2 ? headPart : ag.id.slice(0, 2)).toUpperCase();
          const stWord = p.blocked ? "等待确认 y/N" : p.stalled ? "进度受阻" : p.busy ? "执行中" : pend ? "待回应" : "空闲";
          return `<button class="mt-rail-dot ${openSet.has(p.id) ? "on" : ""} ${cls}" type="button" data-tree-tab="${tab.id}" data-tree-pane="${p.id}" title="@${esc(ag.id)} · ${esc(ag.roleTitle)} (${stWord}) · 点击切屏，或按住拖入右侧拼屏" onclick="A.meshSelectPane('${tab.id}','${p.id}',event)">${esc(code)}</button>`;
        }).join("")}
      </div>
      <div class="mt-foot compact">
        <button class="mt-ico-btn ${m.viewMode === "canvas" ? "on" : ""}" type="button" title="${m.viewMode === "canvas" ? "返回终端视图" : "打开可视化流程编排画布"}" aria-label="流程编排画布" onclick="A.meshToggleCanvas('${tab.id}')">${I("sliders", "sm")}</button>
        <button class="mt-ico-btn ${m.boardOpen && m.viewMode !== "canvas" ? "on" : ""}" type="button" title="展开或收起右侧共享协作板（${m.messages.length} 条消息）" aria-label="共享协作板" onclick="A.meshToggleBoard('${tab.id}')">${I("nodes", "sm")}</button>
      </div>
    </aside>`;
  }

  const lanes = m.lanes || [];
  const groups = [];
  if (lanes.length) {
    const assigned = new Set();
    lanes.forEach((lane, lIdx) => {
      const members = laneMembers(tab, lane);
      members.forEach((p) => assigned.add(p.id));
      groups.push({
        id: lane.id,
        stageNum: lIdx + 1,
        name: lane.name,
        relation: lane.relation || "parallel",
        handoff: lane.handoff || "",
        rejectTo: lane.rejectTo || "",
        editable: true,
        panes: members,
      });
    });
    const ungrouped = livePanes.filter((p) => !assigned.has(p.id));
    if (ungrouped.length) {
      groups.push({ id: "__ungrouped", stageNum: null, name: "未归属阶段", relation: "parallel", handoff: "", rejectTo: "", editable: false, panes: ungrouped });
    }
  } else {
    groups.push({ id: "__all", stageNum: 1, name: "协作组", relation: "debate", handoff: "", rejectTo: "", editable: false, panes: livePanes });
  }
  const editableGroups = groups.filter((g) => g.editable);
  const stageIdxById = new Map(editableGroups.map((g, i) => [g.id, { num: i + 1, name: g.name }]));

  const seenHomeByAgent = new Map();
  editableGroups.forEach((g) => {
    g.panes.forEach((p, idx) => {
      const aid = ensurePaneAgent(p, idx).id;
      if (!seenHomeByAgent.has(aid)) seenHomeByAgent.set(aid, g.id);
    });
  });

  const renderMember = (p, idx, grpId) => {
    const ag = ensurePaneAgent(p, idx);
    const rTag = roleTagMeta(inferRoleTagId(ag));
    const isLinkedRef = grpId && seenHomeByAgent.get(ag.id) && seenHomeByAgent.get(ag.id) !== grpId;
    const pIdx = tab.panes.indexOf(p);
    const isOpen = openSet.has(p.id);
    const isFocused = tab.focused === pIdx && isOpen;
    const inSplit = isOpen && openSet.size > 1;
    const justMin = m.justMinimizedId === p.id;
    const pend = m.pending && m.pending[p.id];
    const dotCls = p.blocked ? "blocked" : (p.busy || p.stalled || pend) ? "busy" : "";
    const stateWord = p.blocked ? "等待确认" : p.stalled ? "受阻" : p.busy ? "执行中" : pend ? "待办" : "空闲";
    const tagHTML = p.blocked
      ? `<span class="mt-tag red">y/N</span>`
      : p.stalled
        ? `<span class="mt-tag warn">卡壳</span>`
        : pend
          ? `<span class="mt-tag warn">待办</span>`
          : inSplit
            ? `<span class="mt-tag pin">分屏</span>`
            : "";
    const bak = !isLinkedRef ? findStandbyFor(tab, ag.id) : null;
    const bakIdx = bak ? tab.panes.indexOf(bak) : -1;
    const bakEng = bak ? cliEngineById(bak.agent.engine).name.replace(" CLI", "").replace(" Code", "") : "";
    return `<div class="mt-item ${isLinkedRef ? "is-linked-ref" : ""} ${isFocused ? "active" : ""} ${inSplit ? "in-split" : ""} ${justMin ? "just-minimized" : ""} ${p.blocked ? "is-blocked" : p.stalled ? "is-stalled" : ""}" data-tree-tab="${tab.id}" data-tree-pane="${p.id}" title="点击切屏，或按住拖到右侧自由分屏（[${esc(rTag.label)}] @${esc(ag.id)} · ${esc(ag.cliLabel)} · ${stateWord}）" onclick="A.meshSelectPane('${tab.id}','${p.id}',event)">
      <span class="pane-idle-dot ${dotCls}"></span>
      <span class="mt-item-meta">
        <span class="mt-item-top"><span class="mt-role-chip ${esc(rTag.id)}">${esc(rTag.label)}</span><b>@${esc(ag.id)}</b>${tagHTML}</span>
        <span class="mt-item-sub">${isLinkedRef ? `复用终端参与联调 · ${stateWord}` : `${esc(ag.roleTitle)} · ${stateWord}`}</span>
      </span>
      <span class="mt-item-acts">
        <button class="mt-ico-btn ${inSplit ? "on" : ""}" type="button" title="${isOpen ? "最小化到左侧编队树" : "加入右侧分屏对照"}" aria-label="${isOpen ? "最小化到左侧" : "加入分屏对照"}" onclick="event.stopPropagation();A.meshToggleSplitPane('${tab.id}','${p.id}')">${I(isOpen ? "minus" : "cols", "sm")}</button>
        <button class="mt-ico-btn" type="button" title="配置 @${esc(ag.id)}（CLI / 模型 / Prompt / 目录）" aria-label="配置成员" onclick="event.stopPropagation();A.meshAgentModal('${tab.id}',${pIdx})">${I("edit", "sm")}</button>
        <button class="mt-ico-btn del" type="button" title="${isLinkedRef ? "从本联调阶段移出" : `退出并删除 @${esc(ag.id)}`}" aria-label="移除" onclick="event.stopPropagation();${isLinkedRef ? `A.wfUnlinkMemberFromLane('${tab.id}','${esc(grpId)}','${esc(ag.id)}')` : `A.meshDeleteAgent('${tab.id}','${p.id}')`}">${I("x", "sm")}</button>
      </span>
    </div>${bak ? `<div class="mt-standby ${p.stalled ? "urgent" : ""}" data-tree-standby="${esc(bak.agent.id)}" title="${p.stalled ? `主角色受阻 · 点击立即由 @${esc(bak.agent.id)} 原位接棒` : `${esc(rTag.label)}预备：@${esc(bak.agent.id)}（${esc(bak.agent.cliLabel)}）· 点击原位接棒，Hover 可「转主 / 编辑 / 删除」`}" onclick="A.meshSwapStandby('${tab.id}','${esc(ag.id)}','${esc(bak.agent.id)}')">
      <span class="sb-lbl">↳ ${esc(rTag.label)}预备 @${esc(bak.agent.id)} · ${esc(bakEng)}</span>
      <span class="sb-act">${p.stalled ? `${I("bolt", "sm")} 接棒` : "待命"}</span>
      <span class="mt-standby-acts">
        <button class="mt-sb-promote" type="button" data-tree-promote="${esc(bak.agent.id)}" title="转为独立主角色（不再待命）" onclick="event.stopPropagation();A.meshPromoteStandby('${tab.id}','${bak.id}')">转主</button>
        <button class="mt-ico-btn" type="button" title="编辑替补 @${esc(bak.agent.id)}" aria-label="编辑替补" onclick="event.stopPropagation();A.meshAgentModal('${tab.id}',${bakIdx})">${I("edit", "sm")}</button>
        <button class="mt-ico-btn del" type="button" title="删除替补 @${esc(bak.agent.id)}" aria-label="删除替补" onclick="event.stopPropagation();A.meshDeleteAgent('${tab.id}','${bak.id}')">${I("x", "sm")}</button>
      </span>
    </div>` : ""}`;
  };

  return `<aside class="mesh-sidebar" data-mesh-sidebar="${tab.id}">
    <div class="mt-head">
      <span class="mt-head-title">${I("nodes", "sm")} 协作流程</span>
      <button class="mt-canvas-btn ${m.viewMode === "canvas" ? "on" : ""}" type="button" data-toggle-canvas title="${m.viewMode === "canvas" ? "切回终端运行视图" : "在中间打开可视化流程编排画布（双档切换 / 拖积木 / 拉入运行中 Tab）"}" onclick="A.meshToggleCanvas('${tab.id}')">${I("sliders", "sm")} ${m.viewMode === "canvas" ? "回终端" : "编排"}</button>
      <button class="mt-ico-btn" type="button" title="折叠流程栏为极窄状态栏" aria-label="折叠流程栏" onclick="A.meshToggleSidebar('${tab.id}')">${I("panel", "sm")}</button>
    </div>
    <div class="mt-scroll">
      ${groups.map((grp, gIdx) => {
        const closed = !!(m.collapsedGroups && m.collapsedGroups[grp.id]);
        const hasOpen = grp.panes.some((p) => openSet.has(p.id));
        const hasRed = grp.panes.some((p) => p.blocked);
        const hasWarn = grp.panes.some((p) => p.stalled || p.busy || (m.pending && m.pending[p.id]));
        const stateCls = hasRed ? "has-red" : hasWarn ? "has-warn" : hasOpen ? "has-open" : "";
        const grpDot = closed && hasRed
          ? '<span class="lane-dot red" title="阶段内有成员等待确认 (y/N)"></span>'
          : closed && hasWarn
            ? '<span class="lane-dot warn" title="阶段内有成员正在执行或受阻"></span>'
            : "";
        const relBadge = grp.panes.length >= 2
          ? (grp.relation === "joint"
            ? `<span class="mt-rel-pill joint" title="多端复用各自终端汇合联调接口">汇合联调 ⇄</span>`
            : grp.relation === "debate"
              ? `<span class="mt-rel-pill debate" title="同阶段成员平级互辩、交叉评审">互辩 ↔</span>`
              : `<span class="mt-rel-pill parallel" title="同阶段成员同级并行，互不隶属">同级并行</span>`)
          : "";
        const rejectInfo = grp.rejectTo ? stageIdxById.get(grp.rejectTo) : null;
        const nextGrp = groups[gIdx + 1];
        const showConn = grp.editable && nextGrp && nextGrp.editable;
        const editIdx = editableGroups.findIndex((g) => g.id === grp.id);
        return `<div class="mt-group ${closed ? "closed" : ""} ${stateCls}" data-tree-group="${esc(grp.id)}" data-stage-num="${grp.stageNum || ""}">
          <div class="mt-group-head" onclick="A.meshToggleGroup('${tab.id}','${esc(grp.id)}')">
            <span class="mt-stage-num">${grp.stageNum || "•"}</span>
            <span class="mt-group-name" title="${esc(grp.name)}">${esc(grp.name)}</span>
            ${relBadge}
            ${grpDot}
            ${grp.editable ? `<span class="mt-group-acts">
              ${editIdx > 0 ? `<button class="mt-ico-btn" type="button" data-stage-up="${esc(grp.id)}" title="上移为上游阶段" aria-label="上移阶段" onclick="event.stopPropagation();A.meshMoveLane('${tab.id}','${esc(grp.id)}',-1)">${I("arrowUp", "sm")}</button>` : ""}
              ${editIdx >= 0 && editIdx < editableGroups.length - 1 ? `<button class="mt-ico-btn" type="button" data-stage-down="${esc(grp.id)}" title="下移为下游阶段" aria-label="下移阶段" onclick="event.stopPropagation();A.meshMoveLane('${tab.id}','${esc(grp.id)}',1)">${I("arrowDown", "sm")}</button>` : ""}
              <button class="mt-ico-btn" type="button" data-stage-add="${esc(grp.id)}" title="在本阶段直接添加 Agent" aria-label="在本阶段添加成员" onclick="event.stopPropagation();A.meshAddAgentModal('${tab.id}','${esc(grp.id)}')">${I("plus", "sm")}</button>
              <button class="mt-ico-btn" type="button" data-stage-edit="${esc(grp.id)}" title="编辑阶段（名称 / 同级关系 / 打回目标 / 成员 / 删除）" aria-label="编辑阶段" onclick="event.stopPropagation();A.meshLaneModal('${tab.id}','${esc(grp.id)}')">${I("edit", "sm")}</button>
            </span>` : ""}
          </div>
          <div class="mt-group-body">
            ${grp.panes.length
              ? grp.panes.map((p, idx) => renderMember(p, idx, grp.id)).join("")
              : (grp.editable ? `<div class="mt-empty-stage" onclick="A.meshAddAgentModal('${tab.id}','${esc(grp.id)}')">+ 点击放入成员</div>` : "")}
            ${rejectInfo ? `<div class="mt-loop-back" data-loop-back="${esc(grp.rejectTo)}" title="本阶段若不通过，自动打回第 ${rejectInfo.num} 阶段返工">↺ 不通过打回 ${rejectInfo.num} · ${esc(rejectInfo.name)}</div>` : ""}
          </div>
        </div>${showConn ? `<div class="mt-flow-conn" data-flow-from="${esc(grp.id)}" data-flow-to="${esc(nextGrp.id)}"><span class="mt-flow-arrow">▾</span><span class="mt-flow-lbl">${esc(grp.handoff || "流转至下一步")}</span></div>` : ""}`;
      }).join("")}
      <button class="mt-add-stage-btn" type="button" data-add-stage onclick="${m.viewMode === "canvas" ? `A.wfInsertStageAt('${tab.id}',${editableGroups.length})` : `A.meshToggleCanvas('${tab.id}')`}">${I("plus", "sm")} ${m.viewMode === "canvas" ? "新增下游阶段" : "在画布编排流程 / 加阶段"}</button>
    </div>
    <div class="mt-foot">
      <button class="mesh-btn ${m.viewMode === "canvas" ? "on" : ""}" type="button" title="打开或返回可视化流程编排画布" onclick="A.meshToggleCanvas('${tab.id}')">${I("sliders", "sm")} ${m.viewMode === "canvas" ? "进入终端运行" : "流程编排画布"}</button>
      <div class="mt-foot-row">
        <button class="mesh-btn ${m.autoWake ? "on" : ""}" type="button" title="${m.autoWake ? "自动唤醒：PTY 空闲时自动写入短提示（点击切换为手动）" : "手动投递：由你点击触发（点击切换为自动）"}" onclick="A.meshToggleAuto('${tab.id}')">${I("bolt", "sm")} ${m.autoWake ? "自动" : "手动"}</button>
        <button class="mesh-btn ${m.boardOpen && m.viewMode !== "canvas" ? "on" : ""}" type="button" title="展开或收起右侧共享协作板" onclick="A.meshToggleBoard('${tab.id}')">协作板 <span class="mesh-badge-cnt">${m.messages.length}</span></button>
      </div>
    </div>
  </aside>`;
}

function detectSessionCliMeta(sess) {
  const hay = [
    sess.runningCliTag || "",
    ...(sess.hist || []),
    ...((sess.lines || []).map((l) => l.text || "")),
  ].join("\n").toLowerCase();
  let engine = "claude";
  let model = "sonnet-4.6 · high";
  if (/\bcodex\b/.test(hay)) { engine = "codex"; model = "gpt-5.4 · high"; }
  else if (/\bkiro\b/.test(hay)) { engine = "kiro"; model = "kiro-pro · xhigh"; }
  else if (/\bgemini\b/.test(hay)) { engine = "gemini"; model = "2.5-pro · high"; }
  else if (/\bagy\b/.test(hay)) { engine = "agy"; model = "pro · high"; }
  else if (/\bclaude\b/.test(hay)) { engine = "claude"; model = "sonnet-4.6 · high"; }
  const mPrompt = String(sess.prompt || "").match(/:([^$#]+)[$#]\s*$/);
  const cwd = mPrompt ? mPrompt[1].trim() : (sess.local ? "~/workspace" : "/srv/app");
  return { engine, model, cwd };
}

function getAdoptableRunningSessions(currentTabId) {
  const list = [];
  (S.tabs || []).forEach((t) => {
    if (!t || t.id === currentTabId) return;
    if (t.type === "term" && t.sess && !t.peer && !t.sess.ended) {
      const det = detectSessionCliMeta(t.sess);
      const cliName = t.sess.runningCliTag || (/\b(claude|codex|kiro|gemini|agy)\b/i.test([...(t.sess.hist || []), ...t.sess.lines.map((l) => l.text || "")].join(" ")) ? det.engine : "shell");
      const label = t.customTitle
        ? t.title
        : (t.title.includes("·") ? t.title : `${t.title} · ${cliName}`);
      list.push({
        tabId: t.id,
        paneId: "",
        label: t.title,
        local: !!t.sess.local, hostLabel: t.sess.local?'本地':`SSH · ${t.sess.host?.name||t.title}`,
        isAgent: cliName!=='shell', joined: !!tabById(currentTabId)?.panes?.includes(t.sess),
        engine: det.engine,
        customTitle: !!t.customTitle,
      });
    } else if (t.type === "workspace" && !(t.mesh && t.mesh.enabled)) {
      (t.panes || []).forEach((p) => {
        if (p.picking || p.ended) return;
        const det = detectSessionCliMeta(p);
        const hostName = p.local ? "Local" : (p.host?.name || "SSH");
        list.push({
          tabId: t.id,
          paneId: p.id,
          label: t.title, local: !!p.local, hostLabel: hostName,
          isAgent: !!p.runningCliTag || /\b(claude|codex|kiro|gemini|agy)\b/i.test((p.hist||[]).join(' ')),
          joined: !!tabById(currentTabId)?.panes?.includes(p),
          engine: det.engine,
          customTitle: !!t.customTitle,
        });
      });
    }
  });
  return list;
}

function agentDisplayName(ag) {
  return ag.displayName || ag.roleTitle || ag.id;
}

function stageCompositionSummary(tab, lane, members, isLinkedMap) {
  if (!members.length) return "";
  const counts = new Map();
  let bakCnt = 0;
  members.forEach((p, i) => {
    const ag = ensurePaneAgent(p, i);
    const r = roleTagMeta(inferRoleTagId(ag));
    counts.set(r.label, (counts.get(r.label) || 0) + 1);
    const isLinked = isLinkedMap && isLinkedMap.get(ag.id) && isLinkedMap.get(ag.id) !== lane.id;
    if (!isLinked && findStandbyFor(tab, ag.id)) bakCnt += 1;
  });
  const sep = lane.relation === "joint" ? " ↔ " : " + ";
  const main = [...counts.entries()].map(([lbl, n]) => `${n}${lbl}`).join(sep);
  return bakCnt ? `${main} (+${bakCnt}预备)` : main;
}

function renderCanvasLinkedCard(tab, p, lane, homeStageNum) {
  const idx = tab.panes.indexOf(p);
  const ag = ensurePaneAgent(p, idx >= 0 ? idx : 0);
  const rTag = roleTagMeta(inferRoleTagId(ag));
  const bak = findStandbyFor(tab, ag.id);
  const noteVal = (lane.stageNotes && lane.stageNotes[ag.id]) || `参与${lane.name}，对齐接口契约`;
  return `<div class="wf-agent-card is-linked" data-linked-card="${esc(ag.id)}" data-linked-lane="${esc(lane.id)}">
    <div class="wfa-top">
      <button class="wfa-role-btn ${esc(rTag.id)}" type="button" data-card-role="${p.id}" title="点击切换职能标签" onclick="A.wfOpenRolePop(event,'${tab.id}','${p.id}')">${esc(rTag.label)}</button>
      <b class="wfa-linked-name">${esc(agentDisplayName(ag))}</b>
      <span class="wfa-link-badge" title="继续使用原会话与上下文">来自第 ${homeStageNum} 阶段</span>
      <button class="mt-ico-btn del" type="button" title="仅从本阶段移出 @${esc(ag.id)}（不删除原阶段 Agent）" onclick="A.wfUnlinkMemberFromLane('${tab.id}','${esc(lane.id)}','${esc(ag.id)}')">${I("x", "sm")}</button>
    </div>
    <input class="wfa-link-note" type="text" value="${esc(noteVal)}" placeholder="本阶段联调职责 / Prompt…" aria-label="本阶段联调职责" onchange="A.wfSetStageNote('${tab.id}','${esc(lane.id)}','${esc(ag.id)}',this.value)">
    ${bak ? `<div class="wfa-link-bak">↳ 含${esc(rTag.label)}预备 @${esc(bak.agent.id)}（主角色接棒时同步接管联调）</div>` : ""}
  </div>`;
}

function renderCanvasAgentCard(tab, p) {
  const m = tab.mesh;
  const idx = tab.panes.indexOf(p);
  const ag = ensurePaneAgent(p, idx >= 0 ? idx : 0);
  const rTag = roleTagMeta(inferRoleTagId(ag));
  const eng = cliEngineById(ag.engine);
  const engShort = eng.id === "agy" ? "agy" : eng.id === "custom" ? "自定义" : eng.name.replace(" CLI", "").replace(" Code", "");
  const { modelName, effort } = splitModelEffort(ag.model, ag.engine);
  const effShort = effort === "off" ? "Off" : effort === "xhigh" ? "XHigh" : effort.charAt(0).toUpperCase() + effort.slice(1);
  const hostShort = p.local ? "Local" : (p.host?.name || "SSH");
  const isExp = !!(m.expandedCards && m.expandedCards[p.id]);
  const sshHosts = S.hosts.filter((h) => h.type === "ssh");
  const curHostVal = p.local ? "local" : (p.host?.id || "local");
  const bak = findStandbyFor(tab, ag.id);
  const bakExp = bak && !!(m.expandedCards && m.expandedCards[bak.id]);
  const bakModel = bak ? splitModelEffort(bak.agent.model, bak.agent.engine) : null;
  const bakEffShort = bakModel ? (bakModel.effort === "off" ? "Off" : bakModel.effort === "xhigh" ? "XHigh" : bakModel.effort.charAt(0).toUpperCase() + bakModel.effort.slice(1)) : "";

  return `<div class="wf-agent-card ${p.adoptedFrom ? "is-adopted" : ""}" data-wf-drag="agent" data-pane-id="${p.id}" data-wf-tab="${tab.id}">
    <div class="wfa-top">
      <button class="wfa-role-btn ${esc(rTag.id)}" type="button" data-card-role="${p.id}" title="职能标签（点击切换：拆解 / 前端 / 后端 / 联调 / 测试 / 审计 / 自定义）" onclick="A.wfOpenRolePop(event,'${tab.id}','${p.id}')">${esc(rTag.label)}</button>
      <input class="wfa-id-inp" type="text" value="${esc(agentDisplayName(ag))}" aria-label="成员名称" title="成员名称；已重命名的 Tab 拉入后沿用原名" onchange="A.wfUpdateCardMeta('${tab.id}','${p.id}','displayName',this.value)">
      ${p.adoptedFrom ? `<span class="wfa-live-tag" title="从运行中终端「${esc(p.adoptedFrom)}」无缝接入，原终端上下文与进程完整保留">已接入</span>` : ""}
      ${!bak ? `<button class="wfa-add-sb-mini" type="button" title="为 @${esc(ag.id)} 添加待命预备/替补（也可直接把上方积木拖到此卡下方）" onclick="A.wfAddStandbyFor('${tab.id}','${esc(ag.id)}')">+预备</button>` : ""}
      <button class="mt-ico-btn del" type="button" title="移除 @${esc(ag.id)}" onclick="A.wfRemoveCard('${tab.id}','${p.id}')">${I("x", "sm")}</button>
    </div>
    <div class="wfa-picks">
      <button class="wfa-pill cli" type="button" data-card-cli="${p.id}" title="直接点选切换 CLI 工具" onclick="A.wfOpenCliPop(event,'${tab.id}','${p.id}')">
        <span class="wfc-cli-dot ${esc(ag.engine)}"></span>
        <span>${esc(engShort)}</span>
        ${I("chevDown", "sm")}
      </button>
      ${ag.engine !== "custom" ? `<button class="wfa-pill model" type="button" data-card-model="${p.id}" title="直接点选模型（支持 + 自定义模型）与思考等级" onclick="A.wfOpenModelPop(event,'${tab.id}','${p.id}')">
        <span class="wfa-pill-txt">${esc(modelName)}</span>
        <span class="wfa-eff-badge">${esc(effShort)}</span>
      </button>` : `<span style="font-size:10px;color:var(--t-cyan);font-weight:700">自定义启动命令 ↓</span>`}
    </div>
    ${ag.engine === "custom" ? `<div class="wfa-cmd-box">
      <span class="wfa-cmd-dollar">$</span>
      <input class="wfa-cmd-inp" type="text" data-custom-cmd="${p.id}" value="${esc(ag.customBin || "")}" placeholder="输入运行命令，如 aider --model sonnet 或 opencode" aria-label="自定义 CLI 运行命令" onchange="A.wfUpdateCardMeta('${tab.id}','${p.id}','customBin',this.value)">
    </div>` : ""}
    <button class="wfa-prompt-bar ${isExp ? "open" : ""}" type="button" data-card-prompt="${p.id}" title="点击展开查看与修改该 Agent 的适用 Prompt、运行主机与目录" onclick="A.wfToggleCardAdv('${tab.id}','${p.id}')">
      <span class="wfa-prompt-k">Prompt</span>
      <span class="wfa-prompt-v">${esc(ag.prompt || "点击设置角色适用 Prompt…")}</span>
      ${I("chevDown", "sm")}
    </button>
    <div class="wfa-cwd-line" title="点击展开修改运行主机（Local / SSH）与工作目录" onclick="A.wfToggleCardAdv('${tab.id}','${p.id}')">${esc(hostShort)}:${esc(ag.cwd || "~/repos/project")}</div>
    ${isExp ? `<div class="wfa-adv-box">
      <div class="wfa-adv-lbl">
        <span>适用角色 Prompt（系统指令）</span>
        <button type="button" class="wfa-reset-btn" onclick="A.wfResetCardPrompt('${tab.id}','${p.id}')">按「${esc(rTag.label)}」恢复默认</button>
      </div>
      <textarea rows="3" data-card-prompt-ta="${p.id}" placeholder="输入该 Agent 的职责边界、协作指令与验收约定…" aria-label="角色适用 Prompt" onchange="A.wfUpdateCardMeta('${tab.id}','${p.id}','prompt',this.value)">${esc(ag.prompt || "")}</textarea>
      <div class="wfa-adv-lbl"><span>主机 · 工作目录 · 职责说明</span></div>
      <input type="text" value="@${esc(ag.id)}" aria-label="Agent 别名" title="讨论板中使用的 @别名" onchange="A.wfRenameAgentId('${tab.id}','${p.id}',this.value)">
      <select aria-label="运行主机" onchange="A.wfUpdateCardMeta('${tab.id}','${p.id}','hostId',this.value)">
        <option value="local" ${curHostVal === "local" ? "selected" : ""}>Local 本机</option>
        ${sshHosts.map((h) => `<option value="${h.id}" ${curHostVal === h.id ? "selected" : ""}>SSH · ${esc(h.name)}</option>`).join("")}
      </select>
      <input type="text" value="${esc(ag.cwd || "~/repos/project")}" placeholder="工作目录 ~/repos/..." aria-label="工作目录" onchange="A.wfUpdateCardMeta('${tab.id}','${p.id}','cwd',this.value)">
      <input type="text" value="${esc(ag.roleTitle || "")}" placeholder="职责名，如 前端实现 / 支付后端" aria-label="职责名" onchange="A.wfUpdateCardMeta('${tab.id}','${p.id}','roleTitle',this.value)">
      <div class="wfa-cmd-prev">${esc(buildCliLaunchCmd(ag, tab.id))}</div>
    </div>` : ""}
    ${bak ? `<div class="wfa-sb-card" data-wf-drag="agent" data-pane-id="${bak.id}" data-wf-tab="${tab.id}" data-wf-drop="standby" data-primary-id="${esc(ag.id)}" title="待命预备：拖出到阶段内即转为主角色">
      <div class="wfa-sb-top">
        <span>↳ ${esc(agentDisplayName(bak.agent))} · 待命${bak.adoptedFrom ? " (已接入)" : ""}</span>
        <button class="mt-sb-promote" type="button" title="升为独立主角色" onclick="A.meshPromoteStandby('${tab.id}','${bak.id}')">转主</button>
        <button class="mt-ico-btn del" type="button" title="移除预备" onclick="A.wfRemoveCard('${tab.id}','${bak.id}')">${I("x", "sm")}</button>
      </div>
      <div class="wfa-picks">
        <button class="wfa-pill cli" type="button" data-card-cli="${bak.id}" onclick="A.wfOpenCliPop(event,'${tab.id}','${bak.id}')">
          <span class="wfc-cli-dot ${esc(bak.agent.engine)}"></span>
          <span>${esc(bak.agent.engine === "custom" ? "自定义" : cliEngineById(bak.agent.engine).name.replace(" CLI", "").replace(" Code", ""))}</span>
          ${I("chevDown", "sm")}
        </button>
        ${bak.agent.engine !== "custom" ? `<button class="wfa-pill model" type="button" data-card-model="${bak.id}" onclick="A.wfOpenModelPop(event,'${tab.id}','${bak.id}')">
          <span class="wfa-pill-txt">${esc(bakModel.modelName)}</span>
          <span class="wfa-eff-badge">${esc(bakEffShort)}</span>
        </button>` : ""}
      </div>
      ${bak.agent.engine === "custom" ? `<div class="wfa-cmd-box">
        <span class="wfa-cmd-dollar">$</span>
        <input class="wfa-cmd-inp" type="text" data-custom-cmd="${bak.id}" value="${esc(bak.agent.customBin || "")}" placeholder="预备 CLI 启动命令…" onchange="A.wfUpdateCardMeta('${tab.id}','${bak.id}','customBin',this.value)">
      </div>` : ""}
      <button class="wfa-prompt-bar ${bakExp ? "open" : ""}" type="button" data-card-prompt="${bak.id}" onclick="A.wfToggleCardAdv('${tab.id}','${bak.id}')">
        <span class="wfa-prompt-k">Prompt</span>
        <span class="wfa-prompt-v">${esc(bak.agent.prompt || "接棒待命 Prompt…")}</span>
        ${I("chevDown", "sm")}
      </button>
      ${bakExp ? `<div class="wfa-adv-box">
        <textarea rows="2" data-card-prompt-ta="${bak.id}" placeholder="输入预备接棒后的指令 Prompt…" onchange="A.wfUpdateCardMeta('${tab.id}','${bak.id}','prompt',this.value)">${esc(bak.agent.prompt || "")}</textarea>
      </div>` : ""}
    </div>` : `<div class="wfa-sb-drop" data-wf-drop="standby" data-primary-id="${esc(ag.id)}" onclick="A.wfAddStandbyFor('${tab.id}','${esc(ag.id)}')">
      <span>↳ 松手设为 @${esc(ag.id)} 的${esc(rTag.label)}预备</span>
    </div>`}
  </div>`;
}

const WORK_SCENES = {roundtable:'方案研讨',small:'并行交付',system:'完整研发流程',blank:'自定义编排'};
const WORK_MODES = { execute: '执行任务', discuss: '共同讨论', review: '交叉检查', audit: '审计验收' };
const WORK_POLICIES = { majority: '多数票通过', unanimous: '一致通过', human: '人工判定' };

const WORK_ROLE_PROMPTS = {
  general: ['通用执行', '完成当前工作的目标，遵守输入约束，输出交付物、验证结果与未解决的问题。'],
  product: ['需求澄清', '梳理用户目标、范围、约束与验收条件。区分已确认事实和假设，对关键缺口提出问题，输出需求说明。'],
  prd: ['PRD 设计', '独立提出用户流程、功能规则、边界与验收用例。比较其他成员方案，记录分歧并输出可执行 PRD。'],
  leader: ['圆桌主持', '组织有限轮讨论，汇总共识、分歧与证据。按选定策略提交结论，不替其他成员投票。'],
  split: ['研发拆分', '将 PRD 拆成可交付工作，明确接口、依赖、职责与验收标准，标出可并行项和联调条件。'],
  frontend: ['前端开发', '按 PRD 与接口约定实现交互、状态及异常处理，提供验证结果，及时报告接口依赖和阻塞。'],
  backend: ['后端开发', '实现接口与业务规则，明确数据契约、错误处理和兼容性，提供验证结果与联调说明。'],
  engine: ['核心引擎', '设计可复用边界与公开接口，隔离项目特有逻辑，交付版本、兼容说明与独立验证结果。'],
  integration: ['联调', '对照接口契约验证端到端链路，将问题定位到具体工作，汇总复现条件和修复验证结果。'],
  test: ['交叉测试', '独立依据需求和 PRD 验证，提交通过或不通过、复现步骤及证据。先独立检查，再比较另一位测试的结论。'],
  judge: ['监控／裁决', '平时待命，不占日常检查人数。按工作配置在分歧、阻塞或邀请时通过对讲机加入讨论，查看检查记录与证据，协助排查并给出裁决理由；不替代执行检查的成员，不把未完成检查视为通过，所有检查均不通过时不擅自放行。'],
  audit: ['需求审计', '对照用户原始需求与 PRD 检查偏差，引用具体依据并建议退回目标，不以实现完成替代需求符合性。'],
  discussion: ['圆桌讨论', '独立提出可执行方案，说明依据与权衡。回应其他成员的分歧，按工作选定的投票规则提交意见。']
};
function workRoleDefault(task, memberId='') {
  if(memberId && workIsMonitor(task,memberId))return 'judge';
  if(memberId && task.leader===memberId)return 'leader';
  if(task.kind==='review')return 'test';
  if(task.kind==='audit')return 'audit';
  if(task.kind==='discuss')return /PRD/i.test(task.name)?'prd':'discussion';
  return ({understand:'product',request:'product',split:'split',client:'frontend',api:'backend',engine:'engine'})[task.id] || (/前端|页面/.test(task.name)?'frontend':/后端|服务|接口/.test(task.name)?'backend':/联调/.test(task.name)?'integration':'general');
}
function workRoleConfig(task, memberId='') {
  const saved=task.rolePrompts?.[memberId||'default'] || (memberId && task.leader!==memberId && !workIsMonitor(task,memberId) ? task.rolePrompts?.default : null);
  const template=saved?.template||workRoleDefault(task,memberId);
  return {template,text:saved?.text??WORK_ROLE_PROMPTS[template][1]};
}
function workRadioContract(tab,p,task) {
  return `对讲机 · harbor board · 契约 v1\n频道：${tab.id}\n成员 ID：${p.agent.id}\n工作：${task?.id||'领取工作时自动绑定'}\n\n使用 harbor board 读取收件箱；跨成员沟通必须通过 harbor board post。\n示例：harbor board post --kind question --summary "请确认接口契约"\n频道、发送者身份、当前工作与轮次由会话绑定；收件人从当前频道选择。\n摘要最多 200 字，长内容用 --detail-file；reject 必须附代码位置、文档章节或消息引用。\n等待目标空闲再提醒读取；回复关联原消息。未收到回复不代表同意。\n格式、频道权限和轮次由服务校验。岗位 Prompt 不覆盖这些约束。`;
}
function workPromptHTML(tab,task) {
  const memberId=task.promptMember||'',config=workRoleConfig(task,memberId);
  const people=[...workMembers(tab,task)];
  people.push(...workMonitors(tab,task));
  return `<details class="work-prompt-editor" ${task.promptOpen?'open':''} ontoggle="A.workPromptOpen('${tab.id}','${task.id}',this.open)"><summary>${I('clipboard','sm')} 岗位 Prompt <span>${esc(WORK_ROLE_PROMPTS[config.template][0])}</span></summary>
    <label>为谁配置<select aria-label="Prompt 适用成员" onchange="A.workEdit('${tab.id}','${task.id}','promptMember',this.value)"><option value="">默认参与者</option>${people.map(p=>`<option value="${p.agent.id}" ${memberId===p.agent.id?'selected':''}>${esc(agentDisplayName(p.agent))}${task.leader===p.agent.id?' · Leader':workIsMonitor(task,p.agent.id)?' · 裁决':''}</option>`).join('')}</select></label>
    <select aria-label="岗位 Prompt 模板" onchange="A.workPrompt('${tab.id}','${task.id}','template',this.value)">${Object.entries(WORK_ROLE_PROMPTS).map(([id,[name]])=>`<option value="${id}" ${id===config.template?'selected':''}>${name}</option>`).join('')}</select>
    <textarea aria-label="岗位 Prompt 内容" rows="5" onchange="A.workPrompt('${tab.id}','${task.id}','text',this.value)">${esc(config.text)}</textarea>
    <div class="work-inline-sim"><button onclick="A.workPrompt('${tab.id}','${task.id}','reset')">恢复模板</button><button onclick="A.workPrompt('${tab.id}','${task.id}','preview')">预览任务说明</button></div>
    <p>${I('shield','sm')} 对讲机约束自动附带 · 此处只写岗位职责</p>
    ${task.promptPreview?`<pre class="work-prompt-preview">${esc(`目标：${tab.mesh.topic||'待填写'}\n工作：${task.name}\n交付：${task.goal||'待补充'}\n\n岗位职责：\n${config.text}\n\n${workRadioContract(tab,people.find(p=>p.agent.id===memberId)||people[0]||{agent:{id:'待分配'}},task)}`)}</pre>`:''}
  </details>`;
}
function workMemberSettings(p) {
  return p.agent.connection ||= {mode:'inherit',name:'自定义 API',env:[],modelMode:'inherit',modelId:'',effort:'default',cooldownSeconds:18000};
}
function workClockText(value) { return value?new Date(value).toLocaleString('zh-CN',{hour12:false}):'尚未收到'; }
function workRemaining(until,at=Date.now()) {
  const seconds=Math.max(0,Math.ceil((until-at)/1000));
  if(seconds>=86400)return `${Math.floor(seconds/86400)}天 ${Math.floor(seconds%86400/3600)}小时`;
  if(seconds>=3600)return `${Math.floor(seconds/3600)}小时 ${Math.floor(seconds%3600/60)}分`;
  return `${Math.floor(seconds/60)}分 ${seconds%60}秒`;
}
function workReceive429(p,event) {
  const ag=p.agent,at=Number(event.at)||Date.now();
  if(ag.last429At && at<=ag.last429At)return false;
  ag.last429At=at;
  const reset=Number(event.resetAt),retry=Number(event.retryAfter);
  const seconds=Number(workMemberSettings(p).cooldownSeconds)||Math.min(3600,60*2**Math.min(ag.backoffStep||0,6));
  ag.cooldownUntil=reset>at?reset:retry>0?at+retry*1000:at+seconds*1000;
  ag.cooldownSource=reset>at?'返回的重置时刻':retry>0?'Retry-After':'配置时长 · 预计恢复';
  ag.cooldownEstimated=!(reset>at||retry>0);ag.backoffStep=(ag.backoffStep||0)+1;ag.restoredAt=0;
  return true;
}
function workRadioState(p) {
  if(p.ended||p.agent.offline)return '连接中断';
  if(p.busy||p.agent.cooldownUntil>Date.now())return p.agent.radioReady?'已初始化 · 等待可用':'等待空闲带入';
  return p.agent.radioReady?'已就绪':'等待初始化';
}
function workRefreshMemberState(p,at=Date.now()) {
  let changed=false;
  if(p.agent.cooldownUntil && p.agent.cooldownUntil<=at) {p.agent.cooldownUntil=0;p.agent.restoredAt=at;changed=true;}
  if(!p.agent.radioReady && !p.busy && !p.ended && !p.agent.offline && !(p.agent.cooldownUntil>at)) {p.agent.radioReady=true;changed=true;}
  if(p.agent.radioPending && workAvailable(p) && !p.busy && p.agent.radioReady) {p.agent.radioPending=false;p.agent.radioMessage='已恢复，排队消息已投递并确认 · 演示回执';changed=true;}
  return changed;
}
function workMemberTick() {
  let activeChanged=false;
  for(const tab of S.tabs||[]) {
    if(!tab.mesh?.workDesign)continue;
    const seen=new Set();
    for(const p of [...(tab.panes||[]),...Object.values(tab.mesh.workScenes||{}).flatMap(s=>s.panes||[])]) {
      if(!p.agent||seen.has(p.id))continue;seen.add(p.id);
      if(workRefreshMemberState(p)&&S.activeTab===tab.id)activeChanged=true;
    }
    for(const task of tab.mesh.lanes||[]) {
      if(!task.reviewIssue||!['waiting','active'].includes(task.monitorState))continue;
      const readyIds=workMonitors(tab,task).filter(p=>workAvailable(p)&&!p.busy).map(p=>p.agent.id);
      if(JSON.stringify(readyIds)!==JSON.stringify(task.monitorReadyIds||[])) {
        workReviewCall(tab,task,task.reviewIssue.reason,true);if(S.activeTab===tab.id)activeChanged=true;
      }
    }
  }
  document.querySelectorAll('[data-work-countdown]').forEach(el=>{
    const p=tabById(el.dataset.tab)?.panes.find(p=>p.id===el.dataset.workCountdown);
    if(p)el.textContent=p.agent.cooldownUntil>Date.now()?workRemaining(p.agent.cooldownUntil):workAvailability(p);
  });
  const tab=tabById(S.activeTab);
  if(activeChanged&&tab?.mesh)tab.mesh.memberRefreshPending=true;
  if(tab?.mesh?.memberRefreshPending&&!document.activeElement?.matches('input,textarea,select,[contenteditable="true"]')&&!_workMapGesture&&!_wfDragSuppress) {
    tab.mesh.memberRefreshPending=false;meshSyncUI(tab);
  }
}
function workMemberCompactHTML(tab,p) {
  return `<button type="button" class="work-member-row" onclick="A.workPerson('${tab.id}','${p.id}')">${workAvatarHTML(p)}<span><b>${esc(agentDisplayName(p.agent))}</b><small>${p.local?'本地':`SSH · ${esc(p.host?.name||'远端')}`} · ${esc(cliEngineById(p.agent.engine).name)}</small></span><em>${esc(workAvailability(p))}</em>${I('chev','sm')}</button>`;
}
function workMemberSessionHTML(tab,p) {
  const hosts=(S.hosts||[]).filter(h=>h.type==='ssh');
  const locked=!!p.adoptedFrom||!!p.busy;
  const current=p.local?'local':p.host?.id;
  const choices=p.host&&!p.local&&!hosts.some(h=>h.id===current)?[p.host,...hosts]:hosts;
  return `<div class="work-session-config"><label>运行位置</label><div class="work-session-toggle" role="group" aria-label="成员运行位置">
    <button type="button" aria-pressed="${!!p.local}" ${locked?'disabled':''} onclick="A.workMemberSession('${tab.id}','${p.id}','local')">${I('laptop','sm')} 本地会话</button>
    <button type="button" aria-pressed="${!p.local}" ${locked||!hosts.length?'disabled':''} onclick="A.workMemberSession('${tab.id}','${p.id}','ssh')">${I('server','sm')} SSH 远程会话</button>
    </div>${!p.local?`<label>SSH 主机<select aria-label="成员 SSH 主机" ${locked?'disabled':''} onchange="A.workMemberSession('${tab.id}','${p.id}',this.value)">${choices.map(h=>`<option value="${esc(h.id||'')}" ${h.id===current?'selected':''}>${esc(h.name)} · ${esc(h.user||'root')} : ${h.port||22}</option>`).join('')}</select></label><div class="work-session-host">${I('plug','sm')} ${esc(p.host?.user||'root')}@${esc(p.host?.name||'未选择主机')}:${p.host?.port||22}<small>工具与环境变量在这台远程主机生效</small></div>`:'<p class="work-help">使用本机安装的 CLI 和本地工作目录。</p>'}
    ${p.adoptedFrom?'<p class="work-help">已绑定原 Tab 的运行位置。要使用其他主机，请新建成员或加入对应 SSH Tab。</p>':p.busy?'<p class="work-help">成员正在工作，空闲后可调整运行位置。</p>':!hosts.length?'<p class="work-help">还没有 SSH 主机，请先在 Hosts 中添加。</p>':''}</div>`;
}
function workMemberProfileHTML(tab,p) {
  const tid=tab.id,pid=p.id,ag=p.agent,c=workMemberSettings(p),panel=tab.mesh.memberPanel||'setup';
  workRefreshMemberState(p);
  const change=key=>`A.workMemberConfig('${tid}','${pid}','${key}',this.value)`;
  const options=(items,current)=>items.map(([id,label])=>`<option value="${esc(id)}" ${String(current)===String(id)?'selected':''}>${esc(label)}</option>`).join('');
  const models=typeof modelsForEngine==='function'?modelsForEngine(ag.engine):[ag.model];
  const roles=tab.mesh.lanes.filter(t=>t.memberIds.includes(ag.id)||workIsMonitor(t,ag.id));
  return `<div class="work-member-hero">${workAvatarHTML(p)}<div><input aria-label="成员名称" title="关联 Tab 同步改名" value="${esc(agentDisplayName(ag))}" onchange="A.workMemberRename('${tid}','${pid}',this.value)"><small>${p.local?'本地会话':`SSH · ${esc(p.host?.name||'远端')}`} ${p.adoptedFrom?'· 沿用 Tab 名称':''}</small></div></div>
    <div class="work-member-status"><span class="${workAvailable(p)?'ready':'cooling'}">● <span data-work-countdown="${pid}" data-tab="${tid}">${esc(workAvailability(p))}</span></span><button onclick="A.workMemberPause('${tid}','${pid}')">${ag.paused?'恢复接单':'暂停接单'}</button></div>
    <nav class="work-member-nav">${[['setup','sliders','工具配置'],['status','clock','可用状态'],['radio','nodes','对讲机']].map(([id,icon,label])=>`<button aria-pressed="${panel===id}" class="${panel===id?'active':''}" onclick="A.workMemberPanel('${tid}','${id}')">${I(icon,'sm')}${label}</button>`).join('')}</nav>
    ${panel==='setup'?`<section class="work-member-section">${workMemberSessionHTML(tab,p)}<label>运行工具<select aria-label="成员运行工具" onchange="${change('engine')}">${options((typeof CLI_ENGINES!=='undefined'?CLI_ENGINES:[{id:ag.engine,name:ag.engine}]).map(e=>[e.id,e.name]),ag.engine)}</select></label>${ag.engine==='custom'?`<label>启动命令<input value="${esc(ag.customBin||'')}" onchange="${change('customBin')}"></label>`:''}
      <label>连接配置<select aria-label="连接配置" onchange="${change('mode')}">${options([['inherit','沿用 CLI 当前配置'],['custom','自定义 API · 环境变量']],c.mode)}</select></label>
      ${c.mode==='custom'?`<div class="work-connection-card"><label>配置名称<input aria-label="连接配置名称" value="${esc(c.name)}" onchange="${change('name')}"></label><div class="work-env-heading"><b>环境变量</b><button onclick="A.workEnvAdd('${tid}','${pid}')">＋ 添加</button></div><p class="work-help">仅用于此成员${p.local?'的':'的远端'}进程。示例请勿填写真实密钥。</p>
      ${c.env.map((e,i)=>`<div class="work-env-row"><input aria-label="环境变量名 ${i+1}" placeholder="VARIABLE_NAME" value="${esc(e.key)}" onchange="A.workEnvEdit('${tid}','${pid}',${i},'key',this.value)"><div><input aria-label="环境变量值 ${i+1}" type="${e.secret?'password':'text'}" autocomplete="off" placeholder="${e.secret?'凭据值（本页暂存）':'值'}" value="${esc(e.value)}" onchange="A.workEnvEdit('${tid}','${pid}',${i},'value',this.value)"><button title="切换敏感值遮罩" aria-label="切换敏感值遮罩 ${i+1}" onclick="A.workEnvEdit('${tid}','${pid}',${i},'secret',${!e.secret})">${e.secret?'显示':'遮罩'}</button><button aria-label="删除环境变量 ${i+1}" onclick="A.workEnvEdit('${tid}','${pid}',${i},'remove')">${I('trash','sm')}</button></div></div>`).join('')||'<p class="work-help">添加 API 地址、凭据或工具支持的其他变量。</p>'}
      <label>复用配置<select aria-label="复用连接配置" onchange="if(this.value)A.workConnectionLoad('${tid}','${pid}',this.value)"><option value="">选择本页保存的配置…</option>${options((tab.mesh.connectionProfiles||[]).map(x=>[x.id,x.name]),'')}</select></label><button class="work-wide" onclick="A.workConnectionSave('${tid}','${pid}')">保存为可复用配置</button></div>`:''}
      <label>模型<select aria-label="模型来源" onchange="${change('modelMode')}">${options([['inherit','沿用 CLI 当前模型'],['preset','选择预置模型'],['custom','输入自定义模型 ID']],c.modelMode)}</select></label>
      ${c.modelMode==='preset'?`<label>预置候选<select aria-label="预置模型" onchange="${change('modelId')}">${options([...new Set([c.modelId,...models].filter(Boolean))].map(x=>[x,x]),c.modelId)}</select><small>候选未向当前 API 验证</small></label>`:c.modelMode==='custom'?`<label>实际模型 ID<input aria-label="自定义模型 ID" placeholder="例如 my-provider/model-name" value="${esc(c.modelId)}" onchange="${change('modelId')}"></label>`:''}
      ${c.mode==='inherit'&&c.modelMode==='preset'&&['claude','codex'].includes(ag.engine)?`<label>思考等级<select aria-label="思考等级" onchange="${change('effort')}">${options([['default','沿用默认'],['low','Low'],['medium','Medium'],['high','High']],c.effort)}</select></label>`:'<p class="work-help">当前连接的思考等级能力未知，沿用工具默认设置。</p>'}
      ${c.mode==='custom'&&c.modelMode!=='inherit'&&c.env.some(e=>/MODEL/i.test(e.key))?'<p class="work-config-warning">模型环境变量与模型选择同时存在。请选择“沿用 CLI 当前模型”，或移除冲突变量。</p>':''}
      <label>${p.local?'本地工作目录':'远程工作目录'}<input aria-label="工作目录" placeholder="${p.local?'~/repos/project':'/srv/app'}" value="${esc(ag.cwd||'')}" onchange="${change('cwd')}"></label>
      <p class="work-config-note">${ag.configPending?'已修改 · 下次启动生效':'沿用当前会话'}${p.adoptedFrom?' · 加入协作不会重启 Agent':''}</p>
      <button class="work-wide" onclick="A.workConfigCheck('${tid}','${pid}')">检查配置</button>${ag.configMessage?`<p class="work-feedback" role="status">${esc(ag.configMessage)}</p>`:''}
    </section>`:panel==='status'?`<section class="work-member-section"><div class="work-cooldown-card">${I('clock')}<strong data-work-countdown="${pid}" data-tab="${tid}">${ag.cooldownUntil>Date.now()?workRemaining(ag.cooldownUntil):workAvailability(p)}</strong><span>${ag.cooldownUntil>Date.now()?'到期自动重新入队':ag.restoredAt?'冷却已结束，已自动恢复接单资格':'当前无需等待额度恢复'}</span></div>
      <dl class="work-member-facts"><dt>最近一次 429</dt><dd>${workClockText(ag.last429At)}</dd><dt>恢复时刻</dt><dd>${ag.cooldownUntil?workClockText(ag.cooldownUntil):'—'}</dd><dt>计算依据</dt><dd>${esc(ag.cooldownSource||'尚未收到限流信息')}</dd></dl>
      <label>未返回恢复时间时<select aria-label="429 冷却估算规则" onchange="${change('cooldownSeconds')}">${options([[18000,'最后一次 429 ＋ 5 小时'],[604800,'最后一次 429 ＋ 1 周'],[0,'指数退避 · 60 秒起']],c.cooldownSeconds)}</select></label><p class="work-help">优先使用返回的恢复时间。再次遇到 429 重新计算；暂停与离线不会因冷却结束自动解除。</p>
      <details class="work-demo-controls" open><summary>体验状态变化 · 原型演示</summary><div class="work-two"><button onclick="A.workDemo429('${tid}','${pid}',10)">429 · 10 秒后恢复</button><button onclick="A.workDemo429('${tid}','${pid}',0)">429 · 按规则估算</button></div>${!p.local?`<button class="work-wide" onclick="A.workMemberOffline('${tid}','${pid}')">${ag.offline?'模拟 SSH 重连':'模拟 SSH 断线'}</button>`:''}</details></section>`:`<section class="work-member-section"><div class="work-radio-card">${I('nodes')}<div><b>${ag.radioReady?'对讲机已自动附带':'对讲机将在空闲时自动带入'}</b><small>${workRadioState(p)} · 本页演示</small></div></div><dl class="work-member-facts"><dt>频道</dt><dd>${esc(tab.mesh.topic||'当前协作')}</dd><dt>身份</dt><dd>@${esc(ag.id)}</dd><dt>通道</dt><dd>${p.local?'本地 Socket':'SSH 反向隧道'}</dd><dt>校验</dt><dd>消息格式 · 成员身份 · 工作轮次</dd></dl>
      <details><summary>查看自动带入的协作约束</summary><pre class="work-radio-contract">${esc(workRadioContract(tab,p))}</pre></details>
      <p class="work-help">岗位 Prompt 无需重复写通信要求。长内容走附件，忙碌或冷却时消息排队。</p>
      <button class="work-wide" onclick="A.workRadioDemo('${tid}','${pid}')">演示：发送一条协作消息</button>${ag.radioMessage?`<p class="work-feedback" role="status">${esc(ag.radioMessage)}</p>`:''}
    </section>`}
    <h4>参与的工作 <span>${roles.length}</span></h4><div class="work-person-tasks">${roles.map(t=>`<button onclick="A.workSelect('${tid}','${t.id}')">${I('clipboard','sm')} ${esc(t.name)}<small>${WORK_ROLE_PROMPTS[workRoleConfig(t,ag.id).template][0]}</small>${I('chev','sm')}</button>`).join('')||'<p class="work-help">选择画布上的工作，为成员安排职责。</p>'}</div>`;
}

function workInitScene(tab, scene) {
  const m = tab.mesh;
  m.workScenes ||= {};
  if (m.workScene) m.workScenes[m.workScene] = { panes: tab.panes, lanes: m.lanes, topic: m.topic, messages: m.messages, edges: m.workEdges, positions: m.workPositions, pan: m.workPan, zoom: m.workMapZoom };
  const cached = m.workScenes[scene];
  m.workScene = scene;
  m.workDesign = true;
  m.workSelected = '';
  m.workPersonId = '';
  m.workGraphFocus = '';
  m.workMapZoom = 0;
  m.workPositions = {}; m.workEdges = null; m.workPan = {x:0,y:0};
  m.workLinkSource = null; m.workEdgeSelected = null; m.workAnimatedEdge = null;
  m.workUndo=[];m.workRedo=[];m.workInsertHint=null;m.workNeedsCenter=false;m.workCenterScheduled=false;
  m.mode = 'work';
  m.gear = 'pipeline';
  m.pending = {};
  if (cached) {
    tab.panes = cached.panes; m.lanes = cached.lanes; m.topic = cached.topic; m.messages = cached.messages || [];
    m.workEdges=cached.edges; m.workPositions=cached.positions||{}; m.workPan=cached.pan||{x:0,y:0}; m.workMapZoom=cached.zoom||0;
  } else {
    const adopted = (tab.panes || []).filter(p => p.adoptedFrom);
    tab.panes = [...adopted]; m.lanes = [];
    const member = (id, name, engine = 'codex') => {
      const eng = cliEngineById(engine);
      const p = createAgentPane(tab, { id, engine, model: eng.defaultModel, roleTitle: name, stance: 'peer', hostId: 'local', cwd: '~/repos/project' });
      p.agent.displayName = name; tab.panes.push(p); return id;
    };
    const task = (id, name, group, members, kind = 'execute', extra = {}) => {
      m.lanes.push({ id, name, workGroup: group, kind, memberIds: members, relation: kind === 'discuss' ? 'debate' : 'parallel', limit: 1, rounds: 3, policy: 'unanimous', retryLimit: 3, attempts: {}, rejectTo: '', ...extra });
    };
    if (scene === 'blank') {
      m.topic = '';
    } else if (scene === 'roundtable') {
      m.topic = '讨论一个可以执行的方案';
      const ids = adopted.length ? adopted.map(p => p.agent.id) : [member('idea-a', '探索者', 'claude'), member('idea-b', '质疑者'), member('idea-c', '实践者', 'gemini')];
      task('discussion', '圆桌讨论', 'g1', ids, 'discuss', { policy: 'majority', goal: '各自提出想法，讨论分歧，输出可执行方案。' });
    } else if (scene === 'small') {
      m.topic = '给现有产品增加一个小功能';
      task('request', '明确需求', 'g1', [member('owner', '需求负责人', 'claude')]);
      task('client', '页面与交互', 'g2', [member('client-a', '页面开发')]);
      task('api', '服务与接口', 'g2', [member('api-a', '服务开发')]);
    } else {
      m.topic = '建设一个订单与支付系统，核心引擎可供其他项目复用';
      task('understand', '理解用户需求', 'g1', [member('pm', '产品经理', 'claude')], 'execute', { goal: '澄清用户目标、边界和验收标准。' });
      task('prd', '共同设计 PRD', 'g2', [member('product-a', '产品工程师 A', 'claude'), member('product-b', '产品工程师 B'), member('product-c', '产品工程师 C', 'gemini')], 'discuss', { leader: 'product-a', goal: '独立提案后讨论，形成一致的 PRD。' });
      task('split', '拆分研发任务', 'g3', [member('dev-lead', '研发经理', 'claude')], 'execute', { goal: '按 PRD 拆分工作，明确接口、依赖与验收条件。' });
      task('frontend-a', '前端工作 A', 'g4', [member('fe-a', '前端 A')]);
      task('frontend-b', '前端工作 B', 'g4', [member('fe-b', '前端 B', 'claude')]);
      const backA = member('be-a', '后端 A'), backB = member('be-b', '后端 B'), backC = member('be-c', '后端 C', 'claude');
      workReceive429(tab.panes.find(p => p.agent.id === backC), {at:Date.now(),retryAfter:18000});
      task('backend-a', '订单服务', 'g4', [backA, backC], 'execute', { goal: '实现订单状态流转，维护订单接口。' });
      task('backend-b', '支付服务', 'g4', [backB, backC], 'execute', { goal: '实现支付幂等与异步回调。' });
      task('engine', '核心引擎', 'g4', [member('engine-dev', '引擎开发')], 'execute', { goal: '在独立项目中开发引擎，产出可供其他项目复用的版本。' });
      const judge = member('qa-lead', '测试经理', 'claude');
      task('test', '交叉测试与裁决', 'g5', [member('qa-a', '测试 A', 'gemini'), member('qa-b', '测试 B')], 'review', { judge, monitorIds:[judge], reviewLimit:2, reviewDrafts:{'qa-a':'pass','qa-b':'fail'}, repairTarget: 'backend-a', rejectTo: 'backend-a', goal: '各检查成员独立验证，出现分歧时邀请按需成员讨论与裁决。' });
      task('audit', '审计需求与实现', 'g6', [member('auditor', '审计员', 'claude')], 'audit', { rejectTo: 'prd', goal: '对照用户原始需求与 PRD，检查实现是否符合设计。' });
    }
  }
  if (!cached) m.messages = [{ id: nid('m'), time: now(), from: 'Harbor', fromCli: '协作流程', to: '@all', kind: 'human', tag: '工作已配置', text: `围绕「${m.topic}」配置了 ${m.lanes.length} 项工作。可在流程中调整参与成员与通过规则。`, refs: [] }];
  if (!tab.customTitle) tab.title = `Agent 协作 · ${WORK_SCENES[scene]}`;
  workEnsureEdges(tab);
  m.openPaneIds = tab.panes[0] ? [tab.panes[0].id] : [];
  rebuildWorkspaceVisibleLayout(tab);
  tab.focused = 0;
}

function workGroups(tab) {
  const groups = [];
  (tab.mesh.lanes || []).forEach(l => {
    const key = l.workGroup || l.id;
    let g = groups.find(g => g.id === key);
    if (!g) groups.push(g = { id: key, tasks: [] });
    g.tasks.push(l);
  });
  return groups;
}
function workMembers(tab, task) {
  return (task.memberIds || []).map(id => tab.panes.find(p => p.agent?.id === id)).filter(Boolean);
}
function workAvailable(p) { return !p.agent.paused && !p.agent.offline && !p.ended && !(p.agent.cooldownUntil > Date.now()); }
function workAvailability(p) {
  if(p.ended)return '进程已退出';
  if(p.agent.offline)return 'SSH 离线';
  if(p.agent.paused)return '暂停接单';
  if(p.agent.cooldownUntil>Date.now())return `冷却 · ${workRemaining(p.agent.cooldownUntil)}`;
  return '可用';
}
function workRule(task) {
  if (task.kind === 'discuss') return `${WORK_POLICIES[task.policy] || '一致通过'} · 最多 ${task.rounds || 3} 轮`;
  if (task.kind === 'review') return `${task.memberIds.length} 人检查 · ${workMonitorIds(task).length} 位按需成员`;
  if (task.kind === 'audit') return '核对需求与 PRD · 可退回上游';
  return `同时 ${task.limit || 1} 人 · ${task.memberIds.length > (task.limit || 1) ? '其余成员排队接手' : '完成后交付'}`;
}
function workAvatarHTML(p, state = '', mini = false) {
  const key = String(p.id || p.agent.id);
  const tone = [...key].reduce((sum, c) => sum + c.codePointAt(0), 0) % 6;
  const name = agentDisplayName(p.agent);
  const suffix = name.match(/(?:\s|^)([A-Za-z]|\d+)$/)?.[1];
  const mark = suffix || [...name.replace(/\s/g, '')].slice(0, 2).join('');
  const availability = p.agent.offline || p.ended || p.agent.paused ? 'paused' : p.agent.cooldownUntil > Date.now() ? 'cooling' : state || 'ready';
  return `<span class="work-avatar tone-${tone} ${mini ? 'mini' : ''}" aria-hidden="true"><span>${esc(mark)}</span><i class="work-avatar-state ${availability}">${availability === 'cooling' ? I('clock', 'sm') : availability === 'paused' ? I('minus', 'sm') : availability === 'judge' ? I('shield', 'sm') : ''}</i></span>`;
}

function workPersonHTML(tab, p, role = '', compact = false) {
  const available = workAvailable(p);
  const state = !available ? workAvailability(p) : role || '可用';
  const title = `${agentDisplayName(p.agent)} · ${state} · 点击查看成员`;
  return `<button type="button" class="work-person ${compact ? 'compact' : ''} ${!available ? 'unavailable' : ''}" title="${esc(title)}" aria-label="${esc(title)}" data-work-person="${p.id}" onclick="A.workPerson('${tab.id}','${p.id}')">
    ${workAvatarHTML(p, role === '裁决者' ? 'judge' : role === '待命' ? 'waiting' : '')}
    <span class="work-person-text"><strong>${esc(agentDisplayName(p.agent))}</strong><small>${esc(state)}</small></span>
  </button>`;
}

function workInspectorHTML(tab, task) {
  const tid = tab.id, m = tab.mesh;
  const field = (key) => `A.workEdit('${tid}','${task?.id}','${key}',this.value)`;
  const opt = (value, label, current) => `<option value="${esc(value)}" ${value === current ? 'selected' : ''}>${esc(label)}</option>`;
  const pool = m.workSelected === 'members';
  const focusedPerson = pool && tab.panes.find(p => p.id === m.workPersonId);
  const poolPeople = focusedPerson ? [focusedPerson] : tab.panes.filter(p=>p.agent);
  const previous = task ? m.lanes.slice(0, m.lanes.indexOf(task)).filter(t => t.workGroup !== task.workGroup) : [];
  const members = task ? workMembers(tab, task) : [];
  return `<aside class="work-inspector" data-work-detail="${m.workSelected}:${m.workPersonId || ''}"><header><div><small>${pool ? '团队资源' : '工作设置'}</small><b>${pool ? (focusedPerson ? esc(agentDisplayName(focusedPerson.agent)) : '参与成员') : esc(task.name)}</b></div><button type="button" title="关闭面板" aria-label="关闭详情" onclick="A.workSelect('${tid}','')">×</button></header>
  <div class="work-inspector-body">
  ${pool ? `${focusedPerson ? `<div class="work-profile-bar"><button class="work-profile-back" type="button" onclick="A.workSelect('${tid}','members')">${I('back','sm')} 全部成员</button>${m.lanes.some(t=>t.id===m.workReturnTo) ? `<button class="work-profile-back" type="button" onclick="A.workSelect('${tid}','${m.workReturnTo}')">返回工作 ${I('arrowRight','sm')}</button>` : ''}<button class="work-profile-add" type="button" onclick="A.workNewMember('${tid}')">${I('plus','sm')} 继续新建</button></div>` : ''}<p class="work-help">成员可以参加多项工作。暂停或冷却中的成员保留在队伍里，恢复后重新可用。</p>
    ${focusedPerson ? workMemberProfileHTML(tab,focusedPerson) : `<button class="work-wide work-member-create" type="button" onclick="A.workNewMember('${tid}')">${I('plus','sm')} 新建 Agent 成员</button>
    <h4>从已有 Tab 加入 <span>本地 / SSH</span></h4>${getAdoptableRunningSessions(tid).map(ad => `<div class="work-adopt-row"><span>${I(ad.local?'terminal':'server','sm')}</span><div><b>${esc(ad.label)}</b><small>${esc(ad.hostLabel||'本地')} · ${ad.isAgent?esc(ad.engine):'未识别 Agent'}</small>${!ad.isAgent?`<select aria-label="指定 Tab 中运行的 Agent" onchange="A.workIdentifyTab('${tid}','${ad.tabId}','${ad.paneId}',this.value)"><option value="">指定运行工具…</option>${CLI_ENGINES.map(e=>`<option value="${e.id}">${esc(e.name)}</option>`).join('')}</select>`:''}</div><button type="button" ${!ad.isAgent?'disabled':''} onclick="A.workAdopt('${tid}','${ad.tabId}','${ad.paneId}')">${ad.joined?'查看':'加入'}</button></div>`).join('') || '<p class="work-help">暂无其他运行中的终端。</p>'}
    <details class="work-demo-controls"><summary>创建示例 Tab 体验</summary><div class="work-two"><button type="button" onclick="A.wfSpawnDemoRunningTab('${tid}','ssh')">SSH · Claude</button><button type="button" onclick="A.wfSpawnDemoRunningTab('${tid}','local')">本地 · Codex</button></div><p class="work-help">可以先在顶部重命名 Tab，再加入协作。</p></details>
    <h4>团队成员 <span>${poolPeople.length} 人</span></h4><div class="work-member-list">${poolPeople.map(p=>workMemberCompactHTML(tab,p)).join('')}</div>`}` : `
    <label>工作名称<input value="${esc(task.name)}" onchange="${field('name')}"></label>
    <label>目标与交付物<textarea rows="2" placeholder="要完成什么，交付什么…" onchange="${field('goal')}">${esc(task.goal || '')}</textarea></label>
    <label>协作方式<select onchange="${field('kind')}">${Object.entries(WORK_MODES).map(([id,name])=>opt(id,name,task.kind)).join('')}</select></label>
    <h4>参与成员 <span>${members.length} 人</span></h4>
    ${members.map(p=>`<div class="work-assignee">${workPersonHTML(tab,p,'',true)}<button aria-label="移出成员" type="button" onclick="A.workAssign('${tid}','${task.id}','${p.agent.id}',false)">×</button></div>`).join('') || '<p class="work-help">添加已有成员，或将顶部 Tab 拖到这张工作卡片。</p>'}
    <select aria-label="添加参与成员" onchange="if(this.value)A.workAssign('${tid}','${task.id}',this.value,true)"><option value="">+ 从团队选择成员</option>${tab.panes.filter(p=>p.agent&&!task.memberIds.includes(p.agent.id)&&!workIsMonitor(task,p.agent.id)).map(p=>opt(p.agent.id,agentDisplayName(p.agent),'')).join('')}</select>
    <button class="work-wide" type="button" onclick="A.workNewMember('${tid}','${task.id}')">+ 新建成员参与</button>
    ${task.kind === 'execute' ? `<label>同时执行人数<input type="number" min="1" max="20" value="${task.limit || 1}" onchange="${field('limit')}"></label><p class="work-help">成员按顺序接单；额度不足或达到返工上限时换人。恢复可用后重新排队，不抢回已分配的工作。</p>` : ''}
    ${task.kind === 'discuss' ? `<label>通过规则<select onchange="${field('policy')}">${Object.entries(WORK_POLICIES).map(([id,name])=>opt(id,name,task.policy)).join('')}</select></label><label>最多讨论轮数<input type="number" min="1" max="20" value="${task.rounds || 3}" onchange="${field('rounds')}"></label><p class="work-help">达到轮数上限仍未通过 → 请求人工判定。</p>` : ''}
    ${task.kind === 'review' ? workReviewTeamHTML(tab,task) : ''}
    ${previous.length ? `<details ${['review','audit'].includes(task.kind)?'open':''}><summary>未通过时</summary><label>退回工作<select onchange="${field('rejectTo')}"><option value="">交给人工指定</option>${previous.map(t=>opt(t.id,t.name,task.rejectTo)).join('')}</select></label>${task.kind === 'review' ? `<label>同一 Agent 连续失败上限<input type="number" min="1" max="20" value="${task.retryLimit || 3}" onchange="${field('retryLimit')}"></label><p class="work-help">达到上限换其他成员；所有成员均达到上限时请求人工。冷却中的成员保留资格，等待恢复。</p>` : '<p class="work-help">退回后保留历史，下游结果标记为需要重新确认。</p>'}</details>` : ''}
    ${['review','audit','discuss'].includes(task.kind) ? `<details class="work-rehearsal" ${task.feedback ? 'open' : ''}><summary>演练处理结果</summary><p class="work-help">用示例结果检查流程规则，不运行 Agent。</p>${task.kind==='review' ? workReviewSimulationHTML(tab,task) : `<div class="work-two"><button onclick="A.workRehearse('${tid}','${task.id}','pass')">${task.kind==='discuss'?'形成共识':'通过'}</button><button onclick="A.workRehearse('${tid}','${task.id}','${task.kind==='discuss'?'exhaust':'fail'}')">${task.kind==='discuss'?'轮次耗尽':'不通过，退回'}</button></div>`}${task.feedback ? `<p class="work-feedback" role="status">${esc(task.feedback)}</p>`:''}</details>` : ''}
    <details><summary>调整流程</summary><div class="work-two"><button onclick="A.workMove('${tid}','${task.id}',-1)">↑ 前移</button><button onclick="A.workMove('${tid}','${task.id}',1)">↓ 后移</button></div><button class="work-wide danger" onclick="A.workRemove('${tid}','${task.id}')">删除这项工作</button></details>
  `}</div></aside>`;
}

function workEnsureEdges(tab) {
  const m = tab.mesh;
  if (Array.isArray(m.workEdges)) return m.workEdges;
  const groups = workGroups(tab), edges = [];
  groups.forEach((g, i) => {
    const previous = i ? groups[i - 1].tasks.map(t => t.id) : ['@start'];
    g.tasks.forEach(t => previous.forEach(from => edges.push({ from, to: t.id })));
  });
  (groups.at(-1)?.tasks.map(t => t.id) || ['@start']).forEach(from => edges.push({ from, to: '@end' }));
  return m.workEdges = edges;
}
function workReachable(tab, from) {
  const seen = new Set(), pending = [from], edges = workEnsureEdges(tab);
  while (pending.length) {
    const current = pending.pop();
    edges.filter(e => e.from === current).forEach(e => {
      if (!seen.has(e.to)) { seen.add(e.to); pending.push(e.to); }
    });
  }
  return seen;
}
function workConnect(tab, from, to, kind = 'flow') {
  const ids = new Set(tab.mesh.lanes.map(t => t.id));
  if (!ids.has(from) && from !== '@start') return '请选择有效的起点';
  if (!ids.has(to) && to !== '@end') return '请选择有效的终点';
  if (kind === 'return') {
    if (!ids.has(from) || !ids.has(to)) return '返工连线需要连接两项工作';
    tab.mesh.lanes.find(t => t.id === from).rejectTo = to;
  } else {
    if (from === to || workReachable(tab, to).has(from)) return '通过路线不能形成循环；返工请使用橙色「未通过」端口';
    const edges = workEnsureEdges(tab);
    if (!edges.some(e => e.from === from && e.to === to)) edges.push({ from, to });
  }
  return '';
}
function workMapSnapshot(tab) {
  const m=tab.mesh;
  return JSON.parse(JSON.stringify({lanes:m.lanes,edges:workEnsureEdges(tab),positions:m.workPositions||{},pan:m.workPan||{x:0,y:0},zoom:m.workMapZoom,focus:m.workGraphFocus||'',edge:m.workEdgeSelected||null}));
}
function workPushUndo(tab, snapshot=workMapSnapshot(tab)) {
  const m=tab.mesh;m.workUndo ||= [];m.workUndo.push(snapshot);
  if(m.workUndo.length>40)m.workUndo.shift();m.workRedo=[];
}
function workRestoreSnapshot(tab,snapshot) {
  const m=tab.mesh,copy=JSON.parse(JSON.stringify(snapshot));
  m.lanes=copy.lanes;m.workEdges=copy.edges;m.workPositions=copy.positions;m.workPan=copy.pan;m.workMapZoom=copy.zoom;
  m.workGraphFocus=copy.focus;m.workEdgeSelected=copy.edge;m.workSelected='';m.workLinkSource=null;m.workInsertHint=null;m.workAnimatedEdge=null;
}
function workAutoArrange(tab) {
  const m=tab.mesh,ids=['@start',...m.lanes.map(t=>t.id),'@end'],edges=workEnsureEdges(tab);
  const indegree=new Map(ids.map(id=>[id,0])),rank=new Map(ids.map(id=>[id,id==='@start'?0:1]));
  edges.forEach(e=>{if(indegree.has(e.to)&&indegree.has(e.from))indegree.set(e.to,indegree.get(e.to)+1);});
  const queue=ids.filter(id=>indegree.get(id)===0);
  for(let i=0;i<queue.length;i++) {
    const id=queue[i];edges.filter(e=>e.from===id&&indegree.has(e.to)).forEach(e=>{
      rank.set(e.to,Math.max(rank.get(e.to),rank.get(id)+1));indegree.set(e.to,indegree.get(e.to)-1);
      if(!indegree.get(e.to))queue.push(e.to);
    });
  }
  const levels=[...new Set(m.lanes.map(t=>rank.get(t.id)))].sort((a,b)=>a-b);
  const rows=levels.map(level=>m.lanes.filter(t=>rank.get(t.id)===level));
  const gap=rows.some(row=>row.length>1&&row.some(t=>t.kind==='discuss'))?348:rows.some(row=>row.length>1&&row.some(t=>t.kind==='review'))?228:118;
  const mid=Math.max(220,...rows.map(row=>row.length*gap/2+64));
  const positions={'@start':{x:66,y:mid}};let x=150;
  rows.forEach(row=>{const width=row.some(t=>t.kind==='discuss')?396:266;row.forEach((t,i)=>{positions[t.id]={x:x+width/2,y:mid+(i-(row.length-1)/2)*gap};});x+=width;});
  positions['@end']={x:x+64,y:mid};m.workPositions=positions;
}
function workNodeAnchors(pt) {
  if(!pt) return { inX: 0, outX: 0, returnY: 0 };
  if(!pt.task) return pt.id ? { inX: 24, outX: 24, returnY: 18 } : { inX: 0, outX: 0, returnY: 0 };
  if(pt.task.kind==='discuss') return { inX: 152, outX: 152, returnY: 24 };
  return { inX: 98, outX: 98, returnY: 32 };
}
function workFitMap(map,viewportWidth,viewportHeight,maxZoom=1.18) {
  const b=map.bounds,w=Math.max(1,b.maxX-b.minX),h=Math.max(1,b.maxY-b.minY);
  const padTop=30,padBottom=68,padX=24;
  const availW=Math.max(1,viewportWidth-padX*2),availH=Math.max(1,viewportHeight-padTop-padBottom);
  const zoom=Math.min(maxZoom,Math.max(0.02,availW/w),Math.max(0.02,availH/h));
  return {zoom,pan:{x:padX+(availW-w*zoom)/2-b.minX*zoom,y:padTop+(availH-h*zoom)/2-b.minY*zoom}};
}
function workFlowPoint(from,to,t) {
  const fa=workNodeAnchors(from),ta=workNodeAnchors(to);
  const x1=from.x+fa.outX,x2=to.x-ta.inX,bend=Math.max(46,Math.abs(x2-x1)*0.45),u=1-t;
  return {x:u*u*u*x1+3*u*u*t*(x1+bend)+3*u*t*t*(x2-bend)+t*t*t*x2,y:u*u*u*from.y+3*u*u*t*from.y+3*u*t*t*to.y+t*t*t*to.y};
}
function workFindInsertEdge(tab,id,position,zoom=tab.mesh.workMapZoom||1) {
  if(!tab.mesh.lanes.some(t=>t.id===id))return null;
  const map=workMapLayout(tab);let best=null;
  workEnsureEdges(tab).forEach(edge=>{
    if(edge.from===id||edge.to===id)return;
    const from=workMapPoint(map,edge.from),to=workMapPoint(map,edge.to);if(!from||!to)return;
    if(Math.hypot(position.x-from.x,position.y-from.y)*zoom<42||Math.hypot(position.x-to.x,position.y-to.y)*zoom<42)return;
    let a=workFlowPoint(from,to,0);
    for(let i=1;i<=40;i++) {
      const b=workFlowPoint(from,to,i/40),dx=b.x-a.x,dy=b.y-a.y;
      const ratio=Math.max(0,Math.min(1,((position.x-a.x)*dx+(position.y-a.y)*dy)/(dx*dx+dy*dy||1)));
      const along=(i-1+ratio)/40,distance=Math.hypot(position.x-a.x-ratio*dx,position.y-a.y-ratio*dy)*zoom;
      if(along>=0.1&&along<=0.9&&distance<=26&&(!best||distance<best.distance))best={from:edge.from,to:edge.to,distance,node:id};
      a=b;
    }
  });
  return best;
}
function workSpliceNode(tab,id,edge) {
  const m=tab.mesh,task=m.lanes.find(t=>t.id===id),current=workEnsureEdges(tab);
  if(!task||edge.from===id||edge.to===id||!current.some(e=>e.from===edge.from&&e.to===edge.to))return false;
  const before=current.filter(e=>e.to===id).map(e=>e.from),after=current.filter(e=>e.from===id).map(e=>e.to);
  const next=current.filter(e=>e.from!==id&&e.to!==id&&!(e.from===edge.from&&e.to===edge.to));
  const add=(from,to)=>{if(from!==to&&!next.some(e=>e.from===from&&e.to===to))next.push({from,to});};
  before.forEach(from=>after.forEach(to=>{if(from!==edge.from||to!==edge.to)add(from,to);}));
  add(edge.from,id);add(id,edge.to);
  // Commit atomically only if the new normal-flow graph stays acyclic.
  const visiting=new Set(),done=new Set();
  const cycle=from=>{if(visiting.has(from))return true;if(done.has(from))return false;visiting.add(from);if(next.some(e=>e.from===from&&cycle(e.to)))return true;visiting.delete(from);done.add(from);return false;};
  if(next.some(e=>cycle(e.from)))return false;
  m.workEdges=next;task.workGroup=nid('group');m.workAnimatedEdge={from:edge.from,to:id,kind:'flow'};return true;
}

function workMapLayout(tab) {
  const groups = workGroups(tab), m = tab.mesh;
  const roundtable = groups.length === 1 && groups[0].tasks.length === 1 && groups[0].tasks[0].kind === 'discuss';
  const maxRows = Math.max(1, ...groups.map(g => g.tasks.length));
  const rowHeight = groups.some(g => g.tasks.length > 1 && g.tasks.some(t => t.kind === 'discuss')) ? 348 : groups.some(g=>g.tasks.length>1&&g.tasks.some(t=>t.kind==='review'))?228:118;
  const baseHeight = roundtable ? 480 : Math.max(440, maxRows * rowHeight + 96);
  let cursor = 150;
  const columns = groups.map(g => { const width = g.tasks.some(t => t.kind === 'discuss') ? 396 : 266; const x = cursor + width / 2; cursor += width; return { x, width }; });
  const positions = m.workPositions || {};
  const nodes = groups.flatMap((g,col) => g.tasks.map((task,row) => ({task,col,
    x: positions[task.id]?.x ?? (roundtable ? 480 : columns[col].x),
    y: positions[task.id]?.y ?? (baseHeight / 2 + (row - (g.tasks.length - 1) / 2) * rowHeight),
  })));
  const start = { id: '@start', x: positions['@start']?.x ?? 66, y: positions['@start']?.y ?? baseHeight / 2 };
  const end = { id: '@end', x: positions['@end']?.x ?? (roundtable ? 880 : cursor + 64), y: positions['@end']?.y ?? baseHeight / 2 };
  const width = Math.max(end.x + 120, ...nodes.map(n => n.x + (n.task.kind === 'discuss' ? 210 : 140)));
  const height = Math.max(baseHeight, ...nodes.map(n => n.y + (n.task.kind === 'discuss' ? 240 : n.task.kind === 'review' ? 185 : 108)));
  const bounds={minX:Math.min(start.x-44,end.x-44,...nodes.map(n=>n.x-(n.task.kind==='discuss'?188:106))),minY:Math.min(start.y-26,end.y-26,...nodes.map(n=>n.y-(n.task.kind==='discuss'?162:30))),maxX:Math.max(start.x+56,end.x+44,...nodes.map(n=>n.x+(n.task.kind==='discuss'?188:106))),maxY:Math.max(start.y+48,end.y+48,...nodes.map(n=>n.y+(n.task.kind==='discuss'?248:n.task.kind==='review'?172:84)))};
  const map={ groups, columns, nodes, width, height, roundtable, start, end, bounds };
  map.returnGroups=workReturnLayout(tab,map);
  for(const g of map.returnGroups) {
    bounds.minX=Math.min(bounds.minX,g.left-10);bounds.maxX=Math.max(bounds.maxX,g.right+36,g.left+228);
    bounds.maxY=Math.max(bounds.maxY,g.maxY);map.width=Math.max(map.width,bounds.maxX+28);map.height=Math.max(map.height,g.maxY+28);
  }
  return map;
}
function workMapPoint(map, id) {
  return id === '@start' ? map.start : id === '@end' ? map.end : map.nodes.find(n => n.task.id === id);
}
function workEdgePath(from, to, kind, index = 0, floor = 0) {
  const fa=workNodeAnchors(from),ta=workNodeAnchors(to);
  if (kind === 'return') {
    const y = Math.max(from.y, to.y, floor) + 170 + index * 24;
    return `M${from.x+fa.outX},${from.y+fa.returnY} C${from.x+fa.outX+64},${from.y+fa.returnY+52} ${from.x+fa.outX+64},${y} ${from.x+fa.outX+16},${y} H${to.x-ta.inX-34} Q${to.x-ta.inX-56},${y} ${to.x-ta.inX-56},${y-26} V${to.y} Q${to.x-ta.inX-56},${to.y-16} ${to.x-ta.inX},${to.y}`;
  }
  const x1=from.x+fa.outX,x2=to.x-ta.inX;
  const bend=Math.max(46,Math.abs(x2-x1)*0.45);
  return `M${x1},${from.y} C${x1+bend},${from.y} ${x2-bend},${to.y} ${x2},${to.y}`;
}
// Return routes share a single trunk per destination, outside the forward-flow area.
function workReturnLayout(tab,map) {
  const nodes=map.nodes, nodeById=new Map(nodes.map(n=>[n.task.id,n]));
  const floor=Math.max(0,...nodes.map(n=>n.y+(n.task.kind==='discuss'?205:n.task.kind==='review'?168:84)));
  const targets=new Map();
  nodes.forEach(n=>{if(nodeById.has(n.task.rejectTo)){if(!targets.has(n.task.rejectTo))targets.set(n.task.rejectTo,[]);targets.get(n.task.rejectTo).push(n);}});
  // Short routes run closest to the work; long routes use the outer lanes.
  const groups=[...targets].map(([id,sources])=>({id,to:nodeById.get(id),sources})).sort((a,b)=>{
    const span=g=>Math.max(...g.sources.map(n=>Math.abs(n.x-g.to.x)));
    return span(a)-span(b)||a.id.localeCompare(b.id);
  });
  const colors=[...targets.keys()].sort();
  const entries=new Map();
  groups.map(g=>g.to).sort((a,b)=>a.y-b.y||a.task.id.localeCompare(b.task.id)).forEach(n=>{
    const column=Math.round(n.x/40),slot=entries.get(column)||0;entries.set(column,slot+1);n.returnEntrySlot=slot;
  });
  const exits=new Map();
  nodes.filter(n=>nodeById.has(n.task.rejectTo)).sort((a,b)=>a.y-b.y||a.task.id.localeCompare(b.task.id)).forEach(n=>{
    const column=Math.round(n.x/40),slot=exits.get(column)||0;exits.set(column,slot+1);n.returnExitSlot=slot;
  });
  const routeNumbers=new Map(nodes.filter(n=>nodeById.has(n.task.rejectTo)).map((n,i)=>[n.task.id,i+1]));
  return groups.map((g,index)=>{
    const toA=workNodeAnchors(g.to);
    const laneY=floor+28+index*42,entryX=g.to.x-(g.to.task.kind==='discuss'?180:120)-10-(g.to.returnEntrySlot||0)*16;
    const endX=g.to.x-toA.inX,endY=g.to.y,radius=14;
    const routes=g.sources.map(from=>{
      const fromA=workNodeAnchors(from);
      const exitX=from.x+(from.task.kind==='discuss'?180:120)+10+(from.returnExitSlot||0)*16;
      const startX=from.x+fromA.outX,startY=from.y+fromA.returnY;
      const branch=`M${startX},${startY} C${exitX},${startY} ${exitX},${startY+22} ${exitX},${startY+44} V${laneY}`;
      const direction=entryX<exitX?-1:1;
      const path=`M${startX},${startY} C${exitX},${startY} ${exitX},${startY+22} ${exitX},${startY+44} V${laneY-radius} Q${exitX},${laneY} ${exitX+direction*radius},${laneY} H${entryX-direction*radius} Q${entryX},${laneY} ${entryX},${laneY-radius} V${endY+radius} Q${entryX},${endY} ${entryX+radius},${endY} H${endX}`;
      return {from:from.task.id,to:g.id,kind:'return',number:routeNumbers.get(from.task.id),branch,path,exitX,startY,labelX:exitX+7,labelY:startY+56};
    });
    const left=Math.min(entryX,...routes.map(e=>e.exitX)),right=Math.max(entryX,...routes.map(e=>e.exitX));
    // One destination inlet, one shared horizontal trunk. Branch identities remain selectable.
    const trunk=`M${left},${laneY} H${right} M${entryX},${laneY} V${endY+radius} Q${entryX},${endY} ${entryX+radius},${endY} H${endX}`;
    return {...g,routes,laneY,entryX,left,right,trunk,tone:colors.indexOf(g.id)%5,label:`未通过 · ${g.to.task.name}`,maxY:laneY+32};
  });
}
function workMapWireHTML(tab, map) {
  const m=tab.mesh, groups=map.returnGroups||workReturnLayout(tab,map);
  const same=(a,b)=>a?.from===b.from&&a?.to===b.to&&a?.kind===b.kind;
  const context=!!(m.workGraphFocus||m.workEdgeSelected);
  const selected=e=>same(m.workEdgeSelected,e);
  const active=e=>selected(e)||m.workGraphFocus===e.from||m.workGraphFocus===e.to;
  const action=e=>`A.workSelectEdge('${tab.id}','${e.from}','${e.to}','${e.kind}')`;
  const hit=(e,d,label)=>`<path class="work-edge-hit" d="${d}" role="button" tabindex="0" aria-label="${esc(label)}" onclick="${action(e)}" onkeydown="if(event.key==='Enter'||event.key===' '){event.preventDefault();${action(e)}}"/>`;
  const animation=(e,d,color)=>same(m.workAnimatedEdge,e)?`<circle class="work-route-tracer" r="4" fill="${color}"><animateMotion dur="1.5s" repeatCount="2" path="${d}"/></circle>`:'';
  const flow=workEnsureEdges(tab).map(edge=>{
    const e={...edge,kind:'flow'},from=workMapPoint(map,e.from),to=workMapPoint(map,e.to);if(!from||!to)return '';
    const d=workEdgePath(from,to,'flow'),inserting=m.workInsertHint?.from===e.from&&m.workInsertHint?.to===e.to;
    const isAct=active(e),isSel=selected(e);
    const marker=isAct||isSel||inserting?`map-arrow-${tab.id}`:`map-arrow-idle-${tab.id}`;
    const label=`${from.task?.name||'你的需求'} 通过后进入 ${to.task?.name||'交付结果'}`;
    return `<g class="work-route flow ${isSel?'selected':''} ${isAct?'active':''} ${inserting?'insert-candidate':''}" data-map-edge="${e.from}:${e.to}:flow">${hit(e,d,label)}<path class="work-map-edge ${isAct?'highlighted':''}" d="${d}" marker-end="url(#${marker})"/>${animation(e,d,'var(--blue)')}</g>`;
  }).join('');
  return `<defs><marker id="map-arrow-idle-${tab.id}" markerWidth="6" markerHeight="6" refX="5" refY="3" orient="auto"><path d="M0 0L6 3L0 6" fill="var(--line-strong)"/></marker><marker id="map-arrow-${tab.id}" markerWidth="6" markerHeight="6" refX="5" refY="3" orient="auto"><path d="M0 0L6 3L0 6" fill="var(--blue)"/></marker>${groups.map(g=>`<marker id="map-return-${tab.id}-${g.tone}" class="work-return-tone-${g.tone}" markerWidth="6" markerHeight="6" refX="5" refY="3" orient="auto"><path d="M0 0L6 3L0 6" fill="var(--return-ink)"/></marker>`).filter((item,i,items)=>items.indexOf(item)===i).join('')}</defs>${flow}${groups.map(g=>{
    const groupActive=g.routes.some(active),groupSelected=g.routes.some(selected);
    const pillW=Math.max(166,Math.min(238,g.to.task.name.slice(0,16).length*11.5+86));
    return `<g class="work-return-bundle work-return-tone-${g.tone} ${groupActive?'active':''} ${groupSelected?'selected':''} ${context&&!groupActive?'muted':''}">
      <path class="work-return-halo" d="${g.trunk}"/><path class="work-return-trunk" d="${g.trunk}" marker-end="url(#map-return-${tab.id}-${g.tone})"/>
      <g class="work-return-destination" role="button" tabindex="0" aria-label="${esc(g.label)}，${g.routes.length} 条返工，点击查看相关工作" onclick="A.workMapFocus('${tab.id}','${g.id}')" onkeydown="if(event.key==='Enter'||event.key===' '){event.preventDefault();A.workMapFocus('${tab.id}','${g.id}')}"><rect x="${g.left}" y="${g.laneY+6}" width="${pillW}" height="24" rx="8"/><text class="work-map-return-label" x="${g.left+10}" y="${g.laneY+22}">↶ ${esc(g.to.task.name.slice(0,16))} · ${g.routes.length} 条返工</text><title>${esc(g.label)}</title></g>
      ${g.routes.map(e=>{
        const from=workMapPoint(map,e.from),label=`R${e.number} · ${from.task.name} 未通过退回 ${g.to.task.name}`;
        return `<g class="work-route return ${selected(e)?'selected':''} ${active(e)?'active':''}" data-map-edge="${e.from}:${e.to}:return"><title>${esc(label)}</title>
          <path class="work-return-halo" d="${e.branch}"/>${hit(e,e.branch,label)}<path class="work-map-return" d="${e.branch}"/><circle class="work-return-junction" cx="${e.exitX}" cy="${g.laneY}" r="3.2"/>
          <path class="work-return-trace" d="${e.path}" marker-end="url(#map-return-${tab.id}-${g.tone})"/>
          <g class="work-return-number" role="button" tabindex="0" aria-label="${esc(label)}" onclick="${action(e)}" onkeydown="if(event.key==='Enter'||event.key===' '){event.preventDefault();${action(e)}}"><rect x="${e.labelX-4}" y="${e.labelY-13}" width="32" height="20" rx="6"/><text x="${e.labelX+1}" y="${e.labelY}">R${e.number}</text></g>
          ${animation(e,e.path,'var(--return-ink)')}
        </g>`;
      }).join('')}</g>`;
  }).join('')}<path class="work-link-preview" fill="none" d=""/>`;
}
function workMonitorIds(task) { return task ? [...new Set(task.monitorIds ?? (task.judge?[task.judge]:[]))] : []; }
function workIsMonitor(task,id) { return workMonitorIds(task).includes(id); }
function workMonitors(tab,task) { return workMonitorIds(task).map(id=>tab.panes.find(p=>p.agent?.id===id)).filter(Boolean); }
function workReviewLimit(task) { return Math.max(1,Math.floor(Number(task.reviewLimit)||task.memberIds.length||1)); }
function workReviewReset(task,clearResults=false) {
  task.awaitingJudge=false;task.reviewIssue=null;task.monitorState='standby';task.feedback='';task.status='';task.monitorVotes={};
  if(clearResults)task.reviewResults={};
}
function workReviewCall(tab,task,reason,invited=false) {
  const monitors=workMonitors(tab,task),ready=monitors.filter(p=>workAvailable(p)&&!p.busy),trigger=task.monitorTrigger||'issues';
  const allowed=invited||trigger==='issues'||(trigger==='disagreement'&&reason==='disagreement');
  task.reviewIssue={reason,results:{...task.reviewResults}};task.awaitingJudge=true;
  if(!monitors.length) {task.monitorState='human';task.status='演练：等待人工';task.feedback='未配置按需介入成员，保留检查记录，交给人工处理。';}
  else if(!allowed) {task.monitorState='invite';task.status='演练：等待邀请';task.feedback='当前介入规则不自动邀请成员；可主动邀请讨论，或由人工处理。';}
  else if(!ready.length) {task.monitorState='waiting';task.status='演练：等待监控成员可用';task.feedback='对讲机消息已排队，等待按需成员可用且空闲；不会自动放行。';}
  else {task.monitorState='active';task.status='演练：按需成员已介入';task.feedback=`${ready.map(p=>agentDisplayName(p.agent)).join('、')} 已通过对讲机加入讨论，查看本轮检查记录与${reason==='blocked'?'阻塞上下文':'分歧证据'}。${ready.length<monitors.length?`另有 ${monitors.length-ready.length} 位等待可用。`:''}${reason==='blocked'?'排查后由检查成员继续。':'按配置规则汇总裁决意见。'}`;}
  task.monitorReadyIds=ready.map(p=>p.agent.id);
}
function workReviewTeamHTML(tab,task) {
  const people=workMembers(tab,task),monitors=workMonitors(tab,task);
  const row=(p,role)=>`<div class="work-review-role">${workAvatarHTML(p,role==='judge'?'judge':'',true)}<span title="${esc(agentDisplayName(p.agent))}">${esc(agentDisplayName(p.agent))}</span><select aria-label="${esc(agentDisplayName(p.agent))}的检查职责" onchange="A.workReviewRole('${tab.id}','${task.id}','${p.agent.id}',this.value)"><option value="checker" ${role==='checker'?'selected':''}>执行检查</option><option value="judge" ${role==='judge'?'selected':''}>按需介入</option><option value="remove">移出此工作</option></select></div>`;
  return `<section class="work-review-team"><div class="work-review-team-heading"><b>${I('check','sm')} 执行检查</b><span>${people.length} 位成员</span></div>
    ${people.map(p=>row(p,'checker')).join('')||'<p>从成员池选择执行检查的成员。</p>'}
    <label>最多同时检查人数<input type="number" min="1" step="1" aria-label="同时检查人数" value="${workReviewLimit(task)}" onchange="A.workEdit('${tab.id}','${task.id}','reviewLimit',this.value)"></label>
    <p>所有检查成员分别提交结果；超出并发人数的成员排队，不丢弃其检查意见。</p>
    <div class="work-review-team-heading monitor"><b>${I('shield','sm')} 按需介入</b><span>${monitors.length} 位成员 · 不占检查人数</span></div>
    ${monitors.map(p=>row(p,'judge')).join('')||'<p>可选配监控、讨论与裁决成员；未配置时交人工。</p>'}
    <select aria-label="添加按需介入成员" onchange="if(this.value)A.workReviewRole('${tab.id}','${task.id}',this.value,'judge')"><option value="">＋ 添加按需成员…</option>${tab.panes.filter(p=>p.agent&&!workIsMonitor(task,p.agent.id)).map(p=>`<option value="${p.agent.id}">${esc(agentDisplayName(p.agent))}${task.memberIds.includes(p.agent.id)?' · 从执行检查转入':''}</option>`).join('')}</select>
    <label>何时加入讨论<select aria-label="监控者介入时机" onchange="A.workEdit('${tab.id}','${task.id}','monitorTrigger',this.value)">${[['issues','结论分歧或检查受阻时'],['disagreement','仅结论分歧时'],['manual','仅手动邀请时']].map(([id,label])=>`<option value="${id}" ${(task.monitorTrigger||'issues')===id?'selected':''}>${label}</option>`).join('')}</select></label>
    <label>裁决方式<select aria-label="监控成员裁决方式" onchange="A.workEdit('${tab.id}','${task.id}','monitorPolicy',this.value)">${[['unanimous','一致结论，否则交人工'],['majority','多数意见，平票交人工'],['human','成员提供意见，人工决定']].map(([id,label])=>`<option value="${id}" ${(task.monitorPolicy||'unanimous')===id?'selected':''}>${label}</option>`).join('')}</select></label>
    <p>触发后经对讲机参与讨论。可配置任意数量，不自动替代检查成员。</p></section>`;
}
function workReviewSimulationHTML(tab,task) {
  const people=workMembers(tab,task),done=people.filter(p=>task.reviewResults?.[p.agent.id]);
  return `<div class="work-review-team-heading"><b>检查结果演练</b><span>${done.length} / ${people.length} 已提交</span></div><div class="work-inline-verdicts work-review-results">${people.map(p=>`<label>${esc(agentDisplayName(p.agent))}<small>${task.reviewResults?.[p.agent.id]?'已提交':!workAvailable(p)||p.busy?'等待可用':'等待执行'}</small><select aria-label="${esc(agentDisplayName(p.agent))}的检查结论" onchange="A.workReviewResult('${tab.id}','${task.id}','${p.agent.id}',this.value)"><option value="pass" ${(task.reviewDrafts?.[p.agent.id]||'pass')==='pass'?'selected':''}>通过</option><option value="fail" ${task.reviewDrafts?.[p.agent.id]==='fail'?'selected':''}>不通过</option></select></label>`).join('')}</div>
    <button type="button" class="work-inline-review" onclick="A.workPreviewOutcome('${tab.id}','${task.id}','review')">${done.length<people.length?`演练：完成下一批（最多 ${workReviewLimit(task)} 人）`:'汇总全部检查结果'}</button>
    <div class="work-inline-sim"><button type="button" onclick="A.workReviewIntervene('${tab.id}','${task.id}','blocked')">演练：检查受阻</button><button type="button" onclick="A.workReviewIntervene('${tab.id}','${task.id}','invite')">邀请讨论</button></div>${workReviewDecisionHTML(tab,task)}`;
}
function workReviewDecisionHTML(tab,task) {
  if(!task.reviewIssue)return '';
  const monitors=workMonitors(tab,task);
  const invoke=task.monitorState==='invite'?`<button type="button" class="work-inline-review" onclick="A.workReviewIntervene('${tab.id}','${task.id}','invite')">邀请按需成员加入讨论</button>`:'';
  if(task.reviewIssue.reason==='blocked')return `${invoke}<button type="button" class="work-inline-review" onclick="A.workReviewResume('${tab.id}','${task.id}')">讨论处理后继续检查</button>`;
  return `${invoke}${task.monitorState==='active'?`<div class="work-review-votes">${monitors.map(p=>`<label>${esc(agentDisplayName(p.agent))}<select aria-label="${esc(agentDisplayName(p.agent))}的裁决意见" ${!workAvailable(p)||p.busy?'disabled':''} onchange="A.workReviewVote('${tab.id}','${task.id}','${p.agent.id}',this.value)">${[['','尚未给出意见'],['pass','支持通过'],['fail','支持退回']].map(([value,label])=>`<option value="${value}" ${(task.monitorVotes?.[p.agent.id]||'')===value?'selected':''}>${label}</option>`).join('')}</select></label>`).join('')}<button type="button" class="work-inline-review" onclick="A.workReviewDecide('${tab.id}','${task.id}')">汇总裁决意见</button></div>`:''}
    <div class="work-inline-sim"><button type="button" onclick="A.workPreviewOutcome('${tab.id}','${task.id}','pass')">人工判定通过</button><button type="button" onclick="A.workPreviewOutcome('${tab.id}','${task.id}','fail')">人工判定退回</button></div>`;
}

function workInlineRulesHTML(tab, task) {
  const tid=tab.id;
  const edit=key=>`A.workEdit('${tid}','${task.id}','${key}',this.value)`;
  const options=(items,value)=>items.map(([id,label])=>`<option value="${esc(id)}" ${id===value?'selected':''}>${esc(label)}</option>`).join('');
  const members=workMembers(tab,task);
  return `<div class="work-node-rules" data-map-controls>
    ${task.kind==='discuss'?`<div class="work-inline-row"><select aria-label="${esc(task.name)}通过策略" onchange="${edit('policy')}">${options(Object.entries(WORK_POLICIES),task.policy)}</select><label class="work-inline-number"><input aria-label="最多讨论轮数" type="number" min="1" max="20" value="${task.rounds||3}" onchange="${edit('rounds')}">轮</label></div><label class="work-inline-leader">${I('user','sm')}<select aria-label="讨论 leader" title="Leader 主持并汇总，仍按选定策略决定是否通过" onchange="${edit('leader')}"><option value="">平级讨论 · 无 leader</option>${options(members.map(p=>[p.agent.id,`Leader · ${agentDisplayName(p.agent)}`]),task.leader)}</select></label>`:task.kind==='execute'?`<label class="work-inline-number">同时 <input aria-label="同时执行人数" type="number" min="1" max="20" value="${task.limit||1}" onchange="${edit('limit')}"> 人执行</label>`:task.kind==='review'?`<div class="work-inline-row"><label class="work-inline-number">同时 <input aria-label="同时检查人数" type="number" min="1" step="1" value="${workReviewLimit(task)}" onchange="${edit('reviewLimit')}"> 人</label><label class="work-inline-number"><input aria-label="连续失败换人轮数" type="number" min="1" value="${task.retryLimit||3}" onchange="${edit('retryLimit')}">轮换人</label></div><span class="work-review-summary">${members.length} 位检查 · ${workMonitorIds(task).length} 位按需</span>`:`<span class="work-inline-caption">${I('shield','sm')} 核对需求与 PRD</span>`}
  </div>`;
}
function workNodeSettingsCardHTML(tab, task) {
  if(!task) return '';
  const tid=tab.id,m=tab.mesh;
  const edit=key=>`A.workEdit('${tid}','${task.id}','${key}',this.value)`;
  const options=(items,value)=>items.map(([id,label])=>`<option value="${esc(id)}" ${id===value?'selected':''}>${esc(label)}</option>`).join('');
  const kindIcon=({execute:'terminal',discuss:'nodes',review:'check',audit:'shield'})[task.kind]||'clipboard';
  const members=workMembers(tab,task);
  const available=tab.panes.filter(p=>p.agent&&!task.memberIds.includes(p.agent.id)&&!workIsMonitor(task,p.agent.id));
  return `<aside class="work-inline-expanded work-kind-${task.kind}" data-map-controls aria-label="${esc(task.name)}工作设置">
    <header class="work-inline-header"><span class="work-inline-badge">${I(kindIcon,'sm')}</span><div><small>${esc(WORK_MODES[task.kind]||'工作设置')}</small><strong title="${esc(task.name)}">${esc(task.name)}</strong></div><button type="button" aria-label="关闭工作设置" title="关闭工作设置" onclick="event.stopPropagation();A.workMapFocus('${tid}','')">${I('x','sm')}</button></header>
    <div class="work-inline-body">
      <label class="work-inline-field"><span>协作方式</span><select aria-label="工作协作方式" onchange="${edit('kind')}">${options(Object.entries(WORK_MODES),task.kind)}</select></label>
      <label class="work-inline-field"><span>目标与交付物</span><textarea aria-label="工作目标" placeholder="目标与交付物…" rows="2" onchange="${edit('goal')}">${esc(task.goal||'')}</textarea></label>
      ${task.kind==='review'?workReviewTeamHTML(tab,task):`<section class="work-inline-members"><div class="work-inline-members-head"><span>参与成员</span><small>${members.length} 人</small></div><div class="work-inline-member-chips">${members.map(p=>`<span class="work-inline-member-chip"><button type="button" class="work-inline-member-go" onclick="A.workPerson('${tid}','${p.id}')">${workAvatarHTML(p,'',true)}<span>${esc(agentDisplayName(p.agent))}</span></button><button type="button" class="work-inline-member-del" title="从此工作移出 ${esc(agentDisplayName(p.agent))}" aria-label="移出${esc(agentDisplayName(p.agent))}" onclick="A.workAssign('${tid}','${task.id}','${p.agent.id}',false)">×</button></span>`).join('')||'<span class="work-inline-member-empty">暂未分配成员，可从下方选择或从底部拖入</span>'}</div>${available.length?`<select aria-label="添加参与成员" onchange="if(this.value)A.workAssign('${tid}','${task.id}',this.value,true)"><option value="">＋ 添加成员到此工作…</option>${available.map(p=>`<option value="${esc(p.agent.id)}">${esc(agentDisplayName(p.agent))}</option>`).join('')}</select>`:''}</section>`}
      ${workPromptHTML(tab,task)}
      <label class="work-inline-route"><span>未通过退回</span><select aria-label="未通过退回哪里" onchange="A.workSetReturn('${tid}','${task.id}',this.value)"><option value="">交给人工</option>${options(m.lanes.map(t=>[t.id,t.name]),task.rejectTo)}</select></label>
      <div class="work-inline-sim-wrap">${task.kind==='review'?`${workReviewSimulationHTML(tab,task)}`:`<div class="work-inline-sim"><button type="button" onclick="A.workPreviewOutcome('${tid}','${task.id}','pass')">${I('play','sm')} 演练通过</button><button type="button" onclick="A.workPreviewOutcome('${tid}','${task.id}','${task.kind==='discuss'&&!task.rejectTo?'exhaust':'fail'}')">${I('refresh','sm')} ${task.kind==='discuss'&&!task.rejectTo?'轮次耗尽':'演练退回'}</button></div>`}</div>
      ${task.feedback?`<p class="work-inline-feedback" role="status">${esc(task.feedback)}</p>`:''}
    </div>
  </aside>`;
}
function workMapHTML(tab) {
  const m=tab.mesh,map=workMapLayout(tab),zoom=m.workMapZoom||1,pan=m.workPan||{x:0,y:0};
  const port=(id,kind,label,cls='')=>`<button type="button" class="work-link-port ${kind} ${cls}" data-map-port="${kind}" data-map-from="${id}" aria-label="从${esc(id==='@start'?'需求':m.lanes.find(t=>t.id===id)?.name||id)}连接${label}" title="拖出连线；也可点击后再点击目标" onclick="A.workBeginLink('${tab.id}','${id}','${kind}')"><i></i><span>${label}</span></button>`;
  const personSlot=(task,p)=>`<span class="work-node-person-slot"><button type="button" class="work-node-person-btn" data-wf-drag="agent" data-work-node-member="true" data-src-lane="${task.id}" data-pane-id="${p.id}" data-wf-tab="${tab.id}" title="${esc(agentDisplayName(p.agent))} · ${workAvailability(p)} · 拖到其他工作移动，点击查看" aria-label="查看或拖动${esc(agentDisplayName(p.agent))}" onclick="A.workPerson('${tab.id}','${p.id}')">${workAvatarHTML(p,'',true)}</button><button type="button" class="work-person-remove" title="从此工作移出 ${esc(agentDisplayName(p.agent))}" aria-label="移出${esc(agentDisplayName(p.agent))}" onclick="event.stopPropagation();A.workAssign('${tab.id}','${task.id}','${p.agent.id}',false)">×</button></span>`;
  return `<div class="work-map-size" style="width:${map.width*zoom}px;height:${map.height*zoom}px"><div class="work-map-plane" data-map-tab="${tab.id}" style="width:${map.width}px;height:${map.height}px;transform:translate(${pan.x}px,${pan.y}px) scale(${zoom})">
    <svg class="work-map-wires" width="${map.width}" height="${map.height}" viewBox="0 0 ${map.width} ${map.height}">${workMapWireHTML(tab,map)}</svg>
    <div class="work-map-terminal start" data-map-move="@start" style="left:${map.start.x}px;top:${map.start.y}px"><span>${I('user')}</span><strong>你的需求</strong>${port('@start','flow','开始')}</div>
    <button type="button" class="work-map-terminal end" data-map-move="@end" data-map-target="@end" style="left:${map.end.x}px;top:${map.end.y}px" onclick="A.workMapTarget('${tab.id}','@end')"><span>${I('check')}</span><strong>交付结果</strong></button>
    ${map.nodes.map(n=>{
      const task=n.task,members=workMembers(tab,task),meeting=task.kind==='discuss';
      const ring=meeting?members.slice(0,8):[];
      const seatDeg=(i,len)=>len===2?(i===0?-145:-35):(len>0&&len%4===0?-45:-90)+i*360/Math.max(1,len);
      const disconnected=!workEnsureEdges(tab).some(e=>e.to===task.id);
      const kindIcon=({execute:'terminal',discuss:'nodes',review:'check',audit:'shield'})[task.kind]||'clipboard';
      const kindLabel=WORK_MODES[task.kind]||'工作';
      return `<div class="work-map-node ${task.kind} ${task.id===m.workGraphFocus?'selected':''} ${meeting?'meeting-center':''} ${m.workLinkSource?'link-target':''}" data-work-node="${task.id}" data-map-move="${task.id}" data-map-target="${task.id}" data-wf-drop="stage" data-lane-id="${task.id}" data-lane-name="${esc(task.name)}" style="left:${n.x}px;top:${n.y}px">
        ${meeting?`<div class="work-meeting-ring"></div>${ring.map((p,i)=>{const angle=seatDeg(i,ring.length)*Math.PI/180;return `<div class="work-meeting-seat ${task.leader===p.agent.id?'leader':''}" style="left:calc(50% + ${Math.cos(angle)*150}px);top:${Math.sin(angle)*114+36}px"><button type="button" class="work-meeting-seat-btn" data-wf-drag="agent" data-work-node-member="true" data-src-lane="${task.id}" data-pane-id="${p.id}" data-wf-tab="${tab.id}" title="${esc(agentDisplayName(p.agent))}${task.leader===p.agent.id?' · Leader':''} · 拖到其他工作移动，点击查看" onclick="A.workPerson('${tab.id}','${p.id}')">${workAvatarHTML(p)}<span>${esc(agentDisplayName(p.agent))}</span>${task.leader===p.agent.id?'<b class="work-leader-badge">Leader</b>':''}</button><button type="button" class="work-person-remove" title="从此讨论移出 ${esc(agentDisplayName(p.agent))}" aria-label="移出${esc(agentDisplayName(p.agent))}" onclick="event.stopPropagation();A.workAssign('${tab.id}','${task.id}','${p.agent.id}',false)">×</button></div>`;}).join('')}<button type="button" class="work-map-node-action" title="拖动移动；点击选择工作" aria-label="选择工作：${esc(task.name)}" aria-pressed="${task.id===m.workGraphFocus}" onclick="A.workMapTarget('${tab.id}','${task.id}')"><span class="work-map-symbol">${I(kindIcon)}</span></button><div class="work-meeting-card"><input class="work-map-name" data-map-controls aria-label="工作名称" title="${esc(task.name)}" value="${esc(task.name)}" onchange="A.workEdit('${tab.id}','${task.id}','name',this.value)">${!members.length?`<button type="button" class="work-map-unassigned work-meeting-empty-btn" onclick="A.workMapFocus('${tab.id}','${task.id}')">+ 分配讨论成员</button>`:''}${workInlineRulesHTML(tab,task)}</div>`:`<div class="work-node-head"><button type="button" class="work-map-node-action" title="拖动移动；点击选择工作" aria-label="选择工作：${esc(task.name)}" aria-pressed="${task.id===m.workGraphFocus}" onclick="A.workMapTarget('${tab.id}','${task.id}')"><span class="work-map-symbol">${I(kindIcon,'sm')}</span><span class="work-node-kind">${esc(kindLabel)}</span></button><span class="work-node-grip" aria-hidden="true">⠿</span></div><input class="work-map-name" data-map-controls aria-label="工作名称" title="${esc(task.name)}" value="${esc(task.name)}" onchange="A.workEdit('${tab.id}','${task.id}','name',this.value)">${task.kind==='execute'?`<div class="work-node-compact-foot"><div class="work-map-node-people">${members.slice(0,3).map(p=>personSlot(task,p)).join('')}${members.length>3?`<span class="work-people-more">+${members.length-3}</span>`:''}${!members.length?`<button type="button" class="work-map-unassigned" onclick="A.workMapFocus('${tab.id}','${task.id}')">+ 成员</button>`:''}</div><label class="work-inline-number" data-map-controls>同时<input aria-label="同时执行人数" type="number" min="1" max="20" value="${task.limit||1}" onchange="A.workEdit('${tab.id}','${task.id}','limit',this.value)">人</label></div>`:`<div class="work-map-node-people">${members.slice(0,4).map(p=>personSlot(task,p)).join('')}${members.length>4?`<span class="work-people-more">+${members.length-4}</span>`:''}${!members.length?`<button type="button" class="work-map-unassigned" onclick="A.workMapFocus('${tab.id}','${task.id}')">+ 分配成员</button>`:''}</div>${task.kind==='review'&&workMonitorIds(task).length?`<button type="button" class="work-review-monitor ${task.monitorState==='active'?'engaged':''}" onclick="A.workMapFocus('${tab.id}','${task.id}')">${I('shield','sm')} <span>${workMonitors(tab,task).length} 位按需</span><small>${task.monitorState==='active'?'讨论中':task.monitorState==='waiting'?'等待可用':'监控·裁决'}</small></button>`:''}${workInlineRulesHTML(tab,task)}`}`}
        ${m.workInsertHint?.node===task.id?`<div class="work-insert-hint">松开插入<small>${esc(m.lanes.find(t=>t.id===m.workInsertHint.from)?.name||'你的需求')} → ${esc(m.lanes.find(t=>t.id===m.workInsertHint.to)?.name||'交付结果')}</small></div>`:''}
        ${meeting?'<span class="work-node-grip" aria-hidden="true">⠿</span>':''}${port(task.id,'flow','通过')}${port(task.id,'return','未通过')}
        ${disconnected?'<span class="work-node-disconnected">未连接起点</span>':''}
      </div>`;
    }).join('')}
  </div></div>`;
}
function workRefreshMap(tab) {
  const viewport=document.querySelector(`[data-wf-canvas="${tab.id}"] [data-map-viewport]`);
  if(!viewport)return;
  const left=viewport.scrollLeft,top=viewport.scrollTop;
  viewport.innerHTML=workMapHTML(tab);viewport.scrollLeft=left;viewport.scrollTop=top;
}

// Diagram gestures use the same coordinates for nodes, wires and connection previews.
let _workMapGesture = null;
let _workMapSuppressClickUntil = 0;
let _workMapKeyboardTab = null;
function workMapClientPoint(tab, clientX, clientY) {
  const plane=document.querySelector(`[data-wf-canvas="${tab.id}"] .work-map-plane`);
  const rect=plane?.getBoundingClientRect();
  const z=tab.mesh.workMapZoom||1;
  return rect?{x:(clientX-rect.left)/z,y:(clientY-rect.top)/z}:{x:0,y:0};
}
document.addEventListener('click',event=>{
  if(Date.now()<_workMapSuppressClickUntil&&event.target.closest('.work-map-canvas')) {
    event.preventDefault();event.stopImmediatePropagation();
  }
},true);
document.addEventListener('keydown',event=>{
  const target=event.target;
  const editing=event.isComposing||target?.isContentEditable||target?.closest?.('input,textarea,select,[contenteditable="true"],[role="textbox"]');
  if(event.key==='Escape') {
    if(_workMapGesture) {event.preventDefault();event.stopImmediatePropagation?.();_workMapGesture.cancel();return;}
    const tab=tabById(S.activeTab);
    if(tab?.mesh?.workLinkSource) {tab.mesh.workLinkSource=null;meshSyncUI(tab);event.preventDefault();event.stopImmediatePropagation?.();}
    else if(tab?.mesh?.workDesign && tab.mesh.viewMode==='canvas' && (tab.mesh.workGraphFocus||tab.mesh.workEdgeSelected)) {A.workMapFocus(tab.id,'');event.preventDefault();event.stopImmediatePropagation?.();}
    return;
  }
  if(editing||event.repeat||_workMapGesture)return;
  const tab=tabById(S.activeTab);
  if(!tab?.mesh?.workDesign||tab.mesh.viewMode!=='canvas')return;
  const inCanvas=target?.closest?.('.work-map-viewport,.work-map-actions,.work-map-tools');
  const bodyFocus=!target||target===document.body||target===document.documentElement;
  if(!inCanvas&&(!bodyFocus||_workMapKeyboardTab!==tab.id))return;
  const key=String(event.key||'').toLowerCase();
  if((event.metaKey||event.ctrlKey)&&!event.altKey&&(key==='z'||key==='y')) {
    event.preventDefault();event.stopImmediatePropagation?.();A.workUndoRedo(tab.id,event.shiftKey||key==='y');return;
  }
  if(event.key==='Delete'||event.key==='Backspace') {
    if(!tab.mesh.workGraphFocus&&!tab.mesh.workEdgeSelected)return;
    event.preventDefault();event.stopImmediatePropagation?.();
    if(tab.mesh.workEdgeSelected)A.workDeleteEdge(tab.id);else A.workRemove(tab.id,tab.mesh.workGraphFocus);
  }
},true);
document.addEventListener('pointerdown',event=>{
  const editor=event.target.closest('.work-map-viewport,.work-map-actions,.work-map-tools');
  _workMapKeyboardTab=editor?.closest('[data-wf-canvas]')?.dataset.wfCanvas||null;
  const viewport=event.target.closest('[data-map-viewport]');
  if(!viewport||event.button!==0||_workMapGesture)return;
  const canvas=viewport.closest('[data-wf-canvas]'),tab=tabById(canvas?.dataset.wfCanvas);
  if(!tab?.mesh?.workDesign)return;
  const port=event.target.closest('[data-map-port]');
  const mover=event.target.closest('[data-map-move]');
  const nodeDrag=mover&&!event.target.closest('[data-map-controls],.work-node-rules,input,select,textarea,.work-meeting-seat,.work-map-node-people,.work-link-port');
  const blank=!event.target.closest('button,input,select,textarea,a,[role="button"],[data-map-controls],[data-map-edge],[data-work-node],.work-map-terminal');
  if(!port&&!nodeDrag&&!blank)return;
  event.stopPropagation();
  const mode=port?'link':nodeDrag?'node':'pan';
  if(mode!=='node')event.preventDefault();
  const m=tab.mesh,startX=event.clientX,startY=event.clientY,z=m.workMapZoom||1;
  const map=workMapLayout(tab),id=mover?.dataset.mapMove;
  const node=id?workMapPoint(map,id):null;
  const originalPosition=node?{x:node.x,y:node.y}:null;
  const hadPosition=!!m.workPositions?.[id];
  const originalPan={...(m.workPan||{x:0,y:0})};
  const originalSnapshot=mode==='node'?workMapSnapshot(tab):null;
  let moved=false,frame=0,latest=null;
  const draw=()=>{
    frame=0;if(!latest)return;
    const dx=latest.clientX-startX,dy=latest.clientY-startY;
    if(mode==='node'&&node) {
      m.workPositions ||= {};m.workPositions[id]={x:originalPosition.x+dx/z,y:originalPosition.y+dy/z};
      m.workInsertHint=workFindInsertEdge(tab,id,m.workPositions[id],z);
      workRefreshMap(tab);
    } else if(mode==='pan') {
      m.workPan={x:originalPan.x+dx,y:originalPan.y+dy};
      const plane=viewport.querySelector('.work-map-plane');
      if(plane)plane.style.transform=`translate(${m.workPan.x}px,${m.workPan.y}px) scale(${z})`;
    } else if(mode==='link') {
      const from=workMapPoint(workMapLayout(tab),port.dataset.mapFrom);
      const to=workMapClientPoint(tab,latest.clientX,latest.clientY);
      const preview=viewport.querySelector('.work-link-preview');
      if(preview&&from) {preview.setAttribute('d',workEdgePath(from,to,'flow'));preview.classList.toggle('return',port.dataset.mapPort==='return');}
      viewport.querySelectorAll('.work-connection-hover').forEach(el=>el.classList.remove('work-connection-hover'));
      document.elementFromPoint(latest.clientX,latest.clientY)?.closest('[data-map-target]')?.classList.add('work-connection-hover');
    }
  };
  const move=e=>{
    if(e.pointerId!==event.pointerId)return;
    latest=e;
    if(!moved&&Math.hypot(e.clientX-startX,e.clientY-startY)<5)return;
    moved=true;viewport.classList.add(`is-${mode}-dragging`);
    if(!frame)frame=requestAnimationFrame(draw);
  };
  const cleanup=()=>{
    window.removeEventListener('pointermove',move);window.removeEventListener('pointerup',up);window.removeEventListener('pointercancel',cancel);
    if(frame)cancelAnimationFrame(frame);frame=0;
    viewport.classList.remove('is-node-dragging','is-pan-dragging','is-link-dragging');
    viewport.querySelectorAll('.work-connection-hover').forEach(el=>el.classList.remove('work-connection-hover'));
    viewport.querySelector('.work-link-preview')?.setAttribute('d','');
    _workMapGesture=null;
  };
  const cancel=()=>{
    if(mode==='node'&&node) {if(hadPosition)m.workPositions[id]=originalPosition;else if(m.workPositions)delete m.workPositions[id];}
    if(mode==='pan')m.workPan=originalPan;
    m.workInsertHint=null;cleanup();if(moved){_workMapSuppressClickUntil=Date.now()+300;workRefreshMap(tab);}
  };
  const up=e=>{
    if(e.pointerId!==event.pointerId)return;
    if(moved){latest=e;if(frame)cancelAnimationFrame(frame);draw();}
    const target=mode==='link'?document.elementFromPoint(e.clientX,e.clientY)?.closest('[data-map-target]'):null;
    const to=target?.dataset.mapTarget;
    cleanup();
    if(moved) {
      _workMapSuppressClickUntil=Date.now()+300;
      if(mode==='link'&&to) A.workFinishLink(tab.id,port.dataset.mapFrom,to,port.dataset.mapPort);
      else if(mode==='link') {m.workLinkSource=null;workRefreshMap(tab);}
      else if(mode==='node') {
        workPushUndo(tab,originalSnapshot);
        if(m.workInsertHint)workSpliceNode(tab,id,m.workInsertHint);
        m.workInsertHint=null;m.workGraphFocus=id.startsWith('@')?'':id;m.workSelected='';m.workEdgeSelected=null;meshSyncUI(tab);
      }
    } else if(mode==='pan'&&!m.workLinkSource&&(m.workGraphFocus||m.workEdgeSelected)) {
      // A click on empty canvas dismisses settings; panning and unfinished connections keep their state.
      A.workMapFocus(tab.id,'');
    }
  };
  _workMapGesture={cancel};
  window.addEventListener('pointermove',move,{passive:true});window.addEventListener('pointerup',up);window.addEventListener('pointercancel',cancel);
},true);
document.addEventListener('wheel',event=>{
  const viewport=event.target.closest?.('[data-map-viewport]');
  if(!viewport||event.target.closest?.('textarea,select'))return;
  const canvas=viewport.closest('[data-wf-canvas]'),tab=tabById(canvas?.dataset.wfCanvas);
  if(!tab?.mesh?.workDesign)return;
  event.preventDefault();
  const m=tab.mesh,old=m.workMapZoom||1,pan=m.workPan||{x:0,y:0};
  const rect=viewport.getBoundingClientRect();
  const mx=event.clientX-rect.left,my=event.clientY-rect.top;
  const unit=event.deltaMode===1?18:event.deltaMode===2?240:1;
  const dy=event.deltaY*unit;
  const factor=Math.exp(-dy*(event.ctrlKey?0.01:0.0018));
  const next=Math.max(0.22,Math.min(1.8,old*factor));
  if(Math.abs(next-old)<0.0005)return;
  m.workMapZoom=next;
  m.workPan={x:mx-(mx-pan.x)*(next/old),y:my-(my-pan.y)*(next/old)};
  const plane=viewport.querySelector('.work-map-plane'),sizeEl=viewport.querySelector('.work-map-size');
  if(plane) {
    plane.style.transform=`translate(${m.workPan.x}px,${m.workPan.y}px) scale(${next})`;
    if(sizeEl) {
      const bw=parseFloat(plane.style.width)||0,bh=parseFloat(plane.style.height)||0;
      sizeEl.style.width=`${bw*next}px`;sizeEl.style.height=`${bh*next}px`;
    }
  }
},{passive:false});

function workflowCanvasHTML(tab) {
  const m=ensureWorkspaceMesh(tab);
  if(!m.workDesign) workInitScene(tab,m.mode==='team8'?'system':m.gear==='peer'?'roundtable':'small');
  if (!m.workMapZoom) {
    const view=document.querySelector('[data-map-viewport]'),frame=document.querySelector('#window');
    const fit=workFitMap(workMapLayout(tab),view?.clientWidth||frame?.clientWidth||1200,view?.clientHeight||Math.max(400,(frame?.clientHeight||900)-300),1);
    m.workMapZoom=fit.zoom;m.workPan=fit.pan;m.workNeedsCenter=true;
  }
  if(m.workNeedsCenter&&!m.workCenterScheduled&&typeof requestAnimationFrame==='function') {
    m.workCenterScheduled=true;const scene=m.workScene;
    requestAnimationFrame(()=>{
      if(m.workScene!==scene)return;
      m.workCenterScheduled=false;
      if(!m.workNeedsCenter||!document.querySelector(`[data-wf-canvas="${tab.id}"] [data-map-viewport]`))return;
      m.workNeedsCenter=false;A.workMapScale(tab.id,'fit');
    });
  }
  const selected=m.lanes.find(t=>t.id===m.workSelected), focus=m.lanes.find(t=>t.id===m.workGraphFocus);
  return `<section class="wf-canvas work-canvas work-map-canvas" data-wf-canvas="${tab.id}">
    <header class="work-map-header"><div class="work-map-heading"><span>${I('nodes')}</span><div><strong>安排这件事</strong><small>先想清楚怎么做，再安排谁来做</small></div></div><div class="work-scene-tabs" role="tablist" aria-label="切换示例场景">${Object.entries(WORK_SCENES).map(([id,name])=>`<button type="button" role="tab" aria-selected="${m.workScene===id}" class="${m.workScene===id?'active':''}" onclick="A.workScene('${tab.id}','${id}')">${name}</button>`).join('')}</div><button type="button" class="work-map-terminal-btn" onclick="A.wfRunCanvas('${tab.id}')">${I('terminal','sm')} 查看终端</button></header>
    <div class="work-map-brief"><label for="work-map-goal-${tab.id}">${I('clipboard','sm')} 这次要完成什么</label><div class="work-brief-input"><input id="work-map-goal-${tab.id}" value="${esc(m.topic||'')}" onchange="A.wfSetTopic('${tab.id}',this.value)" placeholder="写下你的目标与核心交付物…"></div></div>
    <div class="work-map-main"><div class="work-map-stage">
      <div class="work-map-tools"><span>${m.workLinkSource?`正在连接${m.workLinkSource.kind==='return'?'未通过':'通过'}路线：点击目标，Esc 取消`:focus?`正在安排：${esc(focus.name)}`:'拖动节点到线上可插入 · Del 删除 · ⌘/Ctrl Z 撤销'}</span><div><select aria-label="添加工作节点" onchange="if(this.value)A.workAddFree('${tab.id}',this.value)"><option value="">＋ 添加工作</option>${Object.entries(WORK_MODES).map(([id,label])=>`<option value="${id}">${label}</option>`).join('')}</select><span class="work-tool-sep" aria-hidden="true"></span><button type="button" title="按连线整理并居中" onclick="A.workMapArrange('${tab.id}')">整理布局</button><span class="work-tool-sep" aria-hidden="true"></span><button type="button" title="撤销（⌘/Ctrl Z）" aria-label="撤销画布操作" ${!m.workUndo?.length?'disabled':''} onclick="A.workUndoRedo('${tab.id}',false)">${I('back','sm')}</button><button type="button" title="重做（⌘/Ctrl Shift Z）" aria-label="重做画布操作" ${!m.workRedo?.length?'disabled':''} onclick="A.workUndoRedo('${tab.id}',true)">${I('arrowRight','sm')}</button><span class="work-tool-sep" aria-hidden="true"></span><button type="button" aria-label="缩小流程图" onclick="A.workMapScale('${tab.id}',-0.1)">${I('minus','sm')}</button><button type="button" onclick="A.workMapScale('${tab.id}','fit')">适应画布</button><button type="button" aria-label="放大流程图" onclick="A.workMapScale('${tab.id}',0.1)">${I('plus','sm')}</button></div></div>
      <div class="wfc-body work-map-viewport" data-map-viewport>${workMapHTML(tab)}</div>
      <div class="work-map-actions">${m.workEdgeSelected?`<span>${m.workEdgeSelected.kind==='return'?'未通过 · 返工线':'通过 · 流转线'}${m.workEdgeSelected.kind==='return'?` · ${esc(m.lanes.find(t=>t.id===m.workEdgeSelected.from)?.name||'')} → ${esc(m.lanes.find(t=>t.id===m.workEdgeSelected.to)?.name||'')}`:''}</span><button type="button" onclick="A.workAnimateSelectedEdge('${tab.id}')">${I('play','sm')} 演示方向</button><button type="button" class="danger" onclick="A.workDeleteEdge('${tab.id}')">${I('trash','sm')} 删除连线</button><button type="button" title="取消选择" aria-label="取消选择" onclick="A.workSelectEdge('${tab.id}')">${I('x','sm')}</button>`:focus?`<span>${I(({execute:'terminal',discuss:'nodes',review:'check',audit:'shield'})[focus.kind],'sm')} <b>${esc(focus.name)}</b></span><button type="button" onclick="A.workMapNext('${tab.id}','${focus.id}')">${I('arrowRight','sm')} 加下一步</button><button type="button" onclick="A.workAdd('${tab.id}','${focus.workGroup||focus.id}')">${I('cols','sm')} 加并行步</button><button type="button" class="danger" title="删除工作" aria-label="删除工作" onclick="A.workRemove('${tab.id}','${focus.id}')">${I('trash','sm')}</button><button type="button" title="取消选择" aria-label="取消选择" onclick="A.workMapFocus('${tab.id}','')">${I('x','sm')}</button>`:`<span class="work-map-action-hint">${I('info','sm')} 实线：通过继续 · 彩色虚线：返工（同色同目标）</span><button type="button" class="primary" onclick="A.workAddFree('${tab.id}','execute')">${I('plus','sm')} 加一步</button>`}</div>
    </div>${m.workSelected==='members'?workInspectorHTML(tab,null):focus?workNodeSettingsCardHTML(tab,focus):''}</div>
    <footer class="work-roster"><div class="work-roster-label"><b>${focus?'给这一步安排成员':'你的成员'}</b><small>${focus?'点击加入 / 移出':'拖到工作上，或点击查看'}</small></div><div class="work-roster-people">${tab.panes.filter(p=>p.agent).map(p=>{
      const assigned=focus?.memberIds.includes(p.agent.id)||workIsMonitor(focus,p.agent.id);
      return `<button type="button" class="work-roster-person ${assigned?'assigned':''} ${!workAvailable(p)?'unavailable':''}" data-wf-drag="agent" data-work-roster="true" data-pane-id="${p.id}" data-wf-tab="${tab.id}" title="${esc(agentDisplayName(p.agent))} · ${workAvailability(p)}" aria-label="${focus?(assigned?'从当前工作移出':'加入当前工作'):'查看成员'}：${esc(agentDisplayName(p.agent))}" aria-pressed="${!!assigned}" onclick="A.workRosterPick('${tab.id}','${p.id}')">${workAvatarHTML(p)}<span>${esc(agentDisplayName(p.agent))}</span>${assigned?`<i class="work-roster-assigned">${I(workIsMonitor(focus,p.agent.id)?'shield':'check','sm')}</i>`:''}</button>`;
    }).join('')}</div><div class="work-roster-actions"><button type="button" class="work-roster-add primary" onclick="A.workNewMember('${tab.id}')" title="一键新建 Agent 成员并配置">${I('plus','sm')}<span>新建成员</span></button><button type="button" class="work-roster-add ${m.workSelected==='members'&&!m.workPersonId?'active':''}" onclick="A.workSelect('${tab.id}', '${m.workSelected==='members'&&!m.workPersonId?'':'members'}')" title="查看全部成员或从已有 Tab 加入">${I('user','sm')}<span>成员库</span></button></div></footer>
  </section>`;
}

if (typeof window !== 'undefined' && typeof setInterval === 'function') setInterval(workMemberTick, 1000);

function formatBoardMsgText(text) {
  return esc(text).replace(/@([A-Za-z0-9_\u4e00-\u9fff.-]+)/g, '<span class="msg-mention">@$1</span>');
}

const _mentionState = { open: false, tid: null, items: [], idx: 0, start: 0, end: 0 };

function meshMentionCandidates(tab, query = "") {
  if (!tab) return [];
  const q = String(query || "").toLowerCase();
  const live = (tab.panes || []).filter((p) => !p.picking && !(p.agent && p.agent.standby));
  const list = [
    { id: "all", roleTitle: "全体活跃成员", stateCls: "" },
    ...live.map((p, idx) => {
      const ag = ensurePaneAgent(p, idx);
      return { id: ag.id, roleTitle: ag.roleTitle || "", stateCls: p.blocked ? "blocked" : (p.busy || p.stalled) ? "busy" : "" };
    }),
  ];
  if (!q) return list;
  return list.filter((it) => it.id.toLowerCase().includes(q) || it.roleTitle.toLowerCase().includes(q));
}

function renderMentionPopup() {
  const pop = $("#boardMentionPop");
  if (!pop) return;
  if (!_mentionState.open || !_mentionState.items.length) {
    pop.hidden = true;
    pop.innerHTML = "";
    return;
  }
  pop.hidden = false;
  pop.innerHTML = _mentionState.items.map((it, i) => `<button type="button" class="mention-item ${i === _mentionState.idx ? "on" : ""}" data-mention-id="${esc(it.id)}" onmousedown="event.preventDefault();A.meshPickMention('${_mentionState.tid}','${esc(it.id)}')">
    ${it.id === "all" ? I("nodes", "sm") : `<span class="pane-idle-dot ${it.stateCls}"></span>`}
    <b>@${esc(it.id)}</b>
    <small>${esc(it.roleTitle)}</small>
  </button>`).join("");
}

function boardDrawerInnerHTML(tab) {
  const m = tab.mesh;
  const allPanes = tab.panes.filter((p) => !p.picking);
  const livePanes = allPanes.filter((p) => !(p.agent && p.agent.standby));
  const visIds = new Set(visibleWorkspacePanes(tab).map((p) => p.id));
  const anyBusy = livePanes.some((p) => p.busy);
  const stalledPane = livePanes.find((p) => p.stalled);
  const stalledBak = stalledPane ? findStandbyFor(tab, stalledPane.agent.id) : null;
  const blockedPane = livePanes.find((p) => p.blocked);
  const canDemo = m.mode === "peer" || m.mode === "team8" || m.mode === "audit";
  const demoDone = m.status === "consensus" || m.status === "approved" || m.status === "stopped";
  const isDeadlock = m.status === "deadlock" && !!m.deadlock;
  const demoLabel = demoDone ? "重置演示"
    : isDeadlock ? "重置演示"
    : stalledPane && stalledBak ? `演示：切替补 @${stalledBak.agent.id}`
    : m.mode === "team8"
      ? (m.stepIdx === 0 ? "演示：A 拆分派发" : m.stepIdx === 1 ? "演示：并行开发 · D 受阻" : m.stepIdx === 2 ? "演示：E 替补修复" : "演示：F 测试 + G/H 双审")
      : m.mode === "peer"
        ? (m.stepIdx === 0 ? "演示：第 1 轮独立提案" : m.stepIdx === 1 ? "演示：第 2 轮交锋 · 僵持熔断" : "演示：第 3 轮收敛共识")
        : "演示下一步";

  const policyKey = m.policy || "majority";
  const policyInfo = CONV_POLICIES[policyKey] || CONV_POLICIES.majority;
  const dlHasMajority = !!(isDeadlock && m.deadlock.majorityPlan && policyKey === "majority" && !m.deadlock.criticalVeto);

  return `<div class="board-head">
      <div class="board-head-meta">
        <b>${I("nodes", "sm")} 共享协作板 · ${allPanes.length} 人</b>
        <button class="board-policy-btn" type="button" title="${esc(policyInfo.desc)}（点击切换收敛策略）" onclick="A.meshCyclePolicy('${tab.id}')">策略：${esc(policyInfo.short)} · 上限 ${m.maxRounds} 轮</button>
      </div>
      <button class="md-pin-btn ${m.boardPinned ? "pinned" : ""}" type="button" title="${m.boardPinned ? "已置顶停靠（取消置顶后点击终端自动收起）" : "置顶停靠（与终端并排不遮挡）"}" aria-pressed="${m.boardPinned ? "true" : "false"}" onclick="A.meshToggleBoardPin('${tab.id}')">${I("pin", "sm")}</button>
      <button class="modal-x" type="button" title="收起协作板" onclick="A.meshToggleBoard('${tab.id}')">${I("x", "sm")}</button>
    </div>
    <div class="board-feed" data-board-feed>
      ${m.messages.map((msg) => `<div class="board-msg kind-${msg.kind || "note"}">
        <div class="board-msg-head">
          <span class="board-msg-from">${esc(msg.from)}</span>
          ${msg.fromCli ? `<span class="board-msg-cli">(${esc(msg.fromCli)})</span>` : ""}
          <span class="board-msg-to">→ ${esc(msg.to)}</span>
          <span class="board-msg-tag">${esc(msg.tag || "发言")}</span>
        </div>
        <div>${formatBoardMsgText(msg.text)}</div>
        ${msg.refs && msg.refs.length ? `<div class="board-msg-refs">${msg.refs.map((r) => `<span class="board-ref" ${/\.md$/i.test(r) ? `style="cursor:pointer;color:var(--accent-text)" onclick="A.openMdFile('${livePanes[0]?.id || ""}','${esc(r)}')"` : ""}>${esc(r)}</span>`).join("")}</div>` : ""}
      </div>`).join("")}
      ${blockedPane && !visIds.has(blockedPane.id) ? `<div class="board-banner err">
        <div><b>后台成员 @${esc(blockedPane.agent.id)} 等待确认 (y/N)：</b>请切屏查看并决定是否放行。</div>
        <div><button class="btn sm danger" type="button" onclick="A.meshFocusAgent('${tab.id}','${blockedPane.id}')">切到 @${esc(blockedPane.agent.id)} 处理</button></div>
      </div>` : ""}
      ${stalledPane && stalledBak ? `<div class="board-banner err">
        <div><b>@${esc(stalledPane.agent.id)} 进度受阻：</b>是否由待命替补 <b>@${esc(stalledBak.agent.id)}</b>（${esc(stalledBak.agent.cliLabel)}）原位接棒？将自动继承目录与分支上下文。</div>
        <div><button class="btn sm primary" type="button" onclick="A.meshSwapStandby('${tab.id}','${esc(stalledPane.agent.id)}','${esc(stalledBak.agent.id)}')">一键切替补 @${esc(stalledBak.agent.id)}</button></div>
      </div>` : ""}
      ${isDeadlock ? `<div class="deadlock-card" data-deadlock-card>
        <div class="dl-head">
          <span>平级讨论僵持 · 已熔断交由拍板</span>
          <span class="dl-pill">第 ${m.round}/${m.maxRounds} 轮</span>
        </div>
        <div class="dl-agreed"><b>已达成共识：</b>${esc(m.deadlock.agreed)}</div>
        <div class="dl-opts">
          ${m.deadlock.options.map((opt) => `<div class="dl-opt">
            <div class="dl-opt-head"><span>${esc(opt.title)} ${dlHasMajority && opt.id === m.deadlock.majorityPlan ? `<span class="dl-vote-tag">${esc(m.deadlock.voteSplit)} 多数胜出</span>` : ""}</span><span class="dl-opt-who">${esc(opt.who)}</span></div>
            <div class="dl-opt-meta">${esc(opt.tradeoff)}</div>
          </div>`).join("")}
        </div>
        ${policyKey === "unanimous" ? `<div class="dl-veto-note">当前策略为「全票一致」：仍有未解决 blocker，禁止自动多数决，需补约束收敛或人工拍板。</div>` : ""}
        ${m.refereeNote ? `<div class="dl-referee"><b>@referee-lead（中立裁判建议）：</b><span>${esc(m.refereeNote)}</span></div>` : ""}
        <div class="dl-acts">
          ${dlHasMajority ? `<button class="btn sm primary" type="button" ${anyBusy ? "disabled" : ""} title="无高危安全硬伤，按少数服从多数采纳方案 B，并将少数意见写入风险备注" onclick="A.meshResolveDeadlock('${tab.id}','majority')">按多数决采纳方案 B (${esc(m.deadlock.voteSplit)})</button>
          <button class="btn sm" type="button" ${anyBusy ? "disabled" : ""} onclick="A.meshResolveDeadlock('${tab.id}','planA')">人工改选 A</button>` : `<button class="btn sm primary" type="button" ${anyBusy ? "disabled" : ""} onclick="A.meshResolveDeadlock('${tab.id}','planA')">采纳方案 A</button>
          <button class="btn sm primary" type="button" ${anyBusy ? "disabled" : ""} onclick="A.meshResolveDeadlock('${tab.id}','planB')">采纳方案 B</button>`}
        </div>
        <div class="dl-acts sub">
          <button class="btn sm" type="button" ${anyBusy ? "disabled" : ""} title="附带补充约束追加 1 轮让成员收敛" onclick="A.meshResolveDeadlock('${tab.id}','extra')">补约束 +1 轮</button>
          <button class="btn sm" type="button" ${anyBusy || m.refereeNote ? "disabled" : ""} title="拉入独立高阶模型只读两轮分歧并给出推荐裁决" onclick="A.meshResolveDeadlock('${tab.id}','referee')">${m.refereeNote ? "裁判已介入" : "拉入裁判"}</button>
          <button class="btn sm ghost" type="button" ${anyBusy ? "disabled" : ""} onclick="A.meshResolveDeadlock('${tab.id}','stop')">终止讨论</button>
        </div>
      </div>` : ""}
      ${m.status === "consensus" ? `<div class="board-banner ok">
        <div><b>已达成多方共识（全员 0 Blocker）：</b>采用「无 Redis 的 Refresh Token Family 原子轮换 + 本地 LRU 吊销缓存 + 30s 时钟容忍」，已写入 PLAN.md。</div>
        ${(m.lanes || []).length <= 1 ? `<div style="margin-top:6px"><button class="btn sm primary" type="button" onclick="A.wfConvertPeerToPipeline('${tab.id}')">按共识转为「团队研发流水线」 →</button></div>` : ""}
      </div>` : ""}
      ${m.status === "approved" && m.decisionSummary ? `<div class="board-banner ok">
        <div><b>人类已拍板定案：</b>${esc(m.decisionSummary)}</div>
        ${(m.lanes || []).length <= 1 ? `<div style="margin-top:6px"><button class="btn sm primary" type="button" onclick="A.wfConvertPeerToPipeline('${tab.id}')">按定案转为「团队研发流水线」 →</button></div>` : ""}
      </div>` : ""}
      ${m.status === "stopped" ? `<div class="board-banner err">
        <div><b>已终止本轮平级讨论：</b>已暂停全部自动唤醒，可随时重置或发新需求。</div>
      </div>` : ""}
      ${m.status === "escalated" ? `<div class="board-banner err">
        <div><b>返工达到上限 (${m.round}/${m.maxRounds}) · 已熔断：</b>请选择人工仲裁方式：</div>
        <div style="display:flex;gap:7px;flex-wrap:wrap">
          <button class="btn sm primary" type="button" onclick="A.meshArbitrate('${tab.id}','approve')">放行合并</button>
          <button class="btn sm" type="button" onclick="A.meshArbitrate('${tab.id}','extra')">追加 1 轮</button>
          <button class="btn sm danger" type="button" onclick="A.meshArbitrate('${tab.id}','reset')">重新讨论</button>
        </div>
      </div>` : ""}
    </div>
    <div class="board-composer" data-board-composer="${tab.id}">
      <div class="mention-pop" id="boardMentionPop" hidden></div>
      <div class="bc-card">
        <textarea id="boardInput" class="bc-textarea" rows="2" placeholder="输入需求或插话，敲 @ 可提及指定 Agent（默认 @all）…" oninput="A.meshMentionInput('${tab.id}',this)" onkeydown="A.meshMentionKey(event,'${tab.id}',this)"></textarea>
        <div class="bc-bar">
          <button class="bc-at-btn" type="button" title="插入 @ 提及指定成员（支持同时 @ 多位）" onclick="A.meshTriggerMention('${tab.id}')">@ 提及</button>
          <span class="bc-hint">${canDemo ? "" : "Enter 发送"}</span>
          ${canDemo ? `<button class="btn sm ghost" style="white-space:nowrap;flex-shrink:0;padding:3px 7px;font-size:11px" type="button" ${anyBusy ? "disabled" : ""} onclick="${(demoDone || isDeadlock) ? `A.meshSwitchMode('${tab.id}','${m.mode}')` : stalledPane && stalledBak ? `A.meshSwapStandby('${tab.id}','${esc(stalledPane.agent.id)}','${esc(stalledBak.agent.id)}')` : `A.meshStep('${tab.id}')`}">${anyBusy ? "执行中…" : demoLabel}</button>` : ""}
          <button class="bc-send-btn" type="button" title="发送（Enter 发送 · Shift+Enter 换行）" aria-label="发送消息" onclick="A.meshHumanPost('${tab.id}')">${I("arrowRight", "sm")}</button>
        </div>
      </div>
    </div>`;
}

function boardDrawerHTML(tab) {
  if (!tab || !tab.mesh || !tab.mesh.enabled || !tab.mesh.boardOpen) return "";
  return `<aside class="board-drawer ${tab.mesh.boardPinned ? "docked" : "overlay"}" data-board-drawer="${tab.id}" onclick="event.stopPropagation()">${boardDrawerInnerHTML(tab)}</aside>`;
}

function mountBoardDrawerInPlace(tab) {
  if (tab?.mesh?.viewMode === "canvas") { render(); return; }
  const view = document.querySelector(`[data-term-tab="${tab.id}"]`);
  if (!view) { render(); return; }
  const stage = view.querySelector(".ws-stage") || view;
  const existing = view.querySelector(`[data-board-drawer="${tab.id}"]`);
  if (!tab.mesh || !tab.mesh.enabled || !tab.mesh.boardOpen) {
    if (existing) existing.remove();
    const sb = view.querySelector(`[data-mesh-sidebar="${tab.id}"]`);
    if (sb) sb.outerHTML = meshSidebarHTML(tab);
    return;
  }
  if (existing) {
    existing.className = `board-drawer ${tab.mesh.boardPinned ? "docked" : "overlay"}`;
    existing.innerHTML = boardDrawerInnerHTML(tab);
  } else {
    stage.insertAdjacentHTML("beforeend", boardDrawerHTML(tab));
  }
  const sb = view.querySelector(`[data-mesh-sidebar="${tab.id}"]`);
  if (sb) sb.outerHTML = meshSidebarHTML(tab);
  const feed = view.querySelector("[data-board-feed]");
  if (feed) feed.scrollTop = feed.scrollHeight;
}

function meshSyncUI(tab) {
  if (S.activeTab === tab.id) {
    const canvas = document.querySelector('[data-wf-canvas] .wfc-body');
    const inspector = document.querySelector(".work-inspector-body");
    const inspectorScroll = inspector?.scrollTop || 0;
    const inspectorId = inspector?.closest('[data-work-detail]')?.dataset.workDetail;
    const openDetails = inspector ? [...inspector.querySelectorAll('details[open]')].map(el => el.querySelector('summary')?.textContent) : [];
    const canvasScroll = canvas ? { top: canvas.scrollTop, left: canvas.scrollLeft } : null;
    render();
    const nextInspector = document.querySelector(".work-inspector-body");
    if (nextInspector && nextInspector.closest('[data-work-detail]')?.dataset.workDetail === inspectorId) {
      nextInspector.scrollTop = inspectorScroll;
      nextInspector.querySelectorAll('details').forEach(el => {
        if (openDetails.includes(el.querySelector('summary')?.textContent)) el.open = true;
      });
    }
    if (canvasScroll) {
      const nextCanvas = document.querySelector('[data-wf-canvas] .wfc-body');
      if (nextCanvas) {
        nextCanvas.scrollTop = canvasScroll.top;
        nextCanvas.scrollLeft = canvasScroll.left;
      }
    }
    const feed = document.querySelector("[data-board-feed]");
    if (feed) feed.scrollTop = feed.scrollHeight;
  } else if (!isAndroid()) renderTabstrip();
}

function runMeshDemoStep(tab, targetPaneIdx = null) {
  const m = ensureWorkspaceMesh(tab);
  const live = tab.panes.filter((p) => !p.picking);
  if (!live.length || live.some((p) => p.busy)) return;

  // If user clicked a specific pane's wake badge after a human interjection
  if (targetPaneIdx !== null && tab.panes[targetPaneIdx]) {
    const p = tab.panes[targetPaneIdx];
    const pend = m.pending[p.id];
    if (pend && pend.kind === "human") {
      delete m.pending[p.id];
      const ag = ensurePaneAgent(p, targetPaneIdx);
      p.busy = true;
      meshSyncUI(tab);
      appendLine(p, `[PTY 短唤醒] 请阅读 /tmp/harbor-board/human.md 并回应：「${pend.promptText}」`, "yellow");
      later(p, () => {
        appendLine(p, `[${ag.cliLabel}] 正在结合 ${ag.cwd} 代码核查约束…`, "dim");
      }, 420);
      later(p, () => {
        p.busy = false;
        const reply = `收到人类约束「${pend.promptText.slice(0, 28)}」：我已按 ${ag.roleTitle} 视角更新评估，确认可在 ${ag.cwd} 零额外依赖落地，并已写入 /tmp/harbor-board/。`;
        appendLine(p, `$ harbor board post @all "${reply}"`, "ok");
        m.messages.push({
          id: nid("m"), time: now(), from: `@${ag.id}`, fromCli: ag.cliLabel, to: "@all", kind: "note", tag: "回应插话",
          text: reply, refs: [ag.cwd],
        });
        meshSyncUI(tab);
      }, 1350);
      return;
    }
  }

  if (m.mode === "team8") {
    const byId = (aid) => tab.panes.find((p) => p.agent && p.agent.id === aid);
    const pA = byId("A-lead"), pB = byId("B-fe"), pC = byId("C-be1"), pD = byId("D-be2"), pE = byId("E-bak"), pF = byId("F-qa"), pG = byId("G-aud1"), pH = byId("H-aud2");
    if (m.stepIdx === 0 && pA) {
      m.stepIdx = 1;
      m.round = 1;
      const txt = "已将需求拆分为 3 条并行子任务：@B-fe（前端结算页）、@C-be1（订单状态机）、@D-be2（支付幂等锁）；各自独立仓库并行开发，完成后汇入 @F-qa 联调及 @G-aud1/@H-aud2 双平级审计。";
      appendLine(pA, `$ harbor board post @B-fe,@C-be1,@D-be2 --ref PLAN.md "${txt}"`, "ok", { mdLinks: true });
      m.messages.push({ id: nid("m"), time: now(), from: "@A-lead", fromCli: pA.agent.cliLabel, to: "@B-fe @C-be1 @D-be2", kind: "note", tag: "并行拆单", text: txt, refs: ["PLAN.md"] });
      [pB, pC, pD].forEach((p) => { if (p && !p.agent.standby) m.pending[p.id] = { label: "并行开发", kind: "team8" }; });
      meshSyncUI(tab);
      return;
    }
    if (m.stepIdx === 1) {
      m.pending = {};
      [pB, pC, pD].forEach((p) => { if (p && !p.agent.standby) p.busy = true; });
      meshSyncUI(tab);
      if (pB) appendLine(pB, "[PTY 短唤醒] 读取 /tmp/harbor-board/fe-task.md · 实现结算页与幂等 Header", "dim");
      if (pC) appendLine(pC, "[PTY 短唤醒] 读取 /tmp/harbor-board/order-task.md · 实现订单状态流转", "dim");
      if (pD) appendLine(pD, "[PTY 短唤醒] 读取 /tmp/harbor-board/pay-task.md · 实现支付分布式幂等锁", "dim");
      later(pB || live[0], () => {
        if (pB) { pB.busy = false; appendLine(pB, `$ harbor board post @F-qa "前端结算页已完成 (commit 3a1f0c)，等待后端联调"`, "ok"); }
        if (pC) { pC.busy = false; appendLine(pC, `$ harbor board post @F-qa "订单后端已完成 (commit 9b2e41)，单测 31/31 通过"`, "ok"); }
        if (pD && !pD.agent.standby) {
          pD.busy = false;
          pD.stalled = true;
          appendLine(pD, "✖ 并发支付回调压测连续 2 次死锁失败 (deadlock in pay_lock.go:118)", "red");
          appendLine(pD, "▲ @D-be2 进度受阻 · 点击左侧树「↳ 备 @E-bak」或「切替补 @E-bak」换 Claude Sonnet 4.6 接棒破局", "yellow");
        }
        // Background QA pane enters blocked (y/N) so user sees live red alert in left tree!
        if (pF) {
          pF.blocked = true;
          appendLine(pF, "[后台运行中] 收到 @B-fe/@C-be1 提交，准备拉起测试环境…", "dim");
          appendLine(pF, "? Allow Gemini CLI to run: docker compose -f docker-compose.test.yml up -d (y/N)", "red");
        }
        m.stepIdx = 2;
        m.messages.push({ id: nid("m"), time: now(), from: "@B-fe / @C-be1", fromCli: "前端 + 订单后端", to: "@F-qa", kind: "note", tag: "并行完成", text: "前端结算页 (3a1f0c) 与订单后端 (9b2e41) 均已提交；左侧树「测试与审计」下的 @F-qa 已自动启动并等待 docker 权限确认 (y/N)。", refs: ["commit 3a1f0c", "commit 9b2e41"] });
        m.messages.push({ id: nid("m"), time: now(), from: "@D-be2", fromCli: pD?.agent.cliLabel || "Codex", to: "@A-lead", kind: "reject", tag: "开发受阻", text: "支付后端并发回调压测连续 2 次死锁失败 (pay_lock.go:118)，建议切替补 @E-bak（Claude Sonnet 4.6）接手排查。", refs: ["pay_lock.go:118"] });
        meshSyncUI(tab);
      }, 1350);
      return;
    }
    if (m.stepIdx === 2) {
      // If E-bak already swapped in, run E-bak's fix; else swap E-bak in automatically
      if (pD && !pD.agent.standby && pE && pE.agent.standby) {
        A.meshSwapStandby(tab.id, "D-be2", "E-bak");
        return;
      }
      const worker = (pE && !pE.agent.standby) ? pE : pD;
      if (!worker) return;
      worker.busy = true;
      worker.stalled = false;
      meshSyncUI(tab);
      appendLine(worker, `[${worker.agent.cliLabel}] 沿用 feat/pay-v2 定位 pay_lock.go:118 锁顺序反转死锁…`, "dim");
      later(worker, () => {
        worker.busy = false;
        m.stepIdx = 3;
        m.round = 2;
        const txt = "替补接棒完成修复：统一按 (account_id, order_id) 字典序加锁并补充 54 项并发回归单测全绿 (commit e77c09)，已交 @F-qa 测试及 @G-aud1/@H-aud2 双平级审计。";
        appendLine(worker, `$ harbor board post @F-qa,@G-aud1,@H-aud2 "${txt}"`, "ok");
        m.messages.push({ id: nid("m"), time: now(), from: `@${worker.agent.id}`, fromCli: worker.agent.cliLabel, to: "@F-qa @G-aud1 @H-aud2", kind: "note", tag: "替补修复完成", text: txt, refs: ["pay_lock.go:118", "commit e77c09"] });
        meshSyncUI(tab);
      }, 1350);
      return;
    }
    if (m.stepIdx >= 3) {
      // Open dual peer auditors G & H in 2-pane split compare while F runs E2E!
      m.openPaneIds = [pG?.id, pH?.id].filter(Boolean);
      if (!m.openPaneIds.length && pF) m.openPaneIds = [pF.id];
      rebuildWorkspaceVisibleLayout(tab);
      if (pF && pF.blocked) { pF.blocked = false; appendLine(pF, "y", "white"); }
      [pF, pG, pH].forEach((p) => { if (p) p.busy = true; });
      meshSyncUI(tab);
      if (pF) appendLine(pF, "[Gemini 2.5 Pro] 执行跨服务 E2E 集成测试 (order-svc ↔ pay-svc ↔ web-app)…", "dim");
      if (pG) appendLine(pG, "[Kiro xhigh] 平级审计 #1：核查 commit e77c09 资金幂等键与锁顺序…", "dim");
      if (pH) appendLine(pH, "[Codex xhigh] 平级审计 #2：复核高并发回滚与边界性能…", "dim");
      later(pF || live[0], () => {
        if (pF) { pF.busy = false; appendLine(pF, "$ harbor board agree @all \"E2E 集成测试 86/86 全绿，零回归\"", "ok"); }
        if (pG) { pG.busy = false; appendLine(pG, "$ harbor board agree @H-aud2 \"幂等键与字典序加锁无资金竞态，审计 #1 通过\"", "ok"); }
        if (pH) { pH.busy = false; appendLine(pH, "$ harbor board agree @A-lead \"性能压测与回滚路径已验证，双平级审计 2/2 全票通过\"", "ok"); }
        m.status = "approved";
        m.round = 3;
        m.stepIdx = 4;
        m.messages.push({ id: nid("m"), time: now(), from: "@F-qa", fromCli: pF?.agent.cliLabel || "Gemini", to: "@all", kind: "agree", tag: "测试通过 ✓", text: "跨仓 E2E 集成测试 86/86 全绿（含并发支付回调压测）。", refs: ["e2e-report.md"] });
        m.messages.push({ id: nid("m"), time: now(), from: "@G-aud1 & @H-aud2", fromCli: "双平级独立审计", to: "@A-lead", kind: "agree", tag: "双审全票通过 ✓", text: "@G-aud1（资金幂等安全）与 @H-aud2（并发锁性能与回滚）独立核查并互认，双平级审计 2/2 全票通过，通知 @A-lead 合入。", refs: ["commit e77c09"] });
        notify({ kind: "ok", title: "8 人编队交付通过", body: "@E-bak 替补破局 + @F-qa 测试全绿 + @G-aud1/@H-aud2 双平级审计全票通过", tabId: tab.id });
        meshSyncUI(tab);
      }, 1500);
      return;
    }
  }

  if (m.mode === "peer") {
    const p0 = live[0], p1 = live[1] || live[0], p2 = live[2] || live[live.length - 1];
    const a0 = ensurePaneAgent(p0, 0), a1 = ensurePaneAgent(p1, 1), a2 = ensurePaneAgent(p2, 2);
    if (m.stepIdx === 0) {
      m.pending = {};
      m.status = "discussing";
      [p0, p1, p2].forEach((p) => { if (p) p.busy = true; });
      meshSyncUI(tab);
      appendLine(p0, `[PTY 第 1 轮盲发提案] 独立分析 ${a0.cwd} 并提交架构立场（防从众）`, "dim");
      if (p1 !== p0) appendLine(p1, `[PTY 第 1 轮盲发提案] 独立分析 ${a1.cwd} 延迟与依赖成本…`, "dim");
      if (p2 !== p0 && p2 !== p1) appendLine(p2, `[PTY 第 1 轮盲发提案] 独立审计重放攻击与时钟偏移边界…`, "dim");
      later(p0, () => {
        [p0, p1, p2].forEach((p) => { if (p) p.busy = false; });
        m.round = 1;
        m.stepIdx = 1;
        const t0 = "方案 A：Access Token 15m + Refresh 轮换，吊销列表放 Redis，多节点网关零状态即时吊销。";
        const t1 = "方案 B：沿用现有 DB 的 token_family 版本号 + 本地 LRU 热点缓存，零新中间件且 P99 < 1.2ms。";
        const t2 = "安全底线：必须用 DB CAS 原子轮换 + 30s clockSkew；若用方案 B 需评估多节点吊销窗口（标记 blocker）。";
        appendLine(p0, `$ harbor board post --round 1 --kind propose "${t0}"`, "ok");
        if (p1 !== p0) appendLine(p1, `$ harbor board post --round 1 --kind propose "${t1}"`, "ok");
        if (p2 !== p0 && p2 !== p1) appendLine(p2, `$ harbor board post --round 1 --kind propose "${t2}"`, "cyan");
        m.messages.push(
          { id: nid("m"), time: now(), from: `@${a0.id}`, fromCli: a0.cliLabel, to: "@all", kind: "note", tag: "第 1 轮 · 方案 A", text: t0, refs: ["api-gateway/auth.ts"] },
          { id: nid("m"), time: now(), from: `@${a1.id}`, fromCli: a1.cliLabel, to: "@all", kind: "note", tag: "第 1 轮 · 方案 B", text: t1, refs: ["auth-service/jwt.ts"] },
          { id: nid("m"), time: now(), from: `@${a2.id}`, fromCli: a2.cliLabel, to: "@all", kind: "note", tag: "第 1 轮 · 安全底线", text: t2, refs: ["jwt.ts:84"] },
        );
        [p0, p1, p2].forEach((p) => { if (p) m.pending[p.id] = { label: "第 2 轮交锋", kind: "peer" }; });
        meshSyncUI(tab);
        if (m.autoWake) later(p0, () => runMeshDemoStep(tab), 750);
      }, 1150);
      return;
    }
    if (m.stepIdx === 1) {
      m.pending = {};
      [p0, p1, p2].forEach((p) => { if (p) p.busy = true; });
      meshSyncUI(tab);
      appendLine(p0, `[PTY 第 2 轮收敛] 阅读全员第 1 轮提案，按 blocker/nit 规则聚焦分歧…`, "dim");
      if (p1 !== p0) appendLine(p1, `[PTY 第 2 轮收敛] 针对方案 A 运维依赖给出 blocker 评估…`, "dim");
      if (p2 !== p0 && p2 !== p1) appendLine(p2, `[PTY 第 2 轮收敛] 汇总安全共识与未决业务取舍…`, "dim");
      later(p0, () => {
        [p0, p1, p2].forEach((p) => { if (p) p.busy = false; });
        m.round = 2;
        m.stepIdx = 2;
        m.status = "deadlock";
        m.autoWake = false;
        const c0 = "反对方案 B（blocker）：未来水平扩容多节点时，本地 LRU 存在 15~30s 吊销窗口，坚持方案 A。";
        const c1 = "反对方案 A（blocker）：为单次鉴权引入 Redis 违背零新中间件约束并增加运维故障面，坚持方案 B。";
        const c2 = "双方均已认同「15m Token + CAS + 30s clockSkew」，剩余分歧属「多机即时吊销 vs 零新依赖」业务取舍，建议熔断由人类拍板。";
        appendLine(p0, `$ harbor board counter --round 2 --blocker "多节点本地缓存窗口" "${c0}"`, "yellow");
        if (p1 !== p0) appendLine(p1, `$ harbor board counter --round 2 --blocker "违背零新中间件" "${c1}"`, "yellow");
        if (p2 !== p0 && p2 !== p1) appendLine(p2, `$ harbor board post --round 2 --kind note "${c2}"`, "cyan");
        m.messages.push(
          { id: nid("m"), time: now(), from: `@${a0.id}`, fromCli: a0.cliLabel, to: `@${a1.id}`, kind: "reject", tag: "第 2 轮 · Blocker", text: c0 },
          { id: nid("m"), time: now(), from: `@${a1.id}`, fromCli: a1.cliLabel, to: `@${a0.id}`, kind: "reject", tag: "第 2 轮 · Blocker", text: c1 },
          { id: nid("m"), time: now(), from: `@${a2.id}`, fromCli: a2.cliLabel, to: "@all", kind: "note", tag: "第 2 轮 · 分歧总结", text: c2 },
        );
        m.deadlock = {
          agreed: "Access Token 15m + 数据库 CAS 原子轮换 + 30s clockSkew",
          majorityPlan: "planB",
          voteSplit: "2:1",
          criticalVeto: false,
          minorityWho: `@${a0.id}`,
          minorityDissent: "多节点水平扩容时本地 LRU 存在 15~30s 吊销窗口，后续扩容需替换为共享吊销存储",
          options: [
            { id: "planA", title: "方案 A：Redis 集中吊销表", who: `@${a0.id}`, tradeoff: "优：多节点实时失效 / 代价：新增 Redis 运维与跨机 RT" },
            { id: "planB", title: "方案 B：DB 版本号 + 本地 LRU", who: `@${a1.id} · @${a2.id}`, tradeoff: "优：零新中间件 P99<1.2ms / 代价：多机秒级窗口" },
          ],
        };
        notify({ kind: "err", title: `平级讨论僵持熔断 (${m.round}/${m.maxRounds} 轮)`, body: "方案 A/B 触及业务权衡，已暂停自动唤醒，请在右侧协作板对比拍板", tabId: tab.id });
        meshSyncUI(tab);
      }, 1250);
      return;
    }
    if (m.stepIdx >= 2) {
      m.pending = {};
      [p0, p1, p2].forEach((p) => { if (p) p.busy = true; });
      meshSyncUI(tab);
      appendLine(p0, `[PTY 第 ${m.round + 1} 轮] 读取人类补充约束，重新评估多节点 blocker…`, "dim");
      later(p0, () => {
        [p0, p1, p2].forEach((p) => { if (p) p.busy = false; });
        m.round = Math.max(m.round + 1, 3);
        m.stepIdx = 3;
        m.status = "consensus";
        m.deadlock = null;
        const names = [a0, a1, a2].map((a) => `@${a.id}`).join("、");
        const txt = `收到人类单机约束后，@${a0.id} 撤销多节点 blocker！全员（${names}）0 Blocker 一致同意采纳「方案 B + CAS + 30s clockSkew」，已写入 PLAN.md。`;
        appendLine(p0, `$ harbor board agree --plan B --write PLAN.md  # 撤销多节点 blocker，一致采纳方案 B`, "ok", { mdLinks: true });
        if (p1 !== p0) appendLine(p1, `$ harbor board agree --plan B  # 零中间件方案 B 落地`, "ok");
        if (p2 !== p0 && p2 !== p1) appendLine(p2, `$ harbor board agree --plan B  # CAS + 30s clockSkew 验收通过`, "ok");
        m.messages.push({ id: nid("m"), time: now(), from: names, fromCli: "全员 0 Blocker", to: "@all", kind: "agree", tag: "达成共识 ✓", text: txt, refs: ["PLAN.md"] });
        notify({ kind: "ok", title: "多 Agent 平级讨论达成共识", body: `补充约束后 3/3 全员收敛至方案 B，已写入 PLAN.md`, tabId: tab.id });
        meshSyncUI(tab);
      }, 1150);
      return;
    }
  } else {
    // Audit & Rework mode (dynamic N panes, finds lead/coder/auditor by stance or fallback)
    const pLead = live.find((p, i) => ensurePaneAgent(p, i).stance === "lead") || live[0];
    const pCoder = live.find((p, i) => ensurePaneAgent(p, i).stance === "coder") || live[1] || live[0];
    const pAudit = live.find((p, i) => ensurePaneAgent(p, i).stance === "auditor") || live[2] || live[live.length - 1];
    const aLead = ensurePaneAgent(pLead, 0), aCoder = ensurePaneAgent(pCoder, 1), aAudit = ensurePaneAgent(pAudit, 2);

    if (m.stepIdx === 0) {
      m.pending = {};
      m.stepIdx = 1;
      const txt = `已按 PLAN.md 拆解 T-12 契约，交 @${aCoder.id} 在 ${aCoder.cwd} 实现，完成后由 @${aAudit.id} 独立审计。`;
      appendLine(pLead, `$ harbor board post @${aCoder.id} --ref PLAN.md "${txt}"`, "ok", { mdLinks: true });
      m.messages.push({ id: nid("m"), time: now(), from: `@${aLead.id}`, fromCli: aLead.cliLabel, to: `@${aCoder.id}`, kind: "note", tag: "派发任务", text: txt, refs: ["PLAN.md"] });
      m.pending[pCoder.id] = { label: "唤醒实现", kind: "audit" };
      meshSyncUI(tab);
      if (m.autoWake) later(pCoder, () => runMeshDemoStep(tab), 650);
      return;
    }
    if (m.stepIdx === 1) {
      delete m.pending[pCoder.id];
      pCoder.busy = true;
      meshSyncUI(tab);
      appendLine(pCoder, `[PTY 短唤醒] 请阅读 /tmp/harbor-board/task-T12.md 并按 PLAN.md 实现`, "dim");
      later(pCoder, () => appendLine(pCoder, `[${aCoder.cliLabel}] 修改 src/auth/jwt.ts (+98/-12), middleware.ts (+44/-6)`, "dim"), 550);
      later(pCoder, () => {
        pCoder.busy = false;
        pCoder.blocked = true;
        appendLine(pCoder, `? Allow Codex to run: git commit -m "feat: refresh token rotation" (y/N) `, "red");
        meshSyncUI(tab);
      }, 1150);
      return;
    }
    if (m.stepIdx === 2) {
      delete m.pending[pAudit.id];
      pAudit.busy = true;
      meshSyncUI(tab);
      appendLine(pAudit, `[PTY 短唤醒] 请只读审计 commit a9c31f2 Diff 并将结论写入讨论板`, "dim");
      later(pAudit, () => appendLine(pAudit, `✖ [高危] src/auth/jwt.ts:84 — 轮换未吊销旧 token family`, "red"), 600);
      later(pAudit, () => {
        pAudit.busy = false;
        m.round = 1;
        m.stepIdx = 3;
        m.status = "rejected";
        const txt = `审计不通过（打回 #1/${m.maxRounds}）：① jwt.ts:84 [高危] 轮换未吊销旧 token family；② middleware.ts:41 [中危] 缺少 30s clockSkew。请 @${aCoder.id} 定点返工。`;
        appendLine(pAudit, `$ harbor board reject @${aCoder.id} --round 1 "${txt}"`, "red");
        m.messages.push({ id: nid("m"), time: now(), from: `@${aAudit.id}`, fromCli: aAudit.cliLabel, to: `@${aCoder.id}`, kind: "reject", tag: `打回 #1/${m.maxRounds}`, text: txt, refs: ["src/auth/jwt.ts:84", "src/auth/middleware.ts:41"] });
        m.pending[pCoder.id] = { label: "唤醒返工 #1", kind: "audit" };
        meshSyncUI(tab);
        if (m.autoWake) later(pCoder, () => runMeshDemoStep(tab), 750);
      }, 1550);
      return;
    }
    if (m.stepIdx === 3) {
      delete m.pending[pCoder.id];
      pCoder.busy = true;
      meshSyncUI(tab);
      appendLine(pCoder, `[PTY 短唤醒] 收到 @${aAudit.id} 打回单 /tmp/harbor-board/review-1.md，请定点返工`, "yellow");
      later(pCoder, () => appendLine(pCoder, `✔ 修复 jwt.ts:84 & middleware.ts:41 · npm test: 42 passed`, "ok"), 750);
      later(pCoder, () => {
        pCoder.busy = false;
        m.stepIdx = 4;
        m.status = "discussing";
        const txt = `已针对两项问题完成返工（commit f41b8d0，+38/-6，42 项单测全绿），请 @${aAudit.id} 复审。`;
        appendLine(pCoder, `$ harbor board post @${aAudit.id} "${txt}"`, "ok");
        m.messages.push({ id: nid("m"), time: now(), from: `@${aCoder.id}`, fromCli: aCoder.cliLabel, to: `@${aAudit.id}`, kind: "note", tag: "返工提交", text: txt, refs: ["commit f41b8d0"] });
        m.pending[pAudit.id] = { label: "唤醒复审", kind: "audit" };
        meshSyncUI(tab);
        if (m.autoWake) later(pAudit, () => runMeshDemoStep(tab), 700);
      }, 1500);
      return;
    }
    if (m.stepIdx >= 4) {
      delete m.pending[pAudit.id];
      pAudit.busy = true;
      meshSyncUI(tab);
      later(pAudit, () => {
        pAudit.busy = false;
        m.status = "approved";
        m.stepIdx = 5;
        const txt = `复审通过（APPROVE）：旧 family 吊销与 30s clockSkew 均已验证，通知 @${aLead.id} 验收合并。`;
        appendLine(pAudit, `$ harbor board agree @${aLead.id} "${txt}"`, "ok");
        appendLine(pLead, `[Harbor PTY 通知] ✔ @${aAudit.id} 已复审通过 commit f41b8d0，可合入主干。`, "ok");
        m.messages.push({ id: nid("m"), time: now(), from: `@${aAudit.id}`, fromCli: aAudit.cliLabel, to: `@${aLead.id}`, kind: "agree", tag: "复审通过 ✓", text: txt, refs: ["commit f41b8d0"] });
        notify({ kind: "ok", title: "多 Agent 审计通过", body: `@${aAudit.id} 复审通过 @${aCoder.id} 返工提交，已通知 @${aLead.id}`, tabId: tab.id });
        meshSyncUI(tab);
      }, 1100);
    }
  }
}

function ensureWorkflowGroups(tab) {
  const m = ensureWorkspaceMesh(tab);
  m.lanes = m.lanes || [];
  if (!m.lanes.length) {
    const liveIds = (tab.panes || [])
      .filter((p) => !p.picking && !(p.agent && p.agent.standby) && p.agent)
      .map((p) => p.agent.id);
    const defaultName = m.mode === "peer" ? "平级讨论" : "协作组";
    m.lanes.push({ id: nid("ln"), name: defaultName, relation: "debate", handoff: "", rejectTo: "", memberIds: liveIds });
  }
  return m.lanes;
}

function syncAgentDraftFromDOM() {
  if (!_agentDraft || !_agentDraft.draft) return;
  const d = _agentDraft.draft;
  const hostEl = $("#maHost");
  if (hostEl) d.hostId = hostEl.value;
  const cwdEl = $("#maCwd");
  if (cwdEl) d.cwd = cwdEl.value.trim();
  const plEl = $("#maPlacement");
  if (plEl) {
    const val = plEl.value || "";
    if (val.startsWith("sb:")) {
      d.standbyEnabled = true;
      d.standbyFor = val.slice(3);
    } else if (val.startsWith("ln:")) {
      d.standbyEnabled = false;
      d.standbyFor = "";
      d.laneId = val.slice(3);
    }
  }
  const idEl = $("#maId");
  if (idEl) { d.id = idEl.value.trim().replace(/^@+/, ""); if (idEl.dataset.userEdited) d.idEdited = true; }
  const roleEl = $("#maRoleTitle");
  if (roleEl) { d.roleTitle = roleEl.value.trim(); if (roleEl.dataset.userEdited) d.roleEdited = true; }
  const stanceEl = $("#maStance");
  if (stanceEl) d.stance = stanceEl.value;
  const customBinEl = $("#maCustomBin");
  if (customBinEl) d.customBin = customBinEl.value.trim();
  const promptEl = $("#maPrompt");
  if (promptEl) { d.prompt = promptEl.value.trim(); if (promptEl.dataset.userEdited) d.promptEdited = true; }
  const advEl = $("#maAdvDetails");
  if (advEl) _agentDraft.advOpen = !!advEl.open;
}

function makeFreshDraft(tab, laneId, standbyFor = "") {
  const liveCount = tab.panes.filter((x) => !x.picking).length;
  const nextEng = CLI_ENGINES[liveCount % CLI_ENGINES.length];
  const { modelName, effort } = splitModelEffort(nextEng.defaultModel, nextEng.id);
  const primary = standbyFor ? tab.panes.find((x) => x.agent && x.agent.id === standbyFor) : null;
  const stance = primary?.agent?.stance || "peer";
  const def = STANCE_DEFAULTS[stance] || STANCE_DEFAULTS.peer;
  return {
    id: standbyFor ? `${nextEng.id}-bak` : `${nextEng.id}-${liveCount + 1}`,
    engine: nextEng.id,
    modelName,
    effort,
    model: formatModelEffort(modelName, effort),
    stance,
    standbyFor,
    standbyEnabled: !!standbyFor,
    roleTitle: standbyFor ? `${standbyFor} 替补` : def.roleTitle,
    hostId: "local",
    cwd: primary?.agent?.cwd || "~/repos/project",
    prompt: def.prompt,
    customBin: "",
    laneId: laneId || "",
    idEdited: false,
    roleEdited: false,
    promptEdited: false,
  };
}

function makeEditDraft(tab, paneIdx) {
  const p = tab.panes[paneIdx];
  const ag = ensurePaneAgent(p, paneIdx);
  const { modelName, effort } = splitModelEffort(ag.model, ag.engine);
  const ownerLane = (tab.mesh?.lanes || []).find((l) => (l.memberIds || []).includes(ag.id));
  const primaryLane = ag.standbyFor ? (tab.mesh?.lanes || []).find((l) => (l.memberIds || []).includes(ag.standbyFor)) : null;
  return {
    id: ag.id,
    engine: ag.engine,
    modelName,
    effort,
    model: formatModelEffort(modelName, effort),
    stance: ag.stance || "peer",
    standbyFor: ag.standbyFor || "",
    standbyEnabled: !!(ag.standby && ag.standbyFor),
    roleTitle: ag.roleTitle || "",
    hostId: p.local ? "local" : (p.host?.id || "local"),
    cwd: ag.cwd || "~/repos/project",
    prompt: ag.prompt || "",
    customBin: ag.customBin || "",
    laneId: (ownerLane || primaryLane)?.id || "",
    idEdited: true,
    roleEdited: true,
    promptEdited: true,
  };
}

function renderModelCascadeHTML(d, isOpen) {
  const models = modelsForEngine(d.engine);
  if (!models.includes(d.modelName)) models.unshift(d.modelName);
  return `<div>
    <button type="button" class="model-trigger ${isOpen ? "open" : ""}" data-model-trigger onclick="A.wfgToggleModelMenu()">
      <span class="model-trigger-l"><b>${esc(d.modelName)}</b><span class="model-effort-pill">${esc(effortLabel(d.effort))}</span></span>
      ${I("chevDown", "sm")}
    </button>
    ${isOpen ? `<div class="model-cascade" data-model-cascade>
      <div class="mp-col">
        <div class="mp-col-title">Model（支持自定义）</div>
        ${models.map((mName) => `<button type="button" class="mp-opt ${d.modelName === mName ? "active" : ""}" data-pick-model="${esc(mName)}" onclick="A.wfgPickModel('${esc(mName)}')">
          <span class="mp-opt-name">${esc(mName)}</span>
          ${d.modelName === mName ? I("chev", "sm") : ""}
        </button>`).join("")}
        <div class="mp-add-row">
          <input id="mpCustomModel" type="text" placeholder="自定义模型名…" onkeydown="if(event.key==='Enter'){event.preventDefault();A.wfgAddCustomModel()}">
          <button type="button" onclick="A.wfgAddCustomModel()">+ 添加</button>
        </div>
      </div>
      <div class="mp-col efforts">
        <div class="mp-col-title">Thinking effort</div>
        ${THINKING_EFFORTS.map((ef) => `<button type="button" class="mp-opt ${d.effort === ef.id ? "active" : ""}" data-pick-effort="${ef.id}" onclick="A.wfgPickEffort('${ef.id}')">
          <span>${esc(ef.label)}</span>
          ${d.effort === ef.id ? I("check", "sm") : ""}
        </button>`).join("")}
      </div>
    </div>` : ""}
  </div>`;
}

function drawAgentConfigModal() {
  const ed = _agentDraft;
  if (!ed || !ed.draft) return;
  const tab = tabById(ed.tid);
  if (!tab || tab.type !== "workspace") return;
  const lanes = ensureWorkflowGroups(tab);
  const d = ed.draft;
  const isAdd = ed.paneIdx === null;
  const editPane = isAdd ? null : tab.panes[ed.paneIdx];
  const isEditingStandby = !!(editPane && editPane.agent && editPane.agent.standby);
  const sshHosts = S.hosts.filter((h) => h.type === "ssh");
  const primaryCandidates = tab.panes.filter((x) => !x.picking && x !== editPane && !(x.agent && x.agent.standby));
  const placementVal = d.standbyEnabled && d.standbyFor ? `sb:${d.standbyFor}` : `ln:${d.laneId || (lanes[0] ? lanes[0].id : "")}`;

  modal(`<div class="modal compact"><div class="modal-head"><h3>${I("nodes", "sm")} ${isAdd ? "添加 Agent" : `编辑 · @${esc(d.id)}`}</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
    <div class="modal-body">
      <div class="field">
        <label>CLI 工具</label>
        <div class="cli-pick-row">
          ${CLI_ENGINES.map((e) => `<button class="cli-pick ${d.engine === e.id ? "active" : ""}" type="button" data-cli-pick="${e.id}" onclick="A.agentPickEngine('${e.id}')">${esc(e.name.replace(" CLI", ""))}</button>`).join("")}
        </div>
      </div>
      ${d.engine === "custom" ? `<div class="field">
        <label>自定义 CLI 启动命令与参数</label>
        <input id="maCustomBin" type="text" value="${esc(d.customBin || "")}" placeholder="例如：aider --model sonnet 或 opencode --agent backend" oninput="A.meshPreviewCmd('${ed.tid}')">
      </div>` : `<div class="field">
        <label>模型与思考等级</label>
        ${renderModelCascadeHTML(d, ed.modelMenuOpen)}
      </div>`}
      <div class="field-row">
        <div class="field" style="flex:.9"><label>运行主机</label><select id="maHost" onchange="A.meshPreviewCmd('${ed.tid}')">
          <option value="local" ${d.hostId === "local" ? "selected" : ""}>Local 本机</option>
          ${sshHosts.map((h) => `<option value="${h.id}" ${d.hostId === h.id ? "selected" : ""}>SSH · ${esc(h.name)}</option>`).join("")}
        </select></div>
        <div class="field" style="flex:1.3"><label>工作目录</label><input id="maCwd" type="text" value="${esc(d.cwd)}" placeholder="~/repos/project" oninput="A.agentSimpleField('cwd',this.value)"></div>
      </div>
      <div class="field">
        <label>加入位置（放入流程阶段为主角色，或选替补待命）</label>
        <select id="maPlacement" onchange="A.agentPlacementChange(this.value)">
          <optgroup label="主角色 · 放入流程阶段">
            ${lanes.map((l, li) => `<option value="ln:${esc(l.id)}" ${placementVal === `ln:${l.id}` ? "selected" : ""}>第 ${li + 1} 阶段 · ${esc(l.name)}${l.relation === "debate" ? "（平级互辩）" : ""}</option>`).join("")}
          </optgroup>
          ${primaryCandidates.length ? `<optgroup label="替补待命 · 不占屏与额度">
            ${primaryCandidates.map((x, idx) => { const xa = ensurePaneAgent(x, idx); return `<option value="sb:${esc(xa.id)}" ${placementVal === `sb:${xa.id}` ? "selected" : ""}>作为 @${esc(xa.id)} 的替补</option>`; }).join("")}
          </optgroup>` : ""}
        </select>
      </div>
      <details class="modal-adv" id="maAdvDetails" ${ed.advOpen ? "open" : ""}>
        <summary><span class="adv-left">${I("sliders", "sm")} 高级设置</span><span class="adv-meta">@${esc(d.id)} · ${esc(d.roleTitle)} ${I("chevDown", "sm")}</span></summary>
        <div class="modal-adv-body">
          <div class="field-row">
            <div class="field"><label>@别名</label><input id="maId" type="text" value="${esc(d.id)}" placeholder="例如 claude-dev" oninput="this.dataset.userEdited='1';A.meshPreviewCmd('${ed.tid}')"></div>
            <div class="field"><label>协作定位</label><select id="maStance" onchange="A.meshStanceChange('${ed.tid}')">
              <option value="peer" ${d.stance === "peer" ? "selected" : ""}>平级讨论</option>
              <option value="lead" ${d.stance === "lead" ? "selected" : ""}>需求拆解</option>
              <option value="coder" ${d.stance === "coder" ? "selected" : ""}>实现返工</option>
              <option value="qa" ${d.stance === "qa" ? "selected" : ""}>测试 QA</option>
              <option value="auditor" ${d.stance === "auditor" ? "selected" : ""}>独立审计</option>
            </select></div>
          </div>
          <div class="field"><label>角色名</label><input id="maRoleTitle" type="text" value="${esc(d.roleTitle || "")}" oninput="this.dataset.userEdited='1';A.meshPreviewCmd('${ed.tid}')"></div>
          <div class="field"><label style="display:flex;align-items:center;justify-content:space-between"><span>角色约定</span><button class="btn sm ghost" type="button" style="padding:1px 6px;font-size:11px" onclick="A.meshStanceChange('${ed.tid}',true)">恢复默认</button></label><textarea id="maPrompt" rows="2" oninput="this.dataset.userEdited='1';A.meshPreviewCmd('${ed.tid}')">${esc(d.prompt || "")}</textarea></div>
          <div class="cli-cmd-preview" id="maCmdPrev">${esc(buildCliLaunchCmd({ ...d, model: formatModelEffort(d.modelName, d.effort), bridge: d.hostId === "local" ? "local" : "ssh-r" }, ed.tid))}</div>
        </div>
      </details>
    </div>
    <div class="modal-foot">
      ${!isAdd && editPane ? `<button class="btn danger" type="button" onclick="A.closeModal();A.meshDeleteAgent('${ed.tid}','${editPane.id}')">删除</button>` : ""}
      ${isEditingStandby && editPane ? `<button class="btn" type="button" data-promote-btn onclick="A.closeModal();A.meshPromoteStandby('${ed.tid}','${editPane.id}')">转为主角色</button>` : ""}
      ${!isAdd ? '<span class="spacer"></span>' : ""}
      <button class="btn" type="button" onclick="A.closeModal()">取消</button>
      <button class="btn primary" type="button" onclick="A.meshCommitAgent('${ed.tid}',${isAdd ? "null" : ed.paneIdx})">${isAdd ? "添加并启动" : "保存"}</button>
    </div></div>`);
}

function renderAgentConfigModal(tid, paneIdx = null, prefillLaneId = null) {
  const tab = tabById(tid);
  if (!tab || tab.type !== "workspace") return;
  const lanes = ensureWorkflowGroups(tab);
  if (paneIdx === null) {
    const targetLane = prefillLaneId || (lanes[0] ? lanes[0].id : "");
    _agentDraft = { tid, paneIdx: null, modelMenuOpen: false, advOpen: false, draft: makeFreshDraft(tab, targetLane, "") };
  } else {
    _agentDraft = { tid, paneIdx, modelMenuOpen: false, advOpen: false, draft: makeEditDraft(tab, paneIdx) };
  }
  drawAgentConfigModal();
}

Object.assign(window.A, {
  /* FR-22 Markdown Preview */
  openMdDrawer(sessId) {
    const sess = findSess(sessId);
    if (!sess || !sess.mdOffer) return;
    S.mdDrawer = { tabId: sess.tabId, sessId: sess.id, title: sess.mdOffer.title, raw: sess.mdOffer.raw, mode: "render", pinned: !!S.mdPinned };
    const tab = tabById(sess.tabId);
    if (tab) mountMdDrawerInPlace(tab); else render();
  },
  openMdFile(sessId, fname) {
    const sess = findSess(sessId);
    if (!sess) return;
    const raw = DEMO_MD_FILES[fname] || `# ${fname}\n\n> 通过 Harbor SFTP/本地通道只读拉取预览。\n`;
    sess.mdOffer = { title: fname, raw, dismissed: false };
    S.mdDrawer = { tabId: sess.tabId, sessId: sess.id, title: fname, raw, mode: "render", pinned: !!S.mdPinned };
    syncMdOverlay(sess);
    const tab = tabById(sess.tabId);
    if (tab) mountMdDrawerInPlace(tab); else render();
  },
  dismissMdPill(sessId) {
    const sess = findSess(sessId);
    if (!sess || !sess.mdOffer) return;
    sess.mdOffer.dismissed = true;
    syncMdOverlay(sess);
  },
  toggleMdPin() {
    if (!S.mdDrawer) return;
    S.mdDrawer.pinned = !S.mdDrawer.pinned;
    S.mdPinned = S.mdDrawer.pinned;
    const tab = tabById(S.mdDrawer.tabId);
    if (tab) mountMdDrawerInPlace(tab); else render();
  },
  setMdDrawerMode(mode) {
    if (!S.mdDrawer) return;
    S.mdDrawer.mode = mode;
    const tab = tabById(S.mdDrawer.tabId);
    if (tab) mountMdDrawerInPlace(tab); else render();
  },
  closeMdDrawer() {
    if (!S.mdDrawer) return;
    const tid = S.mdDrawer.tabId;
    S.mdDrawer = null;
    const tab = tabById(tid);
    if (tab) mountMdDrawerInPlace(tab); else document.querySelector("[data-md-drawer]")?.remove();
    focusTerminal();
  },
  copyMdCode(idx, btn) {
    const txt = _mdCodeSnippets[idx] || "";
    try { navigator.clipboard?.writeText(txt); } catch {}
    if (btn) { btn.textContent = "已复制 ✓"; setTimeout(() => (btn.textContent = "复制"), 1400); }
  },
  copyMdRaw(btn) {
    if (!S.mdDrawer) return;
    try { navigator.clipboard?.writeText(S.mdDrawer.raw); } catch {}
    if (btn) { const orig = btn.innerHTML; btn.textContent = "已复制 ✓"; setTimeout(() => (btn.innerHTML = orig), 1400); }
  },

  /* FR-23 Workspace Multi-Agent Collaboration */
  openAgentWorkspaceModal,
  openAgentWorkspace,
  toggleWorkspaceMesh(tid) {
    const tab = tabById(tid);
    if (!tab || tab.type !== "workspace") return;
    const m = ensureWorkspaceMesh(tab);
    m.enabled = !m.enabled;
    if (m.enabled) {
      tab.panes.forEach((p, i) => { if (!p.picking) ensurePaneAgent(p, i); });
      const cur = tab.panes[tab.focused] || tab.panes.find((p) => !p.picking);
      m.openPaneIds = cur ? [cur.id] : [];
      if (!m.messages.length) {
        m.messages.push({ id: nid("m"), time: now(), from: "Harbor", fromCli: "内置讨论板", to: "@all", kind: "human", tag: "已就绪", text: "已开启左侧编队树与共享协作板：点选成员全宽切屏，Hover 可一键双屏对照。" });
      }
      rebuildWorkspaceVisibleLayout(tab);
    } else {
      tab.layout = buildBalancedSplitLayout(tab.panes.filter((p) => p.picking || !(p.agent && p.agent.standby)));
    }
    render();
  },
  meshSwitchMode(tid, mode) {
    const tab = tabById(tid);
    if (!tab || tab.type !== "workspace") return;
    tab.panes.forEach((p) => { p.timers.forEach(clearTimeout); p.timers = []; p.busy = false; });
    initMeshPreset(tab, mode);
    render();
  },
  meshToggleAuto(tid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    tab.mesh.autoWake = !tab.mesh.autoWake;
    render();
  },
  meshToggleBoard(tid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    if (tab.mesh.viewMode === "canvas") {
      tab.mesh.viewMode = "terminal";
      tab.mesh.boardOpen = true;
      closeWfCardPop();
      meshSyncUI(tab);
      return;
    }
    tab.mesh.boardOpen = !tab.mesh.boardOpen;
    mountBoardDrawerInPlace(tab);
  },
  meshOpenBoard(tid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    tab.mesh.boardOpen = true;
    mountBoardDrawerInPlace(tab);
  },
  meshToggleBoardPin(tid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    tab.mesh.boardPinned = !tab.mesh.boardPinned;
    mountBoardDrawerInPlace(tab);
  },
  meshStep(tid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    runMeshDemoStep(tab, null);
  },
  meshWakePane(tid, paneIdx) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    tab.focused = paneIdx;
    runMeshDemoStep(tab, paneIdx);
  },
  meshToggleSidebar(tid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    tab.mesh.sidebarCollapsed = !tab.mesh.sidebarCollapsed;
    meshSyncUI(tab);
  },
  meshToggleGroup(tid, gid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    tab.mesh.collapsedGroups = tab.mesh.collapsedGroups || {};
    tab.mesh.collapsedGroups[gid] = !tab.mesh.collapsedGroups[gid];
    meshSyncUI(tab);
  },
  meshSelectPane(tid, paneId, ev = null) {
    if (_treeDragSuppress) return;
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    closeWfCardPop();
    const wasCanvas = tab.mesh.viewMode === "canvas";
    tab.mesh.viewMode = "terminal";
    if (!wasCanvas && ev && (ev.metaKey || ev.ctrlKey)) {
      A.meshToggleSplitPane(tid, paneId);
      return;
    }
    const p = tab.panes.find((x) => x.id === paneId);
    if (!p) return;
    const curIds = splitTreeIds(tab.layout);
    if (!wasCanvas && curIds.includes(paneId) && curIds.length > 1) {
      tab.focused = tab.panes.indexOf(p);
      meshSyncUI(tab);
      focusTerminal();
      return;
    }
    tab.mesh.openPaneIds = [paneId];
    tab.layout = { type: "leaf", paneId };
    tab.focused = tab.panes.indexOf(p);
    meshSyncUI(tab);
    focusTerminal();
  },
  meshToggleSplitPane(tid, paneId) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const p = tab.panes.find((x) => x.id === paneId);
    if (!p) return;
    const m = tab.mesh;
    const curIds = splitTreeIds(tab.layout);
    if (curIds.includes(paneId)) {
      A.meshMinimizePane(tid, paneId);
      return;
    }
    if (!tab.layout || !curIds.length) {
      tab.layout = { type: "leaf", paneId };
      m.openPaneIds = [paneId];
    } else {
      const focusedPane = tab.panes[tab.focused];
      const anchorId = (focusedPane && curIds.includes(focusedPane.id)) ? focusedPane.id : curIds[curIds.length - 1];
      const dir = (m.boardOpen && m.boardPinned) ? "v" : "h";
      tab.layout = splitTreeInsert(tab.layout, anchorId, dir, paneId, false);
      m.openPaneIds = splitTreeIds(tab.layout);
    }
    tab.focused = tab.panes.indexOf(p);
    meshSyncUI(tab);
    focusTerminal();
  },
  meshDropPane(tid, srcPaneId, targetPaneId, zone) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const srcPane = tab.panes.find((x) => x.id === srcPaneId);
    if (!srcPane) return;
    const m = tab.mesh;
    const curIds = splitTreeIds(tab.layout);
    const agName = srcPane.agent ? `@${srcPane.agent.id}` : "成员";

    if (zone === "empty" || !tab.layout || !targetPaneId) {
      tab.layout = { type: "leaf", paneId: srcPaneId };
      m.openPaneIds = [srcPaneId];
      tab.focused = tab.panes.indexOf(srcPane);
      meshSyncUI(tab);
      focusTerminal();
      toastInfo(`已展开 ${agName} 终端`);
      return;
    }
    if (curIds.includes(srcPaneId)) {
      A.movePaneInWorkspace(tid, srcPaneId, targetPaneId, zone);
      return;
    }
    if (zone === "center") {
      tab.layout = splitTreeReplace(tab.layout, targetPaneId, srcPaneId);
      m.openPaneIds = splitTreeIds(tab.layout);
      m.justMinimizedId = targetPaneId;
      setTimeout(() => { if (m.justMinimizedId === targetPaneId) m.justMinimizedId = null; }, 750);
      tab.focused = tab.panes.indexOf(srcPane);
      meshSyncUI(tab);
      focusTerminal();
      toastInfo(`已用 ${agName} 替换当前分屏（原成员已最小化到左侧）`);
      return;
    }
    const dir = (zone === "left" || zone === "right") ? "h" : "v";
    const before = (zone === "left" || zone === "top");
    tab.layout = splitTreeInsert(tab.layout, targetPaneId, dir, srcPaneId, before);
    m.openPaneIds = splitTreeIds(tab.layout);
    tab.focused = tab.panes.indexOf(srcPane);
    meshSyncUI(tab);
    focusTerminal();
    const posLabel = { left: "左侧", right: "右侧", top: "上方", bottom: "下方" }[zone] || "";
    toastInfo(`已将 ${agName} 拖入${posLabel}分屏`);
  },
  meshMinimizePane(tid, paneId) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const p = tab.panes.find((x) => x.id === paneId);
    if (!p) return;
    const m = tab.mesh;
    tab.layout = splitTreeRemove(tab.layout, paneId);
    m.openPaneIds = splitTreeIds(tab.layout);
    if (m.openPaneIds.length) {
      const nextPane = tab.panes.find((x) => x.id === m.openPaneIds[0]);
      tab.focused = nextPane ? tab.panes.indexOf(nextPane) : 0;
    } else {
      tab.focused = -1;
    }
    m.justMinimizedId = paneId;
    setTimeout(() => { if (m.justMinimizedId === paneId) m.justMinimizedId = null; }, 750);
    meshSyncUI(tab);
    if (m.openPaneIds.length) focusTerminal();
    toastInfo(`已最小化 @${p.agent?.id || "成员"} 到左侧编队树（仍在后台 PTY 运行）`);
  },
  meshDeleteAgent(tid, paneId) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const p = tab.panes.find((x) => x.id === paneId);
    if (!p) return;
    const ag = p.agent || { id: "agent", cliLabel: "CLI" };
    confirmModal(
      "退出并删除 Agent",
      `确定退出并删除 <b>@${esc(ag.id)}</b>（${esc(ag.cliLabel)}）？将终止其后台 PTY 进程并从当前编队移出。`,
      "退出并删除",
      () => A.meshConfirmDeleteAgent(tid, paneId),
    );
  },
  meshConfirmDeleteAgent(tid, paneId) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const idx = tab.panes.findIndex((x) => x.id === paneId);
    if (idx < 0) return;
    const removed = tab.panes[idx];
    const ag = removed.agent;
    const m = tab.mesh;
    (removed.timers || []).forEach(clearTimeout);
    tab.panes.splice(idx, 1);
    delete m.pending[removed.id];
    if (ag && ag.id) {
      (m.lanes || []).forEach((l) => {
        l.memberIds = (l.memberIds || []).filter((mid) => mid !== ag.id);
      });
      // Unlink any standby that was backing up the deleted agent
      tab.panes.forEach((other) => {
        if (other.agent && other.agent.standby && other.agent.standbyFor === ag.id) {
          other.agent.standby = false;
          other.agent.standbyFor = "";
          seedAgentPane(tab, other, other.agent);
        }
      });
      m.messages.push({
        id: nid("m"), time: now(), from: "Harbor", fromCli: "编队变更", to: "@all", kind: "note", tag: "成员退出",
        text: `@${ag.id}（${ag.cliLabel}）已退出 PTY 并移出当前协作编队。`,
      });
    }
    const wasOpen = splitTreeIds(tab.layout).includes(removed.id);
    tab.layout = splitTreeRemove(tab.layout, removed.id);
    m.openPaneIds = splitTreeIds(tab.layout);
    if (wasOpen && !m.openPaneIds.length) {
      const nextLive = tab.panes.find((x) => !x.picking && !(x.agent && x.agent.standby));
      if (nextLive) {
        tab.layout = { type: "leaf", paneId: nextLive.id };
        m.openPaneIds = [nextLive.id];
      }
    }
    if (m.openPaneIds.length) {
      const fp = tab.panes.find((x) => x.id === m.openPaneIds[0]);
      tab.focused = fp ? tab.panes.indexOf(fp) : 0;
    } else {
      tab.focused = -1;
    }
    meshSyncUI(tab);
    if (m.openPaneIds.length) focusTerminal();
    toastInfo(`已退出并删除 @${ag?.id || "成员"}`);
  },
  meshLaneModal(tid, laneId = null) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const m = tab.mesh;
    m.lanes = m.lanes || [];
    const laneIdx = laneId ? m.lanes.findIndex((l) => l.id === laneId) : -1;
    const lane = laneIdx >= 0 ? m.lanes[laneIdx] : null;
    const activeAgents = tab.panes.filter((p) => !p.picking && !(p.agent && p.agent.standby));
    const selSet = new Set(lane ? lane.memberIds : []);
    const rel = lane?.relation || "parallel";
    const handoff = lane?.handoff || "";
    const rejectTo = lane?.rejectTo || "";
    const otherLanes = m.lanes
      .map((l, idx) => ({ id: l.id, num: idx + 1, name: l.name }))
      .filter((x) => !lane || x.id !== lane.id);
    modal(`<div class="modal compact"><div class="modal-head"><h3>${I("nodes", "sm")} ${lane ? `编辑第 ${laneIdx + 1} 阶段 · ${esc(lane.name)}` : `新增第 ${m.lanes.length + 1} 阶段（下游）`}</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
      <div class="modal-body">
        <div class="field"><label>阶段名称</label><input id="mlName" type="text" value="${esc(lane ? lane.name : "")}" placeholder="如 需求拆解 / 并行开发 / 集成测试 / 独立审计"></div>
        <div class="field-row">
          <div class="field"><label>阶段内成员关系</label><select id="mlRel">
            <option value="parallel" ${rel === "parallel" ? "selected" : ""}>同级并行（各自独立执行）</option>
            <option value="debate" ${rel === "debate" ? "selected" : ""}>平级互辩 ↔（交叉评审/讨论）</option>
          </select></div>
          <div class="field"><label>流向下一阶段标注</label><input id="mlHandoff" type="text" value="${esc(handoff)}" placeholder="如 派发并行 / 提测 / 提审"></div>
        </div>
        ${otherLanes.length ? `<div class="field"><label>不通过打回目标（可选，常用于测试 / 审计阶段）</label><select id="mlRejectTo">
          <option value="" ${!rejectTo ? "selected" : ""}>无（按顺序向下流转）</option>
          ${otherLanes.map((o) => `<option value="${esc(o.id)}" ${rejectTo === o.id ? "selected" : ""}>↺ 不通过打回第 ${o.num} 阶段 · ${esc(o.name)}</option>`).join("")}
        </select></div>` : ""}
        <div class="field"><label>包含成员（可先留空，创建后点阶段内 + 添加）</label>
          <div class="lane-pick-grid">
            ${activeAgents.map((p, idx) => {
              const ag = ensurePaneAgent(p, idx);
              return `<label class="lane-pick-item"><input type="checkbox" name="mlMem" value="${esc(ag.id)}" ${selSet.has(ag.id) ? "checked" : ""}><b>@${esc(ag.id)}</b><small>${esc(ag.roleTitle)}</small></label>`;
            }).join("")}
          </div>
        </div>
      </div>
      <div class="modal-foot">
        ${lane ? `<button class="btn danger" type="button" onclick="A.meshDeleteLane('${tid}','${lane.id}')">删除阶段</button><span class="spacer"></span>` : ""}
        <button class="btn" type="button" onclick="A.closeModal()">取消</button>
        <button class="btn primary" type="button" onclick="A.meshSaveLane('${tid}',${lane ? `'${lane.id}'` : "null"})">${lane ? "保存修改" : "添加阶段"}</button>
      </div></div>`);
    setTimeout(() => { $("#mlName")?.focus(); }, 20);
  },
  meshSaveLane(tid, laneId = null) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const m = tab.mesh;
    m.lanes = m.lanes || [];
    m.collapsedGroups = m.collapsedGroups || {};
    const name = ($("#mlName")?.value || "").trim() || `阶段 ${m.lanes.length + 1}`;
    const relation = $("#mlRel")?.value === "debate" ? "debate" : "parallel";
    const handoff = ($("#mlHandoff")?.value || "").trim();
    const rejectTo = ($("#mlRejectTo")?.value || "").trim();
    const memberIds = [...document.querySelectorAll('input[name="mlMem"]:checked')].map((el) => el.value);
    if (laneId) {
      const lane = m.lanes.find((l) => l.id === laneId);
      if (lane) {
        lane.name = name;
        lane.relation = relation;
        lane.handoff = handoff;
        lane.rejectTo = rejectTo;
        lane.memberIds = memberIds;
      }
      m.collapsedGroups[laneId] = false;
    } else {
      const id = nid("ln");
      m.lanes.push({ id, name, relation, handoff, rejectTo, memberIds });
      m.collapsedGroups[id] = false;
    }
    closeModal();
    meshSyncUI(tab);
  },
  meshMoveLane(tid, laneId, delta) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh || !tab.mesh.lanes) return;
    const lanes = tab.mesh.lanes;
    const i = lanes.findIndex((l) => l.id === laneId);
    const j = i + delta;
    if (i < 0 || j < 0 || j >= lanes.length) return;
    [lanes[i], lanes[j]] = [lanes[j], lanes[i]];
    meshSyncUI(tab);
  },
  meshDeleteLane(tid, laneId) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const m = tab.mesh;
    m.lanes = (m.lanes || []).filter((l) => l.id !== laneId);
    m.lanes.forEach((l) => { if (l.rejectTo === laneId) l.rejectTo = ""; });
    closeModal();
    meshSyncUI(tab);
  },
  meshFocusAgent(tid, paneId) {
    A.meshSelectPane(tid, paneId);
  },
  meshSwapStandby(tid, primaryId, backupId) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const pPrimary = tab.panes.find((p) => p.agent && p.agent.id === primaryId);
    const pBackup = tab.panes.find((p) => p.agent && p.agent.id === backupId);
    if (!pPrimary || !pBackup) return;
    const m = tab.mesh;
    // Swap active / standby cleanly in-place and mirror across all custom groups
    pPrimary.agent.standby = true;
    pPrimary.agent.standbyFor = pBackup.agent.id;
    pPrimary.stalled = false;
    pPrimary.busy = false;
    pBackup.agent.standby = false;
    pBackup.agent.standbyFor = "";
    pBackup.agent.replacedId = pPrimary.agent.id;
    pBackup.agent.cwd = pPrimary.agent.cwd;
    (m.lanes || []).forEach((l) => {
      if (l.memberIds && l.memberIds.includes(primaryId)) {
        l.memberIds = l.memberIds.map((id) => (id === primaryId ? backupId : id));
      }
    });
    seedAgentPane(tab, pBackup, pBackup.agent);
    appendLine(pBackup, `[替补接棒] 已无缝继承 @${pPrimary.agent.id} 工作目录 ${pBackup.agent.cwd}、Git 分支 feat/pay-v2 与 /tmp/harbor-board/ 历史上下文`, "yellow");
    appendLine(pBackup, `$ harbor board post @all "替补 @${pBackup.agent.id}（${pBackup.agent.cliLabel}）已原位接棒 @${pPrimary.agent.id}，继续推进当前任务"`, "ok");
    m.messages.push({
      id: nid("m"), time: now(), from: `@${pBackup.agent.id}`, fromCli: `替补接棒 · ${pBackup.agent.cliLabel}`, to: "@all", kind: "human", tag: "替补接棒",
      text: `已从 @${pPrimary.agent.id} 原位接棒，继承目录 ${pBackup.agent.cwd}、当前分支与历史审单记录，正在继续推进。`,
      refs: [pBackup.agent.cwd],
    });
    const curIds = splitTreeIds(tab.layout);
    if (curIds.includes(pPrimary.id)) {
      tab.layout = splitTreeReplace(tab.layout, pPrimary.id, pBackup.id);
      m.openPaneIds = splitTreeIds(tab.layout);
    } else {
      tab.layout = { type: "leaf", paneId: pBackup.id };
      m.openPaneIds = [pBackup.id];
    }
    tab.focused = tab.panes.indexOf(pBackup);
    meshSyncUI(tab);
  },
  meshUnblockPane(tid, paneIdx) {
    const tab = tabById(tid);
    const p = tab && tab.panes && tab.panes[paneIdx];
    if (!p || !p.blocked) return;
    const m = tab.mesh;
    p.blocked = false;
    appendLine(p, "y", "white");
    const ag = ensurePaneAgent(p, paneIdx);
    if (m.mode === "team8") {
      appendLine(p, "✔ docker-compose.test.yml 已启动（postgres-test + mock-gateway 就绪），等待后端支付修复后跑全量 E2E", "ok");
      m.messages.push({ id: nid("m"), time: now(), from: `@${ag.id}`, fromCli: ag.cliLabel, to: "@all", kind: "note", tag: "已放行确认", text: "测试环境 docker 已放行启动，前端与订单服务冒烟通过，等待支付后端就绪后跑全量 E2E。" });
      meshSyncUI(tab);
      return;
    }
    const live = tab.panes.filter((x) => !x.picking && !(x.agent && x.agent.standby));
    const pAudit = live.find((x, i) => ensurePaneAgent(x, i).stance === "auditor") || live[live.length - 1];
    const aAudit = ensurePaneAgent(pAudit, live.indexOf(pAudit));
    m.stepIdx = 2;
    const txt = `已放行提交 commit a9c31f2（+142/-18），请 @${aAudit.id} 独立审计 Diff。`;
    appendLine(p, `$ harbor board post @${aAudit.id} "${txt}"`, "ok");
    m.messages.push({ id: nid("m"), time: now(), from: `@${ag.id}`, fromCli: ag.cliLabel, to: `@${aAudit.id}`, kind: "note", tag: "提交待审", text: txt, refs: ["commit a9c31f2"] });
    if (pAudit !== p) m.pending[pAudit.id] = { label: "唤醒审计", kind: "audit" };
    meshSyncUI(tab);
    if (m.autoWake && pAudit !== p) later(pAudit, () => runMeshDemoStep(tab), 650);
  },
  meshMentionInput(tid, el) {
    if (!el) return;
    el.style.height = "auto";
    el.style.height = Math.min(92, Math.max(36, el.scrollHeight)) + "px";
    const pos = el.selectionStart || 0;
    const before = el.value.slice(0, pos);
    const match = before.match(/(^|\s)@([^\s@]*)$/);
    if (match) {
      const tab = tabById(tid);
      const query = match[2] || "";
      const items = meshMentionCandidates(tab, query);
      _mentionState.open = items.length > 0;
      _mentionState.tid = tid;
      _mentionState.items = items;
      _mentionState.idx = 0;
      _mentionState.start = pos - query.length - 1;
      _mentionState.end = pos;
      renderMentionPopup();
    } else {
      _mentionState.open = false;
      renderMentionPopup();
    }
  },
  meshMentionKey(e, tid, el) {
    if (_mentionState.open && _mentionState.items.length) {
      if (e.key === "ArrowDown") {
        e.preventDefault();
        _mentionState.idx = (_mentionState.idx + 1) % _mentionState.items.length;
        renderMentionPopup();
        return;
      }
      if (e.key === "ArrowUp") {
        e.preventDefault();
        _mentionState.idx = (_mentionState.idx - 1 + _mentionState.items.length) % _mentionState.items.length;
        renderMentionPopup();
        return;
      }
      if (e.key === "Enter" || e.key === "Tab") {
        e.preventDefault();
        const chosen = _mentionState.items[_mentionState.idx];
        if (chosen) A.meshPickMention(tid, chosen.id);
        return;
      }
      if (e.key === "Escape") {
        e.preventDefault();
        e.stopPropagation();
        _mentionState.open = false;
        renderMentionPopup();
        return;
      }
    }
    if (e.key === "Enter" && !e.shiftKey) {
      e.preventDefault();
      A.meshHumanPost(tid);
    }
  },
  meshTriggerMention(tid) {
    const inp = $("#boardInput");
    if (!inp) return;
    inp.focus();
    const pos = inp.selectionStart ?? inp.value.length;
    const before = inp.value.slice(0, pos);
    const after = inp.value.slice(pos);
    const needSpace = before.length > 0 && !/\s$/.test(before) && !before.endsWith("@");
    const insert = before.endsWith("@") ? "" : (needSpace ? " @" : "@");
    inp.value = before + insert + after;
    const nextPos = pos + insert.length;
    inp.setSelectionRange(nextPos, nextPos);
    A.meshMentionInput(tid, inp);
  },
  meshPickMention(tid, agentId) {
    const inp = $("#boardInput");
    if (!inp) return;
    const val = inp.value;
    const start = Math.max(0, Math.min(_mentionState.start, val.length));
    const end = Math.max(start, Math.min(_mentionState.end, val.length));
    const insertion = `@${agentId} `;
    inp.value = val.slice(0, start) + insertion + val.slice(end);
    const caret = start + insertion.length;
    inp.focus();
    inp.setSelectionRange(caret, caret);
    _mentionState.open = false;
    renderMentionPopup();
  },
  meshHumanPost(tid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const inp = $("#boardInput");
    const text = (inp?.value || "").trim();
    if (!text) return;
    if (inp) { inp.value = ""; inp.style.height = "36px"; }
    _mentionState.open = false;
    renderMentionPopup();
    const m = tab.mesh;
    const live = tab.panes.filter((p) => !p.picking && !(p.agent && p.agent.standby));
    const mentionIds = [...text.matchAll(/@([A-Za-z0-9_\u4e00-\u9fff.-]+)/g)].map((mt) => mt[1]);
    const hasAll = mentionIds.some((id) => id.toLowerCase() === "all");
    const matched = hasAll
      ? live
      : live.filter((p, idx) => mentionIds.includes(ensurePaneAgent(p, idx).id));
    const targets = matched.length ? matched : live;
    const targetLabel = (!hasAll && matched.length)
      ? matched.map((p, idx) => `@${ensurePaneAgent(p, idx).id}`).join(" ")
      : "@all";
    m.messages.push({ id: nid("m"), time: now(), from: "你（人类）", fromCli: "人工插话", to: targetLabel, kind: "human", tag: "人类指令", text });
    targets.forEach((p) => {
      m.pending[p.id] = { label: "回应人类指令", kind: "human", promptText: text };
    });
    meshSyncUI(tab);
    if (m.autoWake && targets.length) {
      targets.forEach((p, offset) => {
        const idx = tab.panes.indexOf(p);
        later(p, () => runMeshDemoStep(tab, idx), 400 + offset * 350);
      });
    }
  },
  meshEscalateDemo(tid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const m = tab.mesh;
    m.round = m.maxRounds;
    m.status = "escalated";
    m.pending = {};
    m.autoWake = false;
    m.messages.push({
      id: nid("m"), time: now(), from: "@kiro-auditor", fromCli: "Kiro · xhigh", to: "@all", kind: "reject", tag: `熔断 (${m.round}/${m.maxRounds})`,
      text: "第 2 轮复审仍发现并发刷新竞态条件，已达最大返工轮数上限，自动熔断并等待人类仲裁。",
      refs: ["src/auth/jwt.ts:84"],
    });
    m.boardOpen = true;
    notify({ kind: "err", title: "多 Agent 返工熔断", body: "连续打回达上限，已暂停自动唤醒并等待人工仲裁", tabId: tab.id });
    meshSyncUI(tab);
  },
  meshArbitrate(tid, decision) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const m = tab.mesh;
    if (decision === "approve") {
      m.status = "approved";
      m.messages.push({ id: nid("m"), time: now(), from: "你（人类）", fromCli: "人工仲裁", to: "@all", kind: "agree", tag: "仲裁放行 ✓", text: "人工裁定豁免当前非阻断项，放行合并。" });
    } else if (decision === "extra") {
      m.maxRounds += 1;
      m.status = "rejected";
      m.stepIdx = 3;
      const coder = tab.panes.find((p, i) => !p.picking && ensurePaneAgent(p, i).stance === "coder") || tab.panes[1] || tab.panes[0];
      if (coder) m.pending[coder.id] = { label: `追加返工 #${m.round + 1}`, kind: "audit" };
      m.messages.push({ id: nid("m"), time: now(), from: "你（人类）", fromCli: "人工仲裁", to: "@all", kind: "human", tag: "追加 1 轮", text: `批准追加 1 轮返工（新熔断上限 ${m.maxRounds} 轮），继续修复。` });
    } else {
      initMeshPreset(tab, "peer");
    }
    meshSyncUI(tab);
  },
  meshResolveDeadlock(tid, action) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const m = tab.mesh;
    const live = tab.panes.filter((p) => !p.picking && !(p.agent && p.agent.standby));
    if (action === "majority") {
      const dl = m.deadlock || {};
      const split = dl.voteSplit || "2:1";
      const dissent = dl.minorityDissent ? `（保留意见 ${dl.minorityWho || ""}：${dl.minorityDissent}）` : "";
      const summary = `按少数服从多数（${split}，无高危安全硬伤）采纳方案 B（DB token_family + 本地 LRU + CAS + 30s clockSkew），已写入 DECISION.md${dissent}。`;
      m.status = "approved";
      m.deadlock = null;
      m.pending = {};
      m.decisionSummary = summary;
      live.forEach((p) => appendLine(p, `$ harbor board decide --majority ${split} --plan B --write DECISION.md`, "ok", { mdLinks: true }));
      m.messages.push({
        id: nid("m"), time: now(), from: "多数决生效", fromCli: `${split} · 保留少数意见`, to: "@all", kind: "agree", tag: `多数决 ${split} ✓`,
        text: summary, refs: ["DECISION.md"],
      });
      notify({ kind: "ok", title: `多数决生效（${split} 采纳方案 B）`, body: "已写入 DECISION.md 并保留少数派风险备注", tabId: tab.id });
      meshSyncUI(tab);
      return;
    }
    if (action === "planA" || action === "planB") {
      const isA = action === "planA";
      const summary = isA
        ? "采纳方案 A（Redis 集中吊销表 + CAS 原子轮换 + 30s clockSkew），已写入 DECISION.md 并通知全员按此落地。"
        : "采纳方案 B（DB token_family + 本地 LRU + CAS 原子轮换 + 30s clockSkew，零新中间件），已写入 DECISION.md 并通知全员按此落地。";
      m.status = "approved";
      m.deadlock = null;
      m.pending = {};
      m.decisionSummary = summary;
      live.forEach((p) => appendLine(p, `$ harbor board decide --plan ${isA ? "A" : "B"} --write DECISION.md  # 人类已拍板，结束平级讨论`, "ok", { mdLinks: true }));
      m.messages.push({
        id: nid("m"), time: now(), from: "你（人类）", fromCli: "一锤定音", to: "@all", kind: "agree", tag: `拍板方案 ${isA ? "A" : "B"} ✓`,
        text: summary, refs: ["DECISION.md"],
      });
      notify({ kind: "ok", title: `已拍板采纳方案 ${isA ? "A" : "B"}`, body: "已写入 DECISION.md 并通知全体成员结束平级讨论", tabId: tab.id });
      meshSyncUI(tab);
      return;
    }
    if (action === "extra") {
      const inp = $("#boardInput");
      const userConstraint = (inp?.value || "").trim() || "未来半年仅单机部署，暂不考虑多节点缓存一致，请基于此约束再收敛 1 轮。";
      if (inp) inp.value = "";
      m.maxRounds += 1;
      m.status = "discussing";
      m.deadlock = null;
      m.messages.push({
        id: nid("m"), time: now(), from: "你（人类）", fromCli: `补约束 · 新上限 ${m.maxRounds} 轮`, to: "@all", kind: "human", tag: "追加约束 +1 轮",
        text: userConstraint,
      });
      meshSyncUI(tab);
      runMeshDemoStep(tab, null);
      return;
    }
    if (action === "referee") {
      let refPane = tab.panes.find((p) => p.agent && p.agent.id === "referee-lead");
      if (!refPane) {
        refPane = createAgentPane(tab, {
          id: "referee-lead", engine: "gemini", model: "2.5-pro", stance: "lead", roleTitle: "中立裁判",
          hostId: "local", cwd: "~/repos/api-gateway",
          prompt: "以中立裁判视角只读汇总前两轮分歧，评估成本与风险并给出推荐方案供人类拍板。",
        });
        tab.panes.push(refPane);
      }
      refPane.busy = true;
      tab.layout = { type: "leaf", paneId: refPane.id };
      m.openPaneIds = [refPane.id];
      tab.focused = tab.panes.indexOf(refPane);
      meshSyncUI(tab);
      appendLine(refPane, "[中立裁判] 只读拉取 /tmp/harbor-board/ 第 1~2 轮全部提案与 blocker…", "dim");
      later(refPane, () => {
        refPane.busy = false;
        const rec = "推荐采纳「方案 B」并预留 RevocationStore 接口：短期零 Redis 运维最快落地，且 CAS + 30s clockSkew 已覆盖核心安全；未来扩多节点时仅替换接口实现即可无缝切 Redis。";
        m.refereeNote = rec;
        appendLine(refPane, `$ harbor board post @all --kind recommend "${rec}"`, "ok");
        m.messages.push({
          id: nid("m"), time: now(), from: "@referee-lead", fromCli: refPane.agent.cliLabel, to: "@all", kind: "human", tag: "裁判推荐",
          text: rec, refs: ["PLAN.md"],
        });
        meshSyncUI(tab);
      }, 950);
      return;
    }
    if (action === "stop") {
      m.status = "stopped";
      m.deadlock = null;
      m.pending = {};
      m.autoWake = false;
      m.messages.push({
        id: nid("m"), time: now(), from: "你（人类）", fromCli: "人工终止", to: "@all", kind: "reject", tag: "终止讨论",
        text: "已终止本轮平级讨论并暂停全部唤醒，后续由人类接管决策。",
      });
      meshSyncUI(tab);
    }
  },
  wfPickMode(mode) {
    const meta = WORKFLOW_PRESETS.find((w) => w.id === mode);
    if (!meta) return;
    _wfDraft.mode = mode;
    _wfDraft.policy = meta.defaultPolicy;
    _wfDraft.maxRounds = meta.defaultRounds;
    renderWorkflowWizardModal();
  },
  wfPickPolicy(policy) {
    _wfDraft.policy = policy;
    renderWorkflowWizardModal();
  },
  wfPickRounds(n) {
    _wfDraft.maxRounds = n;
    renderWorkflowWizardModal();
  },
  wfSetTopic(val) {
    _wfDraft.topic = val;
  },
  wfLaunch() {
    const d = { ..._wfDraft };
    closeModal();
    openAgentWorkspace(d.morph, d.mode, { policy: d.policy, maxRounds: d.maxRounds, topic: d.topic });
  },
  meshCyclePolicy(tid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const order = ["majority", "unanimous", "human"];
    const cur = tab.mesh.policy || "majority";
    tab.mesh.policy = order[(order.indexOf(cur) + 1) % order.length];
    const info = CONV_POLICIES[tab.mesh.policy];
    mountBoardDrawerInPlace(tab);
    toastInfo(`收敛策略已切换为：${info.label}`);
  },
  wfgAddGroup() {
    if (!_agentDraft) return;
    const tab = tabById(_agentDraft.tid);
    if (!tab) return;
    const lanes = ensureWorkflowGroups(tab);
    const id = nid("ln");
    lanes.push({ id, name: `分组 ${lanes.length + 1}`, memberIds: [] });
    _agentDraft.renamingLaneId = id;
    _agentDraft.action = null;
    _agentDraft.draft = null;
    meshSyncUI(tab);
    drawAgentConfigModal();
  },
  wfgStartRename(laneId) {
    if (!_agentDraft) return;
    _agentDraft.renamingLaneId = laneId;
    drawAgentConfigModal();
  },
  wfgCancelRename() {
    if (!_agentDraft) return;
    _agentDraft.renamingLaneId = null;
    drawAgentConfigModal();
  },
  wfgCommitRename(laneId, val) {
    if (!_agentDraft || _agentDraft.renamingLaneId !== laneId) return;
    _agentDraft.renamingLaneId = null;
    const tab = tabById(_agentDraft.tid);
    if (!tab || !tab.mesh) return;
    const lane = (tab.mesh.lanes || []).find((l) => l.id === laneId);
    const clean = String(val || "").trim();
    if (lane && clean) lane.name = clean;
    meshSyncUI(tab);
    drawAgentConfigModal();
  },
  wfgDeleteGroup(laneId) {
    if (!_agentDraft) return;
    const tab = tabById(_agentDraft.tid);
    if (!tab || !tab.mesh) return;
    const lanes = ensureWorkflowGroups(tab);
    if (lanes.length <= 1) return toastInfo("至少保留 1 个分组");
    const victim = lanes.find((l) => l.id === laneId);
    tab.mesh.lanes = lanes.filter((l) => l.id !== laneId);
    const fallback = tab.mesh.lanes[0];
    if (victim && fallback) {
      (victim.memberIds || []).forEach((mid) => {
        if (!fallback.memberIds.includes(mid)) fallback.memberIds.push(mid);
      });
    }
    if (_agentDraft.draft && _agentDraft.draft.laneId === laneId) {
      _agentDraft.action = null;
      _agentDraft.draft = null;
    }
    meshSyncUI(tab);
    drawAgentConfigModal();
  },
  wfgStartAdd(laneId) {
    if (!_agentDraft) return;
    const tab = tabById(_agentDraft.tid);
    if (!tab) return;
    _agentDraft.action = "add";
    _agentDraft.paneIdx = null;
    _agentDraft.modelMenuOpen = false;
    _agentDraft.draft = makeFreshDraft(tab, laneId, "");
    drawAgentConfigModal();
  },
  wfgStartAddStandby(laneId, primaryId) {
    if (!_agentDraft) return;
    const tab = tabById(_agentDraft.tid);
    if (!tab) return;
    _agentDraft.action = "add-standby";
    _agentDraft.paneIdx = null;
    _agentDraft.modelMenuOpen = false;
    _agentDraft.draft = makeFreshDraft(tab, laneId, primaryId);
    drawAgentConfigModal();
  },
  wfgSelectEdit(paneIdx) {
    if (!_agentDraft) return;
    const tab = tabById(_agentDraft.tid);
    if (!tab || !tab.panes[paneIdx]) return;
    _agentDraft.action = "edit";
    _agentDraft.paneIdx = paneIdx;
    _agentDraft.modelMenuOpen = false;
    _agentDraft.draft = makeEditDraft(tab, paneIdx);
    drawAgentConfigModal();
  },
  wfgCloseInspector() {
    if (!_agentDraft) return;
    _agentDraft.action = null;
    _agentDraft.paneIdx = null;
    _agentDraft.draft = null;
    _agentDraft.modelMenuOpen = false;
    drawAgentConfigModal();
  },
  meshPromoteStandby(tid, paneId) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const p = tab.panes.find((x) => x.id === paneId);
    if (!p || !p.agent) return;
    const oldPrimary = p.agent.standbyFor;
    p.agent.standby = false;
    p.agent.standbyFor = "";
    const lanes = ensureWorkflowGroups(tab);
    const targetLane = lanes.find((l) => (l.memberIds || []).includes(oldPrimary)) || lanes[0];
    if (targetLane && !targetLane.memberIds.includes(p.agent.id)) {
      targetLane.memberIds.push(p.agent.id);
    }
    seedAgentPane(tab, p, p.agent);
    tab.mesh.openPaneIds = [p.id];
    tab.layout = { type: "leaf", paneId: p.id };
    tab.focused = tab.panes.indexOf(p);
    tab.mesh.messages.push({
      id: nid("m"), time: now(), from: `@${p.agent.id}`, fromCli: p.agent.cliLabel, to: "@all", kind: "human", tag: "替补转主",
      text: `原替补 @${p.agent.id} 已转为独立主角色并加入「${targetLane ? targetLane.name : "默认组"}」直接参与协作。`,
    });
    meshSyncUI(tab);
    toastInfo(`@${p.agent.id} 已转为主角色`);
  },
  agentPlacementChange(val) {
    if (!_agentDraft || !_agentDraft.draft) return;
    const d = _agentDraft.draft;
    if (String(val || "").startsWith("sb:")) {
      d.standbyEnabled = true;
      d.standbyFor = val.slice(3);
      if (!d.idEdited) d.id = `${d.engine}-bak`;
    } else if (String(val || "").startsWith("ln:")) {
      d.standbyEnabled = false;
      d.standbyFor = "";
      d.laneId = val.slice(3);
    }
    A.meshPreviewCmd(_agentDraft.tid);
  },
  wfgToggleModelMenu() {
    if (!_agentDraft) return;
    syncAgentDraftFromDOM();
    _agentDraft.modelMenuOpen = !_agentDraft.modelMenuOpen;
    drawAgentConfigModal();
  },
  wfgPickModel(modelName) {
    if (!_agentDraft || !_agentDraft.draft) return;
    syncAgentDraftFromDOM();
    _agentDraft.draft.modelName = modelName;
    _agentDraft.draft.model = formatModelEffort(modelName, _agentDraft.draft.effort);
    drawAgentConfigModal();
  },
  wfgPickEffort(effort) {
    if (!_agentDraft || !_agentDraft.draft) return;
    syncAgentDraftFromDOM();
    _agentDraft.draft.effort = effort;
    _agentDraft.draft.model = formatModelEffort(_agentDraft.draft.modelName, effort);
    _agentDraft.modelMenuOpen = false;
    drawAgentConfigModal();
  },
  wfgAddCustomModel() {
    if (!_agentDraft || !_agentDraft.draft) return;
    const inp = $("#mpCustomModel");
    const name = (inp?.value || "").trim();
    if (!name) return toastInfo("请输入自定义模型名");
    S.customModels = S.customModels || {};
    const eng = _agentDraft.draft.engine;
    S.customModels[eng] = S.customModels[eng] || [];
    if (!S.customModels[eng].includes(name)) S.customModels[eng].push(name);
    _agentDraft.draft.modelName = name;
    _agentDraft.draft.model = formatModelEffort(name, _agentDraft.draft.effort);
    drawAgentConfigModal();
    toastInfo(`已添加自定义模型 ${name}`);
  },
  agentPickEngine(engId) {
    if (!_agentDraft || !_agentDraft.draft) return;
    syncAgentDraftFromDOM();
    const d = _agentDraft.draft;
    const eng = cliEngineById(engId);
    const { modelName, effort } = splitModelEffort(eng.defaultModel, eng.id);
    d.engine = eng.id;
    d.modelName = modelName;
    d.effort = effort;
    d.model = formatModelEffort(modelName, effort);
    if (!d.idEdited) {
      const tab = tabById(_agentDraft.tid);
      const n = (tab?.panes?.length || 0) + 1;
      d.id = d.standbyEnabled ? `${eng.id}-bak` : `${eng.id}-${n}`;
    }
    drawAgentConfigModal();
  },
  agentSimpleField(k, v) {
    if (!_agentDraft || !_agentDraft.draft) return;
    _agentDraft.draft[k] = v;
  },
  meshAddAgentModal(tid, laneId = null) { renderAgentConfigModal(tid, null, laneId); },
  meshAgentModal(tid, paneIdx) { renderAgentConfigModal(tid, paneIdx); },
  meshStanceChange(tid, force = false) {
    const stance = $("#maStance")?.value || "peer";
    const def = STANCE_DEFAULTS[stance] || STANCE_DEFAULTS.peer;
    const titleEl = $("#maRoleTitle");
    const customBinEl = $("#maCustomBin");
  if (customBinEl) d.customBin = customBinEl.value.trim();
  const promptEl = $("#maPrompt");
    if (titleEl && (force || !titleEl.dataset.userEdited || !titleEl.value.trim())) {
      titleEl.value = def.roleTitle;
      if (force) delete titleEl.dataset.userEdited;
    }
    if (promptEl && (force || !promptEl.dataset.userEdited || !promptEl.value.trim())) {
      promptEl.value = def.prompt;
      if (force) delete promptEl.dataset.userEdited;
    }
    A.meshPreviewCmd(tid);
  },
  meshPreviewCmd(tid) {
    if (!_agentDraft || !_agentDraft.draft) return;
    syncAgentDraftFromDOM();
    const d = _agentDraft.draft;
    const prev = $("#maCmdPrev");
    if (prev) prev.textContent = buildCliLaunchCmd({ ...d, model: formatModelEffort(d.modelName, d.effort), bridge: d.hostId === "local" ? "local" : "ssh-r" }, tid);
  },
  meshCommitAgent(tid, paneIdx) {
    const tab = tabById(tid);
    if (!tab || tab.type !== "workspace") return;
    syncAgentDraftFromDOM();
    const d = _agentDraft?.draft || {};
    const engId = d.engine || "claude";
    const eng = cliEngineById(engId);
    const hostId = d.hostId || "local";
    const standbyFor = (d.standbyEnabled ? d.standbyFor : "") || "";
    const stance = d.stance || "peer";
    const chosenLaneId = d.laneId || "";
    let cleanId = (d.id || `${engId}-${tab.panes.length + 1}`).replace(/^@+/, "");
    if (paneIdx === null && tab.panes.some((x) => x.agent && x.agent.id === cleanId)) {
      cleanId = `${cleanId}-${tab.panes.length + 1}`;
    }
    const modelStr = formatModelEffort(d.modelName || modelsForEngine(engId)[0], d.effort);
    const cfg = {
      id: cleanId,
      engine: engId,
      model: modelStr,
      stance,
      standby: !!standbyFor,
      standbyFor,
      roleTitle: d.roleTitle || STANCE_LABELS[stance],
      hostId,
      cwd: d.cwd || "~/repos/project",
      prompt: d.prompt || (STANCE_DEFAULTS[stance] || STANCE_DEFAULTS.peer).prompt,
      customBin: d.customBin || "",
    };
    const m = ensureWorkspaceMesh(tab);
    m.enabled = true;
    const lanes = ensureWorkflowGroups(tab);
    if (paneIdx === null) {
      const fresh = createAgentPane(tab, cfg);
      tab.panes.push(fresh);
      if (!fresh.agent.standby) {
        const ln = lanes.find((l) => l.id === chosenLaneId) || lanes[0];
        if (ln && !ln.memberIds.includes(fresh.agent.id)) ln.memberIds.push(fresh.agent.id);
        m.openPaneIds = [fresh.id];
        tab.layout = { type: "leaf", paneId: fresh.id };
        tab.focused = tab.panes.indexOf(fresh);
      }
      m.messages.push({
        id: nid("m"), time: now(), from: `@${fresh.agent.id}`, fromCli: fresh.agent.cliLabel, to: "@all", kind: "note", tag: fresh.agent.standby ? "新增替补" : "加入协作",
        text: fresh.agent.standby
          ? `已配置为 @${fresh.agent.standbyFor} 的待命替补（平时不占分屏与额度，随时可一键接棒或转为主角色）。`
          : `已启动原生 CLI 并加入当前共享协作板（角色：${fresh.agent.roleTitle} · 模型：${fresh.agent.model} · 目录：${fresh.agent.cwd}）。`,
        refs: [fresh.agent.cwd],
      });
      toastInfo(fresh.agent.standby ? `已添加替补 @${fresh.agent.id}` : `已添加成员 @${fresh.agent.id}`);
    } else {
      const p = tab.panes[paneIdx];
      if (p) {
        const oldId = p.agent?.id;
        const wasStandby = !!(p.agent && p.agent.standby);
        const isLocal = hostId === "local";
        p.local = isLocal;
        p.host = isLocal ? { name: "Local" } : (hostById(hostId) || p.host);
        p.agent = { ...cfg, cliLabel: makeCliLabel(cfg), bridge: isLocal ? "local" : "ssh-r" };
        const oldHome = lanes.find((l) => (l.memberIds || []).includes(oldId));
        lanes.forEach((l) => {
          if (oldId && oldId !== cfg.id) {
            l.memberIds = (l.memberIds || []).map((x) => (x === oldId ? cfg.id : x));
            if (l.stageNotes && l.stageNotes[oldId]) {
              l.stageNotes[cfg.id] = l.stageNotes[oldId];
              delete l.stageNotes[oldId];
            }
          }
        });
        if (!p.agent.standby) {
          const targetLane = lanes.find((l) => l.id === chosenLaneId) || lanes[0];
          if (oldHome && targetLane && oldHome.id !== targetLane.id) {
            oldHome.memberIds = (oldHome.memberIds || []).filter((x) => x !== cfg.id);
          }
          if (targetLane && !targetLane.memberIds.includes(cfg.id)) targetLane.memberIds.push(cfg.id);
          if (!p.adoptedFrom) seedAgentPane(tab, p, p.agent);
        } else {
          lanes.forEach((l) => { l.memberIds = (l.memberIds || []).filter((x) => x !== cfg.id); });
          tab.layout = splitTreeRemove(tab.layout, p.id);
          m.openPaneIds = splitTreeIds(tab.layout);
        }
        toastInfo(wasStandby && !p.agent.standby ? `@${cfg.id} 已转为主角色并保存` : `已保存 @${cfg.id} 配置`);
      }
    }
    _agentDraft = null;
    closeModal();
    meshSyncUI(tab);
  },

  /* ---------- Visual Workflow Canvas & Live Running Tab Adoption ---------- */
  meshToggleCanvas(tid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    closeWfCardPop();
    tab.mesh.viewMode = tab.mesh.viewMode === "canvas" ? "terminal" : "canvas";
    if (tab.mesh.viewMode === "terminal") {
      const vis = visibleWorkspacePanes(tab);
      if (!vis.length) {
        const firstLive = tab.panes.find((p) => !p.picking && !(p.agent && p.agent.standby));
        if (firstLive) {
          tab.mesh.openPaneIds = [firstLive.id];
          rebuildWorkspaceVisibleLayout(tab);
          tab.focused = tab.panes.indexOf(firstLive);
        }
      }
    }
    meshSyncUI(tab);
    if (tab.mesh.viewMode === "terminal") focusTerminal();
  },
  wfRunCanvas(tid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    closeWfCardPop();
    tab.mesh.viewMode = "terminal";
    tab.mesh.boardOpen = true;
    const vis = visibleWorkspacePanes(tab);
    if (!vis.length) {
      const firstLive = tab.panes.find((p) => !p.picking && !(p.agent && p.agent.standby));
      if (firstLive) {
        tab.mesh.openPaneIds = [firstLive.id];
        rebuildWorkspaceVisibleLayout(tab);
        tab.focused = tab.panes.indexOf(firstLive);
      }
    }
    meshSyncUI(tab);
    focusTerminal();
  },
  wfSetGear(tid, gear) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    closeWfCardPop();
    const m = tab.mesh;
    if (m.gear === gear) return;
    const hasAdopted = (tab.panes || []).some((p) => p.adoptedFrom);
    if (gear === "peer") {
      if (hasAdopted) {
        const liveIds = tab.panes.filter((p) => !p.picking && !(p.agent && p.agent.standby)).map((p, i) => ensurePaneAgent(p, i).id);
        m.gear = "peer";
        m.mode = "peer";
        m.lanes = [{ id: "l-peer", name: "平级讨论", relation: "debate", handoff: "", rejectTo: "", memberIds: liveIds }];
      } else {
        initMeshPreset(tab, "peer", { viewMode: "canvas" });
      }
    } else {
      if (hasAdopted) {
        A.wfConvertPeerToPipeline(tid);
        return;
      }
      initMeshPreset(tab, "team8", { viewMode: "canvas" });
    }
    meshSyncUI(tab);
  },
  wfApplyPreset(tid, presetId) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    closeWfCardPop();
    const adoptedPanes = (tab.panes || []).filter((p) => p.adoptedFrom);
    initMeshPreset(tab, presetId, { viewMode: "canvas" });
    if (adoptedPanes.length) {
      const lanes = ensureWorkflowGroups(tab);
      adoptedPanes.forEach((ap) => {
        if (!tab.panes.includes(ap)) tab.panes.push(ap);
        if (ap.agent && !ap.agent.standby && lanes[0] && !lanes[0].memberIds.includes(ap.agent.id)) {
          lanes[0].memberIds.push(ap.agent.id);
        }
      });
    }
    meshSyncUI(tab);
  },
  wfSetTopic(tid, val) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    tab.mesh.topic = String(val || "");
  },
  wfCyclePolicy(tid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const order = ["majority", "unanimous", "human"];
    const cur = tab.mesh.policy || "majority";
    tab.mesh.policy = order[(order.indexOf(cur) + 1) % order.length];
    meshSyncUI(tab);
  },
  wfStepRounds(tid, delta) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    tab.mesh.maxRounds = Math.max(1, Math.min(8, (tab.mesh.maxRounds || 2) + delta));
    meshSyncUI(tab);
  },
  wfConvertPeerToPipeline(tid) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    closeWfCardPop();
    const m = tab.mesh;
    const live = tab.panes.filter((p) => !p.picking && !(p.agent && p.agent.standby));
    if (live.length < 2) {
      const extra = createAgentPane(tab, {
        id: `codex-${tab.panes.length + 1}`,
        engine: "codex",
        model: "gpt-5.4 · high",
        stance: "auditor",
        roleTitle: "独立审计",
        hostId: "local",
        cwd: "~/repos/project",
        prompt: STANCE_DEFAULTS.auditor.prompt,
      });
      tab.panes.push(extra);
      live.push(extra);
    }
    const ids = live.map((p, i) => ensurePaneAgent(p, i).id);
    if (ids.length === 2) {
      live[0].agent.stance = "coder"; live[0].agent.roleTitle = "编码实现";
      live[1].agent.stance = "auditor"; live[1].agent.roleTitle = "独立审计";
      m.lanes = [
        { id: nid("ln"), name: "编码实现", relation: "parallel", handoff: "提交审计", rejectTo: "", memberIds: [ids[0]] },
        { id: nid("ln"), name: "独立审计", relation: "debate", handoff: "", rejectTo: "", memberIds: [ids[1]] },
      ];
      m.lanes[1].rejectTo = m.lanes[0].id;
    } else {
      const leadId = ids[0];
      const devPanes = live.slice(1, -1);
      const devIds = ids.slice(1, -1);
      const audId = ids[ids.length - 1];
      live[0].agent.stance = "lead"; live[0].agent.roleTag = "lead"; live[0].agent.roleTitle = "需求拆解";
      devPanes.forEach((p, di) => {
        p.agent.stance = "coder";
        p.agent.roleTag = di === 0 ? "fe" : "be";
        p.agent.roleTitle = di === 0 ? "前端实现" : "后端实现";
      });
      live[live.length - 1].agent.stance = "auditor"; live[live.length - 1].agent.roleTag = "audit"; live[live.length - 1].agent.roleTitle = "独立审计";
      const l1 = nid("ln"), l2 = nid("ln"), l3 = nid("ln"), l4 = nid("ln");
      m.lanes = devIds.length >= 2
        ? [
          { id: l1, name: "需求拆解", relation: "parallel", handoff: "派发并行", rejectTo: "", memberIds: [leadId] },
          { id: l2, name: "并行开发", relation: "parallel", handoff: "汇合联调", rejectTo: "", memberIds: devIds },
          { id: l3, name: "前后端联调", relation: "joint", handoff: "提交审计", rejectTo: "", stagePrompt: "前端与后端复用各自终端汇合联调接口契约与异常流转", memberIds: [...devIds] },
          { id: l4, name: "独立审计", relation: "debate", handoff: "", rejectTo: l2, memberIds: [audId] },
        ]
        : [
          { id: l1, name: "需求拆解", relation: "parallel", handoff: "派发实现", rejectTo: "", memberIds: [leadId] },
          { id: l2, name: "编码实现", relation: "parallel", handoff: "提交审计", rejectTo: "", memberIds: devIds },
          { id: l4, name: "独立审计", relation: "debate", handoff: "", rejectTo: l2, memberIds: [audId] },
        ];
    }
    m.gear = "pipeline";
    m.mode = "audit";
    m.policy = "unanimous";
    m.viewMode = "canvas";
    m.messages.push({
      id: nid("m"), time: now(), from: "Harbor", fromCli: "流程升级", to: "@all", kind: "note", tag: "转为研发流水线",
      text: `已将当前 ${ids.length} 位成员（含已接入终端）排入多阶段研发流水线（拆解 → 开发 → 独立审计 ↺ 打回），可在画布微调后直接运行。`,
    });
    meshSyncUI(tab);
    toastInfo("已转为多阶段研发流水线");
  },
  wfCreateFreshAgentInTab(tab, engId, opts = {}) {
    const eng = cliEngineById(engId || "claude");
    const { modelName, effort } = splitModelEffort(eng.defaultModel, eng.id);
    const baseNum = (tab.panes || []).length + 1;
    let id = opts.standbyFor ? `${eng.id}-bak${baseNum}` : `${eng.id}-${baseNum}`;
    while ((tab.panes || []).some((x) => x.agent && x.agent.id === id)) {
      id = `${eng.id}-${nid("")}`;
    }
    const stance = opts.stance || (tab.mesh?.gear === "peer" ? "peer" : "coder");
    const roleTag = opts.roleTag || (stance === "peer" ? "peer" : stance === "lead" ? "lead" : stance === "qa" ? "qa" : stance === "auditor" ? "audit" : "be");
    const rMeta = roleTagMeta(roleTag);
    const p = createAgentPane(tab, {
      id,
      engine: eng.id,
      model: formatModelEffort(modelName, effort),
      stance,
      roleTag,
      standby: !!opts.standbyFor,
      standbyFor: opts.standbyFor || "",
      roleTitle: opts.standbyFor ? `${rMeta.label}预备` : `${rMeta.label}实现`,
      hostId: "local",
      cwd: "~/repos/project",
      prompt: opts.standbyFor
        ? `作为 @${opts.standbyFor} 的${rMeta.label}预备待命；接棒后继承当前分支与讨论板上下文继续推进开发与联调。`
        : rMeta.prompt,
      customBin: "",
    });
    tab.panes.push(p);
    return p;
  },
  wfQuickAddCli(tid, engId) {
    if (_wfDragSuppress) return;
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const lanes = ensureWorkflowGroups(tab);
    const targetLane = lanes[tab.mesh.gear === "peer" ? 0 : Math.min(1, lanes.length - 1)] || lanes[0];
    const p = A.wfCreateFreshAgentInTab(tab, engId);
    if (targetLane && !targetLane.memberIds.includes(p.agent.id)) targetLane.memberIds.push(p.agent.id);
    meshSyncUI(tab);
    if (engId === "custom") {
      setTimeout(() => document.querySelector(`[data-custom-cmd="${p.id}"]`)?.focus(), 20);
    }
    toastInfo(`已将 @${p.agent.id} 加入「${targetLane.name}」`);
  },
  wfAddCardToLane(tid, laneId) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const lanes = ensureWorkflowGroups(tab);
    const lane = lanes.find((l) => l.id === laneId) || lanes[0];
    const cycleEng = CLI_ENGINES[(tab.panes || []).length % (CLI_ENGINES.length - 1)].id;
    const inferredRole = /审计/.test(lane?.name || "") ? "audit" : /测试|qa/i.test(lane?.name || "") ? "qa" : /拆解/.test(lane?.name || "") ? "lead" : /前端/.test(lane?.name || "") ? "fe" : (tab.mesh.gear === "peer" ? "peer" : "be");
    const p = A.wfCreateFreshAgentInTab(tab, cycleEng, { roleTag: inferredRole, stance: roleTagMeta(inferredRole).stance });
    if (lane && !lane.memberIds.includes(p.agent.id)) lane.memberIds.push(p.agent.id);
    meshSyncUI(tab);
  },
  wfAddStandbyFor(tid, primaryId) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const primary = tab.panes.find((x) => x.agent && x.agent.id === primaryId);
    if (!primary) return;
    const existing = findStandbyFor(tab, primaryId);
    if (existing) return;
    const altEng = primary.agent.engine === "claude" ? "codex" : "claude";
    const pRole = inferRoleTagId(primary.agent);
    const bak = A.wfCreateFreshAgentInTab(tab, altEng, { standbyFor: primaryId, stance: primary.agent.stance, roleTag: pRole });
    bak.agent.cwd = primary.agent.cwd;
    meshSyncUI(tab);
    toastInfo(`已为 @${primaryId} 添加${roleTagMeta(pRole).label}预备 @${bak.agent.id}`);
  },
  wfRemoveCard(tid, paneId) {
    closeWfCardPop();
    A.meshDeleteAgent(tid, paneId);
  },
  wfRenameAgentId(tid, paneId, rawVal) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const p = tab.panes.find((x) => x.id === paneId);
    if (!p || !p.agent) return;
    const clean = sanitizeAgentAlias(rawVal);
    if (!clean || clean === p.agent.id) { meshSyncUI(tab); return; }
    if (tab.panes.some((x) => x !== p && x.agent && x.agent.id === clean)) {
      toastInfo(`@${clean} 已存在`);
      meshSyncUI(tab);
      return;
    }
    const oldId = p.agent.id;
    p.agent.id = clean;
    (tab.mesh.lanes || []).forEach((l) => {
      l.memberIds = (l.memberIds || []).map((id) => (id === oldId ? clean : id));
      if (l.stageNotes && l.stageNotes[oldId]) {
        l.stageNotes[clean] = l.stageNotes[oldId];
        delete l.stageNotes[oldId];
      }
    });
    tab.panes.forEach((other) => {
      if (other.agent && other.agent.standbyFor === oldId) other.agent.standbyFor = clean;
    });
    if (!p.adoptedFrom && !p.busy && !p.agent.standby) seedAgentPane(tab, p, p.agent);
    meshSyncUI(tab);
  },
  wfToggleCardAdv(tid, paneId) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    tab.mesh.expandedCards = tab.mesh.expandedCards || {};
    tab.mesh.expandedCards[paneId] = !tab.mesh.expandedCards[paneId];
    meshSyncUI(tab);
  },
  wfResetCardPrompt(tid, paneId) {
    const tab = tabById(tid);
    const p = tab?.panes?.find((x) => x.id === paneId);
    if (!p || !p.agent) return;
    const rMeta = roleTagMeta(inferRoleTagId(p.agent));
    p.agent.prompt = p.agent.standby
      ? `作为 @${p.agent.standbyFor} 的${rMeta.label}预备待命；接棒后继承当前目录与分支继续推进。`
      : rMeta.prompt;
    meshSyncUI(tab);
    toastInfo(`已按「${rMeta.label}」恢复默认 Prompt`);
  },
  workIdentifyTab(tid,sourceId,pid,engine) {
    const source=tabById(sourceId),p=source?.type==='term'?source.sess:source?.panes?.find(p=>p.id===pid);
    if(!p||!engine)return;p.runningCliTag=engine;meshSyncUI(tabById(tid));
  },
  workMemberPanel(tid,panel) {const tab=tabById(tid);if(!tab)return;tab.mesh.memberPanel=panel;meshSyncUI(tab);},
  workMemberRename(tid,pid,value) {
    const tab=tabById(tid),p=tab?.panes.find(p=>p.id===pid);if(!p?.agent)return;
    const name=String(value).trim();if(!name)return;
    p.agent.displayName=name;
    const source=tabById(p.agent.sourceTabId);
    if(source){source.title=name;source.customTitle=true;}
    if(p.adoptedFrom)p.adoptedFrom=name;
    meshSyncUI(tab);
  },
  workMemberPause(tid,pid) {const tab=tabById(tid),p=tab?.panes.find(p=>p.id===pid);if(!p?.agent)return;p.agent.paused=!p.agent.paused;meshSyncUI(tab);},
  workMemberOffline(tid,pid) {const tab=tabById(tid),p=tab?.panes.find(p=>p.id===pid);if(!p?.agent)return;p.agent.offline=!p.agent.offline;if(p.agent.offline)p.agent.radioReady=false;workRefreshMemberState(p);meshSyncUI(tab);},
  workDemo429(tid,pid,seconds) {
    const tab=tabById(tid),p=tab?.panes.find(p=>p.id===pid);if(!p?.agent)return;
    workReceive429(p,{at:Math.max(Date.now(),(p.agent.last429At||0)+1),retryAfter:Number(seconds)});meshSyncUI(tab);
  },
  workMemberSession(tid,pid,destination) {
    const tab=tabById(tid),p=tab?.panes.find(p=>p.id===pid);
    if(!p?.agent||p.adoptedFrom||p.busy)return;
    const hosts=(S.hosts||[]).filter(h=>h.type==='ssh');
    const host=destination==='ssh'?(hosts.find(h=>h.id===p.agent.lastRemoteHostId)||hosts[0]):hosts.find(h=>h.id===destination);
    if(destination!=='local'&&!host)return;
    const previous=p.local?'local':p.host?.id,next=destination==='local'?'local':host.id;
    if(previous===next)return;
    p.agent.sessionDirectories||={};p.agent.sessionDirectories[previous]=p.agent.cwd;
    p.local=next==='local';p.host=p.local?{name:'Local'}:host;
    p.agent.hostId=next;p.agent.bridge=p.local?'local':'ssh-r';
    if(!p.local)p.agent.lastRemoteHostId=next;
    p.agent.cwd=p.agent.sessionDirectories[next]||(p.local?'~/repos/project':'/srv/app');
    p.prompt=p.local?`nian@local:${p.agent.cwd}$ `:`${host.user||'root'}@${host.name}:${p.agent.cwd}$ `;
    p.agent.offline=false;p.agent.radioReady=false;p.agent.configPending=true;p.agent.configMessage='';
    workRefreshMemberState(p);meshSyncUI(tab);
  },
  workMemberConfig(tid,pid,key,value) {
    const tab=tabById(tid),p=tab?.panes.find(p=>p.id===pid);if(!p?.agent)return;
    const c=workMemberSettings(p);
    if(key==='engine') {p.agent.engine=value;c.modelMode='inherit';c.modelId='';c.effort='default';}
    else if(['cwd','customBin'].includes(key))p.agent[key]=value;
    else c[key]=key==='cooldownSeconds'?Number(value):value;
    if(key==='mode'&&value==='custom'&&!c.env.length&&p.agent.engine==='claude')c.env=[{key:'ANTHROPIC_BASE_URL',value:'',secret:false},{key:'ANTHROPIC_AUTH_TOKEN',value:'',secret:true}];
    if(key==='modelMode'&&value==='preset')c.modelId=modelsForEngine(p.agent.engine)[0]||'';
    if(key==='modelMode'||key==='mode')c.effort='default';
    if(key!=='cooldownSeconds')p.agent.configPending=true;
    p.agent.configMessage='';meshSyncUI(tab);
  },
  workEnvAdd(tid,pid) {const tab=tabById(tid),p=tab?.panes.find(p=>p.id===pid);if(!p?.agent)return;workMemberSettings(p).env.push({key:'',value:'',secret:false});p.agent.configPending=true;meshSyncUI(tab);},
  workEnvEdit(tid,pid,index,key,value) {
    const tab=tabById(tid),p=tab?.panes.find(p=>p.id===pid);if(!p?.agent)return;
    const env=workMemberSettings(p).env;if(!env[index])return;
    if(key==='remove')env.splice(index,1);else {env[index][key]=key==='key'?String(value).trim():value;if(key==='key'&&/TOKEN|KEY|SECRET|PASSWORD/i.test(value))env[index].secret=true;}
    p.agent.configPending=true;p.agent.configMessage='';meshSyncUI(tab);
  },
  workConnectionSave(tid,pid) {
    const tab=tabById(tid),p=tab?.panes.find(p=>p.id===pid);if(!p?.agent)return;
    const c=workMemberSettings(p);tab.mesh.connectionProfiles||=[];
    // Credentials deliberately stay in the member draft, never in reusable profile copies.
    const profile={...c,env:c.env.map(e=>({...e,value:e.secret?'':e.value})),id:nid('connection')};
    tab.mesh.connectionProfiles.push(profile);p.agent.configMessage='已保存到本页。敏感值不随配置复制，复用时需另填。';meshSyncUI(tab);
  },
  workConnectionLoad(tid,pid,id) {
    const tab=tabById(tid),p=tab?.panes.find(p=>p.id===pid),profile=tab?.mesh.connectionProfiles?.find(x=>x.id===id);if(!p?.agent||!profile)return;
    p.agent.connection=JSON.parse(JSON.stringify(profile));p.agent.configPending=true;p.agent.configMessage='已载入配置；请补充凭据，下次启动生效。';meshSyncUI(tab);
  },
  workConfigCheck(tid,pid) {
    const tab=tabById(tid),p=tab?.panes.find(p=>p.id===pid);if(!p?.agent)return;
    const c=workMemberSettings(p),keys=c.env.map(e=>e.key);
    p.agent.configMessage=c.mode==='custom'&&keys.some(k=>!/^[A-Za-z_][A-Za-z0-9_]*$/.test(k))?'环境变量名只能使用字母、数字与下划线，且不能以数字开头。':c.mode==='custom'&&new Set(keys).size!==keys.length?'存在重复环境变量名，请合并后重试。':c.mode==='custom'&&c.env.some(e=>!e.value)?'请补齐环境变量值。':c.modelMode!=='inherit'&&!c.modelId.trim()?'请填写模型 ID。':c.mode==='custom'&&c.modelMode!=='inherit'&&keys.some(k=>/MODEL/i.test(k))?'模型配置冲突：请选择沿用 CLI 模型，或移除模型环境变量。':'配置格式检查通过。原型未连接 API，未验证凭据或模型可用性。';
    meshSyncUI(tab);
  },
  workRadioDemo(tid,pid) {
    const tab=tabById(tid),p=tab?.panes.find(p=>p.id===pid);if(!p?.agent)return;
    const queued=!workAvailable(p)||p.busy||!p.agent.radioReady;
    p.agent.radioPending=queued;
    p.agent.radioMessage=queued?'消息已入队，等待成员恢复并空闲后投递。':'消息已投递并确认 · 演示回执';
    meshSyncUI(tab);
  },
  workPromptOpen(tid,id,open) {const task=tabById(tid)?.mesh?.lanes.find(t=>t.id===id);if(task)task.promptOpen=open;},
  workPrompt(tid,id,key,value) {
    const tab=tabById(tid),task=tab?.mesh?.lanes.find(t=>t.id===id);if(!task)return;
    if(key==='preview'){task.promptPreview=!task.promptPreview;task.promptOpen=true;meshSyncUI(tab);return;}
    const who=task.promptMember||'default',old=workRoleConfig(task,task.promptMember||'');
    workPushUndo(tab);task.rolePrompts||={};
    if(key==='template') {
      task.promptDrafts||={};task.promptDrafts[who+':'+old.template]=old.text;
      task.rolePrompts[who]={template:value,text:task.promptDrafts[who+':'+value]??WORK_ROLE_PROMPTS[value][1]};
    } else task.rolePrompts[who]={...old,text:key==='reset'?WORK_ROLE_PROMPTS[old.template][1]:value};
    task.promptOpen=true;meshSyncUI(tab);
  },
  workUndoRedo(tid,redo=false) {
    const tab=tabById(tid);if(!tab?.mesh)return;
    const m=tab.mesh,source=redo?(m.workRedo||[]):(m.workUndo||[]);if(!source.length)return;
    const target=redo?(m.workUndo ||= []):(m.workRedo ||= []);
    target.push(workMapSnapshot(tab));workRestoreSnapshot(tab,source.pop());meshSyncUI(tab);
  },
  workBeginLink(tid,from,kind='flow') {
    const tab=tabById(tid); if(!tab?.mesh)return;
    tab.mesh.workLinkSource={from,kind}; tab.mesh.workEdgeSelected=null;
    meshSyncUI(tab);
  },
  workMapTarget(tid,to) {
    const tab=tabById(tid);if(!tab?.mesh)return;
    if(tab.mesh.workLinkSource) {
      const {from,kind}=tab.mesh.workLinkSource;
      A.workFinishLink(tid,from,to,kind);
    } else if(to!=='@end') A.workMapFocus(tid,to);
  },
  workFinishLink(tid,from,to,kind='flow') {
    const tab=tabById(tid);if(!tab?.mesh)return;
    const before=workMapSnapshot(tab);
    const error=workConnect(tab,from,to,kind);
    tab.mesh.workLinkSource=null;
    if(error) {toastInfo(error);meshSyncUI(tab);return;}
    workPushUndo(tab,before);
    tab.mesh.workEdgeSelected={from,to,kind}; tab.mesh.workAnimatedEdge={from,to,kind};
    tab.mesh.workGraphFocus=''; meshSyncUI(tab);
  },
  workSetReturn(tid,id,to) {
    const tab=tabById(tid),task=tab?.mesh?.lanes.find(t=>t.id===id);if(!task)return;
    const before=workMapSnapshot(tab);
    if(to) {const error=workConnect(tab,id,to,'return');if(error)return toastInfo(error);}
    else task.rejectTo='';
    workPushUndo(tab,before);
    tab.mesh.workAnimatedEdge=to?{from:id,to,kind:'return'}:null;
    meshSyncUI(tab);
  },
  workSelectEdge(tid,from='',to='',kind='flow') {
    const tab=tabById(tid);if(!tab?.mesh)return;
    tab.mesh.workEdgeSelected=from?{from,to,kind}:null;
    tab.mesh.workGraphFocus=''; tab.mesh.workSelected='';
    meshSyncUI(tab);
  },
  workDeleteEdge(tid) {
    const tab=tabById(tid),edge=tab?.mesh?.workEdgeSelected;if(!edge)return;
    workPushUndo(tab);
    if(edge.kind==='return') {const task=tab.mesh.lanes.find(t=>t.id===edge.from);if(task)task.rejectTo='';}
    else tab.mesh.workEdges=workEnsureEdges(tab).filter(e=>e.from!==edge.from||e.to!==edge.to);
    tab.mesh.workEdgeSelected=null;tab.mesh.workAnimatedEdge=null;meshSyncUI(tab);
  },
  workAnimateSelectedEdge(tid) {
    const tab=tabById(tid);if(!tab?.mesh?.workEdgeSelected)return;
    tab.mesh.workAnimatedEdge={...tab.mesh.workEdgeSelected};meshSyncUI(tab);
  },
  workPreviewOutcome(tid,id,result) {
    const tab=tabById(tid),task=tab?.mesh?.lanes.find(t=>t.id===id);if(!task)return;
    const route=result==='pass'?workEnsureEdges(tab).find(e=>e.from===id):result==='fail'&&task.rejectTo?{from:id,to:task.rejectTo}:null;
    tab.mesh.workAnimatedEdge=route?{...route,kind:result==='pass'?'flow':'return'}:null;
    if(task.kind==='execute'&&result==='pass') {
      task.feedback=route?'完成后沿青色连线交付下一项工作。':'还没有通过连线，请先指定下一步。';
      meshSyncUI(tab);
    } else A.workRehearse(tid,id,result);
  },
  workAddFree(tid,kind='execute') {
    A.workAdd(tid,'',null,{free:true,kind});
  },
  workMapArrange(tid) {
    const tab=tabById(tid);if(!tab?.mesh)return;
    workPushUndo(tab);workAutoArrange(tab);
    tab.mesh.workGraphFocus='';tab.mesh.workSelected='';tab.mesh.workEdgeSelected=null;
    meshSyncUI(tab);A.workMapScale(tid,'fit');
  },
  workScene(tid, scene) {
    const tab = tabById(tid); if (!tab?.mesh || tab.mesh.workScene === scene) return;
    workInitScene(tab, scene); meshSyncUI(tab);
    const body=document.querySelector('[data-map-viewport]'); if(body) body.scrollTop=0;
  },
  workSelect(tid, id) {
    const tab=tabById(tid); if(!tab?.mesh)return;
    if(tab.mesh.lanes.some(t=>t.id===id)) return A.workMapFocus(tid,id);
    const prevSide=!!(tab.mesh.workGraphFocus||tab.mesh.workSelected==='members');
    tab.mesh.workSelected=id;tab.mesh.workPersonId='';tab.mesh.workReturnTo='';
    const nextSide=!!(tab.mesh.workGraphFocus||tab.mesh.workSelected==='members');
    meshSyncUI(tab);
    if(prevSide!==nextSide) requestAnimationFrame(()=>A.workMapScale(tid,'fit'));
  },
  workMapFocus(tid, id) {
    const tab=tabById(tid);if(!tab?.mesh)return;
    const prevSide=!!(tab.mesh.workGraphFocus||tab.mesh.workSelected==='members');
    tab.mesh.workGraphFocus=id;tab.mesh.workSelected='';tab.mesh.workPersonId='';
    tab.mesh.workEdgeSelected=null;tab.mesh.workLinkSource=null;
    const nextSide=!!id;
    meshSyncUI(tab);
    if(prevSide!==nextSide) requestAnimationFrame(()=>A.workMapScale(tid,'fit'));
  },
  workMapScale(tid,delta) {
    const tab=tabById(tid);if(!tab?.mesh)return;
    const viewport=document.querySelector('[data-map-viewport]'),map=workMapLayout(tab),m=tab.mesh;
    const vw=viewport?.clientWidth||1200,vh=viewport?.clientHeight||600,old=m.workMapZoom||1,pan=m.workPan||{x:0,y:0};
    if(delta==='fit') {
      const fit=workFitMap(map,vw,vh);m.workMapZoom=fit.zoom;m.workPan=fit.pan;m.workNeedsCenter=false;
    } else {
      const cx=(viewport?.scrollLeft||0)+vw/2,cy=(viewport?.scrollTop||0)+vh/2;
      m.workMapZoom=Math.max(0.22,Math.min(1.8,old+Number(delta||0)));
      m.workPan={x:cx-(cx-pan.x)/old*m.workMapZoom,y:cy-(cy-pan.y)/old*m.workMapZoom};
    }
    meshSyncUI(tab);
    if(delta==='fit') {const next=document.querySelector('[data-map-viewport]');if(next){next.scrollTop=0;next.scrollLeft=0;}}
  },
  workMapNext(tid,id) {
    const tab=tabById(tid); if(!tab?.mesh) return;
    const index=workGroups(tab).findIndex(g=>g.tasks.some(t=>t.id===id));
    A.workAdd(tid,'',index+1,{afterId:id});
  },
  workRosterPick(tid,paneId) {
    if(_wfDragSuppress) return;
    const tab=tabById(tid), p=tab?.panes.find(p=>p.id===paneId);
    if(!p?.agent) return;
    const task=tab.mesh.lanes.find(t=>t.id===tab.mesh.workGraphFocus);
    if(task?.kind==='review'&&workIsMonitor(task,p.agent.id))A.workReviewRole(tid,task.id,p.agent.id,'remove');
    else if(task) A.workAssign(tid,task.id,p.agent.id,!task.memberIds.includes(p.agent.id));
    else A.workPerson(tid,paneId);
  },
  workPerson(tid, paneId) {
    if (_wfDragSuppress) return;
    const tab = tabById(tid);
    if (!tab?.panes.some(p => p.id === paneId && p.agent)) return;
    const prevSide = !!(tab.mesh.workGraphFocus || tab.mesh.workSelected === 'members');
    if (tab.mesh.workSelected !== 'members') tab.mesh.workReturnTo = tab.mesh.workGraphFocus;
    tab.mesh.workSelected = 'members';
    tab.mesh.workPersonId = paneId;
    tab.mesh.memberPanel = 'setup';
    meshSyncUI(tab);
    if (!prevSide) requestAnimationFrame(() => A.workMapScale(tid, 'fit'));
  },
  workReviewJudge(tid,id,memberId) {
    if(memberId)return A.workReviewRole(tid,id,memberId,'judge');
    const tab=tabById(tid),task=tab?.mesh?.lanes.find(t=>t.id===id);if(!task)return;
    workPushUndo(tab);task.monitorIds=[];task.judge='';workReviewReset(task);meshSyncUI(tab);
  },
  workReviewRole(tid,id,memberId,role) {
    const tab=tabById(tid),task=tab?.mesh?.lanes.find(t=>t.id===id);if(!task||task.kind!=='review')return;
    if(!['judge','checker','remove'].includes(role)||!tab.panes.some(p=>p.agent?.id===memberId))return;
    workPushUndo(tab);
    const wasChecker=task.memberIds.includes(memberId);
    task.monitorIds=workMonitorIds(task).filter(id=>id!==memberId);
    task.memberIds=task.memberIds.filter(id=>id!==memberId);
    if(role==='checker')task.memberIds.push(memberId);
    if(role==='judge')task.monitorIds.push(memberId);
    task.judge=task.monitorIds[0]||''; // Compatibility with the older terminal preview.
    if(task.promptMember===memberId&&role==='remove')task.promptMember='';
    workReviewReset(task,wasChecker||role==='checker');meshSyncUI(tab);
  },
  workReviewResult(tid,id,memberId,value) {
    const tab=tabById(tid),task=tab?.mesh?.lanes.find(t=>t.id===id);if(!task?.memberIds.includes(memberId)||!['pass','fail'].includes(value))return;
    workPushUndo(tab);task.reviewDrafts||={};task.reviewDrafts[memberId]=value;
    if(task.reviewResults)delete task.reviewResults[memberId];workReviewReset(task);meshSyncUI(tab);
  },
  workReviewVote(tid,id,memberId,value) {
    const tab=tabById(tid),task=tab?.mesh?.lanes.find(t=>t.id===id),p=tab?.panes.find(p=>p.agent?.id===memberId);
    if(!task?.reviewIssue||!workIsMonitor(task,memberId)||!p||!workAvailable(p)||p.busy||!['','pass','fail'].includes(value))return;
    task.monitorVotes||={};task.monitorVotes[memberId]=value;meshSyncUI(tab);
  },
  workReviewDecide(tid,id) {
    const tab=tabById(tid),task=tab?.mesh?.lanes.find(t=>t.id===id);if(task?.reviewIssue?.reason!=='disagreement')return;
    const ids=workMonitorIds(task),votes=ids.map(id=>task.monitorVotes?.[id]),policy=task.monitorPolicy||'unanimous';
    if(policy==='human'){task.feedback='成员意见已保留，等待人工作出最终判断。';meshSyncUI(tab);return;}
    if(!ids.length||votes.some(v=>!['pass','fail'].includes(v))){task.feedback='尚未收齐按需成员的裁决意见，继续等待或由人工接管。';meshSyncUI(tab);return;}
    const pass=votes.filter(v=>v==='pass').length,fail=votes.length-pass;
    if((policy==='unanimous'&&pass&&fail)||(policy==='majority'&&pass===fail)){task.feedback='裁决意见尚未形成有效结论，保留分歧并交人工。';meshSyncUI(tab);return;}
    A.workPreviewOutcome(tid,id,pass>fail?'pass':'fail');
  },
  workReviewIntervene(tid,id,reason) {
    const tab=tabById(tid),task=tab?.mesh?.lanes.find(t=>t.id===id);if(!task||task.kind!=='review')return;
    if(!workMembers(tab,task).length){task.feedback='请先安排执行检查的成员。';meshSyncUI(tab);return;}
    workReviewCall(tab,task,reason==='invite'?(task.reviewIssue?.reason||'blocked'):reason,reason==='invite');meshSyncUI(tab);
  },
  workReviewResume(tid,id) {
    const tab=tabById(tid),task=tab?.mesh?.lanes.find(t=>t.id===id);if(!task||task.reviewIssue?.reason!=='blocked')return;
    workReviewReset(task,true);task.status='演练：继续检查';task.feedback='阻塞已处理，由检查成员按并发设置继续并重新提交结果；按需成员回到待命。';meshSyncUI(tab);
  },
  workEdit(tid, id, key, value) {
    const tab=tabById(tid), task=tab?.mesh?.lanes.find(t=>t.id===id); if(!task) return;
    if(key==='reviewLimit')value=Math.max(1,Math.floor(Number(value)||1));
    if(['limit','rounds','retryLimit'].includes(key)) value=Math.max(1,Math.min(20,Number(value)||1));
    if(key==='name') value=String(value).trim()||'未命名工作';
    if(key==='leader' && value && !task.memberIds.includes(value)) return;
    if(key==='judge'&&task.kind==='review')return A.workReviewJudge(tid,id,value);
    if(task[key]===value)return;
    workPushUndo(tab);
    if(key==='name'&&!task.rolePrompts?.default){task.rolePrompts||={};task.rolePrompts.default=workRoleConfig(task);}
    task[key]=value;
    if(task.kind==='review'&&['monitorTrigger','monitorPolicy'].includes(key))workReviewReset(task);
    if(key==='kind') task.relation=value==='discuss'?'debate':'parallel';
    if(key==='judge'&&task.promptMember&&!task.memberIds.includes(task.promptMember)&&task.promptMember!==value)task.promptMember='';
    meshSyncUI(tab);
  },
  workMoveMember(tid, paneId, srcLaneId, dstLaneId, copy = false) {
    const tab = tabById(tid);
    const p = tab?.panes.find((x) => x.id === paneId && x.agent);
    const src = tab?.mesh?.lanes.find((l) => l.id === srcLaneId);
    const dst = tab?.mesh?.lanes.find((l) => l.id === dstLaneId);
    if (!p || !src || !dst || src.id === dst.id) return;
    const memberId = p.agent.id;
    const name = agentDisplayName(p.agent);
    if (workIsMonitor(dst, memberId)) return toastInfo(`${name} 已是「${dst.name}」的按需裁决者`);
    workPushUndo(tab);
    if (!copy) {
      src.memberIds = (src.memberIds || []).filter((x) => x !== memberId);
      if (src.leader === memberId) src.leader = '';
      if (src.promptMember === memberId) src.promptMember = '';
      if (src.kind === 'review') workReviewReset(src, true);
    }
    if (!(dst.memberIds || []).includes(memberId)) {
      dst.memberIds = [...(dst.memberIds || []), memberId];
      if (dst.kind === 'review') workReviewReset(dst, true);
    }
    meshSyncUI(tab);
    toastInfo(copy ? `已将 ${name} 同时加入「${dst.name}」` : `已将 ${name} 从「${src.name}」移至「${dst.name}」`);
  },
  workAssign(tid, id, memberId, add) {
    const tab=tabById(tid), task=tab?.mesh?.lanes.find(t=>t.id===id); if(!task) return;
    if(add && workIsMonitor(task,memberId)) return toastInfo('这位成员已负责裁决，请在工作设置中调整职责');
    if(add===task.memberIds.includes(memberId))return;
    workPushUndo(tab);
    if(add && !task.memberIds.includes(memberId)) task.memberIds.push(memberId);
    if(!add) { task.memberIds=task.memberIds.filter(x=>x!==memberId);if(task.leader===memberId)task.leader='';if(task.promptMember===memberId)task.promptMember=''; }
    if(task.kind==='review')workReviewReset(task,true);
    meshSyncUI(tab);
  },
  workNewMember(tid, taskId='') {
    const tab=tabById(tid); if(!tab?.mesh) return;
    const prevSide=!!(tab.mesh.workGraphFocus||tab.mesh.workSelected==='members');
    const p=A.wfCreateFreshAgentInTab(tab,'codex',{stance:'peer',roleTag:'peer'});
    p.agent.displayName=`成员 ${tab.panes.length}`;
    const task=tab.mesh.lanes.find(t=>t.id===taskId);
    if(task) {workPushUndo(tab);task.memberIds.push(p.agent.id);if(task.kind==='review')workReviewReset(task,true);}
    else { tab.mesh.workSelected='members'; tab.mesh.workPersonId=p.id; tab.mesh.memberPanel='setup'; }
    meshSyncUI(tab);
    if(!task&&!prevSide) requestAnimationFrame(()=>A.workMapScale(tid,'fit'));
    requestAnimationFrame(()=>{const rp=document.querySelector(`[data-wf-canvas="${tid}"] .work-roster-people`);if(rp)rp.scrollLeft=rp.scrollWidth;});
  },
  workAvailability(tid, paneId, state) {
    const tab=tabById(tid), p=tab?.panes.find(p=>p.id===paneId); if(!p?.agent) return;
    p.agent.paused=state==='paused';
    p.agent.cooldownUntil=state==='5h'?Date.now()+5*3600000:state==='week'?Date.now()+7*24*3600000:0;
    meshSyncUI(tab);
  },
  workAdopt(tid, srcTab, srcPane) {
    const tab=tabById(tid); if(!tab?.mesh) return;
    A.wfAdoptRunningTab(tid,srcTab,srcPane,{type:'pool'});
  },
  workAdd(tid,groupId='',position=null,opts={}) {
    const tab=tabById(tid);if(!tab?.mesh)return;
    workPushUndo(tab);
    const m=tab.mesh,groups=workGroups(tab),edges=[...workEnsureEdges(tab)],map=workMapLayout(tab);
    const kind=WORK_MODES[opts.kind]?opts.kind:'execute';
    const task={id:nid('work'),name:kind==='discuss'?'新的圆桌讨论':kind==='review'?'新的交叉检查':kind==='audit'?'新的审计':'新工作',workGroup:groupId||nid('group'),kind,memberIds:[],relation:kind==='discuss'?'debate':'parallel',limit:1,rounds:3,policy:'unanimous',retryLimit:3,attempts:{},rejectTo:''};
    let index=m.lanes.length;
    const group=groups.find(g=>g.id===groupId);
    if(group)index=m.lanes.indexOf(group.tasks.at(-1))+1;
    else if(position!==null&&groups[position])index=m.lanes.indexOf(groups[position].tasks[0]);
    const first=!m.lanes.length;
    m.lanes.splice(index,0,task);
    const add=(from,to)=>{if(!edges.some(e=>e.from===from&&e.to===to))edges.push({from,to});};
    if(first) {
      m.workEdges=[{from:'@start',to:task.id},{from:task.id,to:'@end'}];
    } else if(opts.free) {
      m.workEdges=edges;
    } else if(group) {
      const peers=new Set(group.tasks.map(t=>t.id));
      const incoming=edges.filter(e=>peers.has(e.to)&&!peers.has(e.from));
      const outgoing=edges.filter(e=>peers.has(e.from)&&!peers.has(e.to));
      incoming.forEach(e=>add(e.from,task.id));outgoing.forEach(e=>add(task.id,e.to));m.workEdges=edges;
    } else {
      const previous=opts.afterId?[opts.afterId]:position===0?['@start']:position!==null?groups[position-1]?.tasks.map(t=>t.id)||['@start']:edges.filter(e=>e.to==='@end').map(e=>e.from);
      const removed=edges.filter(e=>previous.includes(e.from));
      m.workEdges=edges.filter(e=>!previous.includes(e.from));
      previous.forEach(from=>m.workEdges.push({from,to:task.id}));
      [...new Set(removed.map(e=>e.to))].forEach(to=>m.workEdges.push({from:task.id,to}));
    }
    // Preserve existing placement when adding a node; layout is independent of execution order.
    m.workPositions ||= {};
    map.nodes.forEach(n=>{m.workPositions[n.task.id] ||= {x:n.x,y:n.y};});
    m.workPositions['@start'] ||= {x:map.start.x,y:map.start.y};
    m.workPositions['@end'] ||= {x:map.end.x,y:map.end.y};
    const anchor=map.nodes.find(n=>n.task.id===opts.afterId)||map.nodes.find(n=>group?.tasks.some(t=>t.id===n.task.id));
    const vp=document.querySelector('[data-map-viewport]'),z=m.workMapZoom||1,pan=m.workPan||{x:0,y:0};
    m.workPositions[task.id]=anchor?{x:anchor.x+(group?0:240),y:anchor.y+(group?250:80)}:{x:Math.max(180,((vp?.scrollLeft||0)+(vp?.clientWidth||900)/2-pan.x)/z),y:Math.max(180,((vp?.scrollTop||0)+(vp?.clientHeight||600)/2-pan.y)/z)};
    if(first) {const p=m.workPositions[task.id];m.workPositions['@start']={x:p.x-250,y:p.y};m.workPositions['@end']={x:p.x+250,y:p.y};}
    m.workGraphFocus=task.id;m.workSelected='';m.workEdgeSelected=null;meshSyncUI(tab);
  },
  workRemove(tid,id) {
    const tab=tabById(tid);if(!tab?.mesh?.lanes.some(t=>t.id===id))return;
    workPushUndo(tab);
    tab.mesh.workEdges=workEnsureEdges(tab).filter(e=>e.from!==id&&e.to!==id);
    tab.mesh.lanes=tab.mesh.lanes.filter(t=>t.id!==id);
    tab.mesh.lanes.forEach(t=>{if(t.rejectTo===id)t.rejectTo='';});
    if(tab.mesh.workPositions)delete tab.mesh.workPositions[id];
    tab.mesh.workSelected='';tab.mesh.workGraphFocus='';tab.mesh.workEdgeSelected=null;tab.mesh.workLinkSource=null;meshSyncUI(tab);
  },
  workMove(tid,id,delta) {
    const tab=tabById(tid);if(!tab?.mesh)return;
    const groups=workGroups(tab),i=groups.findIndex(g=>g.tasks.some(t=>t.id===id)),j=i+delta;
    if(j<0||j>=groups.length)return;
    [groups[i],groups[j]]=[groups[j],groups[i]];tab.mesh.lanes=groups.flatMap(g=>g.tasks);
    meshSyncUI(tab);
  },
  workRehearse(tid,id,result) {
    const tab=tabById(tid), task=tab?.mesh?.lanes.find(t=>t.id===id); if(!task) return;
    if(task.kind==='review'&&task.reviewIssue?.reason==='blocked') {tab.mesh.workAnimatedEdge=null;task.feedback='请先处理阻塞并继续检查，不能将讨论结束直接判为通过。';meshSyncUI(tab);return;}
    if(result==='review') {
      const people=workMembers(tab,task);task.reviewResults||={};
      if(!people.length){tab.mesh.workAnimatedEdge=null;task.feedback='请安排执行检查的成员。';meshSyncUI(tab);return;}
      const pending=people.filter(p=>!task.reviewResults[p.agent.id]);
      const batch=pending.filter(p=>workAvailable(p)&&!p.busy).slice(0,workReviewLimit(task));
      batch.forEach(p=>task.reviewResults[p.agent.id]=task.reviewDrafts?.[p.agent.id]||'pass');
      const remaining=people.filter(p=>!task.reviewResults[p.agent.id]);
      if(remaining.length){task.status='演练：检查进行中';task.feedback=`已收集 ${people.length-remaining.length}/${people.length} 份结果，${remaining.length} 位等待执行或恢复可用。`;tab.mesh.workAnimatedEdge=null;meshSyncUI(tab);return;}
      const values=people.map(p=>task.reviewResults[p.agent.id]);
      if(values.some(v=>v!==values[0])){workReviewCall(tab,task,'disagreement');tab.mesh.workAnimatedEdge=null;meshSyncUI(tab);return;}
      result=values[0];
      const completedRoute=result==='pass'?workEnsureEdges(tab).find(e=>e.from===id):task.rejectTo?{from:id,to:task.rejectTo}:null;
      tab.mesh.workAnimatedEdge=completedRoute?{...completedRoute,kind:result==='pass'?'flow':'return'}:null;
    }
    task.awaitingJudge=false;task.reviewIssue=null;task.monitorState='standby';
    if(result==='exhaust') {
      task.status='演练：等待人工'; task.feedback=`讨论达到 ${task.rounds||3} 轮，仍未通过。已转交人工判定。`;
    } else if(result==='pass') {
      task.status='演练：通过'; task.feedback=task.kind==='discuss'?'方案通过，交付执行。':'检查通过，可交付下一项工作。';
      const target=tab.mesh.lanes.find(t=>t.id===task.rejectTo);
      if(target) {target.attempts={}; target.repairAgent=''; target.status='演练：修复通过';}
    } else {
      const target=tab.mesh.lanes.find(t=>t.id===task.rejectTo);
      if(!target) { task.status='演练：等待人工分派'; task.feedback='尚未指定退回工作，请先确认问题归属。'; }
      else {
        const affected=workReachable(tab,target.id);
        tab.mesh.lanes.filter(t=>affected.has(t.id)).forEach(t=>t.status='演练：需要重新确认');
        task.status='演练：未通过';
        if(task.kind==='review') {
          target.attempts ||= {};
          const members=workMembers(tab,target), cap=task.retryLimit||3;
          const current=members.find(p=>p.agent.id===target.repairAgent&&workAvailable(p)&&(target.attempts[p.agent.id]||0)<cap)||members.find(p=>workAvailable(p)&&(target.attempts[p.agent.id]||0)<cap);
          if(current) target.attempts[current.agent.id]=(target.attempts[current.agent.id]||0)+1;
          const next=current&&(target.attempts[current.agent.id]||0)<cap?current:members.find(p=>workAvailable(p)&&(target.attempts[p.agent.id]||0)<cap);
          target.repairAgent=next?.agent.id||'';
          if(next) { target.status=`演练：${agentDisplayName(next.agent)} 修复 · 连续失败 ${target.attempts[next.agent.id]||0}/${cap}`; task.feedback=`退回「${target.name}」。${current&&current!==next?agentDisplayName(current.agent)+' 已达上限，换人。':''}${agentDisplayName(next.agent)} 继续修复。`; }
          else if(members.some(p=>(target.attempts[p.agent.id]||0)<cap)) { target.status='演练：等待成员恢复'; task.feedback='仍有成员未达到失败上限，但目前均暂停或冷却中；等待恢复后再分配。'; }
          else {target.status='演练：等待人工判定'; task.feedback=members.length?'所有参与成员均达到失败上限，联系人工判定。':'该工作尚无参与成员，请人工分配。';}
        } else {target.status='演练：需要重做'; task.feedback=`已退回「${target.name}」，保留历史；下游结果需要重新确认。`;}
      }
    }
    meshSyncUI(tab);
  },
  wfUpdateCardMeta(tid, paneId, field, val) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const p = tab.panes.find((x) => x.id === paneId);
    if (!p || !p.agent) return;
    if (field === "hostId") {
      const isLocal = val === "local";
      p.local = isLocal;
      p.host = isLocal ? { name: "Local" } : (hostById(val) || p.host);
      p.agent.bridge = isLocal ? "local" : "ssh-r";
    } else if (field === "cwd") {
      p.agent.cwd = String(val || "").trim() || "~/repos/project";
    } else if (field === "displayName") {
      p.agent.displayName = String(val || "").trim() || agentDisplayName(p.agent);
    } else if (field === "roleTitle") {
      p.agent.roleTitle = String(val || "").trim() || "协作者";
    } else if (field === "prompt") {
      p.agent.prompt = String(val || "").trim();
    } else if (field === "customBin") {
      p.agent.customBin = String(val || "").trim();
      p.agent.cliLabel = makeCliLabel(p.agent);
    }
    if (!p.adoptedFrom && !p.busy && !p.agent.standby) seedAgentPane(tab, p, p.agent);
    meshSyncUI(tab);
  },
  wfOpenRolePop(ev, tid, paneId) {
    ev.stopPropagation();
    const tab = tabById(tid);
    const p = tab?.panes?.find((x) => x.id === paneId);
    if (!p || !p.agent) return;
    const cur = inferRoleTagId(p.agent);
    A.wfMountPop(ev.currentTarget, "list", `
      <div class="mp-col-title" style="padding:4px 8px">职能定位（同时切换默认 Prompt 模板）</div>
      ${ROLE_TAGS.map((r) => `<button type="button" class="wf-pop-opt ${cur === r.id ? "active" : ""}" data-role-opt="${r.id}" onclick="A.wfPickCardRole('${tid}','${paneId}','${r.id}')">
        <span class="mt-role-chip ${r.id}">${esc(r.label)}</span>
        <span>${esc(r.label)}职责</span>
      </button>`).join("")}
      <div class="mp-add-row" style="padding:4px 6px">
        <input id="wfCustomRoleInp" type="text" placeholder="自定义职能如 iOS/运维…" onkeydown="if(event.key==='Enter'){event.preventDefault();A.wfPickCardRole('${tid}','${paneId}',this.value)}">
        <button type="button" onclick="A.wfPickCardRole('${tid}','${paneId}',document.getElementById('wfCustomRoleInp').value)">确定</button>
      </div>
    `);
  },
  wfPickCardRole(tid, paneId, tagId) {
    const tab = tabById(tid);
    const p = tab?.panes?.find((x) => x.id === paneId);
    const clean = String(tagId || "").trim();
    if (!p || !p.agent || !clean) return;
    const known = ROLE_TAGS.find((r) => r.id === clean);
    p.agent.roleTag = clean;
    if (known) {
      p.agent.stance = known.stance;
      p.agent.roleTitle = `${known.label}负责`;
      p.agent.prompt = p.agent.standby
        ? `作为 @${p.agent.standbyFor} 的${known.label}预备待命；接棒后继承当前分支与讨论板上下文继续推进。`
        : known.prompt;
    } else {
      p.agent.roleTitle = clean;
    }
    if (!p.adoptedFrom && !p.busy && !p.agent.standby) seedAgentPane(tab, p, p.agent);
    closeWfCardPop();
    meshSyncUI(tab);
  },
  wfRenameLane(tid, laneId, val) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const lane = (tab.mesh.lanes || []).find((l) => l.id === laneId);
    const clean = String(val || "").trim();
    if (lane && clean) lane.name = clean;
    meshSyncUI(tab);
  },
  wfOpenRelPop(ev, tid, laneId) {
    ev.stopPropagation();
    const tab = tabById(tid);
    const lane = tab?.mesh?.lanes?.find((l) => l.id === laneId);
    if (!lane) return;
    const cur = lane.relation || "parallel";
    const opts = [
      { id: "parallel", label: "⇉ 同级并行（各自独立仓库开发）" },
      { id: "joint", label: "⇄ 汇合联调（多端复用终端联调接口）" },
      { id: "debate", label: "⚖ 平级互辩（多方交叉评审 / 审计）" },
    ];
    A.wfMountPop(ev.currentTarget, "list", `
      <div class="mp-col-title" style="padding:4px 8px">本阶段协作模式</div>
      ${opts.map((o) => `<button type="button" class="wf-pop-opt ${cur === o.id ? "active" : ""}" data-rel-opt="${o.id}" onclick="A.wfSetLaneRel('${tid}','${laneId}','${o.id}')">${o.label}</button>`).join("")}
    `);
  },
  wfSetLaneRel(tid, laneId, rel) {
    const tab = tabById(tid);
    const lane = tab?.mesh?.lanes?.find((l) => l.id === laneId);
    if (lane) lane.relation = rel;
    closeWfCardPop();
    if (tab) meshSyncUI(tab);
  },
  wfToggleLaneRel(tid, laneId) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    const lane = (tab.mesh.lanes || []).find((l) => l.id === laneId);
    if (!lane) return;
    const order = ["parallel", "joint", "debate"];
    lane.relation = order[(order.indexOf(lane.relation || "parallel") + 1) % order.length];
    meshSyncUI(tab);
  },
  wfSetStagePrompt(tid, laneId, val) {
    const tab = tabById(tid);
    const lane = tab?.mesh?.lanes?.find((l) => l.id === laneId);
    if (lane) lane.stagePrompt = String(val || "").trim();
  },
  wfSetStageNote(tid, laneId, agentId, val) {
    const tab = tabById(tid);
    const lane = tab?.mesh?.lanes?.find((l) => l.id === laneId);
    if (!lane) return;
    lane.stageNotes = lane.stageNotes || {};
    lane.stageNotes[agentId] = String(val || "").trim();
  },
  wfUnlinkMemberFromLane(tid, laneId, agentId) {
    const tab = tabById(tid);
    const lane = tab?.mesh?.lanes?.find((l) => l.id === laneId);
    if (!lane) return;
    lane.memberIds = (lane.memberIds || []).filter((id) => id !== agentId);
    meshSyncUI(tab);
    toastInfo(`已将 @${agentId} 移出「${lane.name}」（原阶段终端保留）`);
  },
  wfOpenLinkMembersPop(ev, tid, laneId) {
    if (ev) ev.stopPropagation();
    const anchor = ev?.currentTarget || document.querySelector(`[data-lane-link-btn="${laneId}"]`);
    const tab = tabById(tid);
    const lanes = tab?.mesh?.lanes || [];
    const lIdx = lanes.findIndex((l) => l.id === laneId);
    const lane = lanes[lIdx];
    if (!lane || !anchor) return;
    const prevLane = lIdx > 0 ? lanes[lIdx - 1] : null;
    const live = (tab.panes || []).filter((p) => !p.picking && !(p.agent && p.agent.standby));
    const inSet = new Set(lane.memberIds || []);
    A.wfMountPop(anchor, "list", `
      <div class="mp-col-title" style="padding:4px 8px">复用已有成员终端参与「${esc(lane.name)}」</div>
      ${prevLane && (prevLane.memberIds || []).length ? `<button type="button" class="wf-pop-opt active" data-link-prev-all onclick="A.wfLinkPrevStageAll('${tid}','${laneId}')">${I("bolt", "sm")} 一键拉入「${esc(prevLane.name)}」全部成员汇合联调</button>` : ""}
      ${live.map((p, idx) => {
        const ag = ensurePaneAgent(p, idx);
        const r = roleTagMeta(inferRoleTagId(ag));
        const on = inSet.has(ag.id);
        return `<button type="button" class="wf-pop-opt ${on ? "active" : ""}" data-link-toggle="${esc(ag.id)}" onclick="A.wfToggleLinkMember('${tid}','${laneId}','${esc(ag.id)}')">
          <span style="width:14px;display:inline-block;font-weight:800">${on ? "✓" : ""}</span>
          <span class="mt-role-chip ${esc(r.id)}">${esc(r.label)}</span>
          <span>@${esc(ag.id)}</span>
        </button>`;
      }).join("")}
    `);
  },
  wfLinkPrevStageAll(tid, laneId) {
    const tab = tabById(tid);
    const lanes = tab?.mesh?.lanes || [];
    const lIdx = lanes.findIndex((l) => l.id === laneId);
    const lane = lanes[lIdx];
    const prevLane = lIdx > 0 ? lanes[lIdx - 1] : null;
    if (!lane || !prevLane) return;
    lane.relation = "joint";
    (prevLane.memberIds || []).forEach((aid) => {
      if (!lane.memberIds.includes(aid)) lane.memberIds.push(aid);
    });
    closeWfCardPop();
    meshSyncUI(tab);
    toastInfo(`已将「${prevLane.name}」全员拉入「${lane.name}」汇合联调`);
  },
  wfToggleLinkMember(tid, laneId, agentId) {
    const tab = tabById(tid);
    const lane = tab?.mesh?.lanes?.find((l) => l.id === laneId);
    if (!lane) return;
    lane.memberIds = lane.memberIds || [];
    if (lane.memberIds.includes(agentId)) {
      lane.memberIds = lane.memberIds.filter((x) => x !== agentId);
    } else {
      lane.memberIds.push(agentId);
      if (lane.memberIds.length >= 2 && lane.relation === "parallel") lane.relation = "joint";
    }
    closeWfCardPop();
    meshSyncUI(tab);
    const btn = document.querySelector(`[data-lane-link-btn="${laneId}"]`);
    if (btn) A.wfOpenLinkMembersPop({ stopPropagation() {}, currentTarget: btn }, tid, laneId);
  },
  wfInsertStageAt(tid, idx) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    closeWfCardPop();
    const lanes = ensureWorkflowGroups(tab);
    const pos = Math.max(0, Math.min(lanes.length, Number(idx)));
    const newLane = {
      id: nid("ln"),
      name: `阶段 ${lanes.length + 1}`,
      relation: "parallel",
      handoff: pos < lanes.length ? "流转下一步" : "",
      rejectTo: "",
      memberIds: [],
    };
    if (pos > 0 && !lanes[pos - 1].handoff) lanes[pos - 1].handoff = "流转下一步";
    lanes.splice(pos, 0, newLane);
    tab.mesh.gear = "pipeline";
    meshSyncUI(tab);
  },
  wfRemoveLane(tid, laneId) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    closeWfCardPop();
    const lanes = ensureWorkflowGroups(tab);
    if (lanes.length <= 1) return toastInfo("至少保留 1 个阶段");
    const idx = lanes.findIndex((l) => l.id === laneId);
    if (idx < 0) return;
    const victim = lanes[idx];
    lanes.splice(idx, 1);
    const dst = lanes[Math.max(0, idx - 1)] || lanes[0];
    (victim.memberIds || []).forEach((mid) => {
      if (dst && !dst.memberIds.includes(mid)) dst.memberIds.push(mid);
    });
    lanes.forEach((l) => { if (l.rejectTo === laneId) l.rejectTo = ""; });
    meshSyncUI(tab);
  },
  wfMountPop(anchorEl, cls, html) {
    closeWfCardPop();
    if (!anchorEl) return;
    anchorEl.classList.add("open");
    const pop = document.createElement("div");
    pop.id = "wfCardPop";
    pop.className = `wf-card-pop ${cls}`;
    pop.innerHTML = html;
    pop.addEventListener("pointerdown", (ev) => ev.stopPropagation());
    document.body.appendChild(pop);
    const r = anchorEl.getBoundingClientRect();
    const pr = pop.getBoundingClientRect();
    const left = Math.max(10, Math.min(r.left, window.innerWidth - pr.width - 12));
    const top = (r.bottom + 6 + pr.height > window.innerHeight - 10)
      ? Math.max(10, r.top - pr.height - 6)
      : (r.bottom + 6);
    pop.style.left = `${left}px`;
    pop.style.top = `${top}px`;
  },
  wfEditHandoff(ev, tid, laneId) {
    ev.stopPropagation();
    const tab = tabById(tid);
    const lane = tab?.mesh?.lanes?.find((l) => l.id === laneId);
    if (!lane) return;
    const presets = ["派发并行", "派单实现", "联调提测", "提交审计", "验收发布"];
    A.wfMountPop(ev.currentTarget, "list", `
      <div class="mp-col-title" style="padding:4px 8px">流转到下一阶段标签</div>
      ${presets.map((lbl) => `<button type="button" class="wf-pop-opt ${lane.handoff === lbl ? "active" : ""}" onclick="A.wfSetHandoff('${tid}','${lane.id}','${lbl}')">${lbl}</button>`).join("")}
      <div class="mp-add-row" style="padding:4px 6px">
        <input id="wfHandoffInp" type="text" value="${esc(lane.handoff || "")}" placeholder="自定义标签…" onkeydown="if(event.key==='Enter'){event.preventDefault();A.wfSetHandoff('${tid}','${lane.id}',this.value)}">
        <button type="button" onclick="A.wfSetHandoff('${tid}','${lane.id}',document.getElementById('wfHandoffInp').value)">确定</button>
      </div>
    `);
  },
  wfSetHandoff(tid, laneId, val) {
    const tab = tabById(tid);
    const lane = tab?.mesh?.lanes?.find((l) => l.id === laneId);
    if (lane) lane.handoff = String(val || "").trim();
    closeWfCardPop();
    if (tab) meshSyncUI(tab);
  },
  wfOpenCliPop(ev, tid, paneId) {
    ev.stopPropagation();
    const tab = tabById(tid);
    const p = tab?.panes?.find((x) => x.id === paneId);
    if (!p || !p.agent) return;
    A.wfMountPop(ev.currentTarget, "list", CLI_ENGINES.map((e) => `
      <button type="button" class="wf-pop-opt ${p.agent.engine === e.id ? "active" : ""}" data-pop-cli="${e.id}" onclick="A.wfPickCardCli('${tid}','${paneId}','${e.id}')">
        <span class="wfc-cli-dot ${e.id}"></span>
        <span>${esc(e.name.replace(" CLI", ""))}</span>
      </button>
    `).join(""));
  },
  wfPickCardCli(tid, paneId, engId) {
    const tab = tabById(tid);
    const p = tab?.panes?.find((x) => x.id === paneId);
    if (!p || !p.agent) return;
    const eng = cliEngineById(engId);
    const { modelName, effort } = splitModelEffort(eng.defaultModel, eng.id);
    p.agent.engine = eng.id;
    p.agent.model = formatModelEffort(modelName, effort);
    p.agent.cliLabel = makeCliLabel(p.agent);
    if (!p.adoptedFrom && !p.busy) {
      if (p.agent.standby) {
        p.lines = [
          { text: `[Standby 待命] @${p.agent.id}（${p.agent.cliLabel}）配置为 @${p.agent.standbyFor} 的后备替补`, cls: "dim" },
          { text: "平时不启动进程、不占分屏与额度；触发切替补时将自动接管工作目录、分支与讨论板上下文。", cls: "dim" },
        ];
      } else {
        seedAgentPane(tab, p, p.agent);
      }
    }
    closeWfCardPop();
    meshSyncUI(tab);
    if (eng.id === "custom") {
      setTimeout(() => document.querySelector(`[data-custom-cmd="${paneId}"]`)?.focus(), 20);
    }
  },
  wfOpenModelPop(ev, tid, paneId, anchorOverride = null) {
    if (ev) ev.stopPropagation();
    const anchor = anchorOverride || ev?.currentTarget;
    const tab = tabById(tid);
    const p = tab?.panes?.find((x) => x.id === paneId);
    if (!p || !p.agent || !anchor) return;
    const { modelName, effort } = splitModelEffort(p.agent.model, p.agent.engine);
    const models = modelsForEngine(p.agent.engine);
    if (!models.includes(modelName)) models.unshift(modelName);
    A.wfMountPop(anchor, "cascade", `
      <div class="mp-col">
        <div class="mp-col-title">Model（支持自定义）</div>
        ${models.map((mName) => `<button type="button" class="mp-opt ${modelName === mName ? "active" : ""}" data-pop-model="${esc(mName)}" onclick="A.wfPickCardModel('${tid}','${paneId}','${esc(mName)}')">
          <span class="mp-opt-name">${esc(mName)}</span>
          ${modelName === mName ? I("chev", "sm") : ""}
        </button>`).join("")}
        <div class="mp-add-row">
          <input id="wfPopCustomModel" type="text" placeholder="自定义模型名…" onkeydown="if(event.key==='Enter'){event.preventDefault();A.wfAddCardCustomModel('${tid}','${paneId}')}">
          <button type="button" onclick="A.wfAddCardCustomModel('${tid}','${paneId}')">+ 添加</button>
        </div>
      </div>
      <div class="mp-col efforts">
        <div class="mp-col-title">Thinking effort</div>
        ${THINKING_EFFORTS.map((ef) => `<button type="button" class="mp-opt ${effort === ef.id ? "active" : ""}" data-pop-effort="${ef.id}" onclick="A.wfPickCardEffort('${tid}','${paneId}','${ef.id}')">
          <span>${esc(ef.label)}</span>
          ${effort === ef.id ? I("check", "sm") : ""}
        </button>`).join("")}
      </div>
    `);
  },
  wfApplyCardModelEffort(tab, p, modelName, effort) {
    p.agent.model = formatModelEffort(modelName, effort);
    p.agent.cliLabel = makeCliLabel(p.agent);
    if (!p.adoptedFrom && !p.busy && !p.agent.standby) seedAgentPane(tab, p, p.agent);
  },
  wfPickCardModel(tid, paneId, modelName) {
    const tab = tabById(tid);
    const p = tab?.panes?.find((x) => x.id === paneId);
    if (!p || !p.agent) return;
    const { effort } = splitModelEffort(p.agent.model, p.agent.engine);
    A.wfApplyCardModelEffort(tab, p, modelName, effort);
    closeWfCardPop();
    meshSyncUI(tab);
    const newBtn = document.querySelector(`[data-card-model="${paneId}"]`);
    if (newBtn) A.wfOpenModelPop(null, tid, paneId, newBtn);
  },
  wfPickCardEffort(tid, paneId, effort) {
    const tab = tabById(tid);
    const p = tab?.panes?.find((x) => x.id === paneId);
    if (!p || !p.agent) return;
    const { modelName } = splitModelEffort(p.agent.model, p.agent.engine);
    A.wfApplyCardModelEffort(tab, p, modelName, effort);
    closeWfCardPop();
    meshSyncUI(tab);
    if (eng.id === "custom") {
      setTimeout(() => document.querySelector(`[data-custom-cmd="${paneId}"]`)?.focus(), 20);
    }
  },
  wfAddCardCustomModel(tid, paneId) {
    const tab = tabById(tid);
    const p = tab?.panes?.find((x) => x.id === paneId);
    const inp = document.getElementById("wfPopCustomModel");
    const name = (inp?.value || "").trim();
    if (!p || !p.agent || !name) return toastInfo("请输入自定义模型名");
    S.customModels = S.customModels || {};
    S.customModels[p.agent.engine] = S.customModels[p.agent.engine] || [];
    if (!S.customModels[p.agent.engine].includes(name)) S.customModels[p.agent.engine].push(name);
    const { effort } = splitModelEffort(p.agent.model, p.agent.engine);
    A.wfApplyCardModelEffort(tab, p, name, effort);
    closeWfCardPop();
    meshSyncUI(tab);
    const newBtn = document.querySelector(`[data-card-model="${paneId}"]`);
    if (newBtn) A.wfOpenModelPop(null, tid, paneId, newBtn);
    toastInfo(`已添加自定义模型 ${name}`);
  },
  wfOpenLoopPop(ev, tid, laneId) {
    ev.stopPropagation();
    const tab = tabById(tid);
    const lanes = tab?.mesh?.lanes || [];
    const sIdx = lanes.findIndex((l) => l.id === laneId);
    const lane = lanes[sIdx];
    if (!lane) return;
    const upstream = lanes.slice(0, sIdx).map((l, idx) => ({ id: l.id, num: idx + 1, name: l.name }));
    A.wfMountPop(ev.currentTarget, "list", `
      <div class="mp-col-title" style="padding:4px 8px">不通过打回目标阶段</div>
      <button type="button" class="wf-pop-opt ${!lane.rejectTo ? "active" : ""}" onclick="A.wfSetLaneRejectTo('${tid}','${laneId}','')">无（顺序向下流转）</button>
      ${upstream.map((u) => `<button type="button" class="wf-pop-opt ${lane.rejectTo === u.id ? "active" : ""}" data-loop-opt="${u.id}" onclick="A.wfSetLaneRejectTo('${tid}','${laneId}','${u.id}')">↺ 打回第 ${u.num} 阶段 · ${esc(u.name)}</button>`).join("")}
    `);
  },
  wfSetLaneRejectTo(tid, laneId, targetId) {
    const tab = tabById(tid);
    const lane = tab?.mesh?.lanes?.find((l) => l.id === laneId);
    if (lane) lane.rejectTo = targetId || "";
    closeWfCardPop();
    if (tab) meshSyncUI(tab);
  },
  wfPlacePaneIntoTarget(tab, p, target, keepUpstreamOnJoint = false) {
    const lanes = ensureWorkflowGroups(tab);
    const ag = ensurePaneAgent(p, tab.panes.indexOf(p));
    if (tab.mesh.workDesign && target.type === "pool") return "加入团队成员";
    const dstLaneCandidate = target.type === "stage" ? lanes.find((l) => l.id === target.laneId) : null;
    if (tab.mesh.workDesign && workIsMonitor(dstLaneCandidate,ag.id)) return '保留为本工作的裁决者';
    const dstIdx = dstLaneCandidate ? lanes.indexOf(dstLaneCandidate) : -1;
    const homeIdx = lanes.findIndex((l) => (l.memberIds || []).includes(ag.id));
    const linkOnly = tab.mesh.workDesign || (keepUpstreamOnJoint && dstLaneCandidate && dstLaneCandidate.relation === "joint" && homeIdx >= 0 && homeIdx < dstIdx);
    if (!linkOnly) {
      lanes.forEach((l) => {
        l.memberIds = (l.memberIds || []).filter((id) => id !== ag.id);
      });
    }
    if (target.type === "standby" && target.primaryId && target.primaryId !== ag.id) {
      const prevBak = findStandbyFor(tab, target.primaryId);
      if (prevBak && prevBak !== p) {
        prevBak.agent.standby = false;
        prevBak.agent.standbyFor = "";
        const ownerLane = lanes.find((l) => (l.memberIds || []).includes(target.primaryId)) || lanes[0];
        if (ownerLane && !ownerLane.memberIds.includes(prevBak.agent.id)) ownerLane.memberIds.push(prevBak.agent.id);
      }
      const priPane = tab.panes.find((x) => x.agent && x.agent.id === target.primaryId);
      if (priPane && priPane.agent) ag.roleTag = inferRoleTagId(priPane.agent);
      ag.standby = true;
      ag.standbyFor = target.primaryId;
      tab.layout = splitTreeRemove(tab.layout, p.id);
      tab.mesh.openPaneIds = splitTreeIds(tab.layout);
      return `设为 @${target.primaryId} 的预备`;
    }
    ag.standby = false;
    ag.standbyFor = "";
    if (!p.adoptedFrom && p.lines.length <= 2) seedAgentPane(tab, p, ag);
    if (target.type === "new-stage") {
      const pos = Math.max(0, Math.min(lanes.length, Number(target.insertAt || lanes.length)));
      const newLane = {
        id: nid("ln"),
        name: `阶段 ${lanes.length + 1}`,
        relation: "parallel",
        handoff: pos < lanes.length ? "流转下一步" : "",
        rejectTo: "",
        memberIds: [ag.id],
      };
      if (pos > 0 && !lanes[pos - 1].handoff) lanes[pos - 1].handoff = "流转下一步";
      lanes.splice(pos, 0, newLane);
      tab.mesh.gear = "pipeline";
      return `放入新阶段「${newLane.name}」`;
    }
    const dstLane = dstLaneCandidate || lanes[0];
    if (dstLane && !dstLane.memberIds.includes(ag.id)) {dstLane.memberIds.push(ag.id);if(tab.mesh.workDesign&&dstLane.kind==='review')workReviewReset(dstLane,true);}
    return linkOnly ? `复用终端加入「${dstLane.name}」联调` : `放入「${dstLane ? dstLane.name : "当前阶段"}」`;
  },
  wfHandleCanvasDrop(tid, payload, target) {
    const tab = tabById(tid);
    if (!tab || !tab.mesh) return;
    if (payload.kind === "tab") {
      A.wfAdoptRunningTab(tid, payload.srcTabId, payload.srcPaneId, target);
      return;
    }
    if (payload.kind === "cli") {
      const p = A.wfCreateFreshAgentInTab(tab, payload.cliId, {
        standbyFor: target.type === "standby" ? target.primaryId : "",
      });
      const desc = A.wfPlacePaneIntoTarget(tab, p, target);
      meshSyncUI(tab);
      if (payload.cliId === "custom") {
        setTimeout(() => document.querySelector(`[data-custom-cmd="${p.id}"]`)?.focus(), 20);
      }
      toastInfo(`已添加 @${p.agent.id} 并${desc}`);
      return;
    }
    if (payload.kind === "agent") {
      const p = tab.panes.find((x) => x.id === payload.paneId);
      if (!p) return;
      if (tab.mesh.workDesign && payload.srcLaneId && target.type === "stage") {
        A.workMoveMember(tid, payload.paneId, payload.srcLaneId, target.laneId, !!payload.copy);
        return;
      }
      const desc = A.wfPlacePaneIntoTarget(tab, p, target, true);
      meshSyncUI(tab);
      toastInfo(`${tab.mesh.workDesign && p.agent ? agentDisplayName(p.agent) : `@${p.agent.id}`} 已${desc}`);
    }
  },
  wfAdoptRunningTab(wsTabId, srcTabId, srcPaneId = "", target = { type: "stage" }) {
    const wsTab = tabById(wsTabId);
    const srcTab = tabById(srcTabId);
    if (!wsTab || !wsTab.mesh || !srcTab || wsTab.id === srcTab.id) return;
    if(wsTab.mesh.workDesign) {
      const incoming=srcTab.type==='term'?srcTab.sess:srcTab.type==='workspace'&&!srcTab.mesh?.enabled?(srcPaneId?srcTab.panes.find(p=>p.id===srcPaneId):srcTab.panes[0]):null;
      if(!incoming||incoming.ended)return toastInfo('此 Tab 当前没有可加入的运行会话');
      if(wsTab.panes.includes(incoming)) {A.wfPlacePaneIntoTarget(wsTab,incoming,target);A.workPerson(wsTabId,incoming.id);return;}
      if(S.tabs.some(t=>t.id!==wsTabId&&t.mesh?.enabled&&t.panes?.includes(incoming)))return toastInfo('此会话已加入另一协作工作区');
      const known=incoming.runningCliTag||(/\b(claude|codex|kiro|gemini|agy)\b/i.test((incoming.hist||[]).join(' '))?detectSessionCliMeta(incoming).engine:'');
      if(!known)return toastInfo('请先在成员列表中指定这个 Tab 正在运行的 Agent 工具');
      const det=detectSessionCliMeta(incoming);
      incoming.tabId=wsTab.id;incoming.adoptedFrom=srcTab.title;
      incoming.agent={id:nid('member'),displayName:srcTab.title,sourceTabId:srcTab.id,engine:known,model:det.model,cliLabel:makeCliLabel({engine:known,model:det.model}),stance:'peer',roleTitle:'协作者',standby:false,cwd:det.cwd,bridge:incoming.local?'local':'ssh-r',prompt:'',customBin:''};
      wsTab.panes.push(incoming);workRefreshMemberState(incoming);
      A.wfPlacePaneIntoTarget(wsTab,incoming,target);
      wsTab.mesh.workSelected='members';wsTab.mesh.workPersonId=incoming.id;wsTab.mesh.memberPanel='setup';
      meshSyncUI(wsTab);renderTabstrip();return;
    }
    let incoming = null;
    let srcLabel = srcTab.title;
    const wasRenamed = !!srcTab.customTitle;
    if (srcTab.type === "term" && srcTab.sess) {
      incoming = srcTab.sess;
      const idx = S.tabs.findIndex((x) => x.id === srcTab.id);
      if (idx >= 0) S.tabs.splice(idx, 1);
    } else if (srcTab.type === "workspace" && !(srcTab.mesh && srcTab.mesh.enabled)) {
      const pIdx = srcPaneId ? srcTab.panes.findIndex((x) => x.id === srcPaneId) : 0;
      if (pIdx < 0 || !srcTab.panes[pIdx]) return;
      incoming = srcTab.panes[pIdx];
      srcLabel = wasRenamed ? srcTab.title : `${srcTab.title} · ${incoming.local ? "Local" : (incoming.host?.name || "SSH")}`;
      srcTab.panes.splice(pIdx, 1);
      if (!srcTab.panes.length) {
        const tIdx = S.tabs.findIndex((x) => x.id === srcTab.id);
        if (tIdx >= 0) S.tabs.splice(tIdx, 1);
      } else {
        srcTab.layout = buildBalancedSplitLayout(srcTab.panes);
        srcTab.focused = 0;
      }
    }
    if (!incoming) return;
    const det = detectSessionCliMeta(incoming);
    const preferredBase = wasRenamed ? (sanitizeAgentAlias(srcTab.title) || `${det.engine}-live`) : `${det.engine}-live`;
    let baseId = preferredBase;
    let n = 1;
    while ((wsTab.panes || []).some((x) => x.agent && x.agent.id === baseId)) {
      n += 1;
      baseId = `${preferredBase}-${n}`;
    }
    const rTagId = inferRoleTagId({ id: baseId, roleTitle: wasRenamed ? srcTab.title : "", stance: wsTab.mesh.gear === "peer" ? "peer" : "coder" });
    const rMeta = roleTagMeta(rTagId);
    incoming.tabId = wsTab.id;
    incoming.adoptedFrom = srcLabel;
    incoming.agent = {
      id: baseId,
      displayName: wasRenamed ? srcTab.title : "",
      engine: det.engine,
      model: det.model,
      cliLabel: makeCliLabel({ engine: det.engine, model: det.model }),
      stance: rMeta.stance,
      roleTag: rTagId,
      roleTitle: wasRenamed ? srcTab.title.trim() : `${rMeta.label}接入终端`,
      standby: false,
      standbyFor: "",
      cwd: det.cwd,
      bridge: incoming.local ? "local" : "ssh-r",
      prompt: rMeta.prompt,
      customBin: "",
    };
    appendLine(incoming, `[Harbor 无缝接入] 已从独立 Tab「${srcLabel}」以 @${incoming.agent.id} 直接拉入当前协作工作区（原进程与终端上下文完整保留，HARBOR_BOARD_DIR=/tmp/harbor-board/${wsTab.id}）`, "ok");
    wsTab.panes.push(incoming);
    const placeDesc = A.wfPlacePaneIntoTarget(wsTab, incoming, target);
    if (!incoming.agent.standby && wsTab.mesh.viewMode !== "canvas") {
      wsTab.mesh.openPaneIds = [incoming.id];
      wsTab.layout = { type: "leaf", paneId: incoming.id };
      wsTab.focused = wsTab.panes.indexOf(incoming);
    }
    wsTab.mesh.messages.push({
      id: nid("m"), time: now(), from: `@${incoming.agent.id}`, fromCli: `接入运行中 Tab · ${incoming.agent.cliLabel}`, to: "@all", kind: "note", tag: "接入运行中终端",
      text: `已将正在运行的终端「${srcLabel}」作为 @${incoming.agent.id} 无缝拉入协作并${placeDesc}，原终端上下文不中断。`,
      refs: [incoming.agent.cwd],
    });
    meshSyncUI(wsTab);
    if (!isAndroid()) renderTabstrip();
    toastInfo(`已将运行中终端拉入协作：@${incoming.agent.id}`);
  },
  wfQuickAdoptTab(wsTabId, srcTabId, srcPaneId = "") {
    if (_wfDragSuppress) return;
    const tab = tabById(wsTabId);
    if (!tab || !tab.mesh) return;
    const lanes = ensureWorkflowGroups(tab);
    const targetLane = lanes[tab.mesh.gear === "peer" ? 0 : Math.min(1, lanes.length - 1)] || lanes[0];
    A.wfAdoptRunningTab(wsTabId, srcTabId, srcPaneId, { type: "stage", laneId: targetLane?.id });
  },
  wfSpawnDemoRunningTab(wsTabId, kind) {
    S._demoLiveSeq = (S._demoLiveSeq || 0) + 1;
    const presets = [
      { hostId: "h2", cli: "claude", cmd: "claude --model sonnet-4.6 --thinking high", cwd: "/srv/order-svc", line: "● Claude Code 已加载 /srv/order-svc 上下文 (18.4k tokens)，正在等待新指令…" },
      { hostId: "local", cli: "codex", cmd: "codex -m gpt-5.4 -c reasoning_effort=high", cwd: "~/repos/pay-core", line: "● Codex CLI 已就绪，当前分支 feat/idempotent-pay (clean)…" },
      { hostId: "h1", cli: "gemini", cmd: "gemini -m 2.5-pro --thinking-level high", cwd: "/srv/api-gw", line: "● Gemini CLI 正在驻留 /srv/api-gw 网关诊断会话…" },
    ];
    const pick = presets[kind==='ssh'?0:kind==='local'?1:(S._demoLiveSeq - 1) % presets.length];
    const isLocal = pick.hostId === "local";
    const host = isLocal ? hostById("h4") : (hostById(pick.hostId) || S.hosts.find((h) => h.type === "ssh"));
    const title = `${isLocal ? "Local" : host.name} · ${pick.cli}`;
    const newTab = {
      id: nid("t"),
      type: "term",
      title,
      icon: isLocal ? osIco.local : (osIco[host.os] || I("server")),
      local: isLocal,
    };
    const sess = newSession(newTab.id, { host, local: isLocal });
    sess.runningCliTag = pick.cli;
    sess.prompt = isLocal ? `nian@local:${pick.cwd}$ ` : `${host.user || "nian"}@${host.name}:${pick.cwd}$ `;
    sess.hist.push(pick.cmd);
    appendSeed(sess, [
      [`$ ${pick.cmd}`, "white"],
      [pick.line, "cyan"],
    ]);
    newTab.sess = sess;
    S.tabs.push(newTab);
    if (wsTabId) S.activeTab = wsTabId;
    render();
    toastInfo(`已在顶部标签栏打开运行中终端「${title}」，可在成员列表加入，也可直接拖入工作`);
  },
  promoteTermToMesh(termTabId) {
    const tab = tabById(termTabId);
    if (!tab || tab.type !== "term" || !tab.sess) return;
    const origTitle = tab.title;
    const wasRenamed = !!tab.customTitle;
    const sess = tab.sess;
    const det = detectSessionCliMeta(sess);
    const mainId = wasRenamed ? (sanitizeAgentAlias(origTitle) || `${det.engine}-main`) : `${det.engine}-main`;
    const rTagId = inferRoleTagId({ id: mainId, roleTitle: wasRenamed ? origTitle : "", stance: "peer" });
    const rMeta = roleTagMeta(rTagId);
    sess.adoptedFrom = origTitle;
    sess.agent = {
      id: mainId,
      displayName: wasRenamed ? origTitle : "",
      engine: det.engine,
      model: det.model,
      cliLabel: makeCliLabel({ engine: det.engine, model: det.model }),
      stance: rMeta.stance,
      roleTag: rTagId,
      roleTitle: wasRenamed ? origTitle.trim() : "主发起终端",
      standby: false,
      standbyFor: "",
      cwd: det.cwd,
      bridge: sess.local ? "local" : "ssh-r",
      prompt: rMeta.prompt,
      customBin: "",
    };
    appendLine(sess, `[Harbor 原地升级协作] 已保留当前运行中终端进程，可在编排画布中拉入其他运行中 Tab 或添加新 CLI 共同协作`, "ok");
    Object.assign(tab, {
      type: "workspace",
      title: `Agent 协作 · ${origTitle}`,
      icon: I("nodes"),
      sess: null,
      panes: [sess],
      focused: 0,
      broadcast: false,
      workspaceEnter: true,
    });
    const m = ensureWorkspaceMesh(tab);
    m.enabled = true;
    m.mode = "peer";
    m.gear = "peer";
    m.policy = "majority";
    m.maxRounds = 2;
    m.viewMode = "canvas";
    m.boardOpen = true;
    m.boardPinned = true;
    m.openPaneIds = [sess.id];
    m.lanes = [{ id: "l-peer", name: "平级讨论", relation: "debate", handoff: "", rejectTo: "", memberIds: [sess.agent.id] }];
    m.messages = [{
      id: nid("m"), time: now(), from: `@${sess.agent.id}`, fromCli: `原地升级 · ${sess.agent.cliLabel}`, to: "@all", kind: "human", tag: "原地开启协作",
      text: `已从运行中终端「${origTitle}」原地开启多 Agent 协作：可在画布继续拉入其他运行中 Tab 或添加新模型组成平级圆桌/研发流水线。`,
    }];
    rebuildWorkspaceVisibleLayout(tab);
    render();
    toastInfo(`已将「${origTitle}」原地升级为多 Agent 协作`);
  },
});

/* ---------- Session Restore, Reopen Closed Stack & Quit Confirm (FR-24) ---------- */
const SESSION_SNAP_KEY = "harbor_session_snapshot_v1";

function cloneHostMeta(h) {
  if (!h) return null;
  return { id: h.id, name: h.name, user: h.user || "", port: h.port || 22, type: h.type || "ssh", os: h.os || "generic", addr: h.addr || "", via: h.via || "", group: h.group || "", auth: h.auth || "", unsaved: !!h.unsaved };
}

function serializeLayoutNode(node, panes) {
  if (!node) return null;
  if (node.type === "leaf") {
    const idx = panes.findIndex((p) => p.id === node.paneId);
    return { type: "leaf", paneIdx: Math.max(0, idx) };
  }
  return {
    type: "split",
    dir: node.dir,
    ratio: node.ratio || 0.5,
    a: serializeLayoutNode(node.a, panes),
    b: serializeLayoutNode(node.b, panes),
  };
}

function hydrateLayoutNode(node, panes) {
  if (!node) return null;
  if (node.type === "leaf") {
    const p = panes[node.paneIdx] || panes[0];
    return p ? { type: "leaf", paneId: p.id } : null;
  }
  const a = hydrateLayoutNode(node.a, panes);
  const b = hydrateLayoutNode(node.b, panes);
  if (!a || !b) return a || b;
  return { type: "split", dir: node.dir || "h", ratio: node.ratio || 0.5, a, b };
}

function captureTabSnapshot(t, idx) {
  if (!t) return null;
  if (t.type === "term" && t.sess) {
    return {
      type: "term",
      title: t.title,
      customTitle: !!t.customTitle,
      local: !!t.sess.local,
      hostId: t.sess.host?.id || null,
      hostMeta: cloneHostMeta(t.sess.host),
      watch: !!t.sess.watch,
      index: idx,
    };
  }
  if (t.type === "workspace" && Array.isArray(t.panes)) {
    return {
      type: "workspace",
      title: t.title,
      customTitle: !!t.customTitle,
      broadcast: !!t.broadcast,
      focused: t.focused || 0,
      layout: serializeLayoutNode(t.layout, t.panes),
      panes: t.panes.map((p) => ({
        local: !!p.local,
        picking: !!p.picking,
        hostId: p.host?.id || null,
        hostMeta: cloneHostMeta(p.host),
        watch: !!p.watch,
        broadcastMuted: !!p.broadcastMuted,
      })),
      index: idx,
    };
  }
  if (t.type === "remote" && t.host) {
    if (t.host.unsaved) return null;
    const c = t.remote || {};
    return {
      type: "remote",
      title: t.title,
      customTitle: !!t.customTitle,
      hostId: t.host.id || null,
      hostMeta: cloneHostMeta(t.host),
      remoteCfg: {
        resolution: c.resolution || "auto",
        customW: c.customW || 1600,
        customH: c.customH || 900,
        colorDepth: c.colorDepth || "32",
        audio: t.host.type === "rdp" ? !!c.audio : false,
        clipboard: c.clipboard || "both",
        keyPassthrough: c.keyPassthrough !== undefined ? !!c.keyPassthrough : true,
        detached: !!c.detached,
      },
      index: idx,
    };
  }
  return null;
}

function captureSessionSnapshot(cleanExit, restoreOnLaunch) {
  const hostTabs = [];
  let activeHostIdx = 0;
  S.tabs.forEach((t, idx) => {
    if ((t.type === "term" || t.type === "workspace" || t.type === "remote") && !t.peer) {
      if (t.id === S.activeTab) activeHostIdx = hostTabs.length;
      const snap = captureTabSnapshot(t, idx);
      if (snap) hostTabs.push(snap);
    }
  });
  return {
    version: 1,
    savedAt: Date.now(),
    cleanExit: !!cleanExit,
    restoreOnLaunch: !!restoreOnLaunch,
    activeHostIdx,
    sftp: S.sftp ? { left: S.sftp.left || null, right: S.sftp.right || null } : null,
    tabs: hostTabs,
  };
}

function persistSessionSnapshot(snap) {
  try {
    if (!snap || !snap.tabs || !snap.tabs.length) localStorage.removeItem(SESSION_SNAP_KEY);
    else localStorage.setItem(SESSION_SNAP_KEY, JSON.stringify(snap));
  } catch (_) {}
}

function loadSessionSnapshot() {
  try {
    const raw = localStorage.getItem(SESSION_SNAP_KEY);
    return raw ? JSON.parse(raw) : null;
  } catch (_) { return null; }
}

function hostNeedsInteractiveAuth(h) {
  return !!(h && h.type !== "local" && (h.auth === "ask" || !h.user));
}

function recreateTabFromSnapshot(snap, opts = {}) {
  const lazy = !!opts.lazy;
  const reason = opts.reason || "reopen";
  const resolveHost = (hostId, meta) => (hostId && hostById(hostId)) ? { ...hostById(hostId) } : (meta ? { ...meta } : { ...hostById("h2") });
  if (snap.type === "term") {
    const isLocal = !!snap.local;
    const host = isLocal ? { ...hostById("h4") } : resolveHost(snap.hostId, snap.hostMeta);
    const needsAuth = !isLocal && hostNeedsInteractiveAuth(host);
    const paused = lazy || needsAuth;
    const tab = {
      id: nid("t"),
      type: "term",
      title: snap.title || (isLocal ? "Local" : host.name),
      customTitle: !!snap.customTitle,
      icon: isLocal ? osIco.local : (osIco[host.os] || I("server")),
      local: isLocal,
      lazyPaused: paused,
      lazyNeedsAuth: needsAuth,
      justAdded: true,
    };
    tab.sess = newSession(tab.id, { host, local: isLocal });
    tab.sess.watch = !!snap.watch;
    if (paused) {
      appendSeed(tab.sess, [
        [needsAuth ? `[已恢复布局 · 此主机需交互认证，已暂挂防启动弹窗轰炸]` : `[已恢复上次工作台布局 · 惰性挂起（未落盘明文输出）]`, "dim"],
        [`点击上方「立即连接」建立新会话（${isLocal ? "本地 zsh" : `ssh ${host.user || "user"}@${host.name}:${host.port || 22}`}）`, "dim"],
      ]);
    } else {
      appendSeed(tab.sess, [
        [reason === "stack" ? `[已从最近关闭栈恢复 · ⌘⇧T（未缓存明文输出）]` : `[已自动恢复上次会话布局 · 未落盘明文输出]`, "dim"],
        ...(isLocal ? [["Harbor local shell — zsh (login) · cwd 已还原", "dim"]] : MOTD.map((l) => [l, ""])),
      ]);
    }
    return tab;
  }
  if (snap.type === "workspace") {
    const tab = {
      id: nid("t"),
      type: "workspace",
      title: snap.title || "Workspace",
      customTitle: !!snap.customTitle,
      icon: I("cols"),
      panes: [],
      layout: null,
      focused: snap.focused || 0,
      broadcast: !!snap.broadcast,
      lazyPaused: lazy,
      justAdded: true,
    };
    tab.panes = (snap.panes || []).map((ps) => {
      const isLocal = !!ps.local;
      const host = isLocal ? { ...hostById("h4") } : resolveHost(ps.hostId, ps.hostMeta);
      const sess = newSession(tab.id, { host, local: isLocal });
      sess.picking = !!ps.picking;
      sess.watch = !!ps.watch;
      sess.broadcastMuted = !!ps.broadcastMuted;
      if (!sess.picking) {
        appendSeed(sess, lazy
          ? [[`[Workspace 分屏布局已恢复 · 惰性挂起（未缓存明文输出）]`, "dim"]]
          : [[reason === "stack" ? `[已恢复 Workspace 分屏（⌘⇧T）]` : `[已恢复 Workspace 分屏布局]`, "dim"], ...(isLocal ? [["Harbor local shell — zsh", "dim"]] : MOTD.slice(0, 2).map((l) => [l, ""]))]
        );
      }
      return sess;
    });
    if (!tab.panes.length) {
      const s0 = newSession(tab.id, { host: { ...hostById("h4") }, local: true });
      tab.panes = [s0];
    }
    tab.layout = hydrateLayoutNode(snap.layout, tab.panes) || { type: "leaf", paneId: tab.panes[0].id };
    tab.focused = Math.min(tab.focused, tab.panes.length - 1);
    return tab;
  }
  if (snap.type === "remote") {
    const host = resolveHost(snap.hostId, snap.hostMeta);
    const via = host.via ? hostById(host.via) : null;
    const needsAuth = hostNeedsInteractiveAuth(host);
    const cfg = defaultRemoteCfg({ ...host, remoteCfg: snap.remoteCfg || host.remoteCfg });
    cfg.detached = !!(snap.remoteCfg && snap.remoteCfg.detached && !lazy && !needsAuth);
    return {
      id: nid("t"),
      type: "remote",
      title: snap.title || host.name,
      customTitle: !!snap.customTitle,
      icon: osIco[host.os] || I("monitor"),
      host,
      savedHostId: hostById(host.id) ? host.id : null,
      via,
      localPort: host.type === "rdp" ? 53389 : 55901,
      tunnelReady: true,
      remote: cfg,
      lazyPaused: lazy || needsAuth,
      lazyNeedsAuth: needsAuth,
      justAdded: true,
    };
  }
  return null;
}

function lazyRestoreBarHTML(tab) {
  if (!tab || !tab.lazyPaused) return "";
  const lazyCount = S.tabs.filter((t) => t.lazyPaused).length;
  const msg = tab.lazyNeedsAuth
    ? "已恢复上次布局 · 此主机需要交互认证（已暂挂以防启动弹窗轰炸）"
    : "已恢复上次布局 · 惰性挂起（未落盘明文输出），切入后按需连接";
  return `<div class="lazy-restore-bar">${I("clock", "sm")} <span>${msg}</span><span class="spacer"></span>
    <button class="tbtn on" type="button" onclick="A.activateLazyTab('${tab.id}')">${I("plug", "sm")} ${tab.lazyNeedsAuth ? "立即认证连接" : "立即连接"}</button>
    ${lazyCount > 1 ? `<button class="tbtn" type="button" onclick="A.activateAllLazyTabs()">全部连接 (${lazyCount})</button>` : ""}
  </div>`;
}

function renderRestoreBanner() {
  if (isAndroid()) return;
  const win = $("#window");
  const body = $("#appBody");
  if (!win || !body) return;
  let el = $("#restoreBanner");
  if (!S.restorePrompt || !S.restorePrompt.snapshot?.tabs?.length) {
    if (el) el.hidden = true;
    return;
  }
  if (!el) {
    el = document.createElement("div");
    el.id = "restoreBanner";
    el.className = "restore-banner";
    win.insertBefore(el, body);
  }
  const { kind, snapshot } = S.restorePrompt;
  const n = snapshot.tabs.length;
  const wsCount = snapshot.tabs.filter((x) => x.type === "workspace").length;
  const remCount = snapshot.tabs.filter((x) => x.type === "remote").length;
  const detail = [
    `${n} 个标签页`,
    wsCount ? `含 ${wsCount} 个分屏工作区` : "",
    remCount ? `含 ${remCount} 个远程桌面` : "",
  ].filter(Boolean).join(" · ");
  el.hidden = false;
  el.className = `restore-banner ${kind === "reopen" ? "is-reopen" : ""}`;
  el.innerHTML = `<span class="rb-ico">${I(kind === "reopen" ? "refresh" : "info", "sm")}</span>
    <div class="rb-text">${kind === "reopen"
      ? `<b>已按退出勾选保存本次工作台布局</b><span class="rb-sub">${detail}（未落盘明文输出）— 点击右侧可模拟重新启动 Harbor</span>`
      : `<b>Harbor 上次异常退出</b><span class="rb-sub">检测到 ${detail} 未正常保存；已阻止自动直连以防崩溃循环，是否恢复？</span>`}</div>
    <div class="rb-acts">
      <button class="btn sm primary" type="button" onclick="A.restoreFromPrompt()">${I("refresh", "sm")} ${kind === "reopen" ? "模拟重启并恢复" : "恢复上次会话"}</button>
      <button class="btn sm" type="button" onclick="A.dismissRestorePrompt()">忽略</button>
    </div>`;
}

function restoreSessionSnapshot(snap, fromCrash = false) {
  if (!snap || !Array.isArray(snap.tabs) || !snap.tabs.length) return;
  S.tabs = S.tabs.filter((t) => t.id === "vault" || t.id === "sftp");
  const activeIdx = Math.min(Math.max(0, snap.activeHostIdx || 0), snap.tabs.length - 1);
  const created = [];
  snap.tabs.forEach((ts, idx) => {
    const isFront = !fromCrash && idx === activeIdx;
    const tab = recreateTabFromSnapshot(ts, { lazy: !isFront, reason: fromCrash ? "crash" : "restore" });
    if (tab) {
      S.tabs.push(tab);
      created.push(tab);
    }
  });
  if (snap.sftp) {
    ensureSftp();
    if (snap.sftp.left) S.sftp.left = snap.sftp.left;
    if (snap.sftp.right) S.sftp.right = snap.sftp.right;
  }
  S.restorePrompt = null;
  if (created[activeIdx]) S.activeTab = created[activeIdx].id;
  persistSessionSnapshot(null);
  render();
  toastInfo(`已恢复 ${created.length} 个标签页布局（后台与需认证主机已惰性挂起，防弹窗轰炸）`);
}

function summarizeActiveSessions() {
  const hostTabs = S.tabs.filter((t) => (t.type === "term" || t.type === "workspace" || t.type === "remote") && !t.peer);
  const ssh = hostTabs.filter((t) => t.type === "term" && !t.local).length;
  const local = hostTabs.filter((t) => t.type === "term" && t.local).length;
  const ws = hostTabs.filter((t) => t.type === "workspace").length;
  const rdp = hostTabs.filter((t) => t.type === "remote" && t.host?.type === "rdp").length;
  const vnc = hostTabs.filter((t) => t.type === "remote" && t.host?.type === "vnc").length;
  return { total: hostTabs.length, ssh, local, ws, rdp, vnc };
}

function executeCleanQuit(restoreOnLaunch) {
  const snap = captureSessionSnapshot(true, restoreOnLaunch);
  persistSessionSnapshot(restoreOnLaunch ? snap : null);
  S.tabs.forEach((t) => {
    if (t.remote) { t.remote.fullscreen = false; t.remote.detached = false; t.remote.seamless = false; }
  });
  S.tabs = S.tabs.filter((t) => t.id === "vault" || t.id === "sftp");
  S.activeTab = "vault";
  S.vaultSection = "hosts";
  S.restorePrompt = restoreOnLaunch && snap.tabs.length ? { kind: "reopen", snapshot: snap } : null;
  closeModal();
  render();
  if (!restoreOnLaunch) toastInfo("已退出并清空上次会话布局（下次启动进入干净 Vault）");
}

function quitConfirmModal() {
  const sum = summarizeActiveSessions();
  const chips = [
    sum.ssh ? `${sum.ssh} 个 SSH` : "",
    sum.local ? `${sum.local} 个 Local` : "",
    sum.ws ? `${sum.ws} 个 Workspace 分屏` : "",
    sum.rdp ? `${sum.rdp} 个 RDP` : "",
    sum.vnc ? `${sum.vnc} 个 VNC` : "",
  ].filter(Boolean);
  modal(`<div class="modal" style="width:min(440px,94%)"><div class="modal-head"><h3>${I("plug", "sm")} 退出 Harbor？</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
    <div class="modal-body" style="display:flex;flex-direction:column;gap:12px">
      <div style="font-size:13px;color:var(--text-2);line-height:1.55">退出将断开当前运行中的 <b>${sum.total}</b> 个活跃会话（远端若在 <code>tmux</code> 内不受影响）：</div>
      <div class="quit-summary-pills">${chips.map((c) => `<span class="tag">${esc(c)}</span>`).join("")}</div>
      <div class="quit-check-list">
        <label class="quit-check">
          <input type="checkbox" id="quitRestoreChk" ${S.prefs.rememberRestoreOnQuit !== false ? "checked" : ""}>
          <span><b>下次打开 Harbor 时恢复这些窗口和标签页</b><small>仅恢复窗口、Tab 与分屏布局（按需惰性重连，绝不落盘明文输出与密码）</small></span>
        </label>
        <label class="quit-check">
          <input type="checkbox" id="quitNoAskChk">
          <span><b>下次退出不再询问</b><small>记住此策略，后续可随时在「外观与终端 → 启动策略」修改</small></span>
        </label>
      </div>
    </div>
    <div class="modal-foot">
      <button class="btn" type="button" onclick="A.closeModal()">取消</button>
      <span class="spacer"></span>
      <button class="btn primary" type="button" onclick="A.confirmQuit()">退出 Harbor</button>
    </div></div>`);
}

Object.assign(A, {
  reopenClosedTab() {
    if (!S.closedTabs.length) {
      toastInfo("最近关闭列表为空（关闭任意 SSH / Workspace / 远程桌面 Tab 后可按 ⌘⇧T 恢复）");
      return;
    }
    const snap = S.closedTabs.pop();
    const tab = recreateTabFromSnapshot(snap, { lazy: false, reason: "stack" });
    if (!tab) return;
    const insertAt = Math.min(Math.max(2, snap.index || S.tabs.length), S.tabs.length);
    S.tabs.splice(insertAt, 0, tab);
    S.activeTab = tab.id;
    render();
    if (tab.type === "term" || tab.type === "workspace") focusTerminal();
    toastInfo(`已原位恢复：${tab.title}（剩余 ${S.closedTabs.length} 条可恢复）`);
  },
  requestQuit(source = "menu") {
    const sum = summarizeActiveSessions();
    if (source === "window-close" && S.mode === "linux" && S.prefs.linuxTrayMinimize !== false) {
      toastInfo(sum.total
        ? `已最小化到 Linux 系统托盘，${sum.total} 个会话后台保活（从命令面板退出或关闭“最小化到托盘”后关窗可触发退出确认）`
        : "已最小化到 Linux 系统托盘（无活跃会话）");
      return;
    }
    if (sum.total === 0) {
      persistSessionSnapshot(null);
      toastInfo("无活跃会话，已静默关闭/退出（无弹窗打扰）");
      return;
    }
    if (S.prefs.startupPolicy === "restore") {
      executeCleanQuit(true);
      return;
    }
    if (S.prefs.startupPolicy === "clean") {
      executeCleanQuit(false);
      return;
    }
    quitConfirmModal();
  },
  confirmQuit() {
    const restore = !!$("#quitRestoreChk")?.checked;
    const noAsk = !!$("#quitNoAskChk")?.checked;
    S.prefs.rememberRestoreOnQuit = restore;
    if (noAsk) S.prefs.startupPolicy = restore ? "restore" : "clean";
    executeCleanQuit(restore);
  },
  simulateCrashRestart() {
    let snap = captureSessionSnapshot(false, false);
    if (!snap.tabs.length) {
      const h2 = hostById("h2"), h5 = hostById("h5"), h6 = hostById("h6");
      snap = {
        version: 1,
        savedAt: Date.now(),
        cleanExit: false,
        restoreOnLaunch: false,
        activeHostIdx: 0,
        sftp: null,
        tabs: [
          { type: "term", title: h2.name, customTitle: false, local: false, hostId: h2.id, hostMeta: cloneHostMeta(h2), watch: true, index: 2 },
          { type: "workspace", title: "prod · 2×1 分屏", customTitle: true, broadcast: false, focused: 0, layout: { type: "split", dir: "h", ratio: 0.52, a: { type: "leaf", paneIdx: 0 }, b: { type: "leaf", paneIdx: 1 } }, panes: [{ local: false, hostId: "h1", hostMeta: cloneHostMeta(hostById("h1")), watch: true }, { local: true, hostId: "h4", hostMeta: cloneHostMeta(hostById("h4")), watch: false }], index: 3 },
          { type: "remote", title: h5.name, customTitle: false, hostId: h5.id, hostMeta: cloneHostMeta(h5), remoteCfg: { resolution: "auto", colorDepth: "32", audio: true, clipboard: "both", keyPassthrough: true, detached: false }, index: 4 },
          { type: "remote", title: h6.name, customTitle: false, hostId: h6.id, hostMeta: cloneHostMeta(h6), remoteCfg: { resolution: "auto", colorDepth: "32", audio: false, clipboard: "both", keyPassthrough: true, detached: false }, index: 5 },
        ],
      };
    }
    persistSessionSnapshot(snap);
    S.tabs.forEach((t) => {
      if (t.remote) { t.remote.fullscreen = false; t.remote.detached = false; t.remote.seamless = false; }
    });
    S.tabs = S.tabs.filter((t) => t.id === "vault" || t.id === "sftp");
    S.activeTab = "vault";
    S.vaultSection = "hosts";
    S.restorePrompt = { kind: "crash", snapshot: snap };
    closeModal();
    render();
  },
  restoreFromPrompt() {
    if (!S.restorePrompt?.snapshot) return;
    restoreSessionSnapshot(S.restorePrompt.snapshot, S.restorePrompt.kind === "crash");
  },
  dismissRestorePrompt() {
    S.restorePrompt = null;
    persistSessionSnapshot(null);
    render();
  },
  activateLazyTab(tid) {
    const t = tabById(tid);
    if (!t || !t.lazyPaused) return;
    if (t.lazyNeedsAuth && t.type === "remote") {
      t.lazyPaused = false;
      t.lazyNeedsAuth = false;
      openRemote({ ...t.host }, false, t);
      return;
    }
    if (t.lazyNeedsAuth && t.type === "term" && t.sess?.host) {
      t.lazyPaused = false;
      t.lazyNeedsAuth = false;
      startSSHFlow({ ...t.sess.host }, t);
      return;
    }
    t.lazyPaused = false;
    t.lazyNeedsAuth = false;
    if (t.type === "term" && t.sess) {
      t.sess.lines = [];
      appendSeed(t.sess, [
        ["[已按需建立新连接 · 惰性恢复完成]", "ok"],
        ...(t.local ? [["Harbor local shell — zsh (login)", "dim"]] : MOTD.map((l) => [l, ""])),
      ]);
    } else if (t.type === "workspace") {
      (t.panes || []).forEach((p) => {
        if (!p.picking) {
          p.lines = [];
          appendSeed(p, [["[分屏会话已按需重连]", "ok"], ...(p.local ? [["Harbor local shell — zsh", "dim"]] : MOTD.slice(0, 2).map((l) => [l, ""]))]);
        }
      });
    }
    render();
    if (t.type === "term" || t.type === "workspace") focusTerminal();
  },
  activateAllLazyTabs() {
    let authSkipped = 0;
    S.tabs.forEach((t) => {
      if (!t.lazyPaused) return;
      if (t.lazyNeedsAuth) { authSkipped++; return; }
      t.lazyPaused = false;
      if (t.type === "term" && t.sess) {
        t.sess.lines = [];
        appendSeed(t.sess, [["[已批量按需重连]", "ok"], ...(t.local ? [["Harbor local shell — zsh", "dim"]] : MOTD.slice(0, 2).map((l) => [l, ""]))]);
      } else if (t.type === "workspace") {
        (t.panes || []).forEach((p) => {
          if (!p.picking) { p.lines = []; appendSeed(p, [["[分屏已重连]", "ok"]]); }
        });
      }
    });
    render();
    toastInfo(authSkipped ? `已连接全部免交互会话；${authSkipped} 个需认证主机保持挂起以防弹窗轰炸` : "已连接全部恢复的会话");
  },
});

/* ---------- FR-25 Cross-Protocol File Drag & Drop ---------- */
function shellEscapePath(p) {
  return String(p || "").replace(/([ \\"'()&;|<>`$*?[\]#])/g, "\\$1");
}

function formatBytes(n) {
  if (!n || n <= 0) return "2.4 MB";
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${(n / (1024 * 1024)).toFixed(1)} MB`;
}

function insertTextIntoTerminal(tab, paneId, text) {
  if (!tab) return;
  const sess = tab.type === "workspace"
    ? ((paneId && tab.panes.find((p) => p.id === paneId)) || tab.panes[tab.focused])
    : tab.sess;
  if (!sess) return;
  const wrap = sessEl(sess);
  const inp = wrap && wrap.querySelector(".term-input");
  const insert = `${text} `;
  if (inp) {
    const s = typeof inp.selectionStart === "number" ? inp.selectionStart : inp.value.length;
    const e = typeof inp.selectionEnd === "number" ? inp.selectionEnd : inp.value.length;
    inp.value = inp.value.slice(0, s) + insert + inp.value.slice(e);
    inp.focus();
    inp.setSelectionRange(s + insert.length, s + insert.length);
    mirrorBroadcastInput(sess, inp.value);
  } else {
    appendLine(sess, `$ ${insert}`, "white");
  }
}

function fileDropOverlayHTML(tab, paneId) {
  const dp = S.dropPreview;
  if (!dp || !tab || dp.tabId !== tab.id || (dp.paneId || null) !== (paneId || null)) return "";
  const files = dp.files || [{ name: "deploy-release.tar.gz", size: 12800000, localPath: "/Users/nian/Downloads/deploy-release.tar.gz" }];
  const first = files[0];
  const fileSummary = files.length > 1 ? `${first.name} 等 ${files.length} 个文件` : first.name;
  const sizeSummary = formatBytes(files.reduce((a, f) => a + (f.size || 0), 0));
  const alt = !!dp.altKey;
  const closeBtn = dp.fromNative ? "" : `<button class="tbtn" type="button" onclick="A.dismissDropPreview()">取消 (Esc)</button>`;

  if (tab.type === "term" || tab.type === "workspace") {
    const sess = tab.type === "workspace"
      ? ((paneId && tab.panes.find((p) => p.id === paneId)) || tab.panes[tab.focused])
      : tab.sess;
    const isLocal = !!(sess && sess.local);
    if (isLocal) {
      const previewText = alt ? shellEscapePath(first.name) : shellEscapePath(first.localPath || `/Users/nian/Downloads/${first.name}`);
      return `<div class="file-drop-overlay" data-drop-overlay>
        <div class="fdo-head">${I("file", "sm")} <b>${esc(fileSummary)}</b> <span class="fdo-meta">${sizeSummary} · Local 终端</span><span class="spacer"></span>${closeBtn}</div>
        <div class="fdo-grid single">
          <div class="fdo-zone is-insert active" data-drop-zone="insert" onclick="A.execDropZone('insert')">
            <div class="fdo-zone-ico">${I("terminal", "lg")}</div>
            <div class="fdo-zone-title">${alt ? "插入纯文件名（已按住 ⌥/Alt）" : "插入本地转义路径"}</div>
            <div class="fdo-zone-target">${esc(previewText)}</div>
            <div class="fdo-zone-sub">松手或点击立即插入命令行光标处 · 按住 ⌥ Option / Alt 可切换为仅插文件名</div>
          </div>
        </div>
      </div>`;
    }
    const remoteDir = "~/projects/";
    const mode = S.prefs.sshDropMode || "dual";
    const insertText = alt ? shellEscapePath(first.localPath || `/Users/nian/Downloads/${first.name}`) : shellEscapePath(first.name);
    if (mode === "dual") {
      return `<div class="file-drop-overlay" data-drop-overlay>
        <div class="fdo-head">${I("file", "sm")} <b>${esc(fileSummary)}</b> <span class="fdo-meta">${sizeSummary} · SSH 双区落点（松手即走，零二次弹窗）</span><span class="spacer"></span>${closeBtn}</div>
        <div class="fdo-grid">
          <div class="fdo-zone ${dp.activeZone === "upload" ? "active" : ""}" data-drop-zone="upload" onclick="A.execDropZone('upload')">
            <div class="fdo-zone-ico">${I("folder", "lg")}</div>
            <div class="fdo-zone-title">上传到远端目录</div>
            <div class="fdo-zone-target">→ ${esc(sess?.host?.name || "remote")}:${remoteDir}${esc(first.name)}</div>
            <div class="fdo-zone-sub">复用 FR-19 SFTP 引擎（OSC 7 自动探测当前目录 · 写临时名防半文件）· 传完可一键插入远端路径</div>
          </div>
          <div class="fdo-zone is-insert ${dp.activeZone === "insert" ? "active" : ""}" data-drop-zone="insert" onclick="A.execDropZone('insert')">
            <div class="fdo-zone-ico">${I("keyboard", "lg")}</div>
            <div class="fdo-zone-title">${alt ? "插入本地完整路径" : "仅插入文件名"}</div>
            <div class="fdo-zone-target">${esc(insertText)}</div>
            <div class="fdo-zone-sub">不触发 SFTP 上传，防止误传大文件 · 按住 ⌥/Alt 插入本地完整路径</div>
          </div>
        </div>
      </div>`;
    }
    const effectiveUpload = (mode === "upload" && !alt) || (mode === "filename" && alt);
    return `<div class="file-drop-overlay" data-drop-overlay>
      <div class="fdo-head">${I("file", "sm")} <b>${esc(fileSummary)}</b> <span class="fdo-meta">${sizeSummary} · 按住 ⌥/Alt 临时切换另一动作</span><span class="spacer"></span>${closeBtn}</div>
      <div class="fdo-grid single">
        <div class="fdo-zone ${effectiveUpload ? "" : "is-insert"} active" data-drop-zone="${effectiveUpload ? "upload" : "insert"}" onclick="A.execDropZone('${effectiveUpload ? "upload" : "insert"}')">
          <div class="fdo-zone-ico">${I(effectiveUpload ? "folder" : "keyboard", "lg")}</div>
          <div class="fdo-zone-title">${effectiveUpload ? "上传到远端目录" : "仅插入文件名"}</div>
          <div class="fdo-zone-target">${effectiveUpload ? `→ ${remoteDir}${esc(first.name)}` : esc(insertText)}</div>
          <div class="fdo-zone-sub">${effectiveUpload ? "当前策略：始终直接上传（按住 ⌥/Alt 改插文件名）" : "当前策略：始终插入文件名（按住 ⌥/Alt 改上传）"}</div>
        </div>
      </div>
    </div>`;
  }

  if (tab.type === "remote") {
    const isRdp = tab.host.type === "rdp";
    const cfg = ensureRemoteCfg(tab);
    if (isRdp) {
      const l2 = !!cfg.railHelper;
      return `<div class="file-drop-overlay" data-drop-overlay>
        <div class="fdo-head">${I("file", "sm")} <b>${esc(fileSummary)}</b> <span class="fdo-meta">${sizeSummary} · ${l2 ? "RDP L2 Harbor Helper" : "RDP L1 零 Agent"}</span><span class="spacer"></span>${closeBtn}</div>
        <div class="fdo-grid single">
          <div class="fdo-zone active" data-drop-zone="remote-upload" onclick="A.execDropZone('remote-upload')">
            <div class="fdo-zone-ico">${I("win", "lg")}</div>
            <div class="fdo-zone-title">${l2 ? "精准拖入目标 Windows 文件夹（L2 Helper OLE）" : "传至远端 Windows 桌面并写入剪贴板（L1 原生）"}</div>
            <div class="fdo-zone-target">${l2 ? `C:\\Users\\nian\\projects\\${esc(first.name)}` : `MS-RDPDR + MS-RDPECLIP → Desktop\\${esc(first.name)}`}</div>
            <div class="fdo-zone-sub">${l2 ? "L2 轻量 Helper 已启用：支持精准拖入子目录，并支持从 Windows 窗口直接拖出到本地 Finder。" : "无需远端 Agent：落盘远端桌面同时写入剪贴板，在任意 Windows 文件夹内 Ctrl+V 即可粘贴。"}</div>
          </div>
        </div>
      </div>`;
    }
    if (tab.via) {
      return `<div class="file-drop-overlay" data-drop-overlay>
        <div class="fdo-head">${I("file", "sm")} <b>${esc(fileSummary)}</b> <span class="fdo-meta">${sizeSummary} · VNC 借道 SSH/SFTP</span><span class="spacer"></span>${closeBtn}</div>
        <div class="fdo-grid single">
          <div class="fdo-zone active" data-drop-zone="remote-upload" onclick="A.execDropZone('remote-upload')">
            <div class="fdo-zone-ico">${I("lock", "lg")}</div>
            <div class="fdo-zone-title">借道 SSH 隧道上传至远端桌面</div>
            <div class="fdo-zone-target">SFTP via ${esc(tab.via.name)} → ~/Desktop/${esc(first.name)}</div>
            <div class="fdo-zone-sub">标准 VNC/RFB 协议不支持传文件，Harbor 自动复用已绑定的 SSH/SFTP 通道安全送达远端桌面。</div>
          </div>
        </div>
      </div>`;
    }
    return `<div class="file-drop-overlay" data-drop-overlay>
      <div class="fdo-head">${I("info", "sm")} <b>纯直连 VNC 暂不支持拖拽传文件</b><span class="spacer"></span>${closeBtn}</div>
      <div class="fdo-grid single">
        <div class="fdo-zone is-warn" data-drop-zone="none">
          <div class="fdo-zone-ico">${I("info", "lg")}</div>
          <div class="fdo-zone-title">VNC（RFB）协议原生不支持文件传输</div>
          <div class="fdo-zone-sub">为此 VNC 主机绑定一台关联 SSH 通道后，Harbor 即可自动借道 SFTP 开启拖拽上传与远端桌面文件抽屉。</div>
          <div style="display:flex;gap:8px;margin-top:6px">
            <button class="btn sm primary" type="button" onclick="A.dismissDropPreview();A.editHostModal('${tab.savedHostId || tab.host.id}')">编辑主机绑定 SSH</button>
            <button class="btn sm" type="button" onclick="A.dismissDropPreview()">知道了</button>
          </div>
        </div>
      </div>
    </div>`;
  }
  return "";
}

function dropXferPillHTML(tab, paneId) {
  const x = S.dropXfer;
  if (!x || !tab || x.tabId !== tab.id || (x.paneId || null) !== (paneId || null)) return "";
  const isDone = x.state === "done";
  return `<div class="drop-xfer-pill ${isDone ? "done" : ""}">
    <div class="dxp-row">
      ${I(isDone ? "check" : "folder", "sm")}
      <span class="dxp-name">${esc(x.name)}</span>
      <span class="dxp-sub">${isDone ? "已完成" : `${x.pct}% · ${x.speed}`}</span>
    </div>
    <div class="dxp-sub">${esc(x.detail)}</div>
    <div class="dxp-bar"><div class="dxp-fill" style="width:${x.pct}%"></div></div>
    <div class="dxp-acts">
      ${isDone && x.kind === "ssh" ? `<button class="tbtn on" type="button" onclick="A.insertLastUploadedPath()">${I("terminal", "sm")} 插入远端路径</button>` : ""}
      ${!isDone ? `<button class="tbtn" type="button" onclick="A.cancelDropXfer()">取消传输</button>` : `<button class="tbtn" type="button" onclick="A.dismissDropXfer()">关闭</button>`}
    </div>
  </div>`;
}

function remoteFileDrawerHTML(tab) {
  if (!tab || tab.type !== "remote" || !tab.remote?.fileDrawerOpen) return "";
  const isRdp = tab.host.type === "rdp";
  const cfg = ensureRemoteCfg(tab);
  const files = cfg.desktopFiles || [];
  const sub = isRdp
    ? (cfg.railHelper ? "L2 Harbor Helper 已开启：支持点击拉回或从 Windows 窗口直接拖出到 Finder" : "L1 原生模式：Windows 内 Ctrl+C 经 MS-RDPECLIP 流式回传，也可在此快捷拉回")
    : (tab.via ? `VNC 借道 SSH (${tab.via.name}) · SFTP 直达 ~/Desktop，一键拉回本机` : "当前为纯直连 VNC，绑定 SSH 通道后即可开启 SFTP 文件抽屉");
  return `<div class="remote-file-drawer">
    <div class="rfd-head">${I("folder", "sm")} <span>${isRdp ? "远端桌面文件 (RDP)" : "远端桌面抽屉 (SFTP)"}</span><span class="spacer"></span><button class="icon-btn" style="padding:2px 6px" type="button" onclick="A.remoteToggleFileDrawer('${tab.id}')">${I("x", "sm")}</button></div>
    <div class="rfd-sub">${esc(sub)}</div>
    <div class="rfd-list">
      ${(!isRdp && !tab.via)
        ? `<div class="hintbox" style="margin:6px">未关联 SSH 通道，无法通过 SFTP 拉取 VNC 远端文件。</div>`
        : files.map((f) => `<div class="rfd-item">
            ${I("file", "sm")}
            <div class="rfd-item-meta"><b>${esc(f.name)}</b><small>${esc(f.size)} · ${esc(f.time)}</small></div>
            <button class="tbtn" type="button" onclick="A.remotePullDemoFile('${tab.id}','${esc(f.name)}')">拉回本地</button>
          </div>`).join("")}
    </div>
    <div class="rfd-foot">
      <button class="btn sm primary" style="flex:1" type="button" onclick="A.demoFileDrop('${tab.id}')">${I("folder", "sm")} 拖入文件到远端</button>
    </div>
  </div>`;
}

function startDropTransfer({ tabId, paneId = null, kind, file, remotePath, detail }) {
  if (S.dropXfer?.timer) clearInterval(S.dropXfer.timer);
  const x = {
    id: nid("dx"),
    tabId,
    paneId,
    kind,
    name: file.name,
    remotePath,
    detail,
    pct: 12,
    speed: "24.8 MB/s",
    state: "run",
    timer: null,
  };
  S.dropXfer = x;
  S.transfers.unshift({ id: x.id, name: file.name, from: kind === "pull" ? "remote" : "local", to: kind === "pull" ? "local" : "remote", toName: remotePath, pct: 12, state: "run", speed: x.speed });
  render();
  x.timer = setInterval(() => {
    x.pct = Math.min(100, x.pct + 22 + Math.round(Math.random() * 14));
    const qItem = S.transfers.find((t) => t.id === x.id);
    if (qItem) qItem.pct = x.pct;
    if (x.pct >= 100) {
      clearInterval(x.timer);
      x.timer = null;
      x.state = "done";
      if (qItem) qItem.state = "done";
      const tab = tabById(tabId);
      if (kind === "ssh" && tab) {
        if (S.prefs.sshDropAutoInsert) {
          insertTextIntoTerminal(tab, paneId, shellEscapePath(remotePath));
          x.detail = `已上传至 ${remotePath} 并自动插入命令行`;
        } else {
          x.detail = `已通过 SFTP 上传至 ${remotePath}（临时名 rename 防半文件）`;
        }
      } else if ((kind === "rdp-l1" || kind === "rdp-l2" || kind === "vnc-sftp") && tab?.remote) {
        const list = tab.remote.desktopFiles || (tab.remote.desktopFiles = []);
        if (!list.some((f) => f.name === file.name)) list.unshift({ name: file.name, size: formatBytes(file.size), time: "刚刚拖入" });
        x.detail = kind === "rdp-l1"
          ? `已落盘远端 Desktop 并写入剪贴板（任意文件夹按 Ctrl+V 可直接粘贴）`
          : kind === "rdp-l2"
            ? `已通过 L2 Helper OLE 精准落盘至 ${remotePath}`
            : `已借道 SSH/SFTP 上传至远端 ${remotePath}`;
      } else if (kind === "pull") {
        x.detail = `已流式拉回本地 ~/Downloads/${file.name}`;
      }
      render();
    } else {
      const fill = document.querySelector(".drop-xfer-pill .dxp-fill");
      const sub = document.querySelector(".drop-xfer-pill .dxp-row .dxp-sub");
      if (fill) fill.style.width = `${x.pct}%`;
      if (sub) sub.textContent = `${x.pct}% · ${x.speed}`;
    }
  }, 150);
}

function wireNativeFileDrop() {
  let dragDepth = 0;
  const hasFiles = (e) => {
    const types = e.dataTransfer && e.dataTransfer.types;
    return !!(types && [...types].includes("Files"));
  };
  const resolveDropTarget = (el) => {
    if (!el) return null;
    const pane = el.closest(".pane[data-pane-id]");
    if (pane) return { tabId: pane.dataset.wsTab, paneId: pane.dataset.paneId };
    const tv = el.closest(".term-view[data-term-tab]");
    if (tv) return { tabId: tv.dataset.termTab, paneId: null };
    const rv = el.closest(".remote-view, .remote-win-body, .remote-fs-shell");
    if (rv) {
      const rTab = S.tabs.find((t) => t.type === "remote" && t.tunnelReady && (t.remote?.fullscreen || t.remote?.detached || t.id === S.activeTab));
      if (rTab) return { tabId: rTab.id, paneId: null };
    }
    return null;
  };
  window.addEventListener("dragenter", (e) => {
    if (!hasFiles(e)) return;
    e.preventDefault();
    dragDepth++;
    const target = resolveDropTarget(e.target);
    if (!target) return;
    const same = S.dropPreview && S.dropPreview.tabId === target.tabId && S.dropPreview.paneId === target.paneId && S.dropPreview.fromNative;
    if (!same) {
      S.dropPreview = {
        tabId: target.tabId,
        paneId: target.paneId,
        files: [{ name: "本地拖入文件", size: 0, localPath: "/Users/nian/Desktop/本地拖入文件" }],
        activeZone: "upload",
        altKey: !!e.altKey,
        fromNative: true,
      };
      render();
    }
  });
  window.addEventListener("dragover", (e) => {
    if (!hasFiles(e)) return;
    e.preventDefault();
    if (e.dataTransfer) e.dataTransfer.dropEffect = "copy";
    if (!S.dropPreview || !S.dropPreview.fromNative) return;
    const zoneEl = e.target.closest?.(".fdo-zone[data-drop-zone]");
    const nextZone = zoneEl ? zoneEl.dataset.dropZone : S.dropPreview.activeZone;
    const nextAlt = !!e.altKey;
    if (nextZone !== S.dropPreview.activeZone) {
      S.dropPreview.activeZone = nextZone;
      document.querySelectorAll(".fdo-zone[data-drop-zone]").forEach((z) => z.classList.toggle("active", z.dataset.dropZone === nextZone));
    }
    if (nextAlt !== S.dropPreview.altKey) {
      S.dropPreview.altKey = nextAlt;
      render();
    }
  });
  window.addEventListener("dragleave", (e) => {
    if (!hasFiles(e)) return;
    dragDepth = Math.max(0, dragDepth - 1);
    if (dragDepth === 0 && S.dropPreview?.fromNative) {
      S.dropPreview = null;
      render();
    }
  });
  window.addEventListener("drop", (e) => {
    if (!hasFiles(e)) return;
    e.preventDefault();
    dragDepth = 0;
    const target = resolveDropTarget(e.target) || (S.dropPreview ? { tabId: S.dropPreview.tabId, paneId: S.dropPreview.paneId } : null);
    const zoneEl = e.target.closest?.(".fdo-zone[data-drop-zone]");
    const chosenZone = zoneEl?.dataset.dropZone || S.dropPreview?.activeZone || "upload";
    const dropped = [...(e.dataTransfer?.files || [])].map((f) => ({
      name: f.name,
      size: f.size || 0,
      localPath: `/Users/nian/Desktop/${f.name}`,
    }));
    if (target && dropped.length) {
      S.dropPreview = { tabId: target.tabId, paneId: target.paneId, files: dropped, activeZone: chosenZone, altKey: !!e.altKey, fromNative: false };
      A.execDropZone(chosenZone);
    } else if (S.dropPreview) {
      S.dropPreview = null;
      render();
    }
  });
}

Object.assign(A, {
  demoFileDrop(explicitTid) {
    let tab = explicitTid ? tabById(explicitTid) : tabById(S.activeTab);
    if (!tab || !["term", "workspace", "remote"].includes(tab.type)) {
      const existing = S.tabs.find((t) => t.type === "term" || t.type === "workspace" || (t.type === "remote" && t.tunnelReady));
      if (existing) {
        tab = existing;
        S.activeTab = tab.id;
      } else {
        const h2 = hostById("h2");
        tab = { id: nid("t"), type: "term", title: h2.name, icon: osIco[h2.os] };
        tab.sess = newSession(tab.id, { host: { ...h2 }, local: false });
        appendSeed(tab.sess, MOTD.map((l) => [l, ""]));
        S.tabs.push(tab);
        S.activeTab = tab.id;
      }
    }
    if (tab.type === "remote" && !tab.tunnelReady) {
      toastInfo("请等待远程桌面连接就绪后再拖入文件");
      return;
    }
    const paneId = tab.type === "workspace" ? (tab.panes[tab.focused]?.id || tab.panes[0]?.id || null) : null;
    S.dropPreview = {
      tabId: tab.id,
      paneId,
      files: [{ name: "deploy-release 2.0.tar.gz", size: 14800000, localPath: "/Users/nian/Downloads/deploy-release 2.0.tar.gz" }],
      activeZone: "upload",
      altKey: false,
      fromNative: false,
    };
    render();
  },
  dismissDropPreview() {
    S.dropPreview = null;
    render();
  },
  execDropZone(zone) {
    const dp = S.dropPreview;
    if (!dp) return;
    const tab = tabById(dp.tabId);
    const files = dp.files || [];
    const first = files[0] || { name: "deploy-release 2.0.tar.gz", size: 14800000, localPath: "/Users/nian/Downloads/deploy-release 2.0.tar.gz" };
    const alt = !!dp.altKey;
    S.dropPreview = null;
    if (!tab || zone === "none") { render(); return; }

    if (tab.type === "term" || tab.type === "workspace") {
      const sess = tab.type === "workspace"
        ? ((dp.paneId && tab.panes.find((p) => p.id === dp.paneId)) || tab.panes[tab.focused])
        : tab.sess;
      const isLocal = !!(sess && sess.local);
      if (isLocal || zone === "insert") {
        const joined = files.map((f) => {
          const raw = isLocal
            ? (alt ? f.name : (f.localPath || `/Users/nian/Downloads/${f.name}`))
            : (alt ? (f.localPath || `/Users/nian/Downloads/${f.name}`) : f.name);
          return shellEscapePath(raw);
        }).join(" ");
        render();
        insertTextIntoTerminal(tab, dp.paneId, joined);
        toastInfo(isLocal ? `已插入转义路径：${joined}` : `已插入文件名（未触发上传）：${joined}`);
        return;
      }
      const remotePath = `~/projects/${first.name}`;
      startDropTransfer({
        tabId: tab.id,
        paneId: dp.paneId,
        kind: "ssh",
        file: first,
        remotePath,
        detail: `正在经 SFTP 上传至 ${sess?.host?.name || "remote"}:${remotePath}…`,
      });
      return;
    }

    if (tab.type === "remote") {
      const isRdp = tab.host.type === "rdp";
      const cfg = ensureRemoteCfg(tab);
      if (isRdp) {
        const l2 = !!cfg.railHelper;
        const remotePath = l2 ? `C:\\Users\\nian\\projects\\${first.name}` : `C:\\Users\\nian\\Desktop\\${first.name}`;
        startDropTransfer({
          tabId: tab.id,
          kind: l2 ? "rdp-l2" : "rdp-l1",
          file: first,
          remotePath,
          detail: l2 ? `L2 Helper OLE 精准传输至 ${remotePath}…` : `L1 原生 MS-RDPDR/RDPECLIP 送达远端桌面并同步剪贴板…`,
        });
      } else if (tab.via) {
        const remotePath = `~/Desktop/${first.name}`;
        startDropTransfer({
          tabId: tab.id,
          kind: "vnc-sftp",
          file: first,
          remotePath,
          detail: `VNC 借道 SSH (${tab.via.name}) / SFTP 上传至 ${remotePath}…`,
        });
      } else {
        render();
        toastInfo("纯直连 VNC 不支持传文件，请先绑定 SSH 通道");
      }
    }
  },
  insertLastUploadedPath() {
    const x = S.dropXfer;
    if (!x) return;
    const tab = tabById(x.tabId);
    const rp = shellEscapePath(x.remotePath);
    S.dropXfer = null;
    render();
    insertTextIntoTerminal(tab, x.paneId, rp);
    toastInfo(`已插入远端路径：${rp}`);
  },
  cancelDropXfer() {
    if (S.dropXfer?.timer) clearInterval(S.dropXfer.timer);
    S.dropXfer = null;
    render();
    toastInfo("已取消文件传输（已清理远端临时文件）");
  },
  dismissDropXfer() {
    if (S.dropXfer?.timer) clearInterval(S.dropXfer.timer);
    S.dropXfer = null;
    render();
  },
  remoteToggleFileDrawer(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "remote") return;
    const cfg = ensureRemoteCfg(t);
    cfg.fileDrawerOpen = !cfg.fileDrawerOpen;
    render();
  },
  remotePullDemoFile(tid, filename) {
    const t = tabById(tid);
    if (!t || t.type !== "remote") return;
    const isRdp = t.host.type === "rdp";
    const cfg = ensureRemoteCfg(t);
    if (!isRdp && !t.via) {
      toastInfo("纯直连 VNC 不支持拉取文件，请先绑定 SSH 通道");
      return;
    }
    const detail = isRdp
      ? (cfg.railHelper ? `L2 Helper OLE 拖出：流式拉回 ${filename} 至本机…` : `L1 原生 MS-RDPECLIP：已写入本机剪贴板并流式拉回 ${filename}…`)
      : `VNC 借道 SSH (${t.via.name}) / SFTP 拉回 ${filename}…`;
    startDropTransfer({
      tabId: t.id,
      kind: "pull",
      file: { name: filename, size: 1460000 },
      remotePath: `~/Downloads/${filename}`,
      detail,
    });
  },
});

/* ---------- boot ---------- */
(function bootFromQuery() {
  wireNativeFileDrop();
  const tlRed = $(".titlebar .tl.red");
  if (tlRed) {
    tlRed.title = "关闭 / 退出 Harbor（有活跃会话时按策略弹恢复确认）";
    tlRed.addEventListener("click", () => A.requestQuit("window-close"));
  }
  const gtkClose = $(".titlebar .gtk-btns span:last-child");
  if (gtkClose) {
    gtkClose.style.cursor = "pointer";
    gtkClose.title = "关闭窗口（Linux 默认最小化到托盘；关闭该设置后触发退出确认）";
    gtkClose.addEventListener("click", () => A.requestQuit("window-close"));
  }
  const titlebar = $(".titlebar");
  if (titlebar) {
    titlebar.addEventListener("contextmenu", (ev) => {
      if (ev.target.closest(".tab, button")) return;
      ev.preventDefault();
      const top = S.closedTabs[S.closedTabs.length - 1];
      showMenu(ev.clientX, ev.clientY, [
        [top ? `重新打开「${top.title}」` : "重新打开上次关闭的标签页", () => A.reopenClosedTab(), !top, false, { ico: "refresh", kbd: "⌘⇧T" }],
        ["—"],
        ["新建标签页", () => openNewTab(), false, false, { ico: "plus", kbd: "⌘T" }],
      ], "tab-ctx-menu");
    });
  }
  const q = new URLSearchParams(location.search);
  const appT = q.get("appTheme");
  if (appT && APP_THEMES.some((t) => t.id === appT)) S.prefs.appTheme = appT;
  const termT = q.get("termTheme");
  if (termT && THEME_META[termT]) S.prefs.theme = termT;
  const f = q.get("font");
  if (f && TERM_FONTS[f]) S.prefs.font = f;
  const fs = Number(q.get("fs"));
  if (fs >= 10 && fs <= 20) S.prefs.fs = fs;
  const lh = Number(q.get("lh"));
  if (lh >= 1.2 && lh <= 2) S.prefs.lh = lh;
  applyPrefs();
  if (q.get("preview") === "collaboration") {
    openAgentWorkspace(false, "team8", { viewMode: "canvas" });
    return;
  }
  const dupHost = q.get("dupHost");
  if (q.get("preview") === "tools") {
    tools.open = true;
    S.snippets.unshift(
      { id: nid("s"), title: "磁盘使用情况", body: "df -h", scope: "全局" },
      { id: nid("s"), title: "查看运行中的容器", body: "docker ps", scope: "全局" }
    );
  }
  if (dupHost) {
    const title = q.get("dupTitle");
    if (dupHost === "local") {
      openLocal(false);
      if (title) { const t = tabById(S.activeTab); if (t) { t.title = title; t.customTitle = true; renderTabstrip(); } }
    } else {
      const h = dupHost === "unsaved"
        ? { id: nid("uh"), name: q.get("dupName") || title || "ssh-host", user: q.get("dupUser") || "root", port: Number(q.get("dupPort")) || 22, type: "ssh", os: "unsaved", unsaved: true }
        : hostById(dupHost);
      if (h) {
        const tab = { id: nid("t"), type: "term", title: title || h.name, customTitle: !!(title && title !== h.name), icon: osIco[h.os] || I("server") };
        tab.sess = newSession(tab.id, { host: { ...h }, local: false });
        if (q.get("preview") === "tools") {
          tab.sess.hist = ["pwd", "ls -lah", "git status", "docker ps", "uptime", "df -h"];
          tab.sess.histIdx = tab.sess.hist.length;
        }
        appendSeed(tab.sess, [["[已在独立窗口复制会话]", "dim"], ...MOTD.map((line) => [line, ""])]);
        S.tabs.push(tab);
        S.activeTab = tab.id;
        render();
        focusTerminal();
      } else render();
    }
    return;
  }
  const savedSnap = loadSessionSnapshot();
  if (savedSnap && Array.isArray(savedSnap.tabs) && savedSnap.tabs.length) {
    if (!savedSnap.cleanExit) {
      S.restorePrompt = { kind: "crash", snapshot: savedSnap };
      render();
      return;
    }
    if (savedSnap.restoreOnLaunch) {
      restoreSessionSnapshot(savedSnap, false);
      return;
    }
  }
  render();
})();
/* 预置一条历史通知，演示通知中心 */
notify({ kind: "ok", title: "会话任务完成 · 10.88.2.11", body: "ai-task · AI CLI 完成预设（OSC 133 退出码 0）· 耗时 42s — 可以进行下一步了", tabId: null });
S.notifications[0].unread = false; updateBell();

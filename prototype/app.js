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
  bookmark: '<path d="M6.5 3.5h11V20.5l-5.5-3.8-5.5 3.8V3.5z"/>',
  link: '<path d="M10.2 13.8a4.3 4.3 0 0 0 6.1 0l2.9-2.9a4.3 4.3 0 0 0-6.1-6.1l-1.4 1.4M13.8 10.2a4.3 4.3 0 0 0-6.1 0l-2.9 2.9a4.3 4.3 0 0 0 6.1 6.1l1.4-1.4"/>',
  globe: '<circle cx="12" cy="12" r="8.6"/><path d="M3.4 12h17.2M12 3.4a13.4 13.4 0 0 1 0 17.2 13.4 13.4 0 0 1 0-17.2z"/>',
  trash: '<path d="M4.5 7h15M9.5 7V4h5v3M6.5 7l1 13.5h9l1-13.5M10.2 11v6M13.8 11v6"/>',
  keyboard: '<rect x="3" y="7" width="18" height="11" rx="2"/><path d="M6.8 10.8h.01M10.4 10.8h.01M14 10.8h.01M17.4 10.8h.01M7.5 14.4h9"/>',
  back: '<path d="M19 12H5.5M11 6l-6 6 6 6"/>',
  chev: '<path d="m9.5 5.5 6.5 6.5-6.5 6.5"/>',
  more: '<circle cx="12" cy="5.2" r="1.4" fill="currentColor" stroke="none"/><circle cx="12" cy="12" r="1.4" fill="currentColor" stroke="none"/><circle cx="12" cy="18.8" r="1.4" fill="currentColor" stroke="none"/>',
  wifi: '<path d="M2.8 9.3a13.5 13.5 0 0 1 18.4 0M5.8 12.6a9.2 9.2 0 0 1 12.4 0M8.9 15.9a4.8 4.8 0 0 1 6.2 0M12 19.2h.01"/>',
  battery: '<rect x="2.5" y="8" width="16.5" height="8" rx="2"/><path d="M21.8 10.8v2.4"/><rect x="5" y="10.4" width="9.5" height="3.2" rx=".8" fill="currentColor" stroke="none"/>',
  shield: '<path d="M12 3l7.8 2.9v5.9c0 4.8-3.3 7.7-7.8 8.9-4.5-1.2-7.8-4.1-7.8-8.9V5.9L12 3z"/><path d="m9 11.8 2.1 2.1 4-4.4"/>',
  plus: '<path d="M12 5.5v13M5.5 12h13"/>',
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
  prefs: { appTheme: "harbor-light", theme: "harbor", font: "sf", fs: 13, lh: 1.5, autocomplete: false, tabMode: "auto" },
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
    { date: "2026-11-17 22:50", user: "nian", host: "10.88.2.11", proto: "SSH", result: "成功", dur: "2h 14m", saved: true },
    { date: "2026-11-17 21:12", user: "root", host: "10.87.102.179", proto: "SSH", result: "成功", dur: "36m", saved: false },
    { date: "2026-11-17 19:03", user: "nian", host: "home-win", proto: "RDP/Tunnel", result: "成功", dur: "1h 02m", saved: true },
    { date: "2026-11-17 10:44", user: "x", host: "10.10.21.84", proto: "SSH", result: "认证失败", dur: "—", saved: false },
    { date: "2026-11-16 23:31", user: "nian", host: "10.88.2.11", proto: "SFTP", result: "成功", dur: "12m", saved: false },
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
  if (t.remote && t.remote.fullscreen) {
    t.remote.fullscreen = false;
    if (document.fullscreenElement) document.exitFullscreen?.().catch(() => {});
  }
  (t.stageTimers || []).forEach(clearTimeout);
  (t.panes || [t.sess]).forEach((s) => s && s.timers && s.timers.forEach(clearTimeout));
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

function appendLine(sess, text, cls = "") {
  sess.lines.push({ text, cls });
  const wrap = sessEl(sess);
  if (!wrap) return;
  const inputRow = wrap.querySelector(".term-inputline");
  const d = document.createElement("div");
  d.className = "term-line " + cls;
  d.textContent = text;
  wrap.insertBefore(d, inputRow);
  wrap.scrollTop = wrap.scrollHeight;
}

function later(sess, fn, ms) { sess.timers.push(setTimeout(fn, ms)); }

function runCommand(sess, raw) {
  const cmd = raw.trim();
  appendLine(sess, sess.prompt + raw, "white");
  if (!cmd) return;
  sess.hist.push(cmd); sess.histIdx = sess.hist.length;
  const [bin, ...args] = cmd.split(/\s+/);
  const out = (t, c) => appendLine(sess, t, c);
  switch (bin) {
    case "help":
      out("Harbor 演示终端 — 可用命令:", "cyan");
      out("  ls / pwd / whoami / uname -a / uptime / date / echo / clear");
      out("  ai-task     模拟 AI CLI 长任务（约 6s 后完成，触发监控提醒）");
      out("  fail-task   模拟失败任务（退出码 1，红色提醒）");
      out("  exit        结束会话（触发会话结束提醒）");
      break;
    case "ls": out("projects  deploy  logs  app.tar.gz  notes.md  docker-compose.yml"); break;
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
  appendLine(sess, "logout", "dim");
  appendLine(sess, sess.local ? "[本地进程已退出]" : "[连接已关闭 · SSH channel EOF]", "dim");
  setInputVisible(sess, false);
  const st = document.querySelector(`[data-status="${sess.id}"]`);
  if (st) st.innerHTML = `<span class="warn">● 会话已结束</span><span>监控信号: channel EOF</span>`;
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

function parseQuickSSH(raw) {
  const s = (raw || "").trim().replace(/^ssh\s+/i, "");
  const m = s.match(/^(?:([\w.\-]+)@)?([a-zA-Z0-9.\-]+)(?::(\d{1,5}))?$/);
  if (!m) return null;
  const port = m[3] ? +m[3] : 22;
  if (port < 1 || port > 65535) return null;
  return { user: m[1] || "", host: m[2], port };
}

function newTabView() {
  const query = S.newQuery.trim().toLowerCase();
  const recents = S.hosts.filter((host) => !query || [host.name, host.user, host.group, host.type, host.sub || ""].join(" ").toLowerCase().includes(query));
  const quickTarget = query && !recents.length ? parseQuickSSH(S.newQuery) : null;
  return `<div class="newtab-view">
    <div class="newtab-search">${I("search", "lg")}<input id="newTabSearch" type="text" name="field" placeholder="搜索主机，或输入 ssh user@host" value="${esc(S.newQuery)}" oninput="A.newTabSearch(this.value)" onkeydown="A.newTabKey(event)" autocomplete="off" spellcheck="false"><kbd>esc</kbd></div>
    <div class="newtab-section"><div class="newtab-heading">快速开始</div><div class="newtab-actions">
      <button class="newtab-action" onclick="A.openLocal(true)"><span class="newtab-action-ico">${I("terminal", "lg")}</span><span><b>Local 终端</b><small>在本机打开 zsh</small></span></button>
      <button class="newtab-action" onclick="A.openWorkspace(true)"><span class="newtab-action-ico">${I("cols", "lg")}</span><span><b>Workspace</b><small>并排连接两台主机</small></span></button>
      <button class="newtab-action" onclick="A.newHostModal()"><span class="newtab-action-ico">${I("plus", "lg")}</span><span><b>新建主机</b><small>添加 SSH、VNC 或 RDP</small></span></button>
    </div></div>
    <div class="newtab-section"><div class="newtab-heading">${query ? (quickTarget ? "快速连接未保存主机" : `搜索结果 · ${recents.length}`) : "最近连接"}</div>
      ${recents.length ? `<div class="newtab-recents">${recents.map((host) => `<button class="newtab-host" onclick="A.openHost('${host.id}')">
        <span class="os-ico ${host.os}">${osIco[host.os]}</span><span class="newtab-host-meta"><b>${esc(host.name)}</b><small>${esc(host.sub || `${host.user}@${host.name}:${host.port}`)}</small></span>
        ${host.via ? '<span class="tag tun">隧道</span>' : ""}<span class="newtab-host-arrow">${I("chev", "sm")}</span></button>`).join("")}</div>`
        : quickTarget ? `<div class="newtab-recents"><button class="newtab-host" onclick="A.quickConnectUnsaved('${esc(S.newQuery.trim())}')">
        <span class="os-ico unsaved">${osIco.unsaved}</span><span class="newtab-host-meta"><b>${esc(quickTarget.host)}</b><small>SSH ${quickTarget.user ? esc(quickTarget.user) + "@" : ""}${esc(quickTarget.host)}:${quickTarget.port} · 输入账号密码连接</small></span>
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
    S.logs.unshift({ date: "2026-12-01 " + now(), user: host.user, host: host.name, proto: "SSH", result: "成功", dur: "进行中", saved: !host.unsaved });
    if (S.activeTab === tab.id) {
      if (isAndroid()) { render(); focusTerminal(); }
      else { renderTerminalTransition(tab); focusTerminal(); }
    } else if (!isAndroid()) renderTabstrip();
  }, 320));
}

function startUnsavedSSH(parsed) {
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
    fsBarPinned: c.fsBarPinned !== undefined ? !!c.fsBarPinned : true,
    fullscreen: false,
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

function remoteResText(cfg, isFs) {
  if (cfg.resolution === "auto") {
    const w = isFs ? window.innerWidth : Math.max(800, Math.round((($("#appBody")?.clientWidth) || 960)));
    const h = isFs ? window.innerHeight : Math.max(480, Math.round((($("#appBody")?.clientHeight) || 600) - 42));
    return `${isFs ? "全屏最大" : "窗口最大"} (${w}×${h})`;
  }
  if (cfg.resolution === "custom") return `${cfg.customW}×${cfg.customH}`;
  return cfg.resolution.replace("x", "×");
}

function openRemote(host, morph = false, existingTab = null) {
  const via = hostById(host.via);
  const localPort = host.type === "rdp" ? 53389 : 55901;
  const current = existingTab || tabById(S.activeTab);
  const fromNewTab = !existingTab && morph && current?.type === "new";
  const remote = defaultRemoteCfg(host);
  const needsAuth = host.auth === "ask" || !host.user;
  const initialStep = !host.user ? "username" : "tcp";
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
    S.logs.unshift({ date: "2026-12-02 " + now(), user: h.user || "—", host: h.name, proto: h.type.toUpperCase() + (tab.via ? "/Tunnel" : ""), result: "成功", dur: "进行中", saved: false });
    if (S.activeTab === tab.id) render();
    else if (!isAndroid()) renderTabstrip();
  }, 320));
}

function ensureWorkspaceLayout(tab) {
  if (!tab || tab.type !== "workspace") return;
  if (!tab.panes || !tab.panes.length) return;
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
    return `<div class="tab ${isTerm ? "term" : ""} ${active ? "active" : ""} ${renaming ? "renaming" : ""}" data-tab-id="${t.id}" tabindex="0" onclick="A.switchTab('${t.id}')" oncontextmenu="A.tabContextMenu(event,'${t.id}')" onkeydown="if(event.target===this&&(event.key==='Enter'||event.key===' ')){event.preventDefault();A.switchTab('${t.id}')}">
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
  S._animTab = false;
  if (S._animSection) {
    S._animSection = false;
    const content = body.querySelector(".content");
    if (content) content.classList.add("sec-enter");
  }
  updateBell();
  renderRemoteFullscreen();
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
  tab.focused = i;
  if (isAndroid()) return true;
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
      <input id="quickInput" placeholder="Find a host or ssh user@hostname…" value="${esc(S.filters.hosts)}" oninput="A.filt('hosts',this.value)" onkeydown="A.quickConnect(event)">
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
      <div class="spacer"></div><button class="btn" onclick="A.exportLogs()">${I("bookmark")} 导出 CSV</button></div>
    <div class="scroll"><table class="table">
      <tr><th style="width:168px"><button class="th-sort" onclick="A.logSort()">Date ${S.logDesc ? "↓" : "↑"}</button></th><th style="width:10%">User</th><th style="width:22%">Host</th><th style="width:13%">协议</th><th style="width:92px">结果</th><th style="width:88px">时长</th><th style="width:84px">Saved</th></tr>
      ${rows.length === 0 ? `<tr><td colspan="7" style="text-align:center;color:var(--text-3);padding:26px">无匹配记录</td></tr>` : rows.map(({ l, i }) => `<tr><td class="mono">${l.date}</td><td>${l.user}</td><td><b>${l.host}</b></td><td>${l.proto}</td>
        <td><span class="pill ${l.result === "成功" ? "on" : "err"}">${l.result}</span></td><td>${l.dur}</td>
        <td><button class="icon-btn bm ${l.saved ? "on" : ""}" title="${l.saved ? "取消 Saved" : "标记 Saved"}" onclick="A.logSaved(${i})">${I("bookmark", "sm")}</button></td></tr>`).join("")}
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
function termBody(sess) {
  return `<div class="term-scroll" data-sess="${sess.id}" onclick="A.termClick(event,'${sess.id}')">
    ${sess.lines.map((l) => `<div class="term-line ${l.cls}">${esc(l.text)}</div>`).join("")}
    <div class="term-inputline" style="display:${sess.busy || sess.ended || sess.readonly ? "none" : "flex"}">
      <span class="term-prompt">${esc(sess.prompt)}</span><input class="term-input" name="cmd" aria-label="终端命令输入" spellcheck="false" autocomplete="off">
    </div></div>`;
}

function termStatus(sess) {
  return `<div class="term-status" data-status="${sess.id}">
    ${sess.ended ? `<span class="warn">● 会话已结束</span>` : `<span class="ok">● 已连接</span>`}
    <span>xterm-256color</span><span>UTF-8</span>
    <span>监控: ${sess.watch ? "EOF + OSC133 + AI 预设" : "关"}</span>
    ${sess.shared ? `<span style="color:#6cb8ff">${I("broadcast", "sm")} 共享中 · ${sess.participants.length} 人</span>` : ""}
    <span style="margin-left:auto">scrollback 10,000 行</span></div>`;
}

function termView(tab, entering = false) {
  const peer = tab.peer ? `<div class="peer-banner">${I("phone", "sm")} 正在观看 Pixel 8 的会话 · 只读 · E2EE Relay<span class="spacer"></span><button class="tbtn" onclick="A.closeTab('${tab.id}')">离开</button></div>` : "";
  return `<div class="term-view ${entering ? "view-enter" : ""}" data-term-tab="${tab.id}">${peer}${termBody(tab.sess)}${termStatus(tab.sess)}</div>`;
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
  const hostTitle = p.picking ? "新建分屏 · 选择主机" : (p.local ? "Local · zsh" : `${p.host.name} · ssh, ${p.host.user || "root"}`);
  const headIcon = p.picking ? I("plus", "sm") : (p.local ? I("terminal", "sm") : I("ubuntu", "sm"));
  return `<div class="pane ${tab.focused === i ? "focused" : ""} ${bcActive ? "broadcast" : ""} ${bcMuted ? "broadcast-muted" : ""}" data-pane-idx="${i}" data-pane-id="${p.id}" data-ws-tab="${tab.id}" style="--pane-index:${i}" onclick="A.focusPane('${tab.id}',${i})">
    <div class="pane-head" title="拖动标题栏可调整分屏位置，拖到顶部标签栏可移出为独立 Tab">
      <span class="ph-title">${headIcon} ${esc(hostTitle)}</span>
      ${tab.broadcast && !p.picking ? `<button class="bc-pill ${p.broadcastMuted ? "muted" : "on"}" type="button" title="${p.broadcastMuted ? "点击恢复接收键盘广播" : "点击排除此分屏（不接收广播）"}" onclick="event.stopPropagation();A.togglePaneBroadcast('${tab.id}',${i})">${p.broadcastMuted ? "已排除" : "● 广播中"}</button>` : ""}
      <span class="spacer"></span>
      <span class="pane-act-group">
        ${!p.picking ? `<button class="pane-act ${p.shared ? "share-on" : ""}" type="button" title="共享 Console" aria-label="共享 Console" onclick="event.stopPropagation();A.openShareModal('${tab.id}')">${I("broadcast", "sm")}</button>
        <button class="pane-act ${p.watch ? "on" : ""}" type="button" title="会话监控" aria-label="会话监控" onclick="event.stopPropagation();A.watchModal('${p.id}','${tab.id}')">${I("eye", "sm")}</button>
        ${p.ended ? `<button class="pane-act" type="button" title="重新连接" aria-label="重新连接" onclick="event.stopPropagation();A.reconnectPane('${tab.id}',${i})">${I("refresh", "sm")}</button>` : ""}` : ""}
        ${tab.panes.length > 1 ? `<button class="pane-act pane-act-close" type="button" title="关闭此分屏" aria-label="关闭此分屏" onclick="event.stopPropagation();A.closePane('${tab.id}',${i})">${I("x", "sm")}</button>` : ""}
      </span>
    </div>
    ${p.picking ? paneHostPickerHTML(tab, p, i) : termBody(p)}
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
  const liveCount = tab.panes.filter((p) => !p.picking && !p.ended).length;
  const bcCount = workspaceBroadcastTargets(tab).length;
  return `<div class="term-status ws-status" data-status="${focused ? focused.id : ""}">
    <button class="ws-bc-btn ${tab.broadcast ? "on" : ""}" type="button" title="切换键盘输入广播 (⌘⇧B)" onclick="A.toggleBroadcast('${tab.id}')">
      ${I("broadcast", "sm")} ${tab.broadcast ? `键盘广播中 · ${bcCount}/${liveCount} 屏` : "键盘广播：关"}
    </button>
    <span class="ws-sep"></span>
    <span class="ws-presets">
      <button class="ws-mini-btn" type="button" title="向右分屏 (⌘D)" onclick="A.splitPane('${tab.id}',${tab.focused},'h')">${I("cols", "sm")} 向右分屏</button>
      <button class="ws-mini-btn" type="button" title="向下分屏 (⌘⇧D)" onclick="A.splitPane('${tab.id}',${tab.focused},'v')">${I("rows", "sm")} 向下分屏</button>
      <button class="ws-mini-btn" type="button" title="一键 2×2 四宫格布局" onclick="A.applyWorkspacePreset('${tab.id}','grid4')">${I("grid", "sm")} 2×2</button>
    </span>
    <span style="margin-left:auto">${tab.panes.length} 分屏 · ⌘D / ⌘⇧D 分屏 · ⌘⇧B 广播</span>
  </div>`;
}

function workspaceView(tab, entering = false) {
  ensureWorkspaceLayout(tab);
  return `<div class="term-view">
    <div class="workspace ${entering ? "workspace-enter" : ""}">
      ${renderSplitNode(tab, tab.layout)}
    </div>${workspaceStatus(tab)}</div>`;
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
function remoteDesktopCanvas(tab, isFs) {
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
  return `<div class="desktop-wrap ${fitMax ? "fit-max" : ""}" tabindex="0" onkeydown="A.remoteKey(event,'${tab.id}')" title="点击桌面后可直接键入命令">
    <div class="desktop ${isRdp ? "" : "vnc"} ${fitMax ? "fit-max" : ""}" data-depth="${esc(cfg.colorDepth)}" ${resStyle}>
      <div class="desk-area">
        <div class="desk-icon" style="left:3%;top:5%" ondblclick="A.toastInfo('回收站已打开（演示）')"><span class="di">${I("trash", "lg")}</span>回收站</div>
        <div class="desk-icon" style="left:3%;top:26%" ondblclick="A.toastInfo('projects 已打开（演示）')"><span class="di">${I("folder", "lg")}</span>projects</div>
        <div class="desk-icon" style="left:3%;top:47%" ondblclick="A.toastInfo('此电脑已打开（演示）')"><span class="di">${I("monitor", "lg")}</span>此电脑</div>
        <div class="desk-win"><div class="dw-head">${isRdp ? `${I("win", "sm")} Windows PowerShell` : `${I("terminal", "sm")} xterm — lab`}<span style="margin-left:auto">— ▢ ✕</span></div>
          <div class="dw-body" id="${isFs ? "dwBodyFs" : "dwBody"}">${bodyHtml}</div></div>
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
      <button class="btn primary" style="margin-top:8px" onclick="A.remoteToggleFullscreen('${tab.id}')">${I("shrink", "sm")} 返回窗口内显示</button></div>
    </div>`;
  }
  return `<div class="remote-view">
    <div class="tunnel-banner">${I("lock", "sm")} <span class="tb-route">${tab.via ? `经由 <b>${esc(tab.via.user)}@${esc(tab.via.name)}</b> 隧道 · 127.0.0.1:${tab.localPort} → 127.0.0.1:${h.port}` : `${h.type.toUpperCase()} · ${esc(h.addr || h.name)}:${h.port}`}</span>
      <span class="spacer"></span>
      ${tab.rmod ? `<span class="pill on"><span class="dot"></span>${tab.rmod.toUpperCase()}</span>` : ""}
      <button class="tbtn r-pop-btn" data-rm-menu="${tab.id}:res" type="button" title="切换分辨率" onclick="A.remoteMenu(event,'${tab.id}','res')">${I("monitor", "sm")} <span>${esc(remoteResText(cfg, false))}</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn r-pop-btn" data-rm-menu="${tab.id}:color" type="button" title="切换颜色质量" onclick="A.remoteMenu(event,'${tab.id}','color')"><span>${esc(cfg.colorDepth)}-bit</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn ${cfg.audio ? "on" : ""}" type="button" title="${cfg.audio ? "声音转发已开启，点击静音" : "声音未转发，点击开启"}" onclick="A.remoteToggleAudio('${tab.id}')">${I(cfg.audio ? "volume" : "volumeOff", "sm")} ${cfg.audio ? "声音开" : "静音"}</button>
      <button class="tbtn r-pop-btn ${cfg.clipboard !== "none" ? "share-on" : ""}" data-rm-menu="${tab.id}:clip" type="button" title="剪贴板策略：${esc(remoteClipFull(cfg.clipboard))}，点击切换" onclick="A.remoteMenu(event,'${tab.id}','clip')">${I("clipboard", "sm")} <span>剪贴板 ${esc(remoteClipShort(cfg.clipboard))}</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn" type="button" title="跳出当前窗口全屏" onclick="A.remoteToggleFullscreen('${tab.id}')">${I("focus", "sm")} 全屏</button>
      <button class="tbtn" type="button" onclick="A.closeTab('${tab.id}')">断开</button></div>
    ${remoteDesktopCanvas(tab, false)}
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
      <button class="tbtn r-pop-btn" data-rm-menu="${fsTab.id}:res" type="button" title="切换分辨率" onclick="A.remoteMenu(event,'${fsTab.id}','res')">${I("monitor", "sm")} <span>${esc(remoteResText(cfg, true))}</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn r-pop-btn" data-rm-menu="${fsTab.id}:color" type="button" title="切换颜色质量" onclick="A.remoteMenu(event,'${fsTab.id}','color')"><span>${esc(cfg.colorDepth)}-bit</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn ${cfg.audio ? "on" : ""}" type="button" title="${cfg.audio ? "声音转发已开启，点击静音" : "声音未转发，点击开启"}" onclick="A.remoteToggleAudio('${fsTab.id}')">${I(cfg.audio ? "volume" : "volumeOff", "sm")} ${cfg.audio ? "声音开" : "静音"}</button>
      <button class="tbtn r-pop-btn ${cfg.clipboard !== "none" ? "share-on" : ""}" data-rm-menu="${fsTab.id}:clip" type="button" title="切换剪贴板方向" onclick="A.remoteMenu(event,'${fsTab.id}','clip')">${I("clipboard", "sm")} <span>剪贴板 ${esc(remoteClipShort(cfg.clipboard))}</span> ${I("chevDown", "sm")}</button>
      <button class="tbtn rfs-exit" type="button" onclick="A.remoteToggleFullscreen('${fsTab.id}')">${I("shrink", "sm")} 退出全屏 (Esc)</button>
    </div>
    ${remoteDesktopCanvas(fsTab, true)}
  </div>`;
  const dw = $("#dwBodyFs");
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
  modal(`<div class="modal"><div class="modal-head"><h3>${I("sliders", "sm")} 显示与转发 · ${esc(tab.host.name)}</h3><button class="modal-x" onclick="A.closeModal()">${I("x", "sm")}</button></div>
    <div class="modal-body">
      <div class="field"><label>显示分辨率（默认当前窗口最大）</label>
        <select id="rmRes" name="opt" onchange="A.remoteSetOpt('${tid}','resolution',this.value)">
          ${REMOTE_RES_OPTS.map(([v, l]) => `<option value="${v}" ${cfg.resolution === v ? "selected" : ""}>${l}</option>`).join("")}
        </select>
      </div>
      <div id="rmCustomRow" class="field-row" style="display:${cfg.resolution === "custom" ? "flex" : "none"}">
        <div class="field"><label>宽度 (px)</label><input type="number" id="rmCustomW" min="640" max="5120" value="${cfg.customW}" onchange="A.remoteSetCustomRes('${tid}')"></div>
        <div class="field"><label>高度 (px)</label><input type="number" id="rmCustomH" min="480" max="2880" value="${cfg.customH}" onchange="A.remoteSetCustomRes('${tid}')"></div>
      </div>
      <div class="check-row"><div class="cr-label"><b>声音转发</b><span class="cr-sub">开启后将远端桌面音频实时转发到本机播放</span></div>
        <label class="switch green"><input type="checkbox" name="opt" ${cfg.audio ? "checked" : ""} onchange="A.remoteSetOpt('${tid}','audio',this.checked)"><span class="sl"></span></label>
      </div>
      <div class="field"><label>剪贴板转发方向</label>
        <div class="clip-dir-grid" role="radiogroup" aria-label="剪贴板转发方向">
          ${REMOTE_CLIP_OPTS.map(([v, l]) => `<button type="button" class="clip-dir-btn ${cfg.clipboard === v ? "active" : ""}" onclick="A.remoteSetOpt('${tid}','clipboard','${v}')">${l}</button>`).join("")}
        </div>
      </div>
      <div class="modal-sec-label">画质与带宽</div>
      <div class="field"><label>颜色质量</label>
        <select id="rmColor" name="opt" onchange="A.remoteSetOpt('${tid}','colorDepth',this.value)">
          ${REMOTE_COLOR_OPTS.map(([v, l]) => `<option value="${v}" ${cfg.colorDepth === v ? "selected" : ""}>${l}</option>`).join("")}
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

function scrollDw() { const dw = $("#dwBody"); if (dw) dw.scrollTop = dw.scrollHeight; }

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
  const done = S.transfers.filter((t) => t.state !== "run").slice(-3);
  return `<div class="xfer-head">${I("fwd", "sm")} 传输队列 · ${act.length} 进行中<span class="spacer"></span>
    ${done.length ? `<button class="btn sm ghost" onclick="A.xferClear()">清除已完成</button>` : ""}</div>` +
    [...act, ...done].map((t) => `<div class="xfer ${t.state}">
      <span class="x-ico">${t.state === "run" ? I("refresh", "sm") : t.state === "done" ? I("check", "sm") : I("x", "sm")}</span>
      <span class="x-name mono">${esc(t.name)}</span>
      <span class="x-dir">${t.from === "left" ? "→" : "←"} ${esc(t.toName)}</span>
      <span class="x-track"><span class="x-fill" style="width:${t.pct}%"></span></span>
      <span class="x-pct mono">${t.state === "run" ? `${t.pct}% · ${t.speed}` : t.state === "done" ? "完成" : "已取消"}</span>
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
  if (S.transfers.some((t) => t.state === "run" && t.name === name && t.from === from)) return toastInfo(`${name} 已在传输中`);
  const sizeMB = parseSize(entry[2]);
  const t = { id: nid("x"), name, from, to, toName: S.sftp[to] === "local" ? "Local" : hostById(S.sftp[to]).name, pct: 0, state: "run", speed: "0 MB/s" };
  S.transfers.push(t);
  const dur = Math.max(1400, Math.min(9000, sizeMB * 22));
  const step = 100 / (dur / 120);
  t.timer = setInterval(() => {
    t.pct = Math.min(100, Math.round(t.pct + step * (0.7 + Math.random() * 0.6)));
    t.speed = ((sizeMB / (dur / 1000)) * (0.8 + Math.random() * 0.4)).toFixed(1) + " MB/s";
    if (t.pct >= 100) {
      clearInterval(t.timer);
      t.state = "done";
      const target = S.sftp.files[to];
      if (!target.some((f) => f[0] === name)) target.push([name, "Nov 17, " + now(), entry[2], entry[3]]);
      S.logs.unshift({ date: "2026-11-17 " + now(), user: "nian", host: t.toName, proto: "SFTP", result: "成功", dur: Math.round(dur / 1000) + "s", saved: false });
      renderXfer(); render();
      notify({ kind: "ok", title: "传输完成", body: `${name} → ${t.toName} · 写临时名后 rename，防半文件`, tabId: "sftp" });
      if (S.activeTab === "sftp") showToast(S.notifications[0]);
    } else renderXfer();
  }, 120);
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
          <div class="field"><label>声音转发</label><select id="nhAudio" name="opt">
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
    const parsed = parseQuickSSH(v);
    if (parsed) {
      ev.target.value = "";
      S.filters.hosts = "";
      startUnsavedSSH(parsed);
    } else toastInfo("格式：[ssh ]user@hostname[:port] 或 hostname[:port]");
  },
  quickConnectBtn() { const i = $("#quickInput"); A.quickConnect({ key: "Enter", target: i }); },
  quickConnectUnsaved(raw) {
    const parsed = parseQuickSSH(raw);
    if (!parsed) return;
    S.newQuery = "";
    startUnsavedSSH(parsed);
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
      audio: ($("#nhAudio")?.value || "on") === "on",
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
    if (t.type === "workspace" || t.type === "remote" || t.type === "connect" || t.peer) {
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
      }
    }
    renderTabstrip();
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
    t.layout = splitTreeRemove(t.layout, removed.id);
    if (t.focused >= t.panes.length) t.focused = t.panes.length - 1;
    demoteWorkspaceIfSingle(t);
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
  focusPane(tid, i) { const t = tabById(tid); const changed = setWorkspacePaneFocus(t, i); if (changed && isAndroid()) render(); focusTerminal(); },
  termClick(ev, sid) {
    const s = findSess(sid);
    const tab = tabById(s.tabId);
    if (tab.type === "workspace") { A.focusPane(tab.id, tab.panes.indexOf(s)); return; }
    focusTerminal();
  },
  reconnect(tid) {
    const t = tabById(tid);
    const old = t.sess;
    t.sess = newSession(tid, { host: old.host, local: old.local });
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
  xferCancel(id) {
    const t = S.transfers.find((x) => x.id === id);
    if (!t || t.state !== "run") return;
    clearInterval(t.timer);
    t.state = "cancel";
    renderXfer();
  },
  xferClear() { S.transfers = S.transfers.filter((t) => t.state === "run"); renderXfer(); },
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

document.addEventListener("pointerdown", (e) => {
  if (e.button !== 0 || isAndroid()) return;
  // 1) Dragging a workspace pane header -> dock/swap inside workspace OR detach to top tabstrip
  const paneHead = e.target.closest(".pane-head");
  if (paneHead && !e.target.closest("button")) {
    const paneEl = paneHead.closest(".pane[data-pane-id]");
    if (!paneEl) return;
    const tid = paneEl.dataset.wsTab;
    const paneId = paneEl.dataset.paneId;
    const tab = tabById(tid);
    const pane = tab && tab.panes && tab.panes.find((p) => p.id === paneId);
    if (!tab || !pane) return;
    const startX = e.clientX, startY = e.clientY;
    let active = false, ghost = null, detachReady = false, targetPaneId = null, dropZone = null;
    const label = pane.picking ? "空白分屏" : (pane.local ? "Local · zsh" : pane.host.name);

    const onMove = (ev) => {
      if (!active) {
        if (Math.hypot(ev.clientX - startX, ev.clientY - startY) < 8) return;
        active = true;
        document.body.classList.add("pane-dragging");
        paneEl.classList.add("pane-src-dragging");
        ghost = document.createElement("div");
        ghost.className = "pane-drag-ghost";
        ghost.innerHTML = `${I("cols", "sm")} <div><b>${esc(label)}</b><small>拖到其他分屏调整位置 · 拖到顶部标签栏移出</small></div>`;
        document.body.appendChild(ghost);
      }
      ghost.style.left = (ev.clientX + 12) + "px";
      ghost.style.top = (ev.clientY - 16) + "px";
      const hint = ghost.querySelector("small");
      const titlebar = $(".titlebar");
      const tbRect = titlebar ? titlebar.getBoundingClientRect() : null;
      if (tbRect && ev.clientY <= tbRect.bottom + 8 && ev.clientX >= tbRect.left && ev.clientX <= tbRect.right) {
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
        if (hint) hint.textContent = "拖到其他分屏调整位置 · 拖到顶部标签栏移出";
      }
    };
    const cleanup = () => {
      window.removeEventListener("pointermove", onMove);
      window.removeEventListener("pointerup", onUp);
      window.removeEventListener("pointercancel", onCancel);
      document.body.classList.remove("pane-dragging");
      paneEl.classList.remove("pane-src-dragging");
      $(".titlebar")?.classList.remove("tab-drop-active");
      showPaneDropOverlay(null, null);
      if (ghost) ghost.remove();
    };
    const onUp = () => {
      cleanup();
      if (!active) return;
      if (detachReady) A.detachPaneToTab(tid, paneId);
      else if (targetPaneId && dropZone) A.movePaneInWorkspace(tid, paneId, targetPaneId, dropZone);
    };
    const onCancel = () => cleanup();
    window.addEventListener("pointermove", onMove);
    window.addEventListener("pointerup", onUp);
    window.addEventListener("pointercancel", onCancel);
    return;
  }

  // 2) Dragging any single-host terminal tab -> drop onto another term/workspace tab OR down into active view to merge into Workspace
  const tabEl = e.target.closest(".tab.term[data-tab-id]");
  if (tabEl && !e.target.closest(".t-close, .tab-action, .tab-rename-input")) {
    const srcTabId = tabEl.dataset.tabId;
    const srcTab = tabById(srcTabId);
    if (!srcTab || srcTab.type !== "term" || !srcTab.sess) return;
    const hasMergePeer = S.tabs.some((x) => x.id !== srcTabId && (x.type === "term" || x.type === "workspace"));
    if (!hasMergePeer) return;
    const startX = e.clientX, startY = e.clientY;
    let active = false, ghost = null, mergeTabId = null, targetPaneId = null, dropZone = null;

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
        ghost.innerHTML = `${I("cols", "sm")} <div><b>${esc(srcTab.title)}</b><small>拖到其他终端 Tab 或画面中合并为 Workspace</small></div>`;
        document.body.appendChild(ghost);
      }
      ghost.style.left = (ev.clientX + 12) + "px";
      ghost.style.top = (ev.clientY - 16) + "px";
      const hint = ghost.querySelector("small");
      clearTabMergeHover();
      mergeTabId = null; targetPaneId = null; dropZone = null;

      const hit = document.elementFromPoint(ev.clientX, ev.clientY);
      const hoverTabEl = hit && hit.closest(".tab.term[data-tab-id]");
      if (hoverTabEl && hoverTabEl.dataset.tabId !== srcTabId) {
        const hoverTab = tabById(hoverTabEl.dataset.tabId);
        if (hoverTab && (hoverTab.type === "term" || hoverTab.type === "workspace")) {
          mergeTabId = hoverTab.id;
          hoverTabEl.classList.add("tab-merge-hover");
          showPaneDropOverlay(null, null);
          if (hint) hint.textContent = hoverTab.type === "workspace" ? `松开加入「${hoverTab.title}」` : `松开与「${hoverTab.title}」合并为 Workspace`;
          return;
        }
      }

      const dstTab = tabById(S.activeTab);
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
      if (hint) hint.textContent = "拖到其他终端 Tab 或画面中合并为 Workspace";
    };
    const cleanup = () => {
      window.removeEventListener("pointermove", onMove);
      window.removeEventListener("pointerup", onUp);
      window.removeEventListener("pointercancel", onCancel);
      document.body.classList.remove("pane-dragging");
      tabEl.classList.remove("tab-src-dragging");
      clearTabMergeHover();
      showPaneDropOverlay(null, null);
      if (ghost) ghost.remove();
      if (active) setTimeout(() => { _tabDragSuppress = false; }, 120);
    };
    const onUp = () => {
      cleanup();
      if (!active) return;
      if (mergeTabId) A.mergeTabIntoTab(srcTabId, mergeTabId, null, "right");
      else if (dropZone) A.mergeTabIntoActive(srcTabId, targetPaneId, dropZone);
    };
    const onCancel = () => cleanup();
    window.addEventListener("pointermove", onMove);
    window.addEventListener("pointerup", onUp);
    window.addEventListener("pointercancel", onCancel);
  }
});

document.addEventListener("keydown", (e) => {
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
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") { e.preventDefault(); if (S.pal) closeModal(); else palette(); return; }
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "t" && !isAndroid()) { e.preventDefault(); openNewTab(); }
  if (e.metaKey && e.key.toLowerCase() === "d" && !isAndroid()) {
    const cur = tabById(S.activeTab);
    if (cur && cur.type === "term") { e.preventDefault(); A.splitTermTab(cur.id, e.shiftKey ? "v" : "h"); return; }
    if (cur && cur.type === "workspace") { e.preventDefault(); A.splitPane(cur.id, cur.focused, e.shiftKey ? "v" : "h"); return; }
  }
  if ((e.metaKey || e.ctrlKey) && e.shiftKey && e.key.toLowerCase() === "b") {
    const cur = tabById(S.activeTab);
    if (cur && cur.type === "workspace") { e.preventDefault(); A.toggleBroadcast(cur.id); return; }
  }
  if (e.key === "Escape") {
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
        <div style="margin-top:16px"><button class="btn sm" onclick="A.resetPrefs()">${I("refresh", "sm")} 恢复默认</button></div>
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
  [["Local 终端", I("terminal"), () => openLocal()], ["Workspace 分屏", I("cols"), () => openWorkspace()], ["导出连接日志 CSV", I("clock"), () => A.exportLogs()], ["外观与终端", I("palette"), () => A.section("settings")]]
    .forEach(([title, ico, fn]) => items.push({ ico, title, sub: "命令", kw: title, fn }));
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
  logSaved(i) { S.logs[i].saved = !S.logs[i].saved; render(); },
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
    const csv = ["date,user,host,proto,result,duration,saved", ...S.logs.map((l) => [l.date, l.user, l.host, l.proto, l.result, l.dur, l.saved ? "yes" : "no"].map((x) => `"${String(x).replace(/"/g, '""')}"`).join(","))].join("\n");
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
      const parsed = parseQuickSSH(S.newQuery);
      if (parsed) { S.newQuery = ""; startUnsavedSSH(parsed); }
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
          S.logs.unshift({ date: "2026-12-02 " + now(), user: t.host.user || "—", host: t.host.name, proto: t.host.type.toUpperCase(), result: "失败", dur: "0s", saved: false });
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
    toastInfo(`${old.host.name} 分屏已重连`);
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
    S.prefs = { appTheme: "harbor-light", theme: "harbor", font: "sf", fs: 13, lh: 1.5, autocomplete: false, tabMode: "auto" };
    applyPrefs(); render();
    toastInfo("外观已恢复默认");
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
    let items = [];
    if (kind === "res") {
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
  remoteToggleFullscreen(tid) {
    const t = tabById(tid);
    if (!t || t.type !== "remote") return;
    const cfg = ensureRemoteCfg(t);
    cfg.fullscreen = !cfg.fullscreen;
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

/* ---------- boot ---------- */
(function bootFromQuery() {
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
  const dupHost = q.get("dupHost");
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
        appendSeed(tab.sess, [["[已在独立窗口复制会话]", "dim"], ...MOTD.map((line) => [line, ""])]);
        S.tabs.push(tab);
        S.activeTab = tab.id;
        render();
        focusTerminal();
      } else render();
    }
    return;
  }
  render();
})();
/* 预置一条历史通知，演示通知中心 */
notify({ kind: "ok", title: "会话任务完成 · 10.88.2.11", body: "ai-task · AI CLI 完成预设（OSC 133 退出码 0）· 耗时 42s — 可以进行下一步了", tabId: null });
S.notifications[0].unread = false; updateBell();
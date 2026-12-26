async ({ id, mode, advance, findLines, searchQuery = null, hostGroup = null, hostSort = null, snippetState = null, sessionState = null, newTabState = null, appTheme = null, knownVariant = null, hostVariant = null }) => {
  const snippetThemeStates = ['card-hover','card-active','scope-tag','code-block','empty-search'];
  if (appTheme !== null || knownVariant !== null || hostVariant !== null) {
    if (!['harbor-light','nordic-mist','warm-sand','midnight-slate','graphite-pro','forest-night'].includes(appTheme) ||
        !(id === 136 && hostVariant === null && ['grid','card-hover','list','row-hover','detail'].includes(knownVariant) ||
          id === 42 && hostVariant === null && knownVariant === null && snippetThemeStates.includes(snippetState) ||
          knownVariant === null && snippetState === null && (id === 4 && ['search-focus','no-match','clear-filter'].includes(hostVariant) ||
            id === 5 && ['row-hover','action-hover','group-tag'].includes(hostVariant))))
      throw Error('Theme variants require an explicit matching compound state');
  }
  const newTabQueries = {initial:'', filtered:'10.88', empty:'???', 'quick-host':'new-host.example:2222',
    'quick-user':'ssh demo@new-host.example:2222', focus:''};
  if (newTabState !== null && (id !== 81 || !Object.hasOwn(newTabQueries, newTabState)))
    throw Error('New Tab state requires its explicit New Tab recipe');
  if (sessionState !== null && !(id === 16 && sessionState === 'empty')) {
    throw Error('Session state requires the Sessions empty-page recipe');
  }
  if (snippetState !== null && !((id === 42 && snippetState === 'default') || (id === 43 && snippetState === 'new') ||
      (id === 90 && ['delete-confirm','delete-undo','delete-restored'].includes(snippetState)) ||
      (id === 42 && appTheme !== null && snippetThemeStates.includes(snippetState)))) {
    throw Error('Snippet state requires its matching page, form or deletion recipe');
  }
  if (searchQuery !== null && (![6,97,98,99,101,146].includes(id) || typeof searchQuery !== 'string')) {
    throw Error('Search query override is not supported for this capture recipe');
  }
  const emptyQuery = searchQuery ?? 'no-match-ui-capture';
  if (hostGroup !== null && (id !== 7 || !['all','prod','lab','local','tun'].includes(hostGroup))) {
    throw Error('Host group override requires a supported Hosts chip recipe');
  }
  if (hostSort !== null && (id !== 8 || !['name','recent','type'].includes(hostSort))) {
    throw Error('Host sort override requires a supported Hosts sort recipe');
  }
  const tab = () => tabById(S.activeTab);
  const sess = () => tab().sess || tab().panes[tab().focused];
  const section = (name) => A.section(name);
  const local = () => A.openLocal();
  const watchScene = () => {
    local();
    if (mode !== 'mac') {
      A.watchModal(sess().id, tab().id);
      if (id === 24) A.testRule();
      return;
    }
    const active = $('.tab.term.active');
    if (!sess().local || active?.dataset.tabId !== tab().id) throw Error('Expected active Local tab');
    active.dispatchEvent(new MouseEvent('contextmenu', {bubbles:true, cancelable:true, button:2}));
    const entry = [...document.querySelectorAll('#ctxMenu .m-lbl')]
      .find(label => label.textContent === '会话监控配置')?.closest('button');
    if (!entry?.getClientRects().length || entry.disabled) throw Error('Missing watch menu item');
    entry.click();
    // FR-13 starts native Local sessions with monitoring off. Keep the demo's
    // original value in the evidence and change only this tab via its switch.
    const initial = sess().watch;
    if (typeof initial !== 'boolean') throw Error('Missing initial Local watch state');
    if (initial) $('#modalRoot .check-row .switch .sl').click();
    if (id === 24) $('#modalRoot .modal-foot [onclick="A.testRule()"]').click();
    return initial;
  };
  const watchEvidence = initial => {
    const toggles = [...document.querySelectorAll('#modalRoot .check-row input')].map(el => el.checked);
    const toast = $('#toastStack .toast .n-body');
    if (!$('#modalRoot .modal')?.getClientRects().length || sess().watch !== false ||
        toggles.join() !== 'false,true,true,true,true,false' || $('#modalRoot details')?.open !== false ||
        (id === 24 ? !toast?.getClientRects().length || !toast.textContent.startsWith('规则测试：样例') : !!toast))
      throw Error('Unexpected Local watch controls or rule tester result');
    return {initial_enabled:initial, enabled:toggles[0], focus_dnd:toggles[1], eof:toggles[2],
      ai:toggles[3], osc133:toggles[4], idle:toggles[5], surface:id === 24 ? 'watch-with-demo-toast' : 'watch'};
  };
  const command = (text) => runCommand(sess(), text);
  const ssh = async () => { A.openHost("h2"); await advance(3100); };
  const connect = async () => { A.openHost("h2"); await advance(700); };
  const desktop = async (host = "h5") => { A.openHost(host); await advance(1450); };
  const ws = () => A.openWorkspace();
  const share = () => { local(); A.openShareModal(tab().id); };
  const shareOn = () => { share(); A.toggleShare(sess().id, tab().id, true); };
  const sftp = () => A.switchTab("sftp");
  const files = async (both = false) => {
    sftp(); A.sftpPick("left", "h2"); await advance(2020);
    if (both) { A.sftpPick("right", "local"); await advance(970); }
  };
  const selectFile = () => A.sftpSelect(`left${sftpFiles("left").findIndex(([name]) => name === "notes.md")}`);
  const menu = (method) => {
    const button = [...document.querySelectorAll("[onclick]")].find((el) =>
      el.getClientRects().length && el.getAttribute("onclick").includes(`A.${method}(`));
    if (!button) throw Error(`Visible ${method} control is missing`);
    const box = button.getBoundingClientRect();
    button.dispatchEvent(new MouseEvent("click", { bubbles: true, clientX: box.left, clientY: box.bottom }));
  };
  const item = (label) => {
    const el = [...document.querySelectorAll("#ctxMenu button")].find((e) => e.textContent.trim() === label);
    if (!el) throw Error(`Menu item is missing: ${label}`);
    el.click();
  };
  const fill = (selector, value) => {
    const input = $(selector);
    input.value = value;
    input.dispatchEvent(new Event("input", { bubbles: true }));
  };
  const notice = (title = "Task completed") => notify({ kind: "ok", title, body: "128 tests passed", tabId: null });
  const notifications = () => { $("#notifPanel").hidden = false; renderNotifPanel(); };
  const undo = (action) => { action(); A.confirmOk(); };
  const find = () => { A.openFind(tab().id); fill('[data-filt="find"]', "Ubuntu"); };
  const filter = (key) => {
    section(({ keys: "keychain", fwd: "forwarding", snip: "snippets" })[key] || key);
    A.filt(key, emptyQuery);
  };
  const more = () => menu("termMore");
  const fwd = () => section("forwarding");
  const settings = () => section("settings");
  const extremes = () => { settings(); A.setPref("fs", 20); A.setPref("lh", 2); };
  const theme = (name) => A.setPref("theme", name);
  const fileMenu = async (selected = true) => { await files(); if (selected) selectFile(); menu("sftpActions"); };
  const fileAction = async (label) => { await fileMenu(); item(label); };
  const hostMenu = () => menu("newHostMenu");
  const keyMenu = () => { section("keychain"); menu("keyMenu"); };
  const fwdMenu = () => { fwd(); menu("fwdMenu"); };
  const snipMenu = () => { section("snippets"); menu("snipMenu"); };

  const findSample = (themeName = "harbor", query = "  harbor  ") => {
    local();
    sess().lines = findLines.map(text => ({ text, cls: "white" }));
    A.setPref("theme", themeName);
    A.openFind(tab().id);
    fill('[data-filt="find"]', query);
  };
  const steps = {
    // Namespaced supplemental references never occupy published scene IDs.
    'extra-connect-shown': connect,
    'extra-connect-hidden': async () => { await connect(); A.connHideLog(tab().id); },
    1: () => section("hosts"),
    2: () => section("hosts"),
    3: () => section("hosts"),
    4: () => A.hostViewSet("grid"),
    5: () => A.hostViewSet("list"),
    6: () => fill("#quickInput", emptyQuery),
    7: () => (hostGroup === null ? ["lab", "local", "tun", "prod"] : [hostGroup]).forEach(A.hostTagSet),
    8: () => (hostSort === null ? ["name", "recent", "type"] : [hostSort]).forEach(A.hostSortSet),
    9: () => hostDrawer("h2"),
    10: () => hostDrawer("h2"),
    11: () => A.newHostModal(),
    12: () => { hostDrawer("h2"); A.editHostModal("h2"); },
    13: () => {
      A.newHostModal();
      fill("#nhAddr", "capture.invalid");
      A.saveHost(); A.openHost(S.hosts.at(-1).id);
    },
    14: connect,
    15: ssh,
    16: () => { section("sessions"); if (sessionState !== 'empty') local(); },
    17: async () => { local(); command("ai-task"); await advance(2300); },
    18: async () => { local(); command("ai-task"); await advance(6100); },
    19: async () => { local(); command("ai-task"); section("hosts"); await advance(6300); },
    20: async () => { local(); command("fail-task"); await advance(4900); },
    21: async () => { local(); command("ai-task"); await advance(450); A.aKey("ctrl"); A.aKey("ctrlc"); },
    22: () => { local(); command("exit"); },
    23: watchScene,
    24: watchScene,
    25: async () => { await ssh(); find(); },
    26: async () => { await ssh(); find(); A.findNext(1); },
    27: ws,
    28: () => { ws(); A.toggleFocus(tab().id); },
    29: () => { ws(); A.toggleBroadcast(tab().id); },
    30: () => { ws(); A.assistTab(tab().id, "snip"); },
    31: () => { ws(); A.assistTab(tab().id, "theme"); },
    32: () => { ws(); A.assistTab(tab().id, "auto"); },
    33: share,
    34: shareOn,
    35: async () => { shareOn(); await advance(3650); },
    36: () => { section("shared"); A.joinByCode(); fill('#modalRoot input[placeholder="482 913"]', "482 913"); },
    37: () => { section("shared"); A.joinPeer(); },
    38: () => section("keychain"),
    39: () => { section("keychain"); A.newKeyModal(); },
    40: () => { fwd(); A.toggleForward("f2", true); },
    41: () => { fwd(); A.newForwardModal(); },
    42: () => { section("snippets"); A.filt("snip", snippetState === 'default' ? "" : "Docker"); },
    43: () => { section("snippets"); snippetState === 'new' ? A.newSnippetModal() : A.editSnippet("s1"); },
    44: () => { section("known"); A.importKnown(); },
    45: () => { section("logs"); A.logSort(); },
    46: () => { section("logs"); A.exportLogs(); },
    47: sftp,
    48: async () => { sftp(); A.sftpPick("left", "h2"); await advance(550); },
    49: async () => { await files(true); A.sftpDbl("left", "projects"); },
    50: async () => { await fileMenu(false); item("Hide Hidden Files"); A.sftpFilterToggle("left"); A.sftpFilter("left", "notes"); },
    51: fileMenu,
    52: async () => { await files(); selectFile(); },
    53: async () => { await files(); A.sftpFilterToggle("left"); A.sftpFilter("left", "no-match-ui-capture"); },
    54: async () => { await files(); pickTransferTarget("left", "notes.md", "right"); },
    55: async () => { await files(true); selectFile(); startTransfer("left", "app.tar.gz"); await advance(480); },
    56: async () => { await files(true); startTransfer("left", "notes.md"); await advance(2200); },
    57: async () => { A.openHost("h5"); await advance(500); },
    58: async () => { await desktop(); tab().rbuf = "whoami"; A.remoteKeyBtn(tab().id, "enter"); },
    59: () => desktop("h6"),
    60: async () => { await desktop(); A.remoteKeyBtn(tab().id, "win"); },
    61: async () => { await desktop(); A.rdpQuality(tab().id, "流畅"); },
    62: settings,
    63: () => { settings(); theme("light"); },
    64: () => { settings(); theme("ubuntu"); local(); },
    65: () => { settings(); theme("solarized"); local(); },
    66: extremes,
    67: palette,
    68: () => { palette(); fill('[data-filt="pal"]', "no-match-ui-capture"); },
    69: () => { notice(); notifications(); },
    70: () => { A.clearNotifs(); notifications(); },
    71: () => ["hosts", "sessions", "keychain", "account"].forEach(section),
    72: () => { local(); section("sessions"); },
    73: () => section("keychain"),
    74: () => section("account"),
    75: () => { section("account"); fwd(); },
    76: ssh,
    77: () => { ws(); A.toggleBroadcast(tab().id); },
    78: () => { A.doLogout(false); },
    79: () => { section("account"); recoveryModal(); },
    80: () => section("hosts"),
    81: () => $("#tabAdd").dispatchEvent(new MouseEvent("click", { clientX: 265, clientY: 112 })),
    82: hostMenu,
    83: keyMenu,
    84: fwdMenu,
    85: snipMenu,
    86: () => { local(); command("exit"); more(); },
    87: () => { hostDrawer("h2"); undo(() => A.deleteHost("h2")); },
    88: () => { section("keychain"); undo(() => A.delKey("k1")); },
    89: () => { fwd(); undo(() => A.delForward("f1")); },
    90: () => { section("snippets"); undo(() => A.delSnippet("s1")); },
    91: () => { section("known"); undo(() => A.delKnown("n1")); },
    92: () => fileAction("Rename…"),
    93: () => fileAction("New Folder…"),
    94: () => fileAction("Edit Permissions…"),
    95: () => fileAction("Delete…"),
    96: () => fileAction("Select All"),
    97: () => filter("keys"),
    98: () => filter("fwd"),
    99: () => filter("snip"),
    100: () => filter("known"),
    101: () => filter("logs"),
    102: () => section("shared"),
    103: () => section("account"),
    104: () => { section("account"); A.logoutModal(); },
    105: () => { section("account"); A.doLogout(true); section("hosts"); },
    106: () => { A.doLogout(true); A.login(); section("hosts"); },
    107: () => { section("account"); A.revokeDevice("d2"); },
    108: () => { section("account"); $(".switch input").click(); },
    109: () => { keyMenu(); item("导入私钥…"); fill("#pmVal", "示例 OpenSSH 私钥文本"); },
    110: () => { snipMenu(); item("导入 JSON…"); },
    111: () => { section("known"); A.importKnown(); },
    113: () => { section("keychain"); $("[onclick*='A.copyPub']").click(); },
    114: async () => { await connect(); A.connHideLog(tab().id); },
    115: async () => { local(); command("exit"); A.reconnect(tab().id); await advance(550); },
    116: async () => { local(); A.setWatch(sess().id, false); A.closeModal(); command("ai-task"); await advance(6100); },
    117: async () => { await desktop(); ["流畅", "均衡", "高清"].forEach((q) => A.rdpQuality(tab().id, q)); },
    118: async () => { await desktop(); tab().rbuf = "ls"; A.remoteKeyBtn(tab().id, "enter"); A.remoteKeyBtn(tab().id, "win"); },
    120: () => { hostDrawer("h2"); A.duplicateHost("h2"); },
    121: () => { hostMenu(); item("从 ~/.ssh/config 导入"); },
    122: () => { hostMenu(); item("导出主机 JSON"); },
    123: () => { keyMenu(); item("导出全部公钥"); },
    124: () => { fwdMenu(); item("导出规则 JSON"); },
    125: () => { fwdMenu(); item("全部启动"); },
    126: () => { section("keychain"); $("[onclick*='A.toastInfo']").click(); },
    127: async () => { await desktop(); section("logs"); },
    128: async () => { shareOn(); await advance(3650); },
    129: () => { shareOn(); $("#modalRoot [onclick*='A.copyLink']").click(); },
    130: () => { extremes(); A.resetPrefs(); },
    131: () => { section("account"); settings(); },
    132: () => fileMenu(false),
    133: () => { notice(); A.readAll(); notice("Build completed"); notifications(); },
    134: async () => { local(); command("ai-task"); section("hosts"); await advance(6100); await advance(5950); },
    135: async () => { await fileAction("Delete…"); A.confirmOk(); },
    // Supplemental macOS references, separate from the published scene matrix.
    'extra-account-recovery': () => { section("account"); recoveryModal(); },
    'extra-account-login': () => { S.loggedOut = true; section("account"); },
    'extra-find-focused': () => findSample(),
    'extra-find-blurred': () => findSample(),
    'extra-find-hover': () => findSample(),
    'extra-find-ubuntu': () => findSample("ubuntu"),
    'extra-find-solarized': () => findSample("solarized"),
    'extra-find-light': () => findSample("light"),
    'extra-find-empty': () => findSample("harbor", "no-match-fixture"),
    'extra-find-whitespace': () => findSample("harbor", "   "),
  };

  $(`#modeSwitch [data-mode="${mode}"]`).click();
  if (appTheme !== null) {
    A.setPref('appTheme', appTheme);
    if (S.prefs.appTheme !== appTheme || document.body.dataset.appTheme !== appTheme)
      throw Error('Prototype application skin was not applied');
  }
  if (hostVariant !== null) {
    const tabs = S.tabs.map(t => t.id).join(',');
    section('hosts'); A.hostTagSet('all'); A.hostViewSet(id === 5 ? 'list' : 'grid'); A.filt('hosts','');
    if(id === 4) {
      document.querySelector('#quickInput').focus();
      if(hostVariant !== 'search-focus') fill('#quickInput','???');
      if(hostVariant === 'clear-filter') {
        const button = document.querySelector('.empty button');
        if(!button)throw Error('Hosts clear-filter action missing');button.click();
      }
    }
    await advance(320);
    const count=document.querySelectorAll(id === 5 ? 'tr.host-row' : '.host-card[data-host-id]').length;
    if(count !== (hostVariant === 'no-match' ? 0 : 6) ||
       document.querySelector('#quickInput').value !== (hostVariant === 'no-match' ? '???' : '') ||
       S.tabs.map(t=>t.id).join(',') !== tabs)
      throw Error('Hosts requested query, identities or tabs do not match');
    if(hostVariant === 'search-focus' && document.activeElement !== document.querySelector('#quickInput'))
      throw Error('Hosts search is not focused');
    if(id === 5 && ![...document.querySelectorAll('tr.host-row .tag')].some(e=>e.textContent==='prod'))
      throw Error('Hosts list group tags are missing');
    return;
  }
  if (id === 42 && appTheme !== null) {
    section('snippets');
    A.filt('snip', snippetState === 'empty-search' ? '???' : '');
    await advance(320);
    const cards = [...document.querySelectorAll('.snippet-card')];
    if (cards.length !== (snippetState === 'empty-search' ? 0 : 3))
      throw Error('Snippet theme state has the wrong visible catalog');
    if (snippetState !== 'empty-search' && (!cards.some(e => e.querySelector('.sc-title .tag')?.textContent.trim() === '分组: prod') ||
        !cards.some(e => e.querySelector('.sc-code')?.textContent.trim() === 'tail -f {{path}}')))
      throw Error('Snippet theme state lost its scope or code fixture');
    return;
  }
  if (newTabState !== null) {
    A.openNewTab();
    await advance(320);
    const input = document.querySelector('#newTabSearch');
    if (!input || document.activeElement !== input) throw Error('New Tab did not automatically focus search');
    const query = newTabQueries[newTabState];
    if (query) fill('#newTabSearch', query);
    await advance(320);
    const currentInput = document.querySelector('#newTabSearch');
    const rows = [...document.querySelectorAll('.newtab-host')];
    const saved = S.hosts.filter(h => !query || [h.name,h.user,h.group,h.type,h.sub || ''].join(' ').toLowerCase().includes(query.toLowerCase()));
    const quick = newTabState.startsWith('quick-');
    const expected = quick ? 1 : newTabState === 'empty' ? 0 : saved.length;
    if (!currentInput || currentInput.value !== query || document.activeElement !== currentInput || rows.length !== expected ||
        !!document.querySelector('.newtab-empty') !== (newTabState === 'empty'))
      throw Error('New Tab query, focus or result state does not match the requested scene');
    if (newTabState === 'filtered' && (rows.length !== 1 || !rows[0].textContent.includes('10.88')))
      throw Error('New Tab filtered fixture does not match 10.88');
    if (quick && (!rows[0].textContent.includes('new-host.example:2222') ||
        rows[0].textContent.includes('demo@') !== (newTabState === 'quick-user')))
      throw Error('New Tab quick target has the wrong host, port or username');
    return;
  }
  if (id === 90 && snippetState !== null) {
    section('snippets');
    const before = JSON.stringify(S.snippets);
    const target = S.snippets.find(s => s.id === 's1');
    if (!target) throw Error('Snippet deletion fixture s1 is missing');
    A.delSnippet(target.id);
    if (!document.querySelector('#modalRoot .btn.danger') || JSON.stringify(S.snippets) !== before)
      throw Error('Snippet confirmation must retain the original catalog');
    if (snippetState !== 'delete-confirm') {
      A.confirmOk();
      if (S.snippets.some(s => s.id === target.id)) throw Error('Snippet was not deleted');
      const undoButton = document.querySelector('#toastStack .toast-act');
      if (!undoButton) throw Error('Snippet deletion has no Undo action');
      if (snippetState === 'delete-restored') {
        undoButton.click();
        if (JSON.stringify(S.snippets) !== before || document.querySelector('#toastStack .toast-act'))
          throw Error('Snippet Undo did not restore the exact catalog and consume its action');
      }
    }
    await advance(320);
    return;
  }
  if ([25,26,28,30,31,32,119].includes(id) || String(id).startsWith('extra-find-')) throw Error('Scene retired by prototype 99ea8d6');
  if (id >= 160 && id <= 191) {
    const action = Math.floor((id-160)/2);
    if (action <= 1) { A.openNewTab(); if (action === 1) fill('#newTabSearch','no matching host'); }
    else if (action <= 4) { for (let i=0;i<5;i++) A.openNewTab(); A.setTabMode(['auto','always','never'][action-2]); }
    else if (action === 5) section('settings');
    else if (action <= 7) local();
    else if (action >= 8 && action <= 11 || action >= 14) { ws(); if (action === 11) A.focusPane(tab().id,1); }
    else if (action === 12) { A.openHost('h2'); await advance(1450); return; }
    else if (action === 13) { A.openHost('h2'); await advance(2330); return; }
    await advance(action === 11 ? 90 : action === 14 ? 100 : 540);
    return;
  }

  let stepResult;
  if (Number.isInteger(id) && id >= 136 && id <= 159) {
    section("known");
    const action = knownVariant === null ? Math.floor((id-136)/2) :
      ({grid:0, 'card-hover':10, list:2, 'row-hover':2, detail:6})[knownVariant];
    if (action === 1 || action === 5) { A.knownSearchToggle(); fill("#knownSearch", action === 1 ? "10.88" : (searchQuery ?? "no-such-host")); }
    if (action === 2) A.knownViewToggle();
    if (action === 3 || action === 4) { A.knownDateSort(); if (action === 4) A.knownDateSort(); }
    if (action === 6) A.knownDetail("n3");
    if (action === 7 || action === 8) { A.delKnown("n3"); if (action === 8) A.confirmOk(); }
    if (action === 9 || action === 11) { A.importKnown(); if (action === 11) { fill("#pmVal", "10.88.2.11 ssh-ed25519 duplicate-fixture"); document.querySelector('#modalRoot .btn.primary').click(); } }
  } else { stepResult = await steps[id](); }
  await advance(id === 134 ? 30 : 320);
  if (mode === 'mac' && (id === 23 || id === 24)) return watchEvidence(stepResult);
  if (sessionState === 'empty' && (sessionTabs().length !== 0 || !$(".empty")?.getClientRects().length)) {
    throw Error('Sessions capture requires the actual empty page');
  }
  const expected = {
    5: [".table"], 6: [".empty"], 9: ["#modalRoot .drawer"], 10: ["#modalRoot .drawer"],
    11: ["#nhAddr"], 12: ["#nhAddr"], 13: ["#modalRoot .modal"],
    19: [".toast"], 25: ["#findCount"], 26: ["#findCount"],
    27: [".workspace .pane"], 29: [".pane.broadcast"], 36: ["#modalRoot input"],
    55: [".xfer.run"], 56: [".xfer.done"], 60: [".start-menu"], 67: [".pal-box"],
    68: [".pal-empty"], 69: ["#notifPanel"], 70: ["#notifPanel"],
    81: [".newtab-view"], 82: ["#ctxMenu"], 83: ["#ctxMenu"], 84: ["#ctxMenu"],
    85: ["#ctxMenu"], 86: ["#ctxMenu"], 92: ["#pmVal"], 93: ["#pmVal"], 94: ["#pmVal"],
    109: ["#pmVal"], 110: ["#pmVal"], 111: ["#pmVal"], 132: ["#ctxMenu"],
    134: [".toast.out"], 135: [".toast"],
  }[id] || [];
  for (const selector of expected) {
    if (!$(selector)?.getClientRects().length) throw Error(`Scene ${id}: ${selector} is not visible`);
  }
}

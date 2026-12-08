'use strict';
(() => {
  const $ = id => document.getElementById(id), C = globalThis.HarborCrypto;
  let session = null, csrf = '', pendingWords = null, actionBusy = false, ready = false, messageTimer;
  const errors = {
    unauthorized: '登录已过期，请重新登录。', invalid_credentials: '邮箱、密码或恢复码不正确。',
    account_disabled: '账号已被管理员禁用，请联系管理员。', registration_closed: '服务器暂时关闭了新账号注册。', email_taken: '这个邮箱已注册，请登录或使用恢复码找回。',
    totp_required: '此账号已开启两步验证，请填写认证器验证码。', totp_invalid: '验证码无效、过期或已使用，请等待下一组验证码。', totp_enabled: '认证器已经绑定，请先关闭原认证器。',
    rate_limited: '尝试过于频繁或账号暂时锁定，请稍后重试。', device_revoked: '此浏览器的访问已被吊销，请重新登录。', forbidden: '请求校验失败，请刷新页面后重新登录。', server_error: '服务器暂时无法保存修改，请稍后重试。'
  };
  function message(text, bad = false) { if ($('words-dialog').open) $('words-error').textContent = bad ? text : ''; if ($('user-factor-dialog').open) $('user-factor-error').textContent = bad ? text : ''; const box = $('account-message'); clearTimeout(messageTimer); box.replaceChildren(document.createTextNode(text)); const close = document.createElement('button'); close.type = 'button'; close.className = 'message-close'; close.setAttribute('aria-label','关闭提示'); close.textContent = '×'; close.addEventListener('click', () => box.hidden = true); box.append(close); if (!bad) messageTimer = setTimeout(() => box.hidden = true, 6000); box.className = 'message' + (bad ? ' error' : ''); box.hidden = false; }
  function signedOut() { session = null; csrf = ''; $('user-dashboard').hidden = true; $('auth-panel').hidden = false; $('user-logout').hidden = true; }
  async function api(path, data) {
    if (location.protocol !== 'https:') throw new Error('请使用 HTTPS 地址打开账号页面。');
    const opt = {credentials: 'same-origin', cache: 'no-store', headers: {}};
    if (data !== undefined) { opt.method = 'POST'; opt.headers = {'Content-Type': 'application/json', 'X-Harbor-CSRF': csrf}; opt.body = JSON.stringify(data); }
    let response;
    try { response = await fetch('/account/api/' + path, opt); } catch { throw new Error('连接服务失败，请检查网络和证书信任。'); }
    const value = await response.json().catch(() => ({}));
    if (!response.ok) {
      if (['unauthorized','device_revoked','account_disabled'].includes(value.error) && session) signedOut();
      const err = new Error(errors[value.error] || '操作失败，请稍后重试。'); err.code = value.error; throw err;
    }
    return value;
  }
  async function work(button, text, callback) {
    if (!ready || actionBusy) return; actionBusy = true;
    const before = button.textContent; button.disabled = true; button.textContent = text;
    try { await callback(); } catch (e) { message(e.message, true); }
    finally { button.textContent = before; button.disabled = false; actionBusy = false; }
  }
  function tab(name) {
    for (const mode of ['login','register','recover']) { $('tab-'+mode).classList.toggle('active', mode === name); $('tab-'+mode).setAttribute('aria-selected', String(mode === name)); $(mode+'-box').hidden = mode !== name; }
  }
  function equalPasswords(a, b) { if (a !== b) throw new Error('两次输入的密码不一致。'); }
  function clearForm(id) { $(id).querySelectorAll('input[type=password],textarea,input[autocomplete=one-time-code]').forEach(input => input.value = ''); }
  function node(tag, text, cls) { const item = document.createElement(tag); if (text !== undefined) item.textContent = text; if (cls) item.className = cls; return item; }
  function date(ms) { return ms ? new Date(ms).toLocaleString() : '尚未访问'; }
  async function refresh() {
    session = await api('session'); csrf = session.csrf;
    const {devices} = await api('devices');
    $('auth-panel').hidden = true; $('user-dashboard').hidden = false; $('user-logout').hidden = false;
    $('user-email').textContent = session.email; $('user-device-count').textContent = devices.length;
    $('user-factor-status').textContent = session.totp_enabled ? '已开启' : '未开启';
    $('user-factor-setup').hidden = session.totp_enabled; $('user-factor-disable-form').hidden = !session.totp_enabled;
    const rows = $('user-devices'); rows.replaceChildren();
    for (const d of devices) {
      const tr = node('tr'); tr.append(node('td', d.name || '未命名设备'), node('td', d.platform || '—'), node('td', date(d.last_seen)));
      const action = node('td');
      if (d.current) action.append(node('span', '当前浏览器', 'badge'));
      else { const button = node('button', '吊销访问', 'quiet danger'); button.type = 'button'; button.addEventListener('click', () => work(button, '吊销中…', async () => {
        if (!confirm(`吊销设备「${d.name || d.id}」的登录访问？`)) return;
        await api('devices/'+encodeURIComponent(d.id)+'/revoke', {wipe: false}); await refresh(); message('设备访问已吊销。');
      })); action.append(button); }
      tr.append(action); rows.append(tr);
    }
  }
  for (const name of ['login','register','recover']) $('tab-'+name).addEventListener('click', () => tab(name));
  function showWords(words, title, commit) {
    pendingWords = {words: words.split(' '), commit}; $('words-error').textContent = ''; $('words-title').textContent = title;
    $('recovery-word-list').replaceChildren(...pendingWords.words.map(w => node('li', w)));
    const indices = new Set(); while (indices.size < 3) indices.add(sodium.randombytes_uniform(24));
    $('word-confirmations').replaceChildren(...[...indices].sort((a,b)=>a-b).map(i => {
      const label = node('label', `第 ${i+1} 个词`), input = node('input'); input.type = 'text'; input.required = true; input.autocomplete = 'off'; input.spellcheck = false; input.dataset.index = String(i); label.append(input); return label;
    }));
    $('words-dialog').showModal();
  }
  function hideWords() { $('words-dialog').close(); $('recovery-word-list').replaceChildren(); $('word-confirmations').replaceChildren(); pendingWords = null; }
  $('cancel-words').addEventListener('click', hideWords);
  $('words-dialog').addEventListener('cancel', () => { pendingWords = null; $('recovery-word-list').replaceChildren(); $('word-confirmations').replaceChildren(); });
  $('copy-words').addEventListener('click', async () => { try { await navigator.clipboard.writeText(pendingWords.words.join(' ')); message('恢复码已复制，请保存在安全位置。'); } catch { message('无法访问剪贴板，请手动抄写恢复码。', true); } });
  $('words-confirm-form').addEventListener('submit', event => { event.preventDefault(); work($('confirm-words'), '保存中…', async () => {
    if (!pendingWords) return;
    for (const input of $('word-confirmations').querySelectorAll('input')) if (input.value.trim().toLowerCase() !== pendingWords.words[Number(input.dataset.index)]) throw new Error('恢复词确认不正确，请按编号检查。');
    await pendingWords.commit(); hideWords(); await refresh(); message('恢复码已保存，请离线妥善保管。');
  }); });
  $('user-login-form').addEventListener('submit', event => { event.preventDefault(); work($('user-login-submit'), '本地验证中…', async () => {
    try { const kdf = (await api('prelogin', {email: $('login-email').value})).kdf;
      const body = C.login($('login-email').value, $('login-password').value, kdf, $('login-totp').value);
      await api('login', body); await refresh(); $('account-message').hidden = true;
    } finally { clearForm('user-login-form'); }
  }); });
  $('user-register-form').addEventListener('submit', event => { event.preventDefault(); work($('user-register-submit'), '在本地生成密钥…', async () => {
    equalPasswords($('register-password').value, $('register-confirm').value);
    const result = C.register($('register-email').value, $('register-password').value); clearForm('user-register-form');
    showWords(result.words, '保存你的 24 词恢复码', async () => { await api('register', result.body); });
  }); });
  $('user-recover-form').addEventListener('submit', event => { event.preventDefault(); work($('user-recover-submit'), '在本地恢复密钥…', async () => {
    equalPasswords($('recover-password').value, $('recover-confirm').value);
    try {
      const start = await api('recover/start', C.recoverStart($('recover-email').value, $('recover-words').value));
      start.kdf = (await api('prelogin', {email:$('recover-email').value})).kdf;
      const body = C.recoverFinish($('recover-words').value, $('recover-password').value, start);
      body.reset_totp = $('recover-reset-factor').checked; body.revoke_devices = true;
      await api('recover/finish', body); await refresh(); message('密码已重设，原同步数据保留，其他设备已退出。');
    } finally { clearForm('user-recover-form'); }
  }); });
  $('change-password-form').addEventListener('submit', event => { event.preventDefault(); work($('change-password-submit'), '重新封装账号密钥…', async () => {
    equalPasswords($('new-password').value, $('new-password-confirm').value);
    try {
      const latest = await api('session'); const body = C.changePassword($('old-password').value, $('new-password').value, latest);
      body.revoke_devices = $('password-revoke').checked;
      await api('password', body); await refresh(); message('密码已更新，云端数据保留。');
    } finally { clearForm('change-password-form'); }
  }); });
  $('rotate-form').addEventListener('submit', event => { event.preventDefault(); work($('rotate-submit'), '生成新恢复码…', async () => {
    try { const result = C.rotateRecovery($('rotate-password').value, await api('session'));
      showWords(result.words, '保存新的恢复码', async () => { await api('recovery', result.body); });
    } finally { clearForm('rotate-form'); }
  }); });
  $('user-factor-setup').addEventListener('click', () => work($('user-factor-setup'), '准备绑定…', async () => {
    const result = await api('totp/setup', {}); const qr = qrcode(0, 'M'); qr.addData(result.uri); qr.make();
    $('user-factor-qr').innerHTML = qr.createSvgTag({cellSize: 4, margin: 3, scalable: true});
    $('user-factor-secret').textContent = result.secret; $('user-factor-error').textContent = ''; $('user-factor-enable-code').value = ''; $('user-factor-dialog').showModal();
  }));
  function clearFactor() { $('user-factor-dialog').close(); $('user-factor-secret').textContent = ''; $('user-factor-qr').replaceChildren(); $('user-factor-enable-code').value = ''; }
  $('user-factor-cancel').addEventListener('click', clearFactor);
  $('user-factor-dialog').addEventListener('cancel', clearFactor);
  $('user-factor-enable-form').addEventListener('submit', event => { event.preventDefault(); work($('user-factor-enable-submit'), '验证中…', async () => {
    await api('totp/enable', {code: $('user-factor-enable-code').value}); clearFactor(); await refresh(); message('两步验证已开启。请保留 24 词恢复码，用于认证器丢失时恢复。');
  }); });
  $('user-factor-disable-form').addEventListener('submit', event => { event.preventDefault(); work($('user-factor-disable'), '验证中…', async () => {
    try { await api('totp/disable', {code: $('user-factor-disable-code').value}); await refresh(); message('两步验证已关闭。'); }
    finally { clearForm('user-factor-disable-form'); }
  }); });
  $('user-refresh').addEventListener('click', () => work($('user-refresh'), '刷新中…', async () => { await refresh(); message('账号状态已更新。'); }));
  $('user-logout').addEventListener('click', () => work($('user-logout'), '退出中…', async () => { await api('logout', {}); signedOut(); message('已退出登录。'); }));
  addEventListener('pagehide', () => { pendingWords = null; document.querySelectorAll('input[type=password],textarea').forEach(input => input.value = ''); $('recovery-word-list').replaceChildren(); });
  async function initialize() {
    if (location.protocol !== 'https:') throw new Error('请通过 HTTPS 打开账号页面。');
    await C.ready; const config = await api('config'); ready = true;
    $('crypto-loading').textContent = '密码与恢复码在浏览器本地处理，不会上传原文。';
    $('tab-register').hidden = !config.registration_open;
    const params = new URLSearchParams(location.search);
    if (params.get('mode') === 'recover') { tab('recover'); $('recover-email').value = params.get('email') || ''; }
    if (params.get('mode') === 'recover') signedOut();
    else { try { await refresh(); } catch (e) { if (e.code !== 'unauthorized') throw e; signedOut(); } }
    document.body.dataset.ready = 'true';
  }
  initialize().catch(e => { document.querySelectorAll('form button,form input,form textarea').forEach(input => input.disabled = true); $('crypto-loading').textContent = '账号页面未能初始化。'; message(e.message || '本地加密模块不可用，请使用最新版浏览器。', true); });
})();

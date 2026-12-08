'use strict';
const $ = id => document.getElementById(id);
let csrf = '', busy = false, state = null, messageTimer;
const errorText = {
  unauthorized: '管理员密码不正确，或登录已过期。', https_required: '请通过 HTTPS 地址打开管理台。',
  rate_limited: '登录尝试过多，请稍后再试。', forbidden: '请求校验失败，请刷新页面后重试。',
  invalid_bootstrap: '部署证书已过期或尚未生效，当前证书保持不变。请先更新服务器挂载的部署证书并重启服务。',
  storage_error: '证书未能保存，当前证书保持不变。请检查服务器存储空间和目录权限。',
  totp_required: '请填写认证器验证码或一次性备用码。', totp_invalid: '验证码无效、过期或已使用，请使用下一组验证码或尚未使用的备用码。',
  invalid_credentials: '当前管理员密码不正确。', security_changed: '安全设置已变化，请刷新后重试。',
  confirmation_required: '请准确输入账号的完整邮箱。',
  too_large: '文件过大：单个文件最多 96 KiB，请上传 PEM 证书和私钥。'
};
const certErrors = {
  'certificate and private key do not match': '证书与私钥不匹配，请选择对应的一对文件。',
  'certificate is expired or not yet valid': '证书已过期或尚未生效，请检查证书有效期。',
  'certificate does not cover the access hostname or IP address': '证书未覆盖填写的访问域名或 IP，请检查访问地址。',
  'certificate chain must be ordered leaf first, then intermediates': '证书链无效，请按服务器证书、中间证书的顺序合并。',
  'certificate cannot be used for TLS server authentication': '该证书不能用于 HTTPS 服务。',
  'invalid PEM certificate or unencrypted private key': '文件格式不正确，请使用 PEM 证书链和未加密私钥。',
  'enter an HTTPS origin, for example https://harbor.example.com:8787': '请填写完整的 HTTPS 访问地址，不包含路径、用户名或查询参数。'
};
function message(text, isError = false, url = null) {
  const box = $('message'); clearTimeout(messageTimer); box.replaceChildren(document.createTextNode(text));
  box.className = 'message' + (isError ? ' error' : ''); box.hidden = false;
  const close = document.createElement('button'); close.type = 'button'; close.className = 'message-close'; close.setAttribute('aria-label','关闭提示'); close.textContent = '×'; close.addEventListener('click', () => box.hidden = true); box.append(close);
  if (!isError) messageTimer = setTimeout(() => box.hidden = true, 6000);
  if (url) { const a = document.createElement('a'); a.href = new URL('/admin/', url).href; a.textContent = '打开管理台 ↗'; box.append(a); }
}
function showLogin() { csrf = ''; state = null; $('login-panel').hidden = false; $('dashboard').hidden = true; $('logout').hidden = true; document.dispatchEvent(new Event('harbor-admin-logout')); }
async function api(path, data, retry = true) {
  if (location.protocol !== 'https:') throw new Error(errorText.https_required);
  const options = {credentials: 'same-origin', cache: 'no-store', headers: {}};
  if (data !== undefined) { options.method = 'POST'; options.headers['Content-Type'] = 'application/json'; options.headers['X-Harbor-CSRF'] = csrf; options.body = JSON.stringify(data); }
  let response;
  try { response = await fetch('/admin/api/' + path, options); }
  catch { throw new Error('暂时无法连接服务。如果刚更换证书，请用证书对应的地址重新打开管理台，并检查浏览器的证书信任。'); }
  const result = await response.json().catch(() => ({}));
  if (!response.ok) {
    if (result.error === 'step_up_required' && retry && globalThis.HarborAdmin?.stepUp) {
      await globalThis.HarborAdmin.stepUp(); return api(path, data, false);
    }
    if (result.error === 'unauthorized' && path !== 'login') showLogin();
    const err = new Error(certErrors[result.message] || errorText[result.error] || '操作失败，请稍后重试。');
    err.code = result.error; throw err;
  }
  return result;
}
function duration(n) { const days = Math.floor(n / 86400), hours = Math.floor(n / 3600) % 24, mins = Math.floor(n / 60) % 60; return days ? `${days} 天 ${hours} 小时` : hours ? `${hours} 小时 ${mins} 分` : `${mins} 分钟`; }
async function refresh() { renderState(await api('status')); }
function renderState(value) {
  state = value; csrf = state.csrf;
  $('login-panel').hidden = true; $('dashboard').hidden = false; $('logout').hidden = false;
  $('version').textContent = 'Harbor Server ' + state.version;
  $('uptime').textContent = duration(state.uptime_seconds); $('connections').textContent = state.sync_connections;
  $('cert-source').textContent = state.uploaded ? '管理台上传' : '部署证书';
  $('public-url').textContent = state.public_url || location.origin;
  $('public-origin').value = state.public_url || location.origin;
  const c = state.certificate;
  $('subject').textContent = c?.subject || '—'; $('issuer').textContent = c?.issuer || '—';
  $('expiry').textContent = c ? c.not_after : '—'; $('names').textContent = c?.names?.join(' / ') || '—';
  $('fingerprint').textContent = c?.sha256?.match(/.{2}/g)?.join(':').toUpperCase() || '—';
  const badge = $('cert-badge');
  badge.textContent = c ? (c.days_remaining < 0 ? '已过期' : `剩余 ${c.days_remaining} 天`) : '未配置';
  badge.className = 'badge' + (!c ? ' neutral' : c.days_remaining < 0 ? ' expired' : c.days_remaining < 30 ? ' expiring' : '');
  $('reset').hidden = !state.uploaded; $('upload-submit').disabled = !state.can_replace;
  document.dispatchEvent(new CustomEvent('harbor-admin-state', {detail: state}));
}
async function confirmAction(title, copy) {
  const d = $('confirm-dialog'); $('confirm-title').textContent = title; $('confirm-copy').textContent = copy;
  d.returnValue = 'cancel'; d.showModal();
  return new Promise(resolve => d.addEventListener('close', () => resolve(d.returnValue === 'apply'), {once: true}));
}
async function withBusy(button, label, work) {
  if (busy) return; busy = true;
  const old = button.textContent; button.disabled = true; button.textContent = label;
  try { await work(); } catch (e) { message(e.message, true); }
  finally { busy = false; button.disabled = false; button.textContent = old; }
}
$('login-form').addEventListener('submit', event => {
  event.preventDefault();
  withBusy($('login-submit'), '正在登录…', async () => {
    const password = $('password').value;
    try { await api('login', {password, code: $('admin-login-code').value.trim()}); } finally { $('password').value = ''; $('admin-login-code').value = ''; }
    $('message').hidden = true; await refresh();
  });
});
$('refresh').addEventListener('click', () => withBusy($('refresh'), '刷新中…', async () => { await refresh(); message('状态已更新。'); }));
$('logout').addEventListener('click', () => withBusy($('logout'), '退出中…', async () => { await api('logout', {}); showLogin(); $('message').hidden = true; }));
$('certificate-form').addEventListener('submit', event => {
  event.preventDefault();
  withBusy($('upload-submit'), '校验并应用中…', async () => {
    const cert = $('certificate-file').files[0], key = $('key-file').files[0];
    if (!cert || !key) throw new Error('请选择证书链和对应的私钥文件。');
    if (cert.size > 96 * 1024 || key.size > 96 * 1024) throw new Error(errorText.too_large);
    let url;
    try { url = new URL($('public-origin').value.trim()); } catch { throw new Error('请输入完整的 HTTPS 访问地址。'); }
    if (url.protocol !== 'https:' || url.username || url.password || url.pathname !== '/' || url.search || url.hash) throw new Error('请输入 HTTPS 地址，不包含路径、用户名或查询参数。');
    if (!await confirmAction('确认应用新证书', `服务将立即切换证书，新访问地址为 ${url.origin}。请确认该域名已指向此服务器，并且端口配置正确。`)) return;
    renderState(await api('certificate', {certificate: await cert.text(), private_key: await key.text(), public_url: url.origin}));
    $('certificate-file').value = ''; $('key-file').value = '';
    $('reset').hidden = false;
    message('证书已校验并生效。现有连接继续保持，请使用证书对应的地址访问。', false, url.origin);

  });
});
$('reset').addEventListener('click', () => withBusy($('reset'), '恢复中…', async () => {
  if (!await confirmAction('恢复部署证书', '服务将切回部署时挂载的证书。请使用该证书对应的访问地址重新打开管理台；当前上传的证书将不再使用。')) return;
  renderState(await api('certificate/reset', {}));
  message('已恢复部署证书。请使用部署证书对应的地址重新打开管理台。'); $('reset').hidden = true;
}));
if (location.protocol !== 'https:') {
  $('password').disabled = true; $('login-submit').disabled = true; message(errorText.https_required, true);
} else {
  refresh().catch(e => { showLogin(); if (!e.message.includes('登录已过期')) message(e.message, true); });
}

globalThis.HarborAdmin = {api, refresh, message, withBusy};

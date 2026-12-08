'use strict';
(() => {
  const A = globalThis.HarborAdmin, el = id => document.getElementById(id);
  let accountsMore = false, auditMore = false;
  let current = null, accountOffset = 0, auditOffset = 0, action = null, securityAction = null, backups = [], stepUp = null;
  const text = (tag, value, cls) => { const n = document.createElement(tag); if (value !== undefined) n.textContent = value; if (cls) n.className = cls; return n; };
  const date = value => value ? new Date(value).toLocaleString() : '尚未访问';
  const size = n => n >= 1048576 ? (n/1048576).toFixed(1)+' MiB' : n >= 1024 ? (n/1024).toFixed(1)+' KiB' : n+' B';
  function renderSecurity(value) {
    current = value; el('registration-open').checked = value.registration_open;
    el('admin-factor-status').textContent = value.totp_enabled ? '已开启认证器验证' : '尚未开启';
    el('admin-factor-setup').hidden = value.totp_enabled; el('admin-lock-sensitive').hidden = !value.totp_enabled; el('admin-factor-disable').hidden = !value.totp_enabled;
    el('admin-backup-count').textContent = value.totp_enabled ? `剩余 ${value.backup_codes_remaining} 个一次性备用码。备用码仅在启用时显示，请离线保管。` : '开启时会生成 10 个一次性备用码，用于认证器丢失时恢复。';
  }
  document.addEventListener('harbor-admin-state', e => renderSecurity(e.detail));
  async function accounts() {
    const result = await A.api('accounts?q='+encodeURIComponent(el('account-search').value.trim())+'&offset='+accountOffset);
    const rows = el('managed-accounts'); rows.replaceChildren();
    for (const account of result.accounts) {
      const row = text('tr'), identity = text('td', account.email), status = text('td');
      identity.append(text('span', account.id, 'muted-block'));
      status.append(text('span', account.disabled ? '已禁用' : '正常', account.disabled ? 'badge expired' : 'badge'));
      status.append(text('span', account.totp_enabled ? '2FA 已开启' : '2FA 未开启', 'muted-block'));
      row.append(identity, status, text('td', account.devices), text('td', `${account.objects} 个 / ${size(account.bytes)}`), text('td', date(account.last_seen)));
      const actions = text('td', undefined, 'account-actions');
      const details = text('button', '设备', 'quiet'); details.type = 'button';
      details.addEventListener('click', () => A.withBusy(details, '加载中…', async () => {
        const result = await A.api('accounts/'+account.id); el('managed-devices-title').textContent = account.email+' · 登录设备';
        const target = el('managed-devices'); target.replaceChildren();
        for (const d of result.devices) { const tr = text('tr'); tr.append(text('td', d.name || '未命名'), text('td', d.platform || '—'), text('td', date(d.last_seen))); target.append(tr); }
        if (!result.devices.length) { const tr = text('tr'), td = text('td', '暂无未吊销的设备', 'empty-row'); td.colSpan = 3; tr.append(td); target.append(tr); }
        el('managed-devices-dialog').showModal();
      })); actions.append(details);
      for (const [kind,label] of [[account.disabled?'enable':'disable',account.disabled?'解禁':'禁用'],['revoke','退出全部设备'],['delete','删除']]) {
        const button = text('button', label, 'quiet'+(kind==='delete'?' danger':'')); button.type = 'button'; button.addEventListener('click', () => openAction(account,kind)); actions.append(button);
      }
      const recover = text('a', '找回密码 ↗'); recover.href = '/account/?mode=recover&email='+encodeURIComponent(account.email); recover.target = '_blank'; recover.rel = 'noopener'; recover.className = 'muted-block'; actions.append(recover);
      row.append(actions); rows.append(row);
    }
    if (!result.accounts.length) { const tr = text('tr'), td = text('td', '没有匹配的账号', 'empty-row'); td.colSpan = 6; tr.append(td); rows.append(tr); }
    accountsMore = result.more;
    el('accounts-prev').disabled = accountOffset === 0; el('accounts-next').disabled = !result.more; el('accounts-page').textContent = `第 ${accountOffset/50+1} 页`;
  }
  const names = {'admin.login':'管理员登录','admin.password':'修改管理员密码','admin.totp/setup':'准备绑定管理员认证器','admin.totp/enable':'开启管理员 2FA','admin.totp/disable':'关闭管理员 2FA','admin.sessions/revoke':'退出其他管理会话','admin.reauth':'敏感操作二次验证','account.disable':'禁用账号','account.enable':'解禁账号','account.revoke':'吊销账号设备','account.delete':'删除账号','registration.policy':'调整注册开关'};
  async function audit() {
    const result = await A.api('audit?offset='+auditOffset), rows = el('audit-events'); rows.replaceChildren();
    for (const event of result.events) { const tr = text('tr'); tr.append(text('td', date(event.at)), text('td', names[event.action] || event.action), text('td', event.detail || event.account_id || '—'), text('td', event.ip)); rows.append(tr); }
    if (!result.events.length) { const tr = text('tr'), td = text('td', '暂无操作记录', 'empty-row'); td.colSpan = 4; tr.append(td); rows.append(tr); }
    auditMore = result.more;
    el('audit-prev').disabled = auditOffset === 0; el('audit-next').disabled = !result.more; el('audit-page').textContent = `第 ${auditOffset/50+1} 页`;
  }
  for (const button of document.querySelectorAll('[data-view]')) button.addEventListener('click', () => {
    const headings = {status:['服务概览','服务运行状态与 HTTPS 证书，集中管理。'],accounts:['账号管理','管理注册、登录设备和账号访问权限。'],security:['管理员安全','管理密码、认证器与管理会话。'],audit:['操作审计','查看账号操作和管理员安全设置变更。']};
    el('admin-page-title').textContent = headings[button.dataset.view][0]; el('admin-page-intro').textContent = headings[button.dataset.view][1];
    document.querySelectorAll('[data-view]').forEach(b => b.classList.toggle('active', b === button));
    for (const name of ['status','accounts','security','audit']) el('view-'+name).hidden = name !== button.dataset.view;
    if (button.dataset.view === 'accounts') accounts().catch(e => A.message(e.message,true));
    if (button.dataset.view === 'audit') audit().catch(e => A.message(e.message,true));
  });
  el('refresh').addEventListener('click', () => { if (!el('view-accounts').hidden) accounts().catch(e => A.message(e.message,true)); if (!el('view-audit').hidden) audit().catch(e => A.message(e.message,true)); });
  el('account-search-form').addEventListener('submit', e => { e.preventDefault(); accountOffset = 0; accounts().catch(error => A.message(error.message,true)); });
  for (const [id,change] of [['accounts-prev',-50],['accounts-next',50]]) el(id).addEventListener('click', () => A.withBusy(el(id),'加载中…',async () => { accountOffset = Math.max(0,accountOffset+change); await accounts(); }).then(() => { el('accounts-prev').disabled = accountOffset === 0; el('accounts-next').disabled = !accountsMore; }));
  for (const [id,change] of [['audit-prev',-50],['audit-next',50]]) el(id).addEventListener('click', () => A.withBusy(el(id),'加载中…',async () => { auditOffset = Math.max(0,auditOffset+change); await audit(); }).then(() => { el('audit-prev').disabled = auditOffset === 0; el('audit-next').disabled = !auditMore; }));
  el('registration-open').addEventListener('change', () => A.withBusy(el('registration-open'),'',async () => {
    try { await A.api('policy',{registration_open:el('registration-open').checked}); await A.refresh(); A.message('注册策略已更新。'); }
    finally { el('registration-open').checked = current.registration_open; }
  }));
  function openAction(account, kind) {
    action = {account,kind};
    const labels = {disable:'禁用账号',enable:'解禁账号',revoke:'吊销全部设备',delete:'永久删除账号'};
    const copy = {disable:'停止账号登录与同步，退出所有设备并结束共享；保留云端密文。',enable:'允许账号重新登录。已吊销的设备需要重新登录。',revoke:'退出此账号的全部设备并结束共享，保留账号和同步数据。',delete:'永久删除账号、云端密文和设备记录，此操作不可撤销。请确认用户已自行备份。'};
    el('account-action-title').textContent = labels[kind]; el('account-action-copy').textContent = account.email+'：'+copy[kind];
    el('account-delete-confirm').hidden = kind !== 'delete'; el('account-delete-email').required = kind === 'delete'; el('account-delete-email').value = ''; el('account-action-dialog').showModal();
  }
  el('account-action-cancel').addEventListener('click', () => el('account-action-dialog').close());
  el('account-action-form').addEventListener('submit', e => { e.preventDefault(); A.withBusy(el('account-action-submit'),'保存中…',async () => {
    const body = action.kind === 'delete' ? {confirm_email:el('account-delete-email').value} : {};
    await A.api('accounts/'+action.account.id+'/'+action.kind,body); el('account-action-dialog').close(); await accounts(); A.message('账号操作已完成。');
  }); });
  el('managed-devices-close').addEventListener('click', () => el('managed-devices-dialog').close());
  function openSecurity(kind,title) {
    securityAction = kind; el('admin-security-form').reset(); el('admin-security-title').textContent = title; el('admin-security-error').textContent = '';
    el('admin-new-password-fields').hidden = kind !== 'password'; el('admin-new-password').required = kind === 'password'; el('admin-new-confirm').required = kind === 'password';
    el('admin-current-code-field').hidden = !current.totp_enabled; el('admin-current-code').required = current.totp_enabled;
    el('admin-setup-info').hidden = true; el('admin-factor-qr').replaceChildren(); el('admin-factor-secret').textContent = ''; el('admin-enable-code').required = false;
    el('admin-security-submit').textContent = kind === 'totp/setup' ? '生成绑定信息' : '验证并保存'; el('admin-security-dialog').showModal();
  }
  function closeSecurity() { el('admin-security-dialog').close(); el('admin-security-form').reset(); el('admin-factor-secret').textContent = ''; el('admin-factor-qr').replaceChildren(); }
  el('admin-security-cancel').addEventListener('click', closeSecurity);
  el('admin-security-dialog').addEventListener('cancel', closeSecurity);
  el('admin-change-password').addEventListener('click', () => openSecurity('password','修改管理员密码'));
  el('admin-revoke-sessions').addEventListener('click', () => openSecurity('sessions/revoke','退出其他管理会话'));
  el('admin-lock-sensitive').addEventListener('click', () => A.withBusy(el('admin-lock-sensitive'),'锁定中…',async () => { await A.api('security/lock',{}); await A.refresh(); A.message('敏感操作已锁定，下次操作需要二次验证。'); }));
  el('admin-factor-setup').addEventListener('click', () => openSecurity('totp/setup','绑定管理员认证器'));
  el('admin-factor-disable').addEventListener('click', () => openSecurity('totp/disable','关闭管理员两步验证'));
  el('admin-security-form').addEventListener('submit', async e => {
    e.preventDefault(); const button = el('admin-security-submit'); if (button.disabled) return; button.disabled = true; el('admin-security-error').textContent = '';
    try {
      const body = {password:el('admin-current-password').value,code:securityAction==='totp/enable'?el('admin-enable-code').value:el('admin-current-code').value};
      if (securityAction === 'password') { if (el('admin-new-password').value !== el('admin-new-confirm').value) throw new Error('两次输入的新密码不一致。'); body.new_password = el('admin-new-password').value; }
      const result = await A.api('security/'+securityAction,body);
      if (securityAction === 'totp/setup') {
        securityAction = 'totp/enable'; el('admin-setup-info').hidden = false; el('admin-enable-code').required = true; el('admin-factor-secret').textContent = result.secret;
        const qr = qrcode(0,'M'); qr.addData(result.uri); qr.make(); el('admin-factor-qr').innerHTML = qr.createSvgTag({cellSize:4,margin:3,scalable:true}); button.textContent = '验证并开启'; el('admin-enable-code').focus();
      } else {
        const was = securityAction; closeSecurity(); await A.refresh();
        if (result.backup_codes) {
          backups = result.backup_codes; el('admin-backup-codes').replaceChildren(...backups.map(code => { const li = text('li'); li.append(text('code',code)); return li; }));
          el('admin-backups-saved').checked = false; el('admin-backups-close').disabled = true; el('admin-backup-dialog').showModal();
        }
        A.message(was === 'password' ? '管理员密码已更新，其他管理会话已退出。初始密码文件中的旧密码已失效。' : was === 'totp/disable' ? '管理员两步验证已关闭，其他管理会话已退出。' : was === 'sessions/revoke' ? '其他管理会话已退出。' : '管理员两步验证已开启，请离线保存备用码。');
      }
    } catch (error) { el('admin-security-error').textContent = error.message; }
    finally { button.disabled = false; }
  });
  el('admin-copy-backups').addEventListener('click', async () => { try { await navigator.clipboard.writeText(backups.join('\n')); A.message('备用码已复制，请保存在安全位置。'); } catch { A.message('无法访问剪贴板，请手动保存备用码。',true); } });
  el('admin-backups-saved').addEventListener('change', () => el('admin-backups-close').disabled = !el('admin-backups-saved').checked);
  el('admin-backup-dialog').addEventListener('cancel', e => { if (!el('admin-backups-saved').checked) e.preventDefault(); });
  el('admin-backups-close').addEventListener('click', () => { if (!el('admin-backups-saved').checked) return; el('admin-backup-dialog').close(); el('admin-backup-codes').replaceChildren(); backups = []; });
  A.stepUp = () => new Promise((resolve,reject) => { stepUp = {resolve,reject}; el('admin-stepup-form').reset(); el('admin-stepup-error').textContent = ''; el('admin-stepup-dialog').showModal(); });
  function cancelStepUp() { if (stepUp) stepUp.reject(new Error('已取消二次验证，操作未执行。')); stepUp = null; el('admin-stepup-dialog').close(); el('admin-stepup-code').value = ''; }
  el('admin-stepup-cancel').addEventListener('click', cancelStepUp); el('admin-stepup-dialog').addEventListener('cancel', cancelStepUp);
  el('admin-stepup-form').addEventListener('submit', async e => {
    e.preventDefault(); const button = el('admin-stepup-submit'); button.disabled = true;
    try { await A.api('security/reauth',{code:el('admin-stepup-code').value},false); el('admin-stepup-dialog').close(); el('admin-stepup-code').value = ''; const done = stepUp; stepUp = null; done?.resolve(); }
    catch (error) { el('admin-stepup-error').textContent = error.message; }
    finally { button.disabled = false; }
  });
  document.addEventListener('harbor-admin-logout', () => {
    for (const id of ['managed-accounts','audit-events','managed-devices','admin-backup-codes']) el(id).replaceChildren();
    backups = []; action = null; accountOffset = 0; auditOffset = 0;
    document.querySelectorAll('[data-view]').forEach(button => button.classList.toggle('active',button.dataset.view === 'status'));
    for (const name of ['status','accounts','security','audit']) el('view-'+name).hidden = name !== 'status';
    el('admin-page-title').textContent = '服务概览'; el('admin-page-intro').textContent = '服务运行状态与 HTTPS 证书，集中管理。';
    for (const input of document.querySelectorAll('#admin-security-dialog input,#admin-stepup-dialog input')) input.value = '';
    for (const dialog of document.querySelectorAll('dialog')) if (dialog.open) dialog.close();
    el('admin-factor-secret').textContent = ''; el('admin-factor-qr').replaceChildren();
    if (stepUp) { stepUp.reject(new Error('管理会话已过期，请重新登录。')); stepUp = null; }
  });
  if (typeof state !== 'undefined' && state) renderSecurity(state);
})();

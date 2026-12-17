#!/usr/bin/env python3
"""Browser account lifecycle and administrator 2FA against the real server."""
import base64
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import sqlite3
import subprocess
import sys
from server_fixture import Server, Client, totp


def crypto(**data):
    result = subprocess.run(['node', str(Path(__file__).with_name('crypto_fixture.js'))], input=json.dumps(data), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, check=True)
    return json.loads(result.stdout)


with Server(sys.argv[1]) as server:
    db = sqlite3.connect(server.data / 'harbor-server.db', timeout=5)
    def sql(statement):
        with db:
            return db.execute(statement).fetchall()
    def scalar(statement):
        return sql(statement)[0][0]
    def check_storage(*markers):
        files = [server.data / 'harbor-server.db', server.data / 'server.secret',
                 server.root / 'server.log', server.data / 'admin/admin.password']
        files.extend(p for p in server.data.rglob('*') if p.is_file() and p not in files)
        for path in files:
            # Closing a raw db or -shm descriptor here would release this
            # process's SQLite POSIX locks across server restarts.
            result = subprocess.run(['cat', path], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            if result.returncode:
                if path.name in ('harbor-server.db-wal', 'harbor-server.db-shm') and not path.exists():
                    continue
                result.check_returncode()
            server.check(not any(marker in result.stdout for marker in markers),
                         'factor material in ' + path.name)
    # Exercise an existing v1 database rather than only a clean installation.
    server.stop()
    sql("INSERT INTO accounts(id,email,auth_hash,kdf_salt,kdf_ops,kdf_mem,wrapped_vk_pw,rc_hash,wrapped_vk_rc,created) VALUES('legacy','legacy@harbor.invalid','legacy-hash','legacy-salt',2,67108864,'legacy-wrapped','legacy-rc','legacy-wrapped-rc',1)")
    sql("INSERT INTO devices(id,account_id,name,platform,created) VALUES('legacy-device','legacy','old device','linux',1)")
    sql("INSERT INTO tokens(hash,device_id,account_id,created) VALUES('legacy-token','legacy-device','legacy',1)")
    sql("INSERT INTO objects(account_id,id,type,seq,blob,updated_at) VALUES('legacy','legacy-object','host',1,x'01020304',1)")
    sql('DROP TABLE server_settings'); sql('DROP TABLE admin_audit')
    sql('ALTER TABLE accounts DROP COLUMN disabled'); sql('ALTER TABLE tokens DROP COLUMN expires'); sql('PRAGMA user_version=1')
    marker = b'G3-legacy-totp-00001'
    with db:
        db.execute("UPDATE accounts SET totp_secret=?,totp_enabled=1,totp_last_step=42 WHERE id='legacy'", (marker,))
    server.start()
    check_storage(marker)
    factor = scalar("SELECT totp_secret FROM accounts WHERE id='legacy'")
    server.check(len(factor) == 61 and factor[0] == 1, 'legacy factor was not sealed')
    server.check(sql("SELECT totp_enabled,totp_last_step FROM accounts WHERE id='legacy'") == [(1, 42)],
                 'migration changed factor state')
    server.stop()
    keyfile = server.data / 'server.secret'
    original_key = keyfile.read_bytes()
    try:
        for wrong in (b'bad', bytes(32)):
            keyfile.write_bytes(wrong)
            try:
                server.start()
            except RuntimeError:
                server.check(server.process.poll() == 1, 'unexpected startup failure')
            else:
                raise AssertionError('invalid storage key accepted')
            server.check(keyfile.read_bytes() == wrong, 'storage key overwritten')
    finally:
        keyfile.write_bytes(original_key)
    server.start()
    server.check(scalar("SELECT totp_secret FROM accounts WHERE id='legacy'") == factor,
                 'restart changed migrated factor')
    server.check(sql('PRAGMA integrity_check') == [('ok',)], 'invalid database after migration and restart')
    server.check(scalar('PRAGMA user_version') == 2, 'v1 migration did not complete')
    server.check(scalar("SELECT disabled FROM accounts WHERE id='legacy'") == 0, 'migration disabled an existing account')
    server.check(scalar("SELECT expires FROM tokens WHERE hash='legacy-token'") == 0, 'migration expired a native token')
    server.check(scalar("SELECT hex(blob) FROM objects WHERE id='legacy-object'") == '01020304', 'migration changed ciphertext')
    for table in ('objects','tokens','devices'):
        sql("DELETE FROM " + table + " WHERE account_id='legacy'")
    sql("DELETE FROM accounts WHERE id='legacy'")
    admin = Client(server); user = Client(server); native = Client(server)
    admin.call('/admin/api/login', {'password': server.password}); admin.call('/admin/api/status')
    server.check('user-register-form' in user.call('/account/'), 'public account UI missing')
    server.check(user.call('/account/api/config')['registration_open'], 'fresh registrations should be open')
    user.call('/admin/api/accounts', expected=401)
    admin.call('/account/api/session', expected=401)
    password = 'Browser signup passphrase 123!'
    registration = crypto(op='register', email='account@harbor.invalid', password=password)
    body, words = registration['body'], registration['words']
    response = user.call('/account/api/register', body)
    account = response['account_id']
    server.check('csrf' in response and 'token' not in response, 'browser token was exposed to JavaScript')
    session = user.call('/account/api/session')
    server.check(session['email'] == body['email'] and not session['totp_enabled'], 'new session metadata invalid')
    server.check(scalar('SELECT max(expires) FROM tokens') > 0, 'web token has no server-side expiry')
    user.call('/v1/devices', expected=401)
    user.call('/account/api/logout', {}, expected=403, headers={'X-Harbor-CSRF': 'wrong'})
    user.call('/account/api/login', {}, expected=403, headers={'Origin': 'https://foreign.invalid'})
    login = crypto(op='login', email=body['email'], password=password, kdf=session['kdf']); login['device']['platform'] = 'linux'
    native_session = native.call('/v1/login', login)
    bearer = {'Authorization': 'Bearer ' + native_session['token']}
    native.call('/v1/objects', {'changes': [{'id': 'encrypted-test-object', 'type': 'host', 'base_seq': 0, 'blob': base64.urlsafe_b64encode(b'opaque ciphertext retained across password changes').decode().rstrip('=')}]}, headers=bearer)
    raw_web_token = next(cookie.value for cookie in user.cookies if cookie.name == 'hb_account')
    import hashlib
    web_hash = hashlib.sha256(base64.urlsafe_b64decode(raw_web_token + '=')).hexdigest()
    old_expiry = db.execute('SELECT expires FROM tokens WHERE hash=?', (web_hash,)).fetchone()[0]
    with db:
        db.execute('UPDATE tokens SET expires=1 WHERE hash=?', (web_hash,))
    user.call('/account/api/session', expected=401)
    native.call('/v1/devices', expected=401, headers={'Authorization': 'Bearer ' + raw_web_token})
    native.call('/v1/devices', headers=bearer)
    with db:
        db.execute('UPDATE tokens SET expires=? WHERE hash=?', (old_expiry, web_hash))
    user.call('/account/api/session')
    next_password = 'Updated browser passphrase 456!'
    changed = crypto(op='password', old=password, next=next_password, session=session); changed['revoke_devices'] = True
    user.call('/account/api/password', changed)
    native.call('/v1/devices', expected=401, headers=bearer)
    session = user.call('/account/api/session')
    peer = Client(server)
    peer.call('/account/api/login', crypto(op='login', email=body['email'], password=next_password, kdf=session['kdf']))
    rotated = crypto(op='rotate', password=next_password, session=session)
    user.call('/account/api/recovery', rotated['body'])
    user.call('/account/api/recover/start', crypto(op='recover_start', email=body['email'], words=words), expected=401)
    recover = user.call('/account/api/recover/start', crypto(op='recover_start', email=body['email'], words=rotated['words']))
    setup = user.call('/account/api/totp/setup', {})
    raw = base64.b32decode(setup['secret'])
    check_storage(raw, setup['secret'].encode())
    activation_code = totp(setup['secret'])
    user.call('/account/api/totp/enable', {'code': activation_code})
    check_storage(raw, setup['secret'].encode())
    user.call('/account/api/totp/setup', {}, expected=409)
    no_factor = crypto(op='login', email=body['email'], password=next_password, kdf=session['kdf'])
    Client(server).call('/account/api/login', no_factor, expected=401)
    repeated = dict(no_factor, totp=activation_code)
    Client(server).call('/account/api/login', repeated, expected=401)
    fresh = dict(no_factor, totp=totp(setup['secret'], 1))
    def parallel_login(_):
        client = Client(server)
        # Inspect either outcome without assuming which worker finishes first.
        try:
            client.call('/account/api/login', fresh)
            return 200
        except AssertionError as e:
            if 'got 401:' in str(e):
                return 401
            raise
    with ThreadPoolExecutor(max_workers=2) as pool:
        outcomes = list(pool.map(parallel_login, range(2)))
    server.check(sorted(outcomes) == [200, 401], 'browser TOTP code was replayed concurrently')
    recovered_password = 'Recovered browser passphrase 789!'
    finish = crypto(op='recover_finish', words=rotated['words'], password=recovered_password, response=recover)
    finish.update(reset_totp=True, revoke_devices=True)
    user.call('/account/api/recover/finish', finish)
    user.call('/account/api/recover/finish', finish, expected=401)
    peer.call('/account/api/session', expected=401)
    session = user.call('/account/api/session')
    server.check(not session['totp_enabled'], 'explicit lost-authenticator recovery did not clear 2FA')
    server.check(scalar('SELECT count(*) FROM objects') == 1, 'password recovery destroyed synchronized data')
    listing = admin.call('/admin/api/accounts')['accounts']
    server.check(len(listing) == 1 and listing[0]['objects'] == 1 and listing[0]['bytes'] > 0, 'admin account usage listing incorrect')
    server.check(not any(name in json.dumps(listing) for name in ('auth_hash','wrapped_vk','rc_hash','totp_secret','blob')), 'account listing leaked credentials or ciphertext')
    admin.call('/admin/api/accounts/' + account)
    sql("CREATE TRIGGER reject_audit BEFORE INSERT ON admin_audit WHEN NEW.action='account.disable' BEGIN SELECT RAISE(ABORT,'injected'); END")
    admin.call('/admin/api/accounts/' + account + '/disable', {}, expected=500)
    server.check(scalar('SELECT disabled FROM accounts') == 0, 'failed audit did not roll back account disable')
    user.call('/account/api/session')
    sql('DROP TRIGGER reject_audit')
    admin.call('/admin/api/accounts/' + account + '/disable', {})
    user.call('/account/api/session', expected=401)
    current_login = crypto(op='login', email=body['email'], password=recovered_password, kdf=session['kdf'])
    Client(server).call('/account/api/login', current_login, expected=403)
    user.call('/account/api/recover/start', crypto(op='recover_start', email=body['email'], words=rotated['words']), expected=403)
    admin.call('/admin/api/accounts/' + account + '/enable', {})
    user.call('/account/api/login', current_login)
    sql("CREATE TRIGGER reject_policy BEFORE INSERT ON admin_audit WHEN NEW.action='registration.policy' BEGIN SELECT RAISE(ABORT,'injected'); END")
    admin.call('/admin/api/policy', {'registration_open': False}, expected=500)
    server.check(user.call('/account/api/config')['registration_open'], 'failed policy audit changed registration setting')
    sql('DROP TRIGGER reject_policy')
    admin.call('/admin/api/policy', {'registration_open': False})
    another = crypto(op='register', email='closed@harbor.invalid', password=password)
    Client(server).call('/account/api/register', another['body'], expected=403)
    native.call('/v1/register', another['body'], expected=403)
    admin.call('/admin/api/policy', {'registration_open': True})
    admin.call('/admin/api/accounts/' + account + '/revoke', {})
    user.call('/account/api/session', expected=401)
    user.call('/account/api/login', current_login)
    admin.call('/admin/api/accounts/' + account + '/delete', {'confirm_email': 'wrong@harbor.invalid'}, expected=400)
    sql("CREATE TRIGGER reject_delete BEFORE DELETE ON objects BEGIN SELECT RAISE(ABORT,'injected'); END")
    admin.call('/admin/api/accounts/' + account + '/delete', {'confirm_email': body['email']}, expected=500)
    user.call('/account/api/session')
    server.check(scalar('SELECT count(*) FROM objects') == 1, 'failed deletion removed ciphertext')
    sql('DROP TRIGGER reject_delete')
    admin.call('/admin/api/accounts/' + account + '/delete', {'confirm_email': body['email']})
    server.check(scalar('SELECT count(*) FROM accounts') == scalar('SELECT count(*) FROM objects') == scalar('SELECT count(*) FROM devices') == 0, 'account deletion incomplete')
    user.call('/account/api/session', expected=401)

    # Administrator 2FA, one-time backup codes, step-up and password persistence.
    other_admin = Client(server)
    other_admin.call('/admin/api/login', {'password': server.password}); other_admin.call('/admin/api/status')
    setup = admin.call('/admin/api/security/totp/setup', {'password': server.password})
    raw = base64.b32decode(setup['secret'])
    check_storage(raw, setup['secret'].encode(), base64.urlsafe_b64encode(raw).rstrip(b'='))
    enabled = admin.call('/admin/api/security/totp/enable', {'password': server.password, 'code': totp(setup['secret'])})
    codes = enabled['backup_codes']
    server.check(len(codes) == len(set(codes)) == 10, 'backup code generation invalid')
    server.check(not any(code.replace('-', '') in scalar("SELECT value FROM server_settings WHERE name='admin_security'") for code in codes), 'backup codes stored in plaintext')
    other_admin.call('/admin/api/status', expected=401)
    server.restart()
    admin = Client(server)
    admin.call('/admin/api/login', {'password': server.password}, expected=401)
    admin.call('/admin/api/login', {'password': server.password, 'code': codes[0]})
    state = admin.call('/admin/api/status')
    server.check(state['totp_enabled'] and state['backup_codes_remaining'] == 9, '2FA did not persist or backup code was not consumed')
    original_security = scalar("SELECT value FROM server_settings WHERE name='admin_security'")
    check_storage(raw, setup['secret'].encode(), base64.urlsafe_b64encode(raw).rstrip(b'='))
    damaged = original_security[:8] + ('A' if original_security[8] != 'A' else 'B') + original_security[9:]
    with db:
        db.execute("UPDATE server_settings SET value=? WHERE name='admin_security'", (damaged,))
    admin.call('/admin/api/status', expected=500)
    with db:
        db.execute("UPDATE server_settings SET value=? WHERE name='admin_security'", (original_security,))
    Client(server).call('/admin/api/login', {'password': server.password, 'code': codes[0]}, expected=401)
    admin.call('/admin/api/security/lock', {})
    admin.call('/admin/api/policy', {'registration_open': False}, expected=401)
    admin.call('/admin/api/security/reauth', {'code': codes[1] + 'a'}, expected=401)
    admin.call('/admin/api/security/reauth', {'code': codes[1]})
    admin.call('/admin/api/policy', {'registration_open': False})
    admin.call('/admin/api/policy', {'registration_open': True})
    admin.call('/admin/api/security/reauth', {'code': codes[1]}, expected=401)
    sql("CREATE TRIGGER reject_security BEFORE UPDATE ON server_settings WHEN NEW.name='admin_security' BEGIN SELECT RAISE(ABORT,'injected'); END")
    admin.call('/admin/api/security/reauth', {'code': codes[2]}, expected=500)
    sql('DROP TRIGGER reject_security')
    admin.call('/admin/api/security/reauth', {'code': codes[2]})
    state = admin.call('/admin/api/status')
    server.check(state['backup_codes_remaining'] == 7, 'failed storage write consumed a backup code')
    admin.call('/admin/api/security/totp/setup', {'password': server.password, 'code': codes[3]}, expected=409)
    admin.call('/admin/api/security/totp/disable', {'password': server.password, 'code': codes[3]})
    server.check(not admin.call('/admin/api/status')['totp_enabled'], '2FA disable failed')
    other_admin = Client(server); other_admin.call('/admin/api/login', {'password': server.password}); other_admin.call('/admin/api/status')
    new_admin_password = 'New administrator passphrase 123!'
    admin.call('/admin/api/security/password', {'password': server.password, 'new_password': new_admin_password})
    other_admin.call('/admin/api/status', expected=401)
    server.restart()
    admin = Client(server)
    admin.call('/admin/api/login', {'password': server.password}, expected=401)
    admin.call('/admin/api/login', {'password': new_admin_password}); admin.call('/admin/api/status')
    other_admin = Client(server); other_admin.call('/admin/api/login', {'password': new_admin_password}); other_admin.call('/admin/api/status')
    admin.call('/admin/api/security/sessions/revoke', {'password': new_admin_password})
    other_admin.call('/admin/api/status', expected=401)
    audit = json.dumps(admin.call('/admin/api/audit'))
    for secret in [server.password, new_admin_password, words, rotated['words'], *codes]:
        server.check(secret not in audit, 'audit log contains a secret')
    db.close()
    print('server-accounts: %d checks, 0 failures' % server.checks)

#!/usr/bin/env python3
"""Real TLS administration integration, using only Python stdlib and OpenSSL."""
import hashlib
import http.client
import http.cookiejar
import json
import os
from pathlib import Path
import signal
import socket
import ssl
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

checks = 0

def check(value, message):
    global checks
    checks += 1
    if not value:
        raise AssertionError(message)

def openssl(*args):
    subprocess.run(['openssl', *map(str, args)], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

def free_port():
    with socket.socket() as s:
        s.bind(('127.0.0.1', 0))
        return s.getsockname()[1]

with tempfile.TemporaryDirectory(prefix='harbor-admin-') as tmp:
    root = Path(tmp)
    for n in (1, 2):
        ca = root / ('ca%d' % n)
        ca.mkdir()
        (ca / 'ca.cnf').write_text('''[req]
prompt=no
distinguished_name=dn
x509_extensions=ca_ext
[dn]
CN=Harbor Test CA %d
[ca_ext]
basicConstraints=critical,CA:TRUE
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
''' % n)
        openssl('req', '-new', '-x509', '-nodes', '-newkey', 'rsa:2048', '-days', '2', '-config', ca / 'ca.cnf', '-keyout', ca / 'ca.key', '-out', ca / 'ca.crt')
        openssl('req', '-new', '-nodes', '-newkey', 'rsa:2048', '-subj', '/CN=localhost', '-keyout', ca / 'server.key', '-out', ca / 'server.csr')
        (ca / 'tls.ext').write_text('''basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:localhost,IP:127.0.0.1
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid,issuer
''')
        if n == 2:
            (ca / 'tls.ext').write_text((ca / 'tls.ext').read_text().replace('DNS:localhost,IP:127.0.0.1', 'DNS:localhost'))
        openssl('x509', '-req', '-sha256', '-days', '2', '-in', ca / 'server.csr', '-CA', ca / 'ca.crt', '-CAkey', ca / 'ca.key', '-CAcreateserial', '-out', ca / 'server.crt', '-extfile', ca / 'tls.ext')
    ca1, ca2 = root / 'ca1', root / 'ca2'
    (ca2 / 'index').write_text('')
    (ca2 / 'serial').write_text('1000\n')
    (ca2 / 'sign.cnf').write_text('''[ca]
default_ca=sign
[sign]
database=%s/index
serial=%s/serial
new_certs_dir=%s
certificate=%s/ca.crt
private_key=%s/ca.key
default_md=sha256
policy=policy
unique_subject=no
[policy]
commonName=supplied
''' % ((str(ca2),) * 5))
    openssl('ca', '-batch', '-notext', '-config', ca2 / 'sign.cnf', '-in', ca2 / 'server.csr', '-out', ca2 / 'expired.crt', '-startdate', '20200101000000Z', '-enddate', '20210101000000Z', '-extfile', ca2 / 'tls.ext')
    openssl('ca', '-batch', '-notext', '-config', ca2 / 'sign.cnf', '-in', ca1 / 'server.csr', '-out', ca1 / 'expired.crt', '-startdate', '20200101000000Z', '-enddate', '20210101000000Z', '-extfile', ca1 / 'tls.ext')
    context = ssl.create_default_context(cadata=(ca1 / 'ca.crt').read_text() + (ca2 / 'ca.crt').read_text())
    port, health_port = free_port(), free_port()
    base = 'https://localhost:%d' % port
    data = root / 'data'
    log = open(root / 'server.log', 'w+')
    process = None

    def start():
        global process
        process = subprocess.Popen([sys.argv[1], '--listen', '127.0.0.1:%d' % port, '--health-listen', '127.0.0.1:%d' % health_port, '--data', str(data), '--tls-cert', str(ca1 / 'server.crt'), '--tls-key', str(ca1 / 'server.key'), '--admin'], stdout=log, stderr=log)
        for _ in range(150):
            if process.poll() is not None:
                raise RuntimeError('server exited: ' + str(process.returncode))
            try:
                with urllib.request.urlopen('http://127.0.0.1:%d/healthz' % health_port, timeout=1) as r:
                    if r.status == 200:
                        return
            except (OSError, urllib.error.URLError):
                time.sleep(.03)
        raise RuntimeError('server did not become ready')

    def stop():
        if process and process.poll() is None:
            process.send_signal(signal.SIGTERM)
            process.wait(timeout=10)

    cookies = http.cookiejar.CookieJar()
    client = urllib.request.build_opener(urllib.request.HTTPSHandler(context=context), urllib.request.HTTPCookieProcessor(cookies))

    def request(path, payload=None, headers=None, expected=200, raw=False):
        hdr = dict(headers or {})
        body = None
        if payload is not None:
            body = json.dumps(payload).encode() if not raw else payload
            hdr.setdefault('Content-Type', 'application/json')
        req = urllib.request.Request(base + path, data=body, headers=hdr)
        try:
            response = client.open(req, timeout=5)
        except urllib.error.HTTPError as e:
            response = e
        with response:
            text = response.read().decode()
            check(response.status == expected, '%s: expected %d, got %d: %s' % (path, expected, response.status, text[:300]))
            return response.headers, json.loads(text) if 'application/json' in response.headers.get('Content-Type', '') else text

    def fingerprint():
        with socket.create_connection(('127.0.0.1', port), timeout=5) as conn:
            with context.wrap_socket(conn, server_hostname='localhost') as tls:
                return hashlib.sha256(tls.getpeercert(binary_form=True)).hexdigest()

    try:
        start()
        headers, html = request('/admin/')
        check('certificate-form' in html and 'password' in html, 'management UI missing')
        check("frame-ancestors 'none'" in headers.get('Content-Security-Policy', ''), 'missing CSP')
        check(headers.get('Cache-Control') == 'no-store', 'admin responses cached')
        request('/')
        request('/admin/admin.js')
        request('/admin/admin.css')
        request('/admin/api/status', expected=401)
        request('/admin/api/login', {'password': 'wrong'}, expected=401)
        request('/admin/api/login', {'password': 'wrong'}, {'Origin': 'https://evil.invalid'}, expected=403)
        password_path = data / 'admin' / 'admin.password'
        password = password_path.read_text().strip()
        check(len(password) == 43 and password_path.stat().st_mode & 0o777 == 0o600, 'bootstrap password is not private')
        headers, _ = request('/admin/api/login', {'password': password})
        cookie = headers.get('Set-Cookie', '')
        check(all(p in cookie for p in ('HttpOnly', 'Secure', 'SameSite=Strict', 'Path=/admin')), 'cookie policy incorrect')
        _, status = request('/admin/api/status')
        csrf = {'X-Harbor-CSRF': status['csrf']}
        original = fingerprint()
        check(status['certificate']['sha256'] == original, 'incorrect certificate metadata')
        check('private_key' not in json.dumps(status), 'private key leaked in status')
        request('/admin/api/certificate/reset', {}, expected=403)
        request('/admin/api/certificate/reset', {}, dict(csrf, Origin='https://evil.invalid'), expected=403)
        request('/admin/api/logout', {}, {'Content-Type': 'text/plain'}, expected=415)
        request('/admin/api/certificate', b'x' * (256 * 1024 + 1), csrf, expected=413, raw=True)
        cert2 = (ca2 / 'server.crt').read_text()
        key2 = (ca2 / 'server.key').read_text()
        upload = {'certificate': cert2 + (ca2 / 'ca.crt').read_text(), 'private_key': key2, 'public_url': base}
        for patch in [
            {'private_key': (ca1 / 'server.key').read_text()},
            {'certificate': (ca2 / 'expired.crt').read_text()},
            {'public_url': 'https://mismatch.invalid'},
            {'public_url': 'https://localhost/unsafe/path'},
            {'certificate': 'not a PEM certificate'},
            {'certificate': cert2 + '\n-----BEGIN CERTIFICATE-----\nbroken\n-----END CERTIFICATE-----'},
            {'certificate': (ca2 / 'ca.crt').read_text() + cert2},
            {'private_key': key2 + key2},
        ]:
            request('/admin/api/certificate', dict(upload, **patch), csrf, expected=400)
            check(fingerprint() == original, 'invalid upload changed active TLS identity')
        state_path = data / 'admin' / 'tls.json'
        state_path.mkdir()  # real filesystem failure; works even when tests run as root
        request('/admin/api/certificate', upload, csrf, expected=500)
        check(fingerprint() == original, 'failed durable write changed active TLS identity')
        state_path.rmdir()
        connection = http.client.HTTPSConnection('localhost', port, context=context, timeout=5)
        connection.request('GET', '/healthz')
        response = connection.getresponse(); check(response.status == 200, 'keepalive health failed'); response.read()
        old_socket = connection.sock
        _, applied = request('/admin/api/certificate', upload, csrf)
        check(applied['applied'] and applied['uploaded'] and 'private_key' not in json.dumps(applied), 'upload response lacks updated public metadata')
        new_fingerprint = fingerprint()
        check(new_fingerprint != original, 'new TLS connections still use old certificate')
        connection.request('GET', '/healthz')
        response = connection.getresponse(); response.read()
        check(response.status == 200 and connection.sock is old_socket, 'certificate reload dropped an existing connection')
        connection.close()
        check(state_path.stat().st_mode & 0o777 == 0o600, 'uploaded key file is not private')
        _, status = request('/admin/api/status')
        check(status['uploaded'] and status['public_url'] == base, 'uploaded state not visible')
        check(status['certificate']['sha256'] == new_fingerprint, 'uploaded metadata mismatch')
        # Health has no dependency on the certificate's DNS name or issuing CA.
        with urllib.request.urlopen('http://127.0.0.1:%d/healthz' % health_port, timeout=5) as r:
            check(r.status == 200, 'internal health failed after certificate replacement')
        try:
            urllib.request.urlopen('http://127.0.0.1:%d/admin/' % health_port, timeout=5)
            check(False, 'admin exposed on internal health listener')
        except urllib.error.HTTPError as e:
            check(e.code == 404, 'internal listener exposes routes besides health')
        original_pem = (ca1 / 'server.crt').read_text()
        (ca1 / 'server.crt').write_text((ca1 / 'expired.crt').read_text())
        stop(); start()
        check(fingerprint() == new_fingerprint, 'uploaded certificate did not survive restart')
        request('/admin/api/status', expected=401)  # sessions are intentionally process-local
        request('/admin/api/login', {'password': password})
        _, status = request('/admin/api/status'); csrf = {'X-Harbor-CSRF': status['csrf']}
        request('/admin/api/certificate/reset', {}, csrf, expected=400)
        check(fingerprint() == new_fingerprint, 'expired bootstrap replaced valid active certificate')
        (ca1 / 'server.crt').write_text(original_pem)
        stop(); start()
        request('/admin/api/login', {'password': password})
        _, status = request('/admin/api/status'); csrf = {'X-Harbor-CSRF': status['csrf']}
        request('/admin/api/certificate/reset', {}, csrf)
        check(fingerprint() == original, 'reset did not restore bootstrap certificate')
        stop(); start()
        check(fingerprint() == original, 'reset did not persist across restart')
        request('/admin/api/login', {'password': password})
        _, status = request('/admin/api/status'); csrf = {'X-Harbor-CSRF': status['csrf']}
        request('/admin/api/logout', {}, csrf)
        request('/admin/api/status', expected=401)
        print('server-admin: %d checks, 0 failures' % checks)
    except Exception:
        log.flush(); log.seek(0); sys.stderr.write(log.read())
        raise
    finally:
        stop(); log.close()

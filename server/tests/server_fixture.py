"""Isolated real HTTPS server fixture for administration/account tests."""
import base64
import hashlib
import hmac
import http.cookiejar
import json
import os
from pathlib import Path
import signal
import socket
import ssl
import struct
import subprocess
import tempfile
import time
import urllib.error
import urllib.request


def totp(secret, offset=0):
    raw = base64.b32decode(secret + '=' * (-len(secret) % 8))
    mac = hmac.new(raw, struct.pack('>Q', int(time.time() // 30) + offset), hashlib.sha1).digest()
    index = mac[-1] & 15
    return '%06d' % ((struct.unpack('>I', mac[index:index + 4])[0] & 0x7fffffff) % 1000000)


class Client:
    def __init__(self, fixture):
        self.fixture = fixture
        self.cookies = http.cookiejar.CookieJar()
        self.opener = urllib.request.build_opener(urllib.request.HTTPSHandler(context=fixture.context), urllib.request.HTTPCookieProcessor(self.cookies))
        self.csrf = ''

    def call(self, path, data=None, expected=200, headers=None):
        hdr = dict(headers or {})
        if data is not None:
            hdr.setdefault('Content-Type', 'application/json')
            hdr.setdefault('X-Harbor-CSRF', self.csrf)
        request = urllib.request.Request(self.fixture.base + path, data=json.dumps(data).encode() if data is not None else None, headers=hdr)
        try:
            response = self.opener.open(request, timeout=10)
        except urllib.error.HTTPError as error:
            response = error
        with response:
            text = response.read().decode()
            self.fixture.check(response.status == expected, '%s: expected %s got %s: %s' % (path, expected, response.status, text[:240]))
            if 'application/json' in response.headers.get('Content-Type', ''):
                result = json.loads(text)
                if 'csrf' in result:
                    self.csrf = result['csrf']
                return result
            return text


class Server:
    def __init__(self, binary):
        self.binary = binary
        self.temp = tempfile.TemporaryDirectory(prefix='harbor-account-tests-')
        self.root = Path(self.temp.name)
        self.data = self.root / 'data'
        self.process = None
        self.log = open(self.root / 'server.log', 'w+')
        self.checks = 0
        with socket.socket() as sock:
            sock.bind(('127.0.0.1', 0))
            self.port = sock.getsockname()[1]
        self.base = 'https://localhost:%d' % self.port
        self._certificates()
        self.context = ssl.create_default_context(cafile=str(self.root / 'ca.crt'))

    def _openssl(self, *args):
        subprocess.run(['openssl', *map(str, args)], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def _certificates(self):
        (self.root / 'ca.cnf').write_text('[req]\nprompt=no\ndistinguished_name=dn\nx509_extensions=ca\n[dn]\nCN=Harbor account tests\n[ca]\nbasicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\n')
        self._openssl('req', '-new', '-x509', '-nodes', '-newkey', 'rsa:2048', '-days', '2', '-config', self.root / 'ca.cnf', '-keyout', self.root / 'ca.key', '-out', self.root / 'ca.crt')
        self._openssl('req', '-new', '-nodes', '-newkey', 'rsa:2048', '-subj', '/CN=localhost', '-keyout', self.root / 'server.key', '-out', self.root / 'server.csr')
        (self.root / 'server.ext').write_text('basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:localhost,IP:127.0.0.1\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid,issuer\n')
        self._openssl('x509', '-req', '-sha256', '-days', '2', '-in', self.root / 'server.csr', '-CA', self.root / 'ca.crt', '-CAkey', self.root / 'ca.key', '-CAcreateserial', '-out', self.root / 'server.crt', '-extfile', self.root / 'server.ext')

    def start(self):
        env = dict(os.environ, HARBOR_SERVER_TEST_IP_LIMIT='10000', HARBOR_SERVER_TEST_LOCK_MS='200')
        self.process = subprocess.Popen([self.binary, '--listen', '127.0.0.1:%d' % self.port, '--data', str(self.data), '--tls-cert', str(self.root / 'server.crt'), '--tls-key', str(self.root / 'server.key'), '--admin', '--hash-threads', '2', '--hash-queue', '16'], env=env, stdout=self.log, stderr=self.log)
        for _ in range(200):
            if self.process.poll() is not None:
                raise RuntimeError('test server exited')
            try:
                with urllib.request.urlopen(self.base + '/healthz', context=self.context, timeout=1) as response:
                    if response.status == 200:
                        return
            except (OSError, urllib.error.URLError):
                time.sleep(.02)
        raise RuntimeError('test server startup timeout')

    def stop(self):
        if self.process and self.process.poll() is None:
            self.process.send_signal(signal.SIGTERM)
            self.process.wait(timeout=10)

    def restart(self):
        self.stop()
        self.start()

    def check(self, value, message):
        self.checks += 1
        if not value:
            raise AssertionError(message)

    @property
    def password(self):
        return (self.data / 'admin/admin.password').read_text().strip()

    def __enter__(self):
        self.start()
        return self

    def __exit__(self, kind, value, traceback):
        self.stop()
        if kind:
            self.log.flush()
            self.log.seek(0)
            print(self.log.read())
        self.log.close()
        self.temp.cleanup()

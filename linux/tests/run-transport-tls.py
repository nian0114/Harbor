#!/usr/bin/env python3
"""Create a private CA and short-lived certificates; never alter system trust."""
import hashlib
import base64
import pathlib
import socket
import ssl
import subprocess
import sys
import tempfile
import threading


def openssl(*args):
    return subprocess.run(["openssl", *map(str, args)], check=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout


with tempfile.TemporaryDirectory(prefix="harbor-tls-") as temp:
    root = pathlib.Path(temp)
    openssl("req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256",
            "-nodes", "-keyout", root / "ca.key", "-out", root / "ca.pem",
            "-days", "2", "-subj", "/CN=Harbor test CA",
            "-addext", "basicConstraints=critical,CA:TRUE")
    (root / "good.ext").write_text(
        "subjectAltName=DNS:localhost,IP:127.0.0.1\nextendedKeyUsage=serverAuth\n")
    (root / "wrong.ext").write_text(
        "subjectAltName=DNS:wrong.invalid\nextendedKeyUsage=serverAuth\n")
    for index, name in enumerate(["first", "renewed", "changed", "wrong"]):
        key = root / ("first.key" if name == "renewed" else name + ".key")
        if name != "renewed":
            openssl("genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256",
                    "-out", key)
        openssl("req", "-new", "-key", key, "-out", root / (name + ".csr"),
                "-subj", "/CN=localhost")
        openssl("x509", "-req", "-in", root / (name + ".csr"),
                "-CA", root / "ca.pem", "-CAkey", root / "ca.key",
                "-set_serial", str(index + 2), "-days", "2",
                "-extfile", root / ("wrong.ext" if name == "wrong" else "good.ext"),
                "-out", root / (name + ".pem"))
    # An independent SPKI oracle (OpenSSL CLI), not the production extractor.
    public = openssl("pkey", "-in", root / "first.key", "-pubout", "-outform", "DER")
    (root / "expected.pin").write_text(
        "sha256/" + base64.b64encode(hashlib.sha256(public).digest()).decode())
    openssl("req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256",
            "-nodes", "-keyout", root / "untrusted.key", "-out", root / "untrusted.pem",
            "-days", "2", "-subj", "/CN=localhost",
            "-addext", "subjectAltName=DNS:localhost,IP:127.0.0.1")
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = context.maximum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(root / "first.pem", root / "first.key")
    listener = socket.socket()
    listener.bind(("127.0.0.1", 0))
    listener.listen()
    listener.settimeout(0.2)
    stop = threading.Event()
    received = []
    errors = []

    def tls12():
        while not stop.is_set():
            try:
                connection, _ = listener.accept()
            except socket.timeout:
                continue
            try:
                connection.settimeout(5)
                with context.wrap_socket(connection, server_side=True) as tls:
                    data = tls.recv(65536)
                    if data:
                        received.append(data)
            except ssl.SSLError:
                pass  # A client may reject TLS 1.2 during handshake.
            except Exception as error:
                errors.append(str(error))
            finally:
                connection.close()

    thread = threading.Thread(target=tls12)
    thread.start()
    try:
        result = subprocess.run([sys.argv[1], str(root),
                                 str(listener.getsockname()[1]), *sys.argv[2:]],
                                timeout=90)
    finally:
        stop.set()
        thread.join(timeout=6)
        listener.close()
    assert not thread.is_alive(), "TLS server failed to finish"
    assert not errors, errors
    assert not received, "TLS 1.2 server received application data"
    sys.exit(result.returncode)

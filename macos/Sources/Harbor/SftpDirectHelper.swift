import Foundation

/// Public helper code only. Paths and one-use credentials travel through SSH stdin.
enum SftpDirectHelper {
    static let source = #"""
import math, base64, hashlib, hmac, ipaddress, json, os, queue, secrets, signal, socket, ssl, stat, struct, subprocess, sys, tempfile, threading, time

VERSION = 1
MAX_JSON = 65536
MAX_ENTRIES = 1000000
CHUNK = 262144
cancel = threading.Event()
connections = []
started = False
committing = False
last_progress = 0.0
transferred = 0
expected = 0
files = 0
directory_metadata = {}
setup_deadline = None

class Failure(Exception):
    def __init__(self, code, detail=''):
        super().__init__(detail or code)
        self.code = code

def emit(kind, **values):
    try:
        print(json.dumps(dict(type=kind, **values), ensure_ascii=True, separators=(',', ':')), flush=True)
    except (BrokenPipeError, OSError):
        cancel.set()
        raise Failure('cancelled')

def stop(*args):
    cancel.set()
    for connection in list(connections):
        try: connection.shutdown(socket.SHUT_RDWR)
        except OSError: pass

def monitor():
    try:
        for line in sys.stdin:
            if line.strip():
                stop()
                return
    finally: stop()

def check():
    if cancel.is_set(): raise Failure('cancelled')
    if time.time() >= config['expires']: raise Failure('expired')
    if setup_deadline is not None and time.monotonic() >= setup_deadline: raise Failure('unreachable')

def component(value):
    if not isinstance(value, str) or not value or value in ('.', '..') or '/' in value or '\x00' in value:
        raise Failure('invalid_path')
    return value

def relative(value):
    if not isinstance(value, str) or len(value.encode('utf-8')) > 16384 or value.startswith('/'):
        raise Failure('invalid_path')
    parts = value.split('/') if value else []
    if len(parts) > 128: raise Failure('invalid_path')
    for part in parts: component(part)
    return parts

def progress(force=False):
    global last_progress
    now = time.monotonic()
    if force or now - last_progress >= 0.15:
        emit('progress', done=transferred, total=expected, files=files)
        last_progress = now

def io(sock, data=None, count=None):
    output = bytearray() if count is not None else None
    view = memoryview(data) if data is not None else None
    idle = time.monotonic()
    while (len(output) < count) if output is not None else bool(view):
        check()
        try:
            if output is not None:
                part = sock.recv(min(CHUNK, count-len(output)))
                if not part: raise Failure('peer_closed')
                output.extend(part)
            else:
                n = sock.send(view)
                if n <= 0: raise Failure('peer_closed')
                view = view[n:]
            idle = time.monotonic()
        except (socket.timeout, ssl.SSLWantReadError, ssl.SSLWantWriteError):
            if time.monotonic()-idle >= config['idle_timeout']: raise Failure('stalled')
    return bytes(output) if output is not None else None

def frame(sock, value=None):
    if value is not None:
        payload = json.dumps(value, ensure_ascii=True, separators=(',', ':')).encode()
        if len(payload) > MAX_JSON: raise Failure('invalid_frame')
        io(sock, struct.pack('!I', len(payload))+payload)
        return
    size = struct.unpack('!I', io(sock, count=4))[0]
    if not 0 < size <= MAX_JSON: raise Failure('invalid_frame')
    value = json.loads(io(sock, count=size).decode('utf-8'))
    if not isinstance(value, dict): raise Failure('invalid_frame')
    return value

def attributes(st):
    return dict(mode=st.st_mode & 0o777, mtime=st.st_mtime_ns)

def open_dir(name, parent=None):
    return os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent)

def source_entries(path):
    parent = open_dir(os.path.dirname(path))
    name = component(os.path.basename(path))
    try:
        st = os.stat(name, dir_fd=parent, follow_symlinks=False)
        if stat.S_ISREG(st.st_mode):
            yield ('file', '', parent, name, st)
        elif stat.S_ISDIR(st.st_mode):
            root = open_dir(name, parent)
            try:
                current = os.fstat(root)
                if (st.st_dev,st.st_ino) != (current.st_dev,current.st_ino): raise Failure('source_changed')
                yield ('dir', '', parent, name, st)
                def walk(fd, prefix):
                    for child in sorted(os.listdir(fd)):
                        check(); component(child)
                        rel = prefix+'/'+child if prefix else child
                        relative(rel)
                        item = os.stat(child, dir_fd=fd, follow_symlinks=False)
                        if stat.S_ISDIR(item.st_mode):
                            sub = open_dir(child, fd)
                            try:
                                current = os.fstat(sub)
                                if (item.st_dev,item.st_ino) != (current.st_dev,current.st_ino): raise Failure('source_changed')
                                yield ('dir', rel, fd, child, item)
                                yield from walk(sub, rel)
                            finally: os.close(sub)
                        elif stat.S_ISREG(item.st_mode):
                            yield ('file', rel, fd, child, item)
                        # Match ordinary recursive SFTP: never follow links.
                yield from walk(root, '')
            finally: os.close(root)
        else: raise Failure('unsupported_source')
    finally: os.close(parent)

def send_tree(sock):
    global transferred, expected, files, started
    emit('started'); started = True
    count = 0
    for kind, path, parent, name, original in source_entries(config['source']):
        count += 1
        if count > MAX_ENTRIES: raise Failure('too_many_entries')
        info = dict(type=kind, path=path, **attributes(original))
        if kind == 'dir':
            frame(sock, info); progress()
            continue
        fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW, dir_fd=parent)
        try:
            before = os.fstat(fd)
            identity = lambda s: (s.st_dev,s.st_ino,s.st_size,s.st_mtime_ns,s.st_ctime_ns)
            if not stat.S_ISREG(before.st_mode) or identity(before) != identity(original): raise Failure('source_changed')
            size = before.st_size
            if not path: expected = size
            info['size'] = size; frame(sock, info)
            digest = hashlib.sha256(); remaining = size
            while remaining:
                check(); block = os.read(fd, min(CHUNK, remaining))
                if not block: raise Failure('source_changed')
                io(sock, block); digest.update(block); remaining -= len(block); transferred += len(block); progress()
            if identity(before) != identity(os.fstat(fd)): raise Failure('source_changed')
            frame(sock, dict(type='digest', sha256=digest.hexdigest()))
            files += 1; progress()
        finally: os.close(fd)
    expected = transferred; progress(True)
    frame(sock, dict(type='end', done=transferred, files=files))
    reply = frame(sock)
    if reply.get('type') != 'done': raise Failure('commit_failed')
    emit('done', done=transferred, total=transferred, files=files, path=reply.get('path'), skipped=reply.get('skipped',False))

def remove_at(parent, name):
    try:
        item = os.stat(name, dir_fd=parent, follow_symlinks=False)
        if stat.S_ISDIR(item.st_mode):
            fd = open_dir(name, parent)
            try:
                for child in os.listdir(fd): remove_at(fd, component(child))
            finally: os.close(fd)
            os.rmdir(name, dir_fd=parent)
        else: os.unlink(name, dir_fd=parent)
    except FileNotFoundError: pass

def parent_of(root, parts):
    fd = os.dup(root)
    try:
        for part in parts:
            next_fd = open_dir(component(part), fd)
            os.close(fd); fd = next_fd
        return fd
    except BaseException:
        os.close(fd); raise

def renamed(name, number, directory):
    index = -1 if directory else name.rfind('.')
    return name[:index]+' ('+str(number)+')'+name[index:] if index > 0 else name+' ('+str(number)+')'

def merge_dirs(source, target, prefix=''):
    global directory_metadata
    for name in sorted(os.listdir(source)):
        check(); component(name)
        item = os.stat(name, dir_fd=source, follow_symlinks=False)
        if stat.S_ISDIR(item.st_mode):
            try: os.mkdir(name, 0o700, dir_fd=target)
            except FileExistsError: pass
            src = open_dir(name, source); dst = open_dir(name, target)
            try:
                rel = prefix+'/'+name if prefix else name
                merge_dirs(src, dst, rel)
                mode, mtime = directory_metadata[rel]
                os.fchmod(dst, mode)
                os.utime(dst, ns=(mtime,mtime))
            finally: os.close(src); os.close(dst)
            os.rmdir(name, dir_fd=source)
        else:
            os.replace(name, name, src_dir_fd=source, dst_dir_fd=target)

def publish(parent, stage, name, directory):
    policy = config['policy']
    for number in range(1000):
        check()
        target = name if number == 0 else renamed(name, number, directory)
        if directory:
            try:
                os.mkdir(target, 0o700, dir_fd=parent)
            except FileExistsError:
                if policy == 1: return target, True
                if policy == 2: continue
            src = open_dir(stage, parent); dst = open_dir(target, parent)
            try:
                merge_dirs(src, dst)
                mode, mtime = directory_metadata['']
                os.fchmod(dst, mode)
                os.utime(dst, ns=(mtime,mtime))
                os.fsync(dst)
            finally: os.close(src); os.close(dst)
            os.rmdir(stage, dir_fd=parent)
        elif policy == 0:
            os.replace(stage, target, src_dir_fd=parent, dst_dir_fd=parent)
        else:
            try: os.link(stage, target, src_dir_fd=parent, dst_dir_fd=parent, follow_symlinks=False)
            except FileExistsError:
                if policy == 1: return target, True
                continue
            os.unlink(stage, dir_fd=parent)
        os.fsync(parent)
        return target, False
    raise Failure('name_conflict')

def receive_tree(sock):
    global started, committing, transferred, expected, files, directory_metadata
    destination = os.path.abspath(config['destination'])
    name = component(os.path.basename(destination)); parent = open_dir(os.path.dirname(destination))
    stage = '.harbor-direct-'+secrets.token_hex(16)
    root = None; directories = []; seen = set(); root_info = None
    try:
        while True:
            info = frame(sock); kind = info.get('type')
            if kind == 'end':
                if root_info is None or info.get('done') != transferred or info.get('files') != files: raise Failure('invalid_frame')
                break
            if kind not in ('file','dir'): raise Failure('invalid_frame')
            parts = relative(info.get('path'))
            key = '/'.join(parts)
            if key in seen or len(seen) >= MAX_ENTRIES: raise Failure('invalid_path')
            seen.add(key)
            mode = info.get('mode'); mtime = info.get('mtime')
            if type(mode) is not int or not 0 <= mode <= 0o777 or type(mtime) is not int or not 0 <= mtime < 2**63: raise Failure('invalid_frame')
            if root_info is None:
                if parts: raise Failure('invalid_path')
                root_info = info
                emit('started'); started = True
                if kind == 'dir':
                    os.mkdir(stage, 0o700, dir_fd=parent); root = open_dir(stage, parent)
            elif not parts or root is None: raise Failure('invalid_path')
            owner = parent_of(root, parts[:-1]) if parts else os.dup(parent)
            leaf = parts[-1] if parts else stage
            try:
                if kind == 'dir':
                    if parts: os.mkdir(leaf, 0o700, dir_fd=owner)
                    directories.append((parts, mode, mtime)); directory_metadata[key]=(mode,mtime)
                    progress(); continue
                size = info.get('size')
                if type(size) is not int or not 0 <= size < 2**63: raise Failure('invalid_frame')
                if not parts: expected = size
                fd = os.open(leaf, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=owner)
                try:
                    digest = hashlib.sha256(); remaining = size
                    while remaining:
                        block = io(sock, count=min(CHUNK,remaining)); digest.update(block)
                        view = memoryview(block)
                        while view:
                            check(); count = os.write(fd, view)
                            if count <= 0: raise Failure('write_failed')
                            view = view[count:]
                        remaining -= len(block); transferred += len(block); progress()
                    trailer = frame(sock)
                    if trailer.get('type') != 'digest' or not hmac.compare_digest(str(trailer.get('sha256','')),digest.hexdigest()): raise Failure('checksum_mismatch')
                    os.fsync(fd); os.fchmod(fd,mode); os.utime(fd, ns=(mtime,mtime)); files += 1
                finally: os.close(fd)
            finally: os.close(owner)
        for parts, mode, mtime in reversed(directories):
            fd = parent_of(root,parts)
            try: os.fchmod(fd,mode | 0o700); os.utime(fd,ns=(mtime,mtime))
            finally: os.close(fd)
        if root is not None: os.close(root); root = None
        expected = transferred; progress(True)
        emit('committing'); committing = True
        actual, skipped = publish(parent, stage, name, root_info['type']=='dir')
        result = dict(type='done', path=os.path.join(os.path.dirname(destination),actual), done=transferred,total=transferred,files=files,skipped=skipped)
        frame(sock,result); emit('done',**{k:v for k,v in result.items() if k!='type'})
    finally:
        if root is not None: os.close(root)
        try: remove_at(parent,stage)
        finally: os.close(parent)

def handshake(sock, server):
    if server:
        auth = frame(sock)
        if auth.get('version') != VERSION or auth.get('role') != ('receive' if config['role']=='send' else 'send') or not hmac.compare_digest(str(auth.get('token','')),config['token']): raise Failure('authentication_failed')
        frame(sock,dict(ok=True,version=VERSION))
    else:
        frame(sock,dict(version=VERSION,role=config['role'],token=config['token']))
        if frame(sock).get('ok') is not True: raise Failure('authentication_failed')

def addresses():
    found = []
    ssh = os.environ.get('SSH_CONNECTION','').split()
    if len(ssh)==4: found.append(ssh[2])
    try: found.extend(item[4][0] for item in socket.getaddrinfo(socket.gethostname(),None,type=socket.SOCK_STREAM))
    except OSError: pass
    return list(dict.fromkeys(x for x in found if x not in ('0.0.0.0','::')))[:16]

def connect_client():
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT); context.check_hostname=False; context.verify_mode=ssl.CERT_NONE
    context.minimum_version=ssl.TLSVersion.TLSv1_3
    hosts = config.get('hosts',[])
    if not isinstance(hosts,list) or not 0 < len(hosts) <= 16: raise Failure('invalid_config')
    deadline = time.monotonic()+config['setup_timeout']
    for host in hosts:
        check()
        if not isinstance(host,str) or not host or len(host)>253: continue
        result=queue.Queue()
        abandoned = threading.Event(); result_lock = threading.Lock()
        def attempt(host=host,result=result,abandoned=abandoned,result_lock=result_lock):
            try:
                created=socket.create_connection((host,config['port']),timeout=config['connect_timeout'])
                with result_lock:
                    if abandoned.is_set(): created.close()
                    else: result.put(created)
            except OSError as error: result.put(error)
        thread=threading.Thread(target=attempt,daemon=True);thread.start()
        wait=min(deadline,time.monotonic()+config['connect_timeout'])
        while result.empty() and time.monotonic()<wait:
            check();time.sleep(0.02)
        if result.empty():
            with result_lock:
                abandoned.set()
                while not result.empty():
                    late=result.get()
                    if isinstance(late,socket.socket): late.close()
            continue
        raw=result.get()
        if isinstance(raw,Exception): continue
        connections.append(raw)
        sock=None
        try:
            raw.settimeout(config['connect_timeout'])
            sock=context.wrap_socket(raw,server_hostname='harbor-direct');connections.remove(raw);connections.append(sock)
            fingerprint=base64.b64encode(hashlib.sha256(sock.getpeercert(binary_form=True)).digest()).decode()
            if not hmac.compare_digest('sha256/'+fingerprint,config.get('pin','')): raise Failure('certificate_mismatch')
            sock.settimeout(0.5);handshake(sock,False);return sock
        except (OSError,ssl.SSLError):
            failed=sock if sock is not None else raw
            failed.close()
            if failed in connections: connections.remove(failed)
    raise Failure('unreachable')

def listen_server():
    directory=tempfile.TemporaryDirectory(prefix='harbor-direct-cert-')
    try:
        key=directory.name+'/key.pem'; cert=directory.name+'/cert.pem'
        command=['openssl','req','-x509','-newkey','ec','-pkeyopt','ec_paramgen_curve:prime256v1','-nodes','-days','1','-subj','/CN=harbor-direct','-keyout',key,'-out',cert]
        try: subprocess.run(command,stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,check=True,timeout=5)
        except (OSError,subprocess.SubprocessError): raise Failure('unsupported')
        context=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER);context.minimum_version=ssl.TLSVersion.TLSv1_3;context.load_cert_chain(cert,key)
        with open(cert) as stream: der=ssl.PEM_cert_to_DER_cert(stream.read())
        fingerprint='sha256/'+base64.b64encode(hashlib.sha256(der).digest()).decode()
        try:
            listener=socket.socket(socket.AF_INET6,socket.SOCK_STREAM)
            listener.setsockopt(socket.IPPROTO_IPV6,socket.IPV6_V6ONLY,0)
            listener.bind(('::',0))
        except OSError:
            try: listener.close()
            except UnboundLocalError: pass
            listener=socket.socket(socket.AF_INET,socket.SOCK_STREAM);listener.bind(('0.0.0.0',0))
        listener.listen(4);listener.settimeout(0.25);connections.append(listener)
        emit('ready',version=VERSION,port=listener.getsockname()[1],pin=fingerprint,addresses=addresses())
        deadline=time.monotonic()+config['setup_timeout'];attempts=0
        while time.monotonic()<deadline and attempts<16:
            check()
            try: raw,_=listener.accept()
            except socket.timeout: continue
            attempts+=1;connections.append(raw);sock=None
            try:
                raw.settimeout(min(3,config['setup_timeout']))
                sock=context.wrap_socket(raw,server_side=True);connections.remove(raw);connections.append(sock)
                sock.settimeout(0.5);handshake(sock,True)
                listener.close();connections.remove(listener);return sock
            except (OSError,ssl.SSLError,Failure):
                failed=sock if sock is not None else raw
                failed.close()
                if failed in connections: connections.remove(failed)
        raise Failure('unreachable')
    finally: directory.cleanup()

try:
    os.umask(0o077)
    raw=sys.stdin.buffer.readline(MAX_JSON+1)
    if len(raw)>MAX_JSON: raise Failure('invalid_config')
    config=json.loads(raw)
    if not isinstance(config,dict): raise Failure('invalid_config')
    if config.get('role') not in ('send','receive') or type(config.get('listen')) is not bool or config.get('policy',0) not in (0,1,2): raise Failure('invalid_config')
    token=config.get('token','')
    if not isinstance(token,str) or len(token)!=64 or any(c not in '0123456789abcdef' for c in token): raise Failure('invalid_config')
    def number(key,default,low,high):
        value=config.get(key,default)
        if type(value) not in (int,float) or not math.isfinite(value): raise Failure('invalid_config')
        return max(low,min(high,value))
    now=time.time();config['expires']=number('expires',now+86400,now,now+86400)
    config['setup_timeout']=number('setup_timeout',20,1,60)
    config['connect_timeout']=number('connect_timeout',3,0.2,10)
    config['idle_timeout']=number('idle_timeout',60,1,300)
    if not config['listen']:
        if type(config.get('port')) is not int or not 1 <= config['port'] <= 65535 or not isinstance(config.get('pin'),str): raise Failure('invalid_config')
    if config['role']=='send': config['source']=os.path.abspath(config['source'])
    signal.signal(signal.SIGTERM,stop);signal.signal(signal.SIGHUP,stop)
    threading.Thread(target=monitor,daemon=True).start()
    setup_deadline=time.monotonic()+config['setup_timeout']+10
    connection=listen_server() if config['listen'] else connect_client()
    setup_deadline=None
    if config['role']=='send': send_tree(connection)
    else: receive_tree(connection)
except BaseException as error:
    code='cancelled' if cancel.is_set() else error.code if isinstance(error,Failure) else 'helper_failed'
    try: emit('error',code=code,detail=str(error)[:512],started=started,committing=committing)
    except BaseException: pass
    stop();sys.exit(2)
finally:
    for connection in connections:
        try: connection.close()
        except OSError: pass
"""#

    static let command: String = {
        func quote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'" }
        let probe = "import sys,ssl,os; assert sys.version_info >= (3,9) and ssl.HAS_TLSv1_3 and hasattr(os,'O_NOFOLLOW')"
        return "hb_source=" + quote(source) + "; for hb_py in python3 python3.13 python3.12 python3.11 python3.10 python3.9 /opt/homebrew/bin/python3 /usr/local/bin/python3; do if \"$hb_py\" -c " + quote(probe) + " >/dev/null 2>&1; then exec \"$hb_py\" -u -c \"$hb_source\"; fi; done; printf '%s\\n' '{\"type\":\"error\",\"code\":\"unsupported\",\"started\":false,\"committing\":false}'; exit 127"
    }()
}

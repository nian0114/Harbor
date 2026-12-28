/* Sync/relay transport policy. Pins are public integrity records, stored in a
 * private directory outside the Vault so logout/wipe cannot reset trust. */
#include "hb-transport.h"
#include <glib/gi18n.h>
#include <openssl/x509.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>
#include <string.h>

static const char *storage_error(void)
{
    return _("无法安全读取或保存服务器证书锁定，连接已阻止。");
}

static void fail(GError **error, const char *message)
{
    g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_FAILED, message);
}

/* WSS and HTTPS share trust; paths do not create additional identities. */
static char *origin(GUri *uri)
{
    const char *host = uri ? g_uri_get_host(uri) : NULL;
    if (!uri || g_uri_get_userinfo(uri) || !hb_transport_scheme(uri) ||
        !hb_transport_port(uri) || !hb_client_host_allowed(host, hb_transport_scheme(uri) == 2))
        return NULL;
    g_autofree char *lower = g_ascii_strdown(host, -1);
    return g_uri_join(G_URI_FLAGS_NONE,
        hb_transport_scheme(uri) == 2 ? "https" : "http", NULL, lower,
        hb_transport_port(uri), "", NULL, NULL);
}

static gboolean private_node(int fd, gboolean directory)
{
    struct stat st;
    return fstat(fd, &st) == 0 && st.st_uid == geteuid() &&
        !(st.st_mode & 0077) &&
        (directory ? S_ISDIR(st.st_mode) : S_ISREG(st.st_mode));
}

/* Lock the opened directory inode, including reads, so concurrent app windows
 * and processes cannot replace a pin between compare and publish/reset. */
static int pin_directory(const char *directory, gboolean create, GError **error)
{
    if (!directory) { fail(error, storage_error()); return -1; }
    int parent = open(directory, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
    if (parent < 0 || !private_node(parent, TRUE)) {
        if (parent >= 0) close(parent);
        fail(error, storage_error()); return -1;
    }
    if (create && mkdirat(parent, "tls-pins", 0700) != 0 && errno != EEXIST) {
        close(parent); fail(error, storage_error()); return -1;
    }
    int fd = openat(parent, "tls-pins", O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
    int saved_errno = errno;
    if (create && fd >= 0 && fsync(parent) != 0) {
        close(fd); fd = -1; saved_errno = EIO;
    }
    close(parent);
    if (fd < 0) {
        if (!create && saved_errno == ENOENT) return -2;
        fail(error, storage_error()); return -1;
    }
    if (!private_node(fd, TRUE) || flock(fd, LOCK_EX | LOCK_NB) != 0) {
        close(fd); fail(error, storage_error()); return -1;
    }
    return fd;
}

static gboolean valid_pin(const char *pin)
{
    if (!pin || strlen(pin) != 51 || !g_str_has_prefix(pin, "sha256/")) return FALSE;
    gsize size = 0;
    g_autofree guchar *bytes = g_base64_decode(pin + 7, &size);
    g_autofree char *canonical = g_base64_encode(bytes, size);
    return size == 32 && !strcmp(canonical, pin + 7);
}

static char *pin_read(int dir, const char *key, GError **error)
{
    g_autofree char *name = g_compute_checksum_for_string(G_CHECKSUM_SHA256, key, -1);
    int fd = openat(dir, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) {
        if (errno != ENOENT) fail(error, storage_error());
        return NULL;
    }
    char bytes[8192];
    gsize used = 0;
    gboolean ok = private_node(fd, FALSE);
    while (ok && used < sizeof bytes - 1) {
        ssize_t n = read(fd, bytes + used, sizeof bytes - 1 - used);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0) ok = FALSE;
        if (n <= 0) break;
        used += n;
    }
    close(fd);
    bytes[used] = 0;
    gsize prefix = strlen(key);
    if (!ok || used >= sizeof bytes - 1 || memchr(bytes, 0, used) ||
        used != prefix + 53 || strncmp(bytes, key, prefix) ||
        bytes[prefix] != '\n' || bytes[used - 1] != '\n') {
        fail(error, storage_error()); return NULL;
    }
    bytes[used - 1] = 0;
    if (!valid_pin(bytes + prefix + 1)) {
        fail(error, storage_error()); return NULL;
    }
    return g_strdup(bytes + prefix + 1);
}

static gboolean pin_write(int dir, const char *key, const char *pin, GError **error)
{
    g_autofree char *name = g_compute_checksum_for_string(G_CHECKSUM_SHA256, key, -1);
    g_autofree char *uuid = g_uuid_string_random();
    g_autofree char *temp = g_strconcat(".pending-", uuid, NULL);
    g_autofree char *record = g_strdup_printf("%s\n%s\n", key, pin);
    int fd = openat(dir, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) { fail(error, storage_error()); return FALSE; }
    gboolean ok = TRUE;
    gsize size = strlen(record), used = 0;
    while (used < size) {
        ssize_t n = write(fd, record + used, size - used);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { ok = FALSE; break; }
        used += n;
    }
    if (ok && fsync(fd) != 0) ok = FALSE;
    if (close(fd) != 0) ok = FALSE;
    /* Never overwrite a record, even in the event of an uncooperative writer. */
    if (ok && linkat(dir, temp, dir, name, 0) != 0) ok = FALSE;
    if (unlinkat(dir, temp, 0) != 0) ok = FALSE;
    if (ok && fsync(dir) != 0) ok = FALSE;
    if (!ok) fail(error, storage_error());
    return ok;
}

static char *server_origin(const char *server, GError **error)
{
    g_autoptr(GUri) uri = server ? g_uri_parse(server, G_URI_FLAGS_NONE, NULL) : NULL;
    char *key = uri && hb_transport_scheme(uri) == 2 ? origin(uri) : NULL;
    if (!key) fail(error, _("服务器地址仅支持 https:// 或回环 http://"));
    return key;
}

char *hb_transport_pin(const char *directory, const char *server, GError **error)
{
    g_autofree char *key = server_origin(server, error);
    if (!key) return NULL;
    int dir = pin_directory(directory, FALSE, error);
    if (dir < 0) return NULL;
    char *pin = pin_read(dir, key, error);
    close(dir);
    return pin;
}

gboolean hb_transport_forget_pin(const char *directory, const char *server,
                                 const char *reviewed_pin, GError **error)
{
    g_autofree char *key = server_origin(server, error);
    if (!key) return FALSE;
    g_autoptr(GError) local_error = NULL;
    int dir = pin_directory(directory, FALSE, &local_error);
    if (dir == -2 && !reviewed_pin) return TRUE;
    if (dir < 0) {
        fail(error, storage_error()); return FALSE;
    }
    g_autofree char *saved = pin_read(dir, key, &local_error);
    gboolean ok = !local_error && !g_strcmp0(saved, reviewed_pin);
    if (ok && saved) {
        g_autofree char *name = g_compute_checksum_for_string(G_CHECKSUM_SHA256, key, -1);
        ok = unlinkat(dir, name, 0) == 0 && fsync(dir) == 0;
    }
    close(dir);
    if (!ok) fail(error, storage_error());
    return ok;
}

static char *public_key_pin(GTlsCertificate *certificate, uint8_t digest[32])
{
    GByteArray *der = NULL;
    g_object_get(certificate, "certificate", &der, NULL);
    if (!der) return NULL;
    const unsigned char *cursor = der->data;
    X509 *x509 = d2i_X509(NULL, &cursor, der->len);
    unsigned char *spki = NULL;
    int size = x509 && cursor == der->data + der->len
        ? i2d_X509_PUBKEY(X509_get_X509_PUBKEY(x509), &spki) : -1;
    char *pin = NULL;
    if (size > 0) {
        g_autoptr(GChecksum) hash = g_checksum_new(G_CHECKSUM_SHA256);
        g_checksum_update(hash, spki, size);
        gsize len = 32;
        g_checksum_get_digest(hash, digest, &len);
        g_autofree char *encoded = g_base64_encode(digest, len);
        pin = g_strconcat("sha256/", encoded, NULL);
    }
    OPENSSL_free(spki);
    X509_free(x509);
    g_byte_array_unref(der);
    return pin;
}

typedef struct {
    char *directory, *error;
    GCancellable *cancel, *parent;
    gulong parent_signal;
    gboolean may_create_pin; /* only the first send on a fresh TLS connection */
} SecureRequest;

static void secure_free(gpointer data)
{
    SecureRequest *r = data;
    if (r->parent_signal) g_cancellable_disconnect(r->parent, r->parent_signal);
    g_clear_object(&r->parent);
    g_object_unref(r->cancel);
    g_free(r->directory); g_free(r->error); g_free(r);
}

static void parent_cancelled(GCancellable *parent, gpointer data)
{
    (void)parent;
    g_cancellable_cancel(G_CANCELLABLE(data));
}

static void reject(SecureRequest *r, const char *error)
{
    if (!r->error) r->error = g_strdup(error);
    g_cancellable_cancel(r->cancel);
}

static gboolean certificate_rejected(SoupMessage *message, GTlsCertificate *certificate,
                                      GTlsCertificateFlags flags, gpointer data)
{
    (void)message; (void)certificate; (void)flags;
    reject(data, _("服务器证书未通过系统信任或主机名校验。"));
    return FALSE;
}

static void before_send(SoupMessage *message, gpointer data)
{
    SecureRequest *r = data;
    if (g_cancellable_is_cancelled(r->cancel)) return;
    GUri *uri = soup_message_get_uri(message);
    g_autofree char *key = origin(uri);
    GUri *initial = g_object_get_data(G_OBJECT(message), "hb-initial-origin");
    if (!key || !hb_transport_same_origin(initial, uri)) {
        reject(r, _("服务器地址仅支持 https:// 或回环 http://")); return;
    }
    if (hb_transport_scheme(uri) == 1) return;
    bool tls13 = soup_message_get_tls_protocol_version(message) == G_TLS_PROTOCOL_VERSION_TLS_1_3;
    GTlsCertificate *cert = soup_message_get_tls_peer_certificate(message);
    bool trusted = cert && !soup_message_get_tls_peer_certificate_errors(message);
    uint8_t peer[32];
    g_autofree char *offered = cert ? public_key_pin(cert, peer) : NULL;
    g_autoptr(GError) error = NULL;
    int dir = pin_directory(r->directory, TRUE, &error);
    if (dir < 0) { reject(r, error->message); return; }
    /* Hold the directory lock through create-only publication and readback.
     * A missing readback must fail even if the first lookup allowed creation. */
    for (int pass = 0; pass < 2; pass++) {
        g_autofree char *saved = pin_read(dir, key, &error);
        if (error) break;
        gsize size = 0;
        g_autofree guchar *digest = saved ? g_base64_decode(saved + 7, &size) : NULL;
        bool create = false;
        hb_err result = hb_tls_pin_check(tls13, trusted, offered ? peer : NULL,
            saved ? HB_OK : HB_ERR_NOT_FOUND, size == 32 ? digest : NULL, &create);
        if (result == HB_OK) break;
        if (create && !pass && r->may_create_pin) {
            if (pin_write(dir, key, offered, &error)) continue;
        } else if (!tls13) {
            fail(&error, _("服务器必须支持 TLS 1.3，连接已阻止。"));
        } else if (!trusted) {
            fail(&error, _("服务器证书未通过系统信任或主机名校验。"));
        } else if (saved && offered && result == HB_ERR_CRYPTO) {
            g_autofree char *detail = g_strdup_printf("%s\n%s\n%s",
                _("服务器证书公钥已变化，连接已阻止。请核对指纹后重新信任。"), saved, offered);
            fail(&error, detail);
        } else {
            fail(&error, create ? _("服务器证书信任已变化，请重试连接。") : storage_error());
        }
        break;
    }
    /* A redirect/retry cannot repin after a concurrent trust reset either. */
    r->may_create_pin = FALSE;
    close(dir);
    if (error) reject(r, error->message);
}

GCancellable *hb_transport_secure(SoupMessage *message, const char *directory,
                                  GCancellable *parent)
{
    g_return_val_if_fail(SOUP_IS_MESSAGE(message), NULL);
    SecureRequest *r = g_new0(SecureRequest, 1);
    r->directory = g_strdup(directory);
    r->cancel = g_cancellable_new();
    if (parent) {
        r->parent = g_object_ref(parent);
        r->parent_signal = g_cancellable_connect(parent, G_CALLBACK(parent_cancelled),
                                                  g_object_ref(r->cancel), g_object_unref);
    }
    g_object_set_data_full(G_OBJECT(message), "hb-secure-request", r, secure_free);
    hb_transport_guard(message);
    soup_message_add_flags(message, SOUP_MESSAGE_DO_NOT_USE_AUTH_CACHE);
    g_signal_connect(message, "accept-certificate", G_CALLBACK(certificate_rejected), r);
    g_signal_connect(message, "starting", G_CALLBACK(before_send), r);
    GUri *uri = soup_message_get_uri(message);
    g_autofree char *key = origin(uri);
    if (!key)
        reject(r, _("服务器地址仅支持 https:// 或回环 http://"));
    else if (hb_transport_scheme(uri) == 2) {
        /* After an explicit trust reset, inspect a new TLS handshake rather
         * than pinning the certificate cached on an existing connection. */
        g_autoptr(GError) error = NULL;
        g_autofree char *pin = hb_transport_pin(directory, key, &error);
        if (!pin && !error) {
            r->may_create_pin = TRUE;
            soup_message_add_flags(message, SOUP_MESSAGE_NEW_CONNECTION);
        }
    }
    return r->cancel;
}

const char *hb_transport_error(SoupMessage *message)
{
    SecureRequest *r = message ? g_object_get_data(G_OBJECT(message), "hb-secure-request") : NULL;
    return r ? r->error : NULL;
}

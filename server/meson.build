soup_dep = dependency('libsoup-3.0')
jsonglib_dep = dependency('json-glib-1.0')
gio_dep = dependency('gio-2.0')
glib_dep = dependency('glib-2.0')
srv_sqlite_dep = dependency('sqlite3')
srv_sodium_dep = dependency('libsodium')
srv_crypto_dep = dependency('libcrypto')
gnome = import('gnome')
admin_resources = gnome.compile_resources('harbor-admin', 'web/admin.gresource.xml',
    source_dir: 'web', c_name: 'hb_admin_web')

harbor_server = executable('harbor-server',
    admin_resources,
    'src/main.c',
    'src/admin.c',
    'src/admin_auth.c',
    'src/manage.c',
    'src/account.c',
    'src/db.c',
    'src/http.c',
    'src/relay.c',
    'src/util.c',
    dependencies: [soup_dep, jsonglib_dep, gio_dep, glib_dep,
                   srv_sqlite_dep, srv_sodium_dep, srv_crypto_dep],
    install: true,
)

install_data('web/vendor/libsodium-sumo.LICENSE', 'web/vendor/libsodium-wrappers-sumo.LICENSE',
    'web/vendor/qrcode.LICENSE', 'web/vendor/sources.json',
    install_dir: get_option('datadir') / 'licenses' / 'harbor-server')

install_data('data/harbor-server.service',
    install_dir: get_option('datadir') / 'doc' / 'harbor-server')

if get_option('tests')
    subdir('tests')
endif

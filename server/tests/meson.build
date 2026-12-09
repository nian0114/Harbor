server_bin = '-DSERVER_BIN="' + harbor_server.full_path() + '"'

test_server = executable('test_server', 'test_server.c',
    c_args: server_bin,
    dependencies: [soup_dep, jsonglib_dep, gio_dep, glib_dep,
                   srv_sqlite_dep, srv_sodium_dep],
)
test('server', test_server, timeout: 300)

test('server-admin', python3, args: [files('test_admin.py'), harbor_server.full_path()], timeout: 120)

if get_option('core')
    test_server_e2e = executable('test_server_e2e', 'test_server_e2e.c',
        c_args: server_bin,
        dependencies: [harbor_core_dep, soup_dep, jsonglib_dep, gio_dep,
                       glib_dep],
    )
    test('server-e2e', test_server_e2e, timeout: 120)

    test_server_share = executable('test_server_share', 'test_server_share.c',
        c_args: server_bin,
        dependencies: [harbor_core_dep, soup_dep, jsonglib_dep, gio_dep,
                       glib_dep, srv_sqlite_dep, srv_sodium_dep],
    )
    test('share-relay', test_server_share, timeout: 300)
endif

node = find_program('node', required: false)
if node.found()
    test('server-accounts', python3, args: [files('test_accounts.py'), harbor_server.full_path()], timeout: 180)
    crypto_args = [files('test_web_crypto.js')]
    if get_option('core')
        interop = executable('web_crypto_interop', 'web_crypto_interop.c',
            dependencies: [harbor_core_dep, jsonglib_dep, gio_dep, glib_dep, srv_sodium_dep])
        crypto_args += [interop]
    endif
    test('web-crypto', node, args: crypto_args, timeout: 120)
endif

if get_option('core')
    test_server_team = executable('test_server_team','test_server_team.c',
        c_args:server_bin,
        include_directories:[include_directories('../../core/src'),include_directories('../../core/third_party/cjson')],
        dependencies:[harbor_core_dep,soup_dep,jsonglib_dep,gio_dep,glib_dep,srv_sqlite_dep,srv_sodium_dep])
    test('server-team',test_server_team,timeout:90)
endif

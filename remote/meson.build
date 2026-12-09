# Minimal host: PTY + bounded framing/cache; no SSH, database, GUI or network stack.
harbor_session_host = executable('harbor-session',
    'session_host.c', '../core/src/pty.c', '../core/src/persistent.c',
    include_directories: [core_inc,cjson_inc],
    link_with: cjson_lib,
    dependencies: [thread_dep,util_dep,zlib_dep],
    install: false,
)

if get_option('tests') and not meson.is_cross_build()
    host_test_python = find_program('python3')
    test('persistent-host', host_test_python,
        args: [files('tests/test_host.py'), harbor_session_host], timeout: 45)
endif

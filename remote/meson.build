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
    test('board-stdio', host_test_python, args: [files('tests/test_board_stdio.py')])
    test('persistent-artifact-format',host_test_python,args:[files('tests/test_artifacts.py')])
    test('persistent-host', host_test_python,
        args: [files('tests/test_host.py'), harbor_session_host], timeout: 45)
endif

if get_option('tests') and not meson.is_cross_build()
    persistent_client_test = executable('test_persistent_client',
        '../core/tests/test_persistent_client.c',
        include_directories: [core_priv_inc, cjson_inc],
        c_args: ['-DHOST_PATH="' + meson.current_build_dir() / 'harbor-session' + '"'],
        dependencies: harbor_core_dep)
    test('persistent-client', persistent_client_test, depends: harbor_session_host, timeout: 45)
endif

# Headless helper: no Core/dependency graph or GUI initialization at execution.
harbor_agent_askpass = executable('harbor-agent-askpass','agent_askpass.c','../core/src/agent_askpass.c',
    include_directories:core_inc,install:false)

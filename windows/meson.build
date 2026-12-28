win_dep = cc.find_library('user32')
gdi_dep = cc.find_library('gdi32')
crypt_dep = cc.find_library('crypt32')
shell_dep = cc.find_library('shell32')
ole_dep = cc.find_library('ole32')
d2d_dep = cc.find_library('d2d1')
dwrite_dep = cc.find_library('dwrite')
comctl_dep = cc.find_library('comctl32')
uuid_dep = cc.find_library('uuid')
comdlg_dep = cc.find_library('comdlg32')
imm_dep = cc.find_library('imm32')
advapi_dep = cc.find_library('advapi32')

# MinGW's GUI startup otherwise looks for WinMain rather than wWinMain.
windows_link_args = []
if cc.get_id() in ['gcc', 'clang']
    windows_link_args += '-municode'
endif

harbor_win = executable('harbor',
    'src/main.c', 'src/form.c', 'src/snippet.c', 'src/forward.c',
    'src/app.c', 'src/theme.c', 'src/term_palette.c', 'src/sftp.c', 'src/sftp_local.c',
    'src/store.c', 'src/host_store.c', 'src/host_io.c', 'src/bundle_file.c',
    'src/pty.c',
    'src/new_tab.c', 'src/workspace.c', 'src/layout.c', 'src/broadcast.c', 'src/terminal.c', 'src/terminal_style.c', 'src/terminal_text.c', 'src/terminal_recovery.c', 'src/prompt.c', 'src/trust.c',
    include_directories: ['include', '../core/include', '../core/src'],
    dependencies: [harbor_core_dep, win_dep, gdi_dep, crypt_dep, shell_dep,
                   ole_dep, d2d_dep, dwrite_dep, comctl_dep, uuid_dep, comdlg_dep, imm_dep, advapi_dep],
    c_args: ['-DUNICODE', '-D_UNICODE', '-DWIN32_LEAN_AND_MEAN',
             '-D_WIN32_WINNT=0x0A00'],
    win_subsystem: 'windows',
    link_args: windows_link_args,
    install: true,
)

if get_option('tests')
    layout_test = executable('test-layout', 'tests/test-layout.c', 'src/layout.c',
        include_directories: 'include')
    test('windows-layout', layout_test)
    recovery_layout_test = executable('test-recovery-layout',
        'tests/test-recovery-layout.c', 'src/terminal_recovery.c',
        include_directories: ['include', '../core/include'],
        dependencies: [harbor_core_dep, win_dep, gdi_dep],
        c_args: ['-DUNICODE', '-D_UNICODE', '-D_WIN32_WINNT=0x0A00'])
    test('windows-recovery-layout', recovery_layout_test)
    form_test = executable('test-form', 'tests/test-form.c', 'src/form.c',
        include_directories: 'include', dependencies: win_dep,
        c_args: ['-DUNICODE', '-D_UNICODE', '-D_WIN32_WINNT=0x0A00'])
    # Requires an interactive Windows desktop, like test-prompt.
    term_palette_test = executable('test-term-palette',
        'tests/test-term-palette.c', 'src/term_palette.c',
        include_directories: ['include', '../core/include'])
    test('windows-term-palette', term_palette_test)
    terminal_style_test = executable('test-terminal-style',
        'tests/test-terminal-style.c', 'src/terminal_style.c',
        include_directories: ['include', '../core/include'],
        dependencies: [gdi_dep, win_dep],
        c_args: ['-DUNICODE', '-D_UNICODE', '-D_WIN32_WINNT=0x0A00'])
    test('windows-terminal-style', terminal_style_test, timeout: 30)
    offline_test = executable('test-offline-input', '../core/tests/test_offline_input.c',
        dependencies: harbor_core_dep)
    test('windows-offline-input', offline_test, timeout: 30)
    snippet_test = executable('test-snippet', 'tests/test-snippet.c', 'src/prompt.c',
        include_directories: ['include', '../core/include'],
        dependencies: [harbor_core_dep, win_dep, gdi_dep],
        c_args: ['-DUNICODE', '-D_UNICODE', '-D_WIN32_WINNT=0x0A00'])
    # Interactive desktop required; run via tests/run-store.py.
    prompt_test = executable('test-prompt', 'tests/test-prompt.c', 'src/prompt.c',
        include_directories: 'include', dependencies: [harbor_core_dep, win_dep])
    # Desktop interaction required; run explicitly with the UI checks.
    ssh_test = executable('test-ssh', 'tests/test-ssh.c', 'src/store.c',
        include_directories: 'include', dependencies: [harbor_core_dep, crypt_dep, shell_dep, ole_dep, uuid_dep])
    # Optional real-server check; requires explicit fixture arguments.
    session_net_test = executable('test-session-net', '../core/tests/test_session_net.c',
        include_directories: '../core/src', dependencies: harbor_core_dep)
    test('windows-session-net', session_net_test, timeout: 30)
    net_test = executable('test-net', '../core/tests/test_net.c',
        include_directories: '../core/src', dependencies: harbor_core_dep)
    test('windows-net', net_test, timeout: 30)
    conpty_test = executable('test-conpty', 'tests/test-conpty.c', 'src/pty.c',
        include_directories: 'include',
        c_args: ['-DUNICODE', '-D_UNICODE', '-D_WIN32_WINNT=0x0A00'])
    test('windows-conpty', conpty_test, timeout: 25)
    host_store_test = executable('test-host-store', 'tests/test-host-store.c', 'src/host_store.c',
        include_directories: 'include', dependencies: harbor_core_dep)
    store_test = executable('test-store', 'tests/test-store.c', 'src/store.c', 'src/trust.c',
        include_directories: ['include', '../core/include'],
        dependencies: [harbor_core_dep, crypt_dep, shell_dep, ole_dep, uuid_dep],
        c_args: ['-DUNICODE', '-D_UNICODE', '-D_WIN32_WINNT=0x0A00'])
    windows_test_python = find_program('python3', 'python')
    sftp_local_test = executable('test-sftp-local', 'tests/test-sftp-local.c', 'src/sftp_local.c',
        include_directories: ['include', '../core/src'], dependencies: harbor_core_dep,
        c_args: ['-DUNICODE', '-D_UNICODE', '-D_WIN32_WINNT=0x0A00'])
    test('windows-sftp-local', windows_test_python,
        args: [files('tests/run-store.py'), sftp_local_test], timeout: 30)
    sftp_fs_test = executable('test-sftp-fs', 'tests/test-sftp-fs.c',
        include_directories: '../core/src', dependencies: harbor_core_dep)
    test('windows-sftp-fs', windows_test_python,
        args: [files('tests/run-store.py'), sftp_fs_test], timeout: 30)
    sftp_test = executable('test-sftp', 'tests/test-sftp.c',
        include_directories: '../core/src', dependencies: harbor_core_dep)
    # Explicit disposable SSH fixture and remote test directory required.
    forward_test = executable('test-forward', 'tests/test-forward.c',
        include_directories: '../core/src', dependencies: harbor_core_dep)
    # Explicit disposable SSH fixture with forwarding and an echo target required.

    sshcfg_test = executable('test-sshcfg', 'tests/test-sshcfg.c',
        include_directories: '../core/src', dependencies: harbor_core_dep)
    test('windows-sshcfg', windows_test_python,
        args: [files('tests/run-store.py'), sshcfg_test], timeout: 30)
    bundle_test = executable('test-bundle-file', 'tests/test-bundle-file.c', 'src/bundle_file.c',
        include_directories: ['include', '../core/include'],
        dependencies: ole_dep,
        c_args: ['-DUNICODE', '-D_UNICODE', '-D_WIN32_WINNT=0x0A00'])
    test('windows-bundle-file', windows_test_python,
        args: [files('tests/run-store.py'), bundle_test], timeout: 30)
    test('windows-host-store', windows_test_python,
        args: [files('tests/run-store.py'), host_store_test], timeout: 30)
    test('windows-store', windows_test_python,
        args: [files('tests/run-store.py'), store_test], timeout: 30)
endif

capture_python = find_program('python3')
test('linux-capture-gates', capture_python,
     args: [files('../../scripts/ui-verify/test_linux_capture.py')],
     suite: ['linux', 'unit'])

test_theme = executable('test-linux-theme',
    'test-theme.c', '../src/hb-term-theme.c',
    include_directories: include_directories('../src'),
    dependencies: gtk4_dep)
test('linux-theme', test_theme, suite: ['linux', 'unit'])

test_conn = executable('test-linux-conn', 'test-conn.c',
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"', '-ffunction-sections', '-fdata-sections', '-fvisibility=hidden'],
    link_args: ['-Wl,--gc-sections'],
    dependencies: [gtk4_dep, adw_dep, harbor_core_dep])
test('linux-conn', test_conn, suite: ['linux', 'unit'])


xvfb_run = find_program('xvfb-run', required: false)
test_switch = executable('test-linux-switch', 'test-switch.c', '../src/hb-switch.c',
    include_directories: include_directories('../src'),
    c_args: ['-DTEST_DATA_DIR="' + meson.project_source_root() / 'linux/data' + '"'],
    dependencies: [gtk4_dep, adw_dep])
if xvfb_run.found()
    test('linux-switch-gtk', gtk_runner, args: [test_switch],
         suite: ['linux', 'integration'])
endif

test_form_editor = executable('test-linux-form-editor', 'test-form-editor.c', '../src/hb-form-editor.c',
    include_directories: include_directories('../src'),
    c_args: ['-DTEST_STYLE_PATH="' + meson.project_source_root() / 'linux/data/style.css' + '"'],
    dependencies: [gtk4_dep, adw_dep])
if xvfb_run.found()
    test('linux-form-editor-gtk', gtk_runner, args: [test_form_editor],
         suite: ['linux', 'integration'])
endif

if xvfb_run.found()
    test('linux-theme-gtk', gtk_runner,
         args: [test_theme, '--gtk'],
         suite: ['linux', 'integration'])
else
    warning('xvfb-run not found; Linux GTK integration tests are unavailable')
endif

test_keychain = executable('test-linux-keychain', 'test-keychain.c',
    include_directories: include_directories('../src'),
    c_args: ['-DCERT_FIXTURE_DIR="' + meson.project_source_root() / 'core/tests/data/certificates' + '"', '-DGETTEXT_PACKAGE="harbor"', '-DHAVE_FIDO2', '-Werror=implicit-function-declaration', '-ffunction-sections', '-fdata-sections', '-fvisibility=hidden'],
    link_args: ['-Wl,--gc-sections'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-keychain-gtk', gtk_runner,
         args: [test_keychain],
         suite: ['linux', 'integration'])
endif

test_host_form = executable('test-linux-host-form', 'test-host-form.c',
    include_directories: include_directories('../src'),
    c_args: ['-DCERT_FIXTURE_DIR="' + meson.project_source_root() / 'core/tests/data/certificates' + '"',
             '-DGETTEXT_PACKAGE="harbor"', '-ffunction-sections', '-fdata-sections', '-fvisibility=hidden'],
    link_args: ['-Wl,--gc-sections'],
    dependencies: [gtk4_dep, adw_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-host-form-gtk', gtk_runner,
         args: [test_host_form],
         suite: ['linux', 'integration'])
endif

test_store_keyring = executable('test-linux-store-keyring', 'test-store-keyring.c', '../src/hb-dek.c',
    dependencies: [gtk4_dep, secret_dep, harbor_core_dep])
test('linux-store-keyring', test_store_keyring, suite: ['linux', 'unit'])

test_offline_replay = executable('test-linux-offline-replay', 'test-offline-replay.c',
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"', '-ffunction-sections', '-fdata-sections', '-fvisibility=hidden'],
    link_args: ['-Wl,--gc-sections'],
    dependencies: [gtk4_dep, adw_dep, harbor_core_dep])
test('linux-offline-replay', test_offline_replay, suite: ['linux', 'unit'])

test_watch_rules = executable('test-linux-watch-rules', 'test-watch-rules.c',
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"', '-ffunction-sections', '-fdata-sections'],
    link_args: ['-Wl,--gc-sections'],
    dependencies: [gtk4_dep, adw_dep, harbor_core_dep])
test('linux-watch-rules', test_watch_rules, suite: ['linux', 'unit'])

test_terminal_input = executable('test-linux-terminal-input',
    'test-terminal-input.c', '../src/hb-term-theme.c', '../src/hb-icons.c',
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, harbor_core_dep, cc.find_library('m')])
test_share_settings = executable('test-linux-share-settings',
    'test-share-settings.c', '../src/hb-terminal.c', '../src/hb-term-theme.c', '../src/hb-icons.c',
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"', '-ffunction-sections', '-fdata-sections', '-fvisibility=hidden'],
    link_args: ['-Wl,--gc-sections'],
    dependencies: [gtk4_dep, adw_dep, soup_dep, jsonglib_dep, harbor_core_dep, cc.find_library('m')])
test_sessions = executable('test-linux-sessions', 'test-sessions.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"',
             '-DTEST_STYLE_PATH="' + meson.project_source_root() / 'linux/data/style.css' + '"'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
test_desktop_settings = executable('test-linux-desktop-settings', 'test-desktop-settings.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-desktop-settings-gtk', gtk_runner,
         timeout: 60,
         args: [test_desktop_settings],
         suite: ['linux', 'integration'])
endif
if xvfb_run.found()
    test('linux-sessions-gtk', gtk_runner,
         timeout: 60,
         args: [test_sessions],
         suite: ['linux', 'integration'])
endif
if xvfb_run.found()
    test('linux-share-settings-gtk', gtk_runner, args: [test_share_settings],
         suite: ['linux', 'integration'])
    test('linux-terminal-input-gtk', gtk_runner, args: [test_terminal_input],
         suite: ['linux', 'integration'])
    test('linux-terminal-render-2x', gtk_runner,
         args: [test_terminal_input, '-p', '/terminal-render'],
         env: ['GDK_SCALE=2'],
         suite: ['linux', 'integration'])
endif

test_sync_http = executable('test-linux-sync-http', 'test-sync-http.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
test('linux-sync-http', test_sync_http, suite: ['linux', 'integration'])

test_transport = executable('test-linux-transport', 'test-transport.c', '../src/hb-transport.c',
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [soup_dep, crypto_dep, harbor_core_dep])
transport_python = find_program('python3')
test('linux-transport-tls', transport_python,
    args: [files('run-transport-tls.py'), test_transport],
    suite: ['linux', 'integration'], timeout: 120)

test_sync_tls = executable('test-linux-sync-tls', 'test-sync-tls.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
test_share_tls = executable('test-linux-share-tls', 'test-share-tls.c', '../src/hb-transport.c',
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, soup_dep, jsonglib_dep, crypto_dep, harbor_core_dep])
foreach entry : [['sync', test_sync_tls], ['share', test_share_tls]]
    test('linux-' + entry[0] + '-tls', transport_python,
        args: [files('run-transport-tls.py'), entry[1]],
        suite: ['linux', 'integration'], timeout: 120)
endforeach

test_share_lifecycle = executable('test-linux-share-lifecycle', 'test-share-lifecycle.c', '../src/hb-transport.c',
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, soup_dep, jsonglib_dep, crypto_dep, harbor_core_dep])
test('linux-share-lifecycle', test_share_lifecycle,
    suite: ['linux', 'integration'], timeout: 60)

test_share_timers = executable('test-linux-share-timers', 'test-share-timers.c', '../src/hb-transport.c',
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    link_args: ['-Wl,--wrap=hb_now_ms', '-Wl,--wrap=hb_platform_monotonic_ms'],
    dependencies: [gtk4_dep, adw_dep, soup_dep, jsonglib_dep, crypto_dep, harbor_core_dep])
test('linux-share-timers', test_share_timers, suite: ['linux', 'integration'], timeout: 15)

test_share_input = executable('test-linux-share-input', 'test-share-input.c',
    '../src/hb-transport.c', '../src/hb-terminal.c', '../src/hb-term-theme.c',
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, soup_dep, jsonglib_dep, crypto_dep, harbor_core_dep, m_dep])
if xvfb_run.found()
    test('linux-share-input-gtk', gtk_runner, args: [test_share_input],
         suite: ['linux', 'integration'], timeout: 45)
endif

test_share_dialog = executable('test-linux-share-dialog', 'test-share-dialog.c',
    '../src/hb-switch.c', '../src/hb-icons.c',
    c_args: ['-DGETTEXT_PACKAGE="harbor"',
             '-DTEST_STYLE_PATH="' + meson.project_source_root() / 'linux/data/style.css' + '"'],
    dependencies: [gtk4_dep, adw_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-share-dialog-gtk', gtk_runner, args: [test_share_dialog],
         suite: ['linux', 'integration'])
endif

test_share_entry = executable('test-linux-share-entry', 'test-share-entry.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"',
             '-DTEST_STYLE_PATH="' + meson.project_source_root() / 'linux/data/style.css' + '"'],
    link_args: ['-Wl,--wrap=hb_share_service_share_for_session',
                '-Wl,--wrap=hb_share_service_starting',
                '-Wl,--wrap=hb_share_dialog_present',
                '-Wl,--wrap=hb_watch_ui_open',
                '-Wl,--wrap=hb_session_new_ssh'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-share-entry-gtk', gtk_runner,
         timeout: 60,
         args: [test_share_entry],
         suite: ['linux', 'integration'])
endif

test_share_owner = executable('test-linux-share-owner', 'test-share-owner.c',
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-share-owner-gtk', gtk_runner, args: [test_share_owner],
         suite: ['linux', 'integration'])
endif

test_share_view = executable('test-linux-share-view', 'test-share-view.c',
    c_args: ['-DGETTEXT_PACKAGE="harbor"',
             '-DTEST_DATA_DIR="' + meson.project_source_root() / 'linux/data' + '"'],
    dependencies: [gtk4_dep, adw_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-share-view-gtk', gtk_runner, args: [test_share_view],
         suite: ['linux', 'integration'])
endif

test_share_viewer = executable('test-linux-share-viewer', 'test-share-viewer.c',
    '../src/hb-terminal.c', '../src/hb-term-theme.c', '../src/hb-icons.c',
    c_args: ['-DGETTEXT_PACKAGE="harbor"', '-ffunction-sections', '-fdata-sections', '-fvisibility=hidden'],
    link_args: ['-Wl,--gc-sections'],
    dependencies: [gtk4_dep, adw_dep, soup_dep, jsonglib_dep, harbor_core_dep, m_dep])
if xvfb_run.found()
    test('linux-share-viewer-gtk', gtk_runner, args: [test_share_viewer],
         suite: ['linux', 'integration'])
endif

test_share_join = executable('test-linux-share-join', 'test-share-join.c',
    '../src/hb-dialogs.c', '../src/hb-icons.c', '../src/hb-sync.c',
    c_args: ['-DGETTEXT_PACKAGE="harbor"', '-ffunction-sections', '-fdata-sections', '-fvisibility=hidden'],
    link_args: ['-Wl,--gc-sections'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-share-join-gtk', gtk_runner, args: [test_share_join],
         suite: ['linux', 'integration'])
endif

test_sync_credentials = executable('test-linux-sync-credentials', 'test-sync-credentials.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
test('linux-sync-credentials', test_sync_credentials, suite: ['linux', 'integration'])

test_account_errors = executable('test-linux-account-errors', 'test-account-errors.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-account-errors-gtk', gtk_runner, args: [test_account_errors],
         suite: ['linux', 'integration'])
endif

test_sync_server = executable('test-linux-sync-server', 'test-sync-server.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
test('linux-sync-server', test_sync_server, suite: ['linux', 'integration'])

test_account_server = executable('test-linux-account-server', 'test-account-server.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-account-server-gtk', gtk_runner, args: [test_account_server],
         suite: ['linux', 'integration'])
endif

test_account_devices = executable('test-linux-account-devices', 'test-account-devices.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-account-devices-gtk', gtk_runner, args: [test_account_devices],
         suite: ['linux', 'integration'])
endif

test_account_scope = executable('test-linux-account-scope', 'test-account-scope.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-account-scope-gtk', gtk_runner, args: [test_account_scope],
         suite: ['linux', 'integration'])
endif

test_watch_dialog = executable('test-linux-watch-dialog', 'test-watch-dialog.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"',
             '-DTEST_STYLE_PATH="' + meson.project_source_root() / 'linux/data/style.css' + '"'],
    link_args: ['-Wl,--wrap=hb_session_new_ssh', '-Wl,--wrap=hb_session_write',
                '-Wl,--wrap=hb_session_write_guarded'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-watch-dialog-gtk', gtk_runner,
         timeout: 90,
         args: [test_watch_dialog],
         suite: ['linux', 'integration'])
endif

test_snippet_editor = executable('test-linux-snippet-editor', 'test-snippet-editor.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"',
             '-DTEST_STYLE_PATH="' + meson.project_source_root() / 'linux/data/style.css' + '"'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-snippet-editor-gtk', gtk_runner,
         timeout: 60,
         args: [test_snippet_editor],
         suite: ['linux', 'integration'])
endif

test_snippet_send = executable('test-linux-snippet-send', 'test-snippet-send.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"',
             '-DTEST_STYLE_PATH="' + meson.project_source_root() / 'linux/data/style.css' + '"'],
    link_args: ['-Wl,--wrap=hb_session_new_local_vt',
                '-Wl,--wrap=hb_session_paste_guarded',
                '-Wl,--wrap=hb_snippet_vars_checked', '-Wl,--wrap=hb_snippet_render'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-snippet-send-gtk', gtk_runner,
         timeout: 90,
         args: [test_snippet_send],
         suite: ['linux', 'integration'])
endif

test_workspace_lifecycle = executable('test-linux-workspace-lifecycle', 'test-workspace-lifecycle.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    link_args: ['-Wl,--wrap=hb_session_new_local_vt'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-workspace-lifecycle-gtk', gtk_runner,
         timeout: 60,
         args: [test_workspace_lifecycle],
         suite: ['linux', 'integration'])
endif

test_startup_snippet = executable('test-linux-startup-snippet',
    'test-startup-snippet.c', '../../core/tests/sshd_fixture.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-startup-snippet-ssh', gtk_runner,
         timeout: 120,
         args: [test_startup_snippet],
         suite: ['linux', 'integration'])
endif

test_host_startup = executable('test-linux-host-startup', 'test-host-startup.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"',
             '-DTEST_STYLE_PATH="' + meson.project_source_root() / 'linux/data/style.css' + '"'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-host-startup-gtk', gtk_runner,
         timeout: 60,
         args: [test_host_startup],
         suite: ['linux', 'integration'])
endif

test_snippet_history = executable('test-linux-snippet-history', 'test-snippet-history.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    link_args: ['-Wl,--wrap=hb_toast'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-snippet-history-gtk', gtk_runner,
         timeout: 60,
         args: [test_snippet_history],
         suite: ['linux', 'integration'])
endif

test_snippet_files = executable('test-linux-snippet-files', 'test-snippet-files.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    link_args: ['-Wl,--wrap=hb_toast',
                '-Wl,--wrap=gtk_file_dialog_open', '-Wl,--wrap=gtk_file_dialog_open_finish',
                '-Wl,--wrap=gtk_file_dialog_save', '-Wl,--wrap=gtk_file_dialog_save_finish'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-snippet-files-gtk', gtk_runner,
         timeout: 60,
         args: [test_snippet_files],
         suite: ['linux', 'integration'])
endif

test_snippet_list = executable('test-linux-snippet-list', 'test-snippet-list.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    link_args: ['-Wl,--wrap=hb_toast', '-Wl,--wrap=adw_toast_overlay_add_toast'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-snippet-list-gtk', gtk_runner,
         timeout: 60,
         args: [test_snippet_list],
         suite: ['linux', 'integration'])
endif

test_toast_actions = executable('test-linux-toast-actions', 'test-toast-actions.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    link_args: ['-Wl,--wrap=adw_toast_overlay_add_toast'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep])
if xvfb_run.found()
    test('linux-toast-actions-gtk', gtk_runner,
         timeout: 60,
         args: [test_toast_actions],
         suite: ['linux', 'integration'])
endif

test_snippet_activation = executable('test-linux-snippet-activation', 'test-snippet-activation.c',
    link_with: hb_ui,
    include_directories: include_directories('../src'),
    c_args: ['-DGETTEXT_PACKAGE="harbor"'],
    link_args: ['-Wl,--wrap=hb_snippet_send'],
    dependencies: [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep,
                   harbor_core_dep, dependency('x11'), cc.find_library('dl')])
if xvfb_run.found()
    test('linux-snippet-activation-x11', gtk_runner,
         timeout: 60,
         args: [test_snippet_activation],
         suite: ['linux', 'integration'])
endif

gtk4_dep = dependency('gtk4', version: '>=4.10')
adw_dep = dependency('libadwaita-1', version: '>=1.5')
secret_dep = dependency('libsecret-1')
m_dep = cc.find_library('m', required: true)
soup_dep = dependency('libsoup-3.0')
jsonglib_dep = dependency('json-glib-1.0')

gnome = import('gnome')
hb_localedir = get_option('prefix') / get_option('localedir')
hb_res = gnome.compile_resources('hb-resources',
    'data/harbor.gresource.xml',
    source_dir: 'data',
    c_name: 'hb_resources')

hb_ui_sources = files(
    'src/hb-application.c',
    'src/hb-linux-platform.c',
    'src/hb-window.c',
    'src/hb-icons.c',
    'src/hb-switch.c',
    'src/hb-form-editor.c',
    'src/hb-form-row.c',
    'src/hb-store.c',
    'src/hb-dek.c',
    'src/hb-sync.c',
    'src/hb-transport.c',
    'src/hb-share-join.c',
    'src/hb-share.c',
    'src/hb-share-dialog.c',
    'src/hb-share-view.c',
    'src/hb-share-page.c',
    'src/hb-share-owner.c',
    'src/hb-account-view.c',
    'src/hb-vault-page.c',
    'src/hb-hosts-view.c',
    'src/hb-keychain-view.c',
    'src/hb-notify.c',
    'src/hb-tray.c',
    'src/hb-login.c',
    'src/hb-watch-ui.c',
    'src/hb-term-theme.c',
    'src/hb-terminal.c',
    'src/hb-term-page.c',
    'src/hb-ssh-page.c',
    'src/hb-desktop-page.c',
    'src/hb-conn.c',
    'src/hb-persistent.c',
    'src/hb-agent-backend.c',
    'src/hb-ssh-agent.c',
    'src/hb-connect-view.c',
    'src/hb-fs.c',
    'src/hb-sftp-view.c',
    'src/hb-find-bar.c',
    'src/hb-shortcuts.c',
    'src/hb-palette.c',
    'src/hb-session-page.c',
    'src/hb-sessions-view.c',
    'src/hb-workspace.c',
    'src/hb-snippet-send.c',
    'src/hb-snippets-view.c',
    'src/hb-known-view.c',
    'src/hb-logs-view.c',
    'src/hb-settings-view.c',
    'src/hb-dialogs.c',
    'src/hb-host-form.c',
    'src/hb-host-drawer.c',
    'src/hb-host-actions.c',
    'src/hb-forward-mgr.c',
    'src/hb-forward-form.c',
    'src/hb-forward-view.c',
)
hb_ui_args = [
    '-DGETTEXT_PACKAGE="harbor"',
    '-DHB_LOCALEDIR="' + hb_localedir + '"',
    '-DHB_PERSISTENT_DIR="' + get_option('prefix') / get_option('datadir') / 'harbor/PersistentHost' + '"',
]
if have_fido2
    hb_ui_args += '-DHAVE_FIDO2'
endif
hb_ui_deps = [gtk4_dep, adw_dep, secret_dep, soup_dep, jsonglib_dep, m_dep, harbor_core_dep]
hb_ui = static_library('harbor-ui', hb_ui_sources, hb_res,
    include_directories: 'src',
    c_args: hb_ui_args, dependencies: hb_ui_deps)
harbor_exe = executable('harbor', 'src/main.c',
    link_whole: hb_ui,
    include_directories: 'src',
    c_args: hb_ui_args,
    dependencies: hb_ui_deps,
    install: true,
)

install_data('data/dev.harbor.Harbor.desktop',
    install_dir: get_option('datadir') / 'applications')
install_data('data/dev.harbor.Harbor.metainfo.xml',
    install_dir: get_option('datadir') / 'metainfo')

install_subdir('data/icons/hicolor',
    install_dir: get_option('datadir') / 'icons')

if get_option('tests')
    test_dek = executable('test_linux_dek', 'tests/test_dek.c', 'src/hb-dek.c',
        include_directories: include_directories('src'), dependencies: harbor_core_dep)
    test('linux-dek', test_dek)
    test_linux_agent = executable('test_linux_agent','tests/test_agent_backend.c','src/hb-agent-backend.c',
        include_directories:include_directories('src'),
        c_args:'-DAGENT_KEY_FIXTURE="' + meson.project_source_root() / 'core/tests/data/agent/encrypted-ed25519' + '"',
        dependencies:[harbor_core_dep,dependency('gio-2.0')])
    test('linux-agent-backend',test_linux_agent,args:[harbor_agent_askpass],timeout:60)
endif

# The GTK binary and the remote payload have independent libc requirements.
bundle = get_option('persistent_host_bundle')
if bundle != ''
    validator = find_program('../scripts/check-host-components.py')
    run_command(validator, bundle, '--require-linux', check: true)
    install_subdir(bundle, install_dir: get_option('datadir') / 'harbor/PersistentHost', strip_directory: true)
elif get_option('buildtype') in ['release', 'plain']
    error('Linux releases require -Dpersistent_host_bundle=/absolute/path/PersistentHost')
endif

if get_option('tests')
    test_agent_service = executable('test_linux_agent_service', 'tests/test_agent_service.c',
        link_whole: hb_ui, include_directories: 'src', c_args: hb_ui_args, dependencies: hb_ui_deps)
    gtk_runner = find_program('tests/run-gtk.sh')
    subdir('tests')
    test('linux-agent-service', gtk_runner, args: [test_agent_service], timeout: 60)
    foreach name : ['platform']
        gtk_test = executable('test_linux_' + name, 'tests/test-' + name + '.c',
            link_with: hb_ui, include_directories: 'src',
            c_args: hb_ui_args + ['-DTEST_STYLE_PATH="' + meson.current_source_dir() / 'data/style.css' + '"'],
            dependencies: hb_ui_deps)
        test('linux-' + name, gtk_runner, args: [gtk_test], timeout: 60)
    endforeach
endif

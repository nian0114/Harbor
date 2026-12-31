test_rd_dvc = executable('test_rd_dvc', 'test_rd_dvc.c', include_directories: include_directories('../include'))
test('rd-rdp-dvc', test_rd_dvc, args: files('../../docs/api/dvc-v1.txt'), suite: 'core')
if host_machine.system() == 'darwin'
    test_rd_dvc_plugin = executable('test_rd_dvc_plugin', 'test_rd_dvc_plugin.c',
        include_directories: core_priv_inc, dependencies: harbor_core_dep)
    test('rd-rdp-dvc-plugin', test_rd_dvc_plugin, suite: 'core')
endif

test_vault = executable('test_vault', 'test_vault.c',
    include_directories: [include_directories('../src'), include_directories('../third_party/cjson')],
    dependencies: harbor_core_dep,
)
test('vault', test_vault, suite: 'core')

test_vt = executable('test_vt', 'test_vt.c',
    dependencies: harbor_core_dep,
)
test('vt', test_vt, suite: 'core')
test_vt_links = executable('test_vt_links', 'test_vt_links.c', dependencies: harbor_core_dep)
test('vt-links', test_vt_links, suite: 'core')

bench_vt = executable('bench_vt', 'bench_vt.c',
    dependencies: harbor_core_dep,
)
benchmark('vt', bench_vt)

test_pty = executable('test_pty', 'test_pty.c',
    dependencies: harbor_core_dep,
)
test('pty', test_pty, suite: 'core')

test_session = executable('test_session', 'test_session.c',
    dependencies: harbor_core_dep,
)
test('session', test_session, suite: 'core')

test_serial = executable('test_serial', 'test_serial.c', dependencies: harbor_core_dep)
test('serial', test_serial, timeout: 30, suite: 'core')

test_persistent = executable('test_persistent', 'test_persistent.c', dependencies: [harbor_core_dep, zlib_dep])
test('persistent', test_persistent, suite: 'core')

test_persistent_artifacts = executable('test_persistent_artifacts', 'test_persistent_artifacts.c',
    include_directories: [core_priv_inc, cjson_inc], dependencies: harbor_core_dep)
test('persistent-artifacts', test_persistent_artifacts, suite: 'core')

test_ssh = executable('test_ssh', 'test_ssh.c',
    include_directories: include_directories('../src'),
    dependencies: harbor_core_dep,
)
test('ssh-liveness', test_ssh, args: ['--liveness'], suite: 'core')
test('ssh', test_ssh, timeout: 120, suite: 'core')  # macOS 起 sshd fixture 较慢 + 密码重试多轮

test_ssh_os = executable('test_ssh_os', 'test_ssh_os.c',
    include_directories: include_directories('../src'),
)
test('ssh-os', test_ssh_os, suite: 'core')

test_hostio = executable('test_hostio', 'test_hostio.c',
    dependencies: harbor_core_dep,
)
test('hostio', test_hostio, suite: 'core')

test_keys = executable('test_keys', 'test_keys.c',
    dependencies: harbor_core_dep,
)
test('keys', test_keys, timeout: 120, suite: 'core')

test_watch = executable('test_watch', 'test_watch.c',
    c_args: '-DWATCH_SCEN_FILE="' + meson.current_source_dir() / 'data' / 'watch_scenarios.txt' + '"',
    dependencies: harbor_core_dep,
)
test('watch', test_watch, timeout: 60, suite: 'core')

test_knownhosts = executable('test_knownhosts', 'test_knownhosts.c',
    dependencies: harbor_core_dep,
)
test('knownhosts', test_knownhosts, suite: 'core')

test_snippet = executable('test_snippet', 'test_snippet.c',
    dependencies: harbor_core_dep,
)
test('snippet', test_snippet, suite: 'core')

test_snippet_alloc = executable('test_snippet_alloc', 'test_snippet_alloc.c',
    dependencies: harbor_core_dep,
)
test('snippet-alloc', test_snippet_alloc, suite: 'core')

test_sftp = executable('test_sftp', 'test_sftp.c', 'sshd_fixture.c',
    include_directories: include_directories('../src'),
    dependencies: harbor_core_dep,
)
test('sftp', test_sftp, timeout: 240, suite: 'core')  # macOS VM 并行负载下大文件传输较慢

test_sftp_control = executable('test_sftp_control','test_sftp_control.c','sshd_fixture.c',
    dependencies:harbor_core_dep)
test('sftp-control',test_sftp_control,timeout:90, suite: 'core')

test_pf = executable('test_pf', 'test_pf.c', 'sshd_fixture.c',
    include_directories: include_directories('../src'),
    dependencies: harbor_core_dep,
)
test('pf', test_pf, timeout: 180, suite: 'core')

test_rd = executable('test_rd', 'test_rd.c', 'sshd_fixture.c',
    include_directories: include_directories('../src'),
    dependencies: [harbor_core_dep, dependency('libvncserver')],
)
test('rd', test_rd, timeout: 240, suite: 'core')
test_rd_rdp = executable('test_rd_rdp', 'test_rd_rdp.c',
    dependencies: harbor_core_dep,
)
test('rd-rdp', test_rd_rdp, timeout: 120, suite: 'core')
test_rd_rdp_clipboard = executable('test_rd_rdp_clipboard', 'test_rd_rdp_clipboard.c',
    include_directories: [core_priv_inc,cjson_inc],
    dependencies: harbor_core_dep,
)
test('rd-rdp-clipboard', test_rd_rdp_clipboard, suite: 'core')
test_rd_rdp_display = executable('test_rd_rdp_display', 'test_rd_rdp_display.c',
    include_directories: [core_priv_inc,cjson_inc], dependencies: harbor_core_dep)
test('rd-rdp-display', test_rd_rdp_display, suite: 'core')
test_rd_rdp_paint = executable('test_rd_rdp_paint', 'test_rd_rdp_paint.c',
    include_directories:[core_priv_inc,cjson_inc], dependencies:harbor_core_dep)
test('rd-rdp-paint', test_rd_rdp_paint, suite: 'core')
test_rd_rdp_rail=executable('test_rd_rdp_rail','test_rd_rdp_rail.c',
    include_directories:[core_priv_inc,cjson_inc],dependencies:harbor_core_dep)
test('rd-rdp-rail',test_rd_rdp_rail, suite: 'core')
test_rd_rdp_unattended = executable('test_rd_rdp_unattended', 'test_rd_rdp_unattended.c',
    include_directories:[core_priv_inc,cjson_inc], dependencies:harbor_core_dep)
test('rd-rdp-unattended', test_rd_rdp_unattended, suite: 'core')
test_rd_file_offer = executable('test_rd_file_offer', 'test_rd_file_offer.c',
    include_directories:include_directories('../src'), dependencies:harbor_core_dep)
test('rd-file-offer', test_rd_file_offer, suite: 'core')
test_rd_file_receive = executable('test_rd_file_receive', 'test_rd_file_receive.c',
    include_directories:[core_priv_inc,cjson_inc], dependencies:harbor_core_dep)
test('rd-file-receive', test_rd_file_receive, suite: 'core')
rd_file_loopback = executable('rd_file_loopback', 'rd_file_loopback.c',
    include_directories: core_priv_inc, dependencies: harbor_core_dep)
test('rd-rdp-roundtrip', find_program('python3'),
    args: [files('../../scripts/check-rdp-roundtrip.py'), '--loopback', rd_file_loopback], suite: 'core')
test_rd_rdp_files = executable('test_rd_rdp_files', 'test_rd_rdp_files.c',
    include_directories:[core_priv_inc,cjson_inc], dependencies:harbor_core_dep)
test('rd-rdp-files', test_rd_rdp_files, suite: 'core')
test_rd_rdp_receive = executable('test_rd_rdp_receive', 'test_rd_rdp_receive.c',
    include_directories:[core_priv_inc,cjson_inc], dependencies:harbor_core_dep)
test('rd-rdp-receive', test_rd_rdp_receive, suite: 'core')
test_rd_framebuffer = executable('test_rd_framebuffer', 'test_rd_framebuffer.c',
    include_directories: include_directories('../src'),
    dependencies: harbor_core_dep,
)
test('rd-framebuffer', test_rd_framebuffer, suite: 'core')
test_rd_vnc_updates = executable('test_rd_vnc_updates', 'test_rd_vnc_updates.c',
    include_directories: include_directories('../src'),
    dependencies: harbor_core_dep,
)
test('rd-vnc-updates', test_rd_vnc_updates, suite: 'core')
if host_machine.system() == 'darwin'
    test_rd_h264_input = executable('test_rd_h264_input', 'test_rd_h264_input.c',
        dependencies: dependency('appleframeworks', modules: ['CoreVideo']),
    )
    test('rd-h264-input', test_rd_h264_input, suite: 'core')
    test_rd_h264_decode = executable('test_rd_h264_decode', 'test_rd_h264_decode.c',
        dependencies: harbor_core_dep,
    )
    test('rd-h264-decode', test_rd_h264_decode, suite: 'core')
    test('rd-h264-hardware', test_rd_h264_decode, args: '--hardware', suite: 'core')
    test_rd_audio = executable('test_rd_audio', 'test_rd_audio.c',
        include_directories: include_directories('../src'),
        dependencies: harbor_core_dep,
    )
    test('rd-audio', test_rd_audio, suite: 'core')
endif

test_sync = executable('test_sync', 'test_sync.c',
    include_directories: [include_directories('../src'), include_directories('../third_party/cjson')],
    dependencies: harbor_core_dep,
)
test('sync', test_sync, timeout: 300, suite: 'core')

test_share = executable('test_share', 'test_share.c',
    include_directories: [include_directories('../src'), include_directories('../third_party/cjson')],
    dependencies: harbor_core_dep,
)
test('share', test_share, timeout: 180, suite: 'core')

test_backup = executable('test_backup', 'test_backup.c',
    include_directories: [include_directories('../src'), include_directories('../third_party/cjson')],
    dependencies: harbor_core_dep,
)
test('backup', test_backup, timeout: 120, suite: 'core')

test_common = executable('test_common', 'test_common.c',
    dependencies: [harbor_core_dep, thread_dep],
)
test('common', test_common, suite: 'core')

test_certificate = executable('test_certificate', 'test_certificate.c',
    include_directories: include_directories('../src'),
    c_args: '-DCERT_FIXTURE_DIR="' + meson.current_source_dir() / 'data' / 'certificates' + '"',
    dependencies: harbor_core_dep,
)
test('certificate', test_certificate, suite: 'core')

test_fido = executable('test_fido', 'test_fido.c',
    include_directories: include_directories('../src'),
    dependencies: harbor_core_dep,
)
test('fido', test_fido, suite: 'core')

test_recording = executable('test_recording', 'test_recording.c',
    include_directories: core_priv_inc, dependencies: harbor_core_dep)
test('recording', test_recording, timeout:30, suite: 'core')

test_sftp_resume = executable('test_sftp_resume', 'test_sftp_resume.c',
    include_directories: [core_priv_inc, cjson_inc], dependencies: harbor_core_dep)
test('sftp-resume', test_sftp_resume, timeout:60, suite: 'core')

test_sftp_channels = executable('test_sftp_channels', 'test_sftp_channels.c',
    include_directories: [core_priv_inc, cjson_inc], dependencies: harbor_core_dep)
test('sftp-channels', test_sftp_channels, suite: 'core')

test_team = executable('test_team', 'test_team.c',
    include_directories:[core_priv_inc,cjson_inc], dependencies:harbor_core_dep)
test('team',test_team,timeout:30, suite: 'core')

test_persistent_ssh = executable('test_persistent_ssh','test_persistent_ssh.c','sshd_fixture.c',
    dependencies:harbor_core_dep)

if get_option('persistent_host_bundle') != ''
    test('persistent-ssh-install',test_persistent_ssh,args:[get_option('persistent_host_bundle')],timeout:90, suite: 'core')
    test('persistent-ssh-proxyjump',test_persistent_ssh,args:[get_option('persistent_host_bundle'),'--jump'],timeout:90, suite: 'core')
endif

if have_pulse
    pulse_test = executable('test_rd_audio_pulse', 'test_rd_audio_pulse.c',
        c_args: ['-DHAVE_PULSE'], include_directories: core_priv_inc, dependencies: harbor_core_dep)
    test('rd-audio-pulse', pulse_test, suite: 'core')
    test('rd-audio-pulse-server', find_program('python3'),
        args: [files('run-pulse-audio.py'), pulse_test], timeout: 60, suite: 'core')
endif

test('platform-abi', executable('test_platform', 'test_platform.c', dependencies: harbor_core_dep), suite: 'core')
test('client-policy', executable('test_client_policy', 'test_client_policy.c', dependencies: harbor_core_dep), suite: 'core')

test_ssh_randomart = executable('test_ssh_randomart', 'test_ssh_randomart.c',
    include_directories: core_priv_inc, dependencies: harbor_core_dep)
test('ssh-randomart', test_ssh_randomart, suite: 'core')

test_net = executable('test_net', 'test_net.c',
    include_directories: core_priv_inc, dependencies: harbor_core_dep)
test('net', test_net, suite: 'core')

test_offline_input = executable('test_offline_input', 'test_offline_input.c',
    include_directories: core_priv_inc, dependencies: harbor_core_dep)
test('offline-input', test_offline_input, suite: 'core')

test_session_net = executable('test_session_net', 'test_session_net.c',
    include_directories: core_priv_inc, dependencies: harbor_core_dep)
test('session-net', test_session_net, suite: 'core')

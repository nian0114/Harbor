cc = meson.get_compiler('c')

core_inc = include_directories('include')
cjson_inc = include_directories('third_party/cjson')
core_priv_inc = include_directories('src')

# macOS 上所有依赖都是 bootstrap 出的静态 .a —— static:true 让
# pkgconf --static 带上 Requires.private/Libs.private（链接闭包）。
dep_static = host_machine.system() == 'darwin'

# sqlite3/zlib 在 macOS 上是 SDK .tbd（动态），不走 static。
sqlite3_dep = dependency('sqlite3')
zlib_dep = dependency('zlib')
sodium_dep = dependency('libsodium', static: dep_static)
vterm_dep = dependency('vterm', static: dep_static)
ssh2_dep = dependency('libssh2', static: dep_static)
crypto_dep = dependency('libcrypto', static: dep_static)
fido_deps = []
if host_machine.system() == 'darwin'
    fido_deps += dependency('libfido2', static: true)
endif
thread_dep = dependency('threads')
util_dep = cc.find_library('util', required: false)
math_dep = cc.find_library('m', required: true)

# NLS：dgettext 在 glibc/libintl 可用时启用 HB_TR() 翻译（msgid 是中文）。
core_c_args = ['-DHB_CLIENT_CORE']
audio_sources = []
have_pulse = false
if host_machine.system() == 'linux'
    pulse = dependency('libpulse', required: false)
    if pulse.found()
        have_pulse = true
        core_c_args += '-DHAVE_PULSE'
        audio_sources += 'src/rd_audio_pulse.c'
    endif
endif
if host_machine.system() == 'darwin'
    core_c_args += '-DHAVE_FIDO2'
endif
if cc.has_function('dgettext', prefix: '#include <libintl.h>')
    core_c_args += '-DENABLE_NLS'
endif

# FR-07 远程桌面后端（第三方头按 system include，头内 deprecated 成员不算我们告警）
vncclient_dep = dependency('libvncclient', include_type: 'system',
                           static: dep_static)
freerdp_deps = [dependency('freerdp3', include_type: 'system', static: dep_static),
                dependency('freerdp-client3', include_type: 'system',
                           static: dep_static),
                dependency('winpr3', include_type: 'system',
                           static: dep_static)]
if host_machine.system() == 'darwin'
    freerdp_deps += dependency('appleframeworks', modules: ['AudioToolbox', 'Security', 'CoreFoundation'])
endif

if have_pulse
    freerdp_deps += pulse
endif
if cc.has_member('rfbClient', 'GotXCutTextUTF8', prefix: '#include <rfb/rfbclient.h>', dependencies: vncclient_dep) and cc.has_function('SendClientCutTextUTF8', prefix: '#include <rfb/rfbclient.h>', dependencies: vncclient_dep)
    core_c_args += '-DHB_VNC_EXTENDED_CLIPBOARD'
endif

# vendored cJSON：第三方代码，单独 target 关闭警告
cjson_lib = static_library('harbor-cjson',
    'third_party/cjson/cJSON.c',
    c_args: ['-w'],
    include_directories: cjson_inc,
)

harbor_core_lib = static_library('harbor-core',
    'src/common.c',
    'src/platform.c',
    'src/net.c',
    'src/client_policy.c',
    'src/agent_askpass.c',
    'src/obj.c',
    'src/vault.c',
    'src/vt.c',
    'src/pty.c',
    'src/session.c',
    'src/session_result.c',
    'src/offline_input.c',
    'src/serial.c',
    'src/persistent.c',
    'src/recording.c',
    'src/ssh_persistent.c',
    'src/persistent_install.c',
    'src/ssh.c',
    'src/ssh_util.c',
    'src/import_result.c',
    'src/sshcfg.c',
    host_machine.system() == 'windows' ? ['src/sshcfg_win.c'] : [],
    'src/hostio.c',
    'src/keys.c',
    'src/fido.c',
    'src/watch.c',
    'src/knownhosts.c',
    'src/snippet.c',
    'src/sftp.c',
    'src/sftp_fs.c',
    'src/pf.c',
    'src/rd.c',
    'src/rd_file_offer.c',
    'src/rd_file_receive.c',
    'src/rd_clip_receive.c',
    'src/rd_rail.c',
    'src/rd_vnc.c',
    'src/rd_rdp.c',
    'src/rd_audio.c',
    audio_sources,
    'src/sync.c',
    'src/team.c',
    'src/team_wire.c',
    'src/backup.c',
    'src/share.c',
    'src/bip39_words.c',
    include_directories: [core_inc, cjson_inc, core_priv_inc],
    c_args: core_c_args,
    link_whole: cjson_lib,
    dependencies: [sqlite3_dep, zlib_dep, sodium_dep, vterm_dep, ssh2_dep, crypto_dep,
                   thread_dep, util_dep, math_dep, vncclient_dep] + freerdp_deps + fido_deps,
)

harbor_core_dep = declare_dependency(
    link_with: harbor_core_lib,
    include_directories: core_inc,
    dependencies: [sqlite3_dep, zlib_dep, sodium_dep, vterm_dep, ssh2_dep, crypto_dep,
                   thread_dep, util_dep, math_dep, vncclient_dep] + freerdp_deps + fido_deps,
)

if get_option('tests')
    subdir('tests')
endif

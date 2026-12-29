# the window reads its settings, so the tests need the schema compiled
schema = configure_file(
    input: meson.project_source_root() / 'data' / 'gschema.xml',
    output: meson.project_name() + '.gschema.xml',
    copy: true
)
compiled_schema = custom_target(
    'test-schema',
    output: 'gschemas.compiled',
    depend_files: meson.project_source_root() / 'data' / 'gschema.xml',
    command: [find_program('glib-compile-schemas'), '--targetdir=@OUTDIR@', meson.current_build_dir()],
    build_by_default: true
)

# only the Orbylis edition signs in through the Orbylis account
platform_tests = get_option('platform') == 'orbylis' ? files('test-orbylis-account.vala') : []

test_exe = executable(
    'test-mauborgne',
    'main.vala',
    'support.vala',
    'mock-secrets.vala',
    'test-otp.vala',
    'test-aegis.vala',
    'test-qr.vala',
    'test-library.vala',
    'test-cloud.vala',
    'test-cloud-service.vala',
    'test-items.vala',
    'test-vault.vala',
    'test-opaque.vala',
    'test-ui.vala',
    'test-window.vala',
    'test-credentials.vala',
    'test-credentials-bus.vala',
    'mock-trust.vala',
    platform_tests,
    icon_res,
    config_file,
    mauborgne_app_sources,
    mauborgne_sources,
    dependencies: mauborgne_deps + [dependency('gio-unix-2.0')],
    install: false
)

# Each suite is a GLib test path; run a single one with `meson test otp`
foreach suite : ['otp', 'aegis', 'qr', 'library', 'cloud', 'items', 'vault', 'credentials', 'ui']
    test(suite, test_exe,
        args: ['-p', '/' + suite],
        # no input method daemon and no accessibility bus are needed (or present) on a headless builder
        env: {
            'MAURBORGNE_TEST': '1',
            'GTK_IM_MODULE': 'gtk-im-context-simple',
            'GTK_A11Y': 'none',
            # the keyring is the tests' mock, never the user's
            'SECRET_BACKEND': 'service',
            'GSETTINGS_BACKEND': 'memory',
            'GSETTINGS_SCHEMA_DIR': meson.current_build_dir(),
            'GIO_USE_PROXY_RESOLVER': 'dummy',
            # Broadway has no GL
            'WEBKIT_DISABLE_COMPOSITING_MODE': '1'
        },
        timeout: 120
    )
endforeach

install_data('brand_mapping.ini')

# the API other apps use: D-Bus starts the app for it
service_config = configuration_data()
service_config.set('exec', get_option('prefix') / get_option('bindir') / meson.project_name())
configure_file(
    input: 'io.github.jhaygood86.mauborgne.Credentials.service.in',
    output: 'io.github.jhaygood86.mauborgne.Credentials.service',
    configuration: service_config,
    install: true,
    install_dir: get_option('datadir') / 'dbus-1' / 'services'
)
install_data(
    'io.github.jhaygood86.mauborgne.Credentials1.xml',
    install_dir: get_option('datadir') / 'dbus-1' / 'interfaces'
)

icon_sizes = ['16','24','32','48','64','128']

foreach i : icon_sizes
    install_data(
        join_paths('icons', i + '.svg'),
        install_dir: join_paths(get_option('datadir'), 'icons', 'hicolor', i + 'x' + i, 'apps'),
        rename: meson.project_name() + '.svg'
    )
    install_data(
        join_paths('icons', i + '.svg'),
        install_dir: join_paths(get_option('datadir'), 'icons', 'hicolor', i + 'x' + i + '@2', 'apps'),
        rename: meson.project_name() + '.svg'
    )
endforeach

install_data (
    'gschema.xml',
    install_dir: get_option('datadir') / 'glib-2.0' / 'schemas',
    rename: meson.project_name() + '.gschema.xml'
)

compile_schemas = find_program('glib-compile-schemas', required: false)

if compile_schemas.found()
  test('Validate schema file', compile_schemas,
    args: ['--strict', '--dry-run', meson.current_source_dir()]
  )
endif


i18n.merge_file(
    input: 'io.github.jhaygood86.mauborgne.desktop.in',
    output: 'io.github.jhaygood86.mauborgne.desktop',
    po_dir: join_paths(meson.project_source_root(), 'po'),
    type: 'desktop',
    install: true,
    install_dir: join_paths(get_option('datadir'), 'applications')
)

# each edition has its own listing: screenshot, description and release notes
i18n.merge_file(
    input: get_option('platform') == 'orbylis' ? 'io.github.jhaygood86.mauborgne.orbylis.appdata.xml.in'
                                              : 'io.github.jhaygood86.mauborgne.appdata.xml.in',
    output: 'io.github.jhaygood86.mauborgne.appdata.xml',
    po_dir: join_paths(meson.project_source_root(), 'po'),
    type: 'xml',
    install: true,
    install_dir: join_paths(get_option('datadir'), 'metainfo'),
)

# Orbylis: what this app asks the computer to do for it. Honoured only for the copy signed for the Orbylis remote,
# which reads it from here.
if get_option('platform') == 'orbylis'
    install_data(
        'orbylis-service' / 'policy.ini',
        install_dir: get_option('datadir') / 'orbylis-service'
    )
endif

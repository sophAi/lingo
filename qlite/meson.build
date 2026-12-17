dependencies = [
    dep_gee,
    dep_glib,
]
sources = files(
    'src/column.vala',
    'src/database.vala',
    'src/delete_builder.vala',
    'src/insert_builder.vala',
    'src/query_builder.vala',
    'src/row.vala',
    'src/statement_builder.vala',
    'src/table.vala',
    'src/update_builder.vala',
    'src/upsert_builder.vala',
)
c_args = [
    '-DG_LOG_DOMAIN="qlite"',
]
vala_args = [
    '--vapidir', meson.current_source_dir() / 'vapi',
]

if dep_sqlcipher.found()
    dependencies += [
        dep_gio,
        dep_sqlcipher,
        dep_libsecret,
    ]
    sources += files('src/key_provider.vala')
    c_args += ['-DSQLITE_HAS_CODEC']
    vala_args += ['-D', 'USE_SQLCIPHER']
else
    dependencies += [dep_sqlite3]
endif

lib_qlite = library('qlite', sources, c_args: c_args, vala_args: vala_args, dependencies: dependencies, version: '0.1', install: true, install_dir: [true, true, true], install_rpath: default_install_rpath)
dep_qlite = declare_dependency(link_with: lib_qlite, include_directories: include_directories('.'))

if dep_sqlcipher.found()
    exe_qlite_sqlcipher_test = executable(
        'qlite-sqlcipher-test',
        files('tests/sqlcipher_test.vala'),
        c_args: c_args,
        vala_args: vala_args,
        dependencies: dependencies + dep_qlite,
        install: false,
    )
    test('Tests for qlite SQLCipher', exe_qlite_sqlcipher_test)
endif

install_data('qlite.deps', install_dir: get_option('datadir') / 'vala/vapi', install_tag: 'devel') # TODO: workaround for https://github.com/mesonbuild/meson/issues/9756

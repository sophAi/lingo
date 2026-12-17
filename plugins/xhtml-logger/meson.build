if not get_option('plugin-xhtml-logger').allowed()
    summary('XHTML5/XML chat logger (xhtml-logger)', false, section: 'Plugins')
    subdir_done()
endif

dependencies = [
    dep_dino,
    dep_gdk_pixbuf,
    dep_gee,
    dep_gio,
    dep_glib,
    dep_gmodule,
    dep_qlite,
    dep_xmpp_vala,
]

sources = files(
    'src/plugin.vala',
    'src/register_plugin.vala',
    'src/xhtml_writer.vala',
)

lib_xhtml_logger = shared_library(
    'xhtml-logger',
    sources,
    name_prefix: '',
    dependencies: dependencies,
    install: true,
    install_dir: get_option('libdir') / get_option('plugindir'),
    install_rpath: default_install_rpath,
)
dep_xhtml_logger = declare_dependency(link_with: lib_xhtml_logger, include_directories: include_directories('.'))
summary('XHTML5/XML chat logger (xhtml-logger)', dep_xhtml_logger, section: 'Plugins')

exe_xhtml_logger_test = executable(
    'xhtml-logger-test',
    files(
        'src/xhtml_writer.vala',
        'tests/writer_test.vala',
    ),
    dependencies: [dep_glib, dep_gio],
    install: false,
)
test('Tests for xhtml-logger', exe_xhtml_logger_test)

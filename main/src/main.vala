using Dino.Entities;
using Dino.Ui;

extern const string GETTEXT_PACKAGE;
extern const string LOCALE_INSTALL_DIR;

namespace Dino {

private string? resolve_restart_executable(string? argv0, string startup_cwd) {
    try {
        string exe_path = FileUtils.read_link("/proc/self/exe");
        if (exe_path.has_suffix(" (deleted)")) {
            exe_path = exe_path.substring(0, exe_path.length - " (deleted)".length);
        }
        if (exe_path.length > 0 && FileUtils.test(exe_path, FileTest.IS_EXECUTABLE) && !FileUtils.test(exe_path, FileTest.IS_DIR)) {
            return exe_path;
        }
    } catch (FileError e) {
        debug("Failed reading /proc/self/exe: %s", e.message);
    }

    if (argv0 != null && argv0.strip().length > 0) {
        string candidate = argv0.strip();
        if (candidate.contains(Path.DIR_SEPARATOR_S)) {
            string resolved = Path.is_absolute(candidate) ? candidate : Path.build_filename(startup_cwd, candidate);
            if (FileUtils.test(resolved, FileTest.IS_EXECUTABLE) && !FileUtils.test(resolved, FileTest.IS_DIR)) {
                return resolved;
            }
        } else {
            string? found = Environment.find_program_in_path(candidate);
            if (found != null && FileUtils.test(found, FileTest.IS_EXECUTABLE) && !FileUtils.test(found, FileTest.IS_DIR)) {
                return found;
            }
        }
    }

    return Environment.find_program_in_path("lingo");
}

private void mark_extra_fds_cloexec() {
    try {
        Dir? fd_dir = Dir.open("/proc/self/fd", 0);
        if (fd_dir == null) return;
        string? entry;
        while ((entry = fd_dir.read_name()) != null) {
            int fd = int.parse(entry);
            if (fd >= 3) {
                Posix.fcntl(fd, Posix.F_SETFD, Posix.FD_CLOEXEC);
            }
        }
    } catch (FileError e) {
        debug("Failed enumerating /proc/self/fd: %s", e.message);
    }
}

void main(string[] args) {

    try{
        string startup_cwd = Environment.get_current_dir();
        string? exec_path = args.length > 0 ? args[0] : null;
        SearchPathGenerator search_path_generator = new SearchPathGenerator(exec_path);
        Intl.textdomain(GETTEXT_PACKAGE);
        internationalize(GETTEXT_PACKAGE, search_path_generator.get_locale_path(GETTEXT_PACKAGE, LOCALE_INSTALL_DIR));

        string? profile = null;
        for (int i = 1; i < args.length; i++) {
            if (args[i] == "--") {
                break;
            }
            if (args[i].has_prefix("--profile=")) {
                profile = args[i].substring("--profile=".length);
            } else if (args[i] == "--profile" && i + 1 < args.length) {
                profile = args[i + 1];
                i++;
            }
        }
        Dino.set_profile(profile);

        Gtk.init();
        Dino.Ui.Application? app = new Dino.Ui.Application() { search_path_generator=search_path_generator };
        Plugins.Loader loader = new Plugins.Loader(app);
        loader.load_all();

        app.run(args);
        bool should_restart = app.restart_requested;
        loader.shutdown();
        app = null;

        if (should_restart) {
            string? target_exe = resolve_restart_executable(exec_path, startup_cwd);
            if (target_exe != null) {
                Environment.set_variable("LINGO_FORCE_SHOW_BUDDY_LIST", "1", true);
                string[] restart_argv;
                if (profile != null && profile.strip().length > 0) {
                    restart_argv = { target_exe, @"--profile=$(profile.strip())" };
                } else {
                    restart_argv = { target_exe };
                }
                mark_extra_fds_cloexec();
                Posix.execv(target_exe, restart_argv);
                warning("Failed to restart Lingo via execv(%s): %s", target_exe, strerror(errno));
            } else {
                warning("Could not resolve executable path to restart Lingo");
            }
        }
    } catch (Error e) {
        warning(@"Fatal error: $(e.message)");
    }
}

}

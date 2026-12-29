using Dino.Entities;
using Dino.Ui;

extern const string GETTEXT_PACKAGE;
extern const string LOCALE_INSTALL_DIR;

namespace Dino {

[CCode (cname = "flock", cheader_filename = "sys/file.h")]
private extern int sys_flock(int fd, int operation);
[CCode (cname = "LOCK_EX", cheader_filename = "sys/file.h")]
private extern const int SYS_LOCK_EX;
[CCode (cname = "LOCK_NB", cheader_filename = "sys/file.h")]
private extern const int SYS_LOCK_NB;
[CCode (cname = "LOCK_UN", cheader_filename = "sys/file.h")]
private extern const int SYS_LOCK_UN;

private bool should_skip_profile_lock(string[] args) {
    for (int i = 1; i < args.length; i++) {
        string arg = args[i];
        if (arg == "--") {
            break;
        }
        if (arg == "--version" || arg == "-h" || arg == "--help" || arg == "--help-all" || arg.has_prefix("--help-")) {
            return true;
        }
    }
    return false;
}

private bool acquire_profile_lock(string storage_dir, out int lock_fd, out string? holder_pid) {
    lock_fd = -1;
    holder_pid = null;

    if (DirUtils.create_with_parents(storage_dir, 0700) == -1) {
        return true;
    }

    string lock_path = Path.build_filename(storage_dir, ".instance.lock");
    int fd = Posix.open(lock_path, Posix.O_CREAT | Posix.O_RDWR | Posix.O_CLOEXEC, 0600);
    if (fd < 0) {
        warning("Could not open profile lock file '%s': %s", lock_path, strerror(errno));
        return true;
    }

    if (sys_flock(fd, SYS_LOCK_EX | SYS_LOCK_NB) == 0) {
        Posix.ftruncate(fd, 0);
        Posix.lseek(fd, 0, Posix.SEEK_SET);
        string pid_text = @"$((int) Posix.getpid())\n";
        Posix.write(fd, pid_text.data, pid_text.data.length);
        lock_fd = fd;
        return true;
    }

    uint8[] buf = new uint8[64];
    Posix.lseek(fd, 0, Posix.SEEK_SET);
    ssize_t n = Posix.read(fd, buf, buf.length - 1);
    if (n > 0) {
        buf[n] = 0;
        string raw = ((string) buf).strip();
        if (raw.length > 0) {
            holder_pid = raw;
        }
    }
    Posix.close(fd);
    return false;
}

private void release_profile_lock(ref int lock_fd) {
    if (lock_fd >= 0) {
        sys_flock(lock_fd, SYS_LOCK_UN);
        Posix.close(lock_fd);
        lock_fd = -1;
    }
}

private bool try_forward_to_running_instance(string[] args) {
    try {
        var probe_app = new GLib.Application(Dino.get_application_id(), ApplicationFlags.HANDLES_OPEN);
        if (probe_app.register(null) && probe_app.get_is_remote()) {
            bool opened_uri = false;
            for (int i = 1; i < args.length; i++) {
                if (args[i] == "--") break;
                if (args[i].has_prefix("xmpp:")) {
                    probe_app.open({ File.new_for_uri(args[i]) }, "");
                    opened_uri = true;
                }
            }
            if (!opened_uri) {
                probe_app.activate();
            }
            return true;
        }
    } catch (Error e) {
        debug("Failed forwarding to running instance: %s", e.message);
    }
    return false;
}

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

    int profile_lock_fd = -1;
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

        if (!should_skip_profile_lock(args)) {
            string storage_dir = Dino.get_storage_dir();
            string? holder_pid = null;
            if (!acquire_profile_lock(storage_dir, out profile_lock_fd, out holder_pid)) {
                if (try_forward_to_running_instance(args)) {
                    return;
                }
                string profile_label = (profile != null && profile.strip().length > 0) ? profile.strip() : "default";
                if (holder_pid != null) {
                    stderr.printf("Lingo profile '%s' (%s) is already running (PID %s).\n", profile_label, storage_dir, holder_pid);
                } else {
                    stderr.printf("Lingo profile '%s' (%s) is already running.\n", profile_label, storage_dir);
                }
                stderr.printf("Refusing to start a second instance to prevent SQLite locking and OMEMO session corruption.\n");
                Process.exit(1);
            }
        }

        Gtk.init();
        Dino.Ui.Application? app = new Dino.Ui.Application() { search_path_generator=search_path_generator };
        Plugins.Loader loader = new Plugins.Loader(app);
        loader.load_all();

        app.run(args);
        bool should_restart = app.restart_requested;
        loader.shutdown();
        app = null;
        release_profile_lock(ref profile_lock_fd);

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
        release_profile_lock(ref profile_lock_fd);
        warning(@"Fatal error: $(e.message)");
    }
}

}

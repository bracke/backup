#!/usr/bin/python3
"""Desktop controller for an existing backup sync watcher. Sync uses the CLI's configured credentials."""
import argparse
import json
import stat
import sys
import tempfile
import os
from pathlib import Path
import shutil
import subprocess
from concurrent.futures import ThreadPoolExecutor

FIELDS = (
    ("session", "Encrypted session"), ("local", "Local folder"),
    ("remote", "My Files folder"), ("ignore", "Ignore file (optional)"),
)
OPTIONS = (
    ("--two-way", "Two-way sync"), ("--queue-offline", "Queue offline"),
    ("--detect-renames", "Detect renames"), ("--propagate-deletes", "Propagate deletions"),
    ("--remote-resume", "Resume transfers"), ("--notify", "Notify"),
)
POLICIES = (("report", "Stop and report"), ("--keep-both", "Keep both"),
                     ("--prefer-local", "Prefer local"), ("--prefer-remote", "Prefer remote"))


def unsafe(info):
    if os.name == "nt":
        # Windows access is inherited from the user-selected private state directory.
        return bool(info.st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT)
    return info.st_uid != os.getuid() or info.st_mode & 0o077


def run_command(args, preview):
    try:
        # Drain long runs without keeping an unlimited transcript in memory.
        with subprocess.Popen(args + (["--dry-run"] if preview else []), stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as proc:
            output = b""
            clipped = False
            while chunk := proc.stdout.read(65536):
                output += chunk
                if len(output) > 262144:
                    clipped = True
                    output = output[-262144:]
            success = proc.wait() == 0
        text = ("Earlier output omitted.\n" if clipped else "") + output.decode(errors="replace")
    except OSError as exc:
        text, success = str(exc), False
    return success, text


class Settings:
    service_review = None

    def service_input(self):
        values = self.settings()
        def answer(flag):
            return "y" if flag in values["flags"] else "n"
        answers = [values["session"], values["local"], str(self.state), values["remote"],
                   answer("--two-way"), answer("--queue-offline"), answer("--detect-renames"),
                   answer("--propagate-deletes"), answer("--remote-resume"), answer("--notify"),
                   values["ignore"], values["policy"].removeprefix("--")]
        if any(any(ord(c) < 32 for c in answer) for answer in answers):
            raise ValueError("Control characters are not allowed in service paths.")
        return "\n".join(answers) + "\n"

    def service_command(self, command, answers):
        result = subprocess.run([self.program, "--sync-service", command, "--advanced"], input=answers.encode(),
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
        text = result.stdout.decode(errors="replace")
        if result.returncode:
            raise ValueError(text or "Service command failed. Check service status before retrying.")
        return text

    def service(self, install):
        if self.running:
            return
        previous = self.service_review
        self.invalidate()
        try:
            answers = self.service_input()
            preview = self.service_command("preview", answers)
            self.log("Background sync every five minutes.\n" + preview)
            self.service_review = (answers, preview)
            if install:
                if previous != self.service_review:
                    self.log("Review the current service configuration before installing.\n" + preview)
                    return
                detail = "Enable sync every five minutes?"
                if "--propagate-deletes" in preview:
                    detail += " Deletion propagation is enabled. Confirm your local mount is connected."
                if sys.platform == "darwin":
                    detail += " Sync will start immediately."
                if self.confirm_service(detail):
                    self.invalidate()
                    self.log(self.service_command("setup", answers))
        except subprocess.TimeoutExpired:
            self.log("Service command timed out. Check service status before retrying.")
        except (ValueError, OSError) as exc:
            self.log(str(exc))

    def private_state(self):
        info = self.state.lstat()
        if not stat.S_ISDIR(info.st_mode) or unsafe(info):
            raise ValueError("Choose a private state directory owned by your account (mode 0700).")

    def settings(self):
        self.private_state()
        values, flags, policy = self.read_form()
        for key in ("local", "session", "ignore"):
            if key == "ignore" and not values[key]:
                continue
            path = Path(values[key])
            if not path.is_absolute() or path.is_symlink() or not (
                    path.is_dir() if key == "local" else path.is_file()):
                raise ValueError("Choose an existing absolute path for " + key)
        remote = values["remote"]
        if (any(part in ("", ".", "..") for part in remote.split("/")) or remote.startswith("protondrive:")
                or "\\" in remote or any(ord(char) < 32 for char in remote)):
            raise ValueError("Enter a folder relative to My Files, for example Documents/Projects.")
        if policy not in dict(POLICIES) or any(flag not in dict(OPTIONS) for flag in flags):
            raise ValueError("Invalid sync options.")
        if "--propagate-deletes" in flags and "--two-way" not in flags:
            raise ValueError("Deletion propagation requires two-way sync.")
        if policy in ("--prefer-remote", "--keep-both") and "--two-way" not in flags:
            raise ValueError("This conflict policy requires two-way sync.")
        return dict(values, flags=flags, policy=policy)

    def save(self, *_):
        try:
            values = self.settings()
            temp = None
            try:
                with tempfile.NamedTemporaryFile(mode="w", dir=self.state, delete=False) as stream:
                    temp = stream.name
                    json.dump(values, stream)
                os.replace(temp, self.profile)
            finally:
                if temp and os.path.exists(temp):
                    os.unlink(temp)
            self.log("Saved desktop settings. This does not reconfigure a background watcher.")
            self.invalidate()
        except (ValueError, OSError) as exc:
            self.log(str(exc))

    def load(self):
        try:
            self.private_state()
            if not os.path.lexists(self.profile):
                return
            info = self.profile.lstat()
            if (not stat.S_ISREG(info.st_mode) or info.st_size > 65536 or
                    unsafe(info)):
                raise ValueError("Cannot load an unsafe desktop settings file.")
            values = json.loads(self.profile.read_text())
            if (not isinstance(values, dict) or not isinstance(values.get("flags"), list) or
                    any(not isinstance(values.get(k), str) for k in self.fields) or
                    not isinstance(values.get("policy"), str)):
                raise ValueError("Invalid desktop settings.")
            if (values["policy"] not in dict(POLICIES) or
                    any(not isinstance(flag, str) or flag not in dict(OPTIONS) for flag in values["flags"])):
                raise ValueError("Unknown desktop setting.")
            self.fill_form(values)
        except (ValueError, OSError, RecursionError) as exc:
            self.log(str(exc))

    def arguments(self):
        values = self.settings()
        args = [self.program, "--sync-tree", "--native", values["session"], "--remote",
                "protondrive://my-files/" + values["remote"], values["local"], str(self.state)]
        args.extend(values["flags"])
        if values["ignore"]:
            args.extend(["--sync-ignore", values["ignore"]])
        if values["policy"] != "report":
            args.append(values["policy"])
        return args


class Desktop(Settings):
    def read_form(self):
        return ({name: field.get_text() for name, field in self.fields.items()},
                [flag for flag, option in self.options.items() if option.get_active()],
                self.policy.get_active_id())

    def fill_form(self, values):
        for key, entry in self.fields.items():
            entry.set_text(values[key])
        for flag, option in self.options.items():
            option.set_active(flag in values["flags"])
        self.direction_changed(self.options["--two-way"])
        self.policy.set_active_id(values["policy"])

    def __init__(self, program, state):
        self.program = program
        self.state = state
        self.worker = ThreadPoolExecutor(max_workers=2)
        self.running = False
        self.reviewed = None
        self.busy = False
        self.window = Gtk.Window(title="Proton Drive sync")
        self.window.set_default_size(670, 650)
        self.window.connect("delete-event", lambda *_: self.running)
        self.window.connect("destroy", lambda *_: Gtk.main_quit())
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14, margin=20)
        self.window.add(box)
        self.heading = Gtk.Label(xalign=0)
        self.status = Gtk.Label(xalign=0, selectable=True, wrap=True)
        self.message = Gtk.Label(xalign=0, selectable=True, wrap=True)
        box.add(self.heading)
        box.add(Gtk.Label(label=str(state), xalign=0, selectable=True, wrap=True))
        box.add(self.status)
        self.actions = Gtk.Box(spacing=8)
        box.add(self.actions)
        self.menu = Gtk.Menu()
        self.indicator = None
        self.menu_item("Show dashboard", lambda *_: self.window.present())
        self.pause = self.action("Pause", "--sync-pause")
        self.resume = self.action("Resume", "--sync-resume")
        self.action("Refresh", "--sync-status")
        box.add(self.message)
        self.build_settings(box)
        self.quit_button = Gtk.Button(label="Quit dashboard")
        self.quit_button.connect("clicked", self.quit_dashboard)
        box.add(self.quit_button)
        if Indicator:
            self.indicator = Indicator.Indicator.new(
                "backup-proton", "folder-sync-symbolic", Indicator.IndicatorCategory.APPLICATION_STATUS)
            self.menu_item("Quit dashboard", self.quit_dashboard)
            self.menu.show_all()
            self.indicator.set_menu(self.menu)
            self.indicator.set_status(Indicator.IndicatorStatus.ACTIVE)
        self.window.show_all()
        self.refresh()
        GLib.timeout_add_seconds(10, self.refresh)

    def confirm_service(self, detail):
        dialog = Gtk.MessageDialog(transient_for=self.window, modal=True,
                                   message_type=Gtk.MessageType.QUESTION,
                                   text="Install and enable background sync for this account?")
        dialog.format_secondary_text(detail)
        dialog.add_buttons("Cancel", Gtk.ResponseType.CANCEL, "Install", Gtk.ResponseType.OK)
        response = dialog.run()
        dialog.destroy()
        return response == Gtk.ResponseType.OK

    def quit_dashboard(self, *_):
        if not self.running:
            self.window.destroy()

    def build_settings(self, box):
        self.profile = self.state / "sync-desktop.json"
        self.form = Gtk.Grid(column_spacing=12, row_spacing=8)
        box.add(self.form)
        self.fields = {}
        for row, (key, title) in enumerate(FIELDS):
            self.form.attach(Gtk.Label(label=title, xalign=0), 0, row, 1, 1)
            entry = Gtk.Entry(hexpand=True)
            self.fields[key] = entry
            self.form.attach(entry, 1, row, 1, 1)
            if key == "remote":
                entry.set_placeholder_text("Documents/Projects")
            else:
                button = Gtk.Button(label="Browse…")
                button.connect("clicked", self.browse, key)
                self.form.attach(button, 2, row, 1, 1)

        self.options = {}
        for i, (flag, title) in enumerate(OPTIONS):
            check = Gtk.CheckButton(label=title)
            self.options[flag] = check
            self.form.attach(check, i % 3, 4 + i // 3, 1, 1)
        self.options["--two-way"].connect("toggled", self.direction_changed)
        self.direction_changed(self.options["--two-way"])
        self.form.attach(Gtk.Label(label="Conflicts", xalign=0), 0, 6, 1, 1)
        self.policy = Gtk.ComboBoxText()
        for value, label in POLICIES:
            self.policy.append(value, label)
        self.policy.set_active(0)
        self.form.attach(self.policy, 1, 6, 1, 1)
        self.commands = Gtk.Box(spacing=8)
        box.add(self.commands)
        for label, fn in (("Save settings", self.save), ("Preview", self.preview), ("Sync once", self.apply)):
            button = Gtk.Button(label=label)
            button.connect("clicked", fn)
            self.commands.add(button)
            if label == "Sync once":
                self.apply_button = button
        for title, install in (("Preview service", False), ("Install service", True)):
            button = Gtk.Button(label=title)
            button.connect("clicked", lambda _, setup=install: self.service(setup))
            self.commands.add(button)
        self.apply_button.set_sensitive(False)
        for field in self.fields.values():
            field.connect("changed", self.invalidate)
        for option in self.options.values():
            option.connect("toggled", self.invalidate)
        self.policy.connect("changed", self.invalidate)
        scroll = Gtk.ScrolledWindow(vexpand=True, min_content_height=120)
        self.output = Gtk.TextView(editable=False, cursor_visible=False, monospace=True,
                                   wrap_mode=Gtk.WrapMode.WORD_CHAR)
        scroll.add(self.output)
        box.pack_start(scroll, True, True, 0)
        self.log("Preview your settings before syncing. Credentials come from the backup environment.")
        self.load()

    def log(self, text):
        self.output.get_buffer().set_text(text)

    def invalidate(self, *_):
        self.service_review = None
        self.reviewed = None
        self.apply_button.set_sensitive(False)

    def direction_changed(self, check):
        deletes = self.options["--propagate-deletes"]
        if not check.get_active():
            deletes.set_active(False)
        deletes.set_sensitive(check.get_active())

    def browse(self, _, key):
        action = Gtk.FileChooserAction.SELECT_FOLDER if key == "local" else Gtk.FileChooserAction.OPEN
        dialog = Gtk.FileChooserDialog(title="Choose " + key, parent=self.window, action=action)
        dialog.add_buttons("Cancel", Gtk.ResponseType.CANCEL, "Choose", Gtk.ResponseType.OK)
        if dialog.run() == Gtk.ResponseType.OK:
            self.fields[key].set_text(dialog.get_filename())
        dialog.destroy()

    def preview(self, *_):
        try:
            self.launch(self.arguments(), True)
        except (ValueError, OSError) as exc:
            self.invalidate()
            self.log(str(exc))

    def apply(self, *_):
        try:
            args = self.arguments()
            if args != self.reviewed:
                raise ValueError("Preview the current settings first.")
            if os.path.lexists(self.state / "sync.paused"):
                raise ValueError("Resume sync before applying changes.")
        except (ValueError, OSError) as exc:
            self.log(str(exc))
            self.invalidate()
            return
        dialog = Gtk.MessageDialog(transient_for=self.window, modal=True,
                                   message_type=Gtk.MessageType.QUESTION, text="Apply sync changes now?")
        detail = "Files may have changed since preview. Backup will check both sides again."
        if "--propagate-deletes" in args:
            detail += " Deletion propagation is enabled. Confirm your local mount is connected."
        dialog.format_secondary_text(detail)
        dialog.add_buttons("Cancel", Gtk.ResponseType.CANCEL, "Sync once", Gtk.ResponseType.OK)
        response = dialog.run()
        dialog.destroy()
        if response == Gtk.ResponseType.OK:
            self.launch(args, False)

    def launch(self, args, preview):
        self.invalidate()
        self.running = True
        self.form.set_sensitive(False)
        self.commands.set_sensitive(False)
        self.quit_button.set_sensitive(False)
        self.log("Checking both sides…" if preview else "Syncing…")
        self.worker.submit(self.run_sync, args, preview)

    def run_sync(self, args, preview):
        success, text = run_command(args, preview)
        GLib.idle_add(self.finish, args, preview, success, text)

    def finish(self, args, preview, success, text):
        self.running = False
        self.form.set_sensitive(True)
        self.commands.set_sensitive(True)
        self.quit_button.set_sensitive(True)
        if success and preview:
            self.reviewed = args
            self.apply_button.set_sensitive(True)
        self.log(("Completed" if success else "Failed") + "\n" + text)
        return False

    def menu_item(self, label, callback):
        item = Gtk.MenuItem(label=label)
        item.connect("activate", callback)
        self.menu.append(item)
        return item

    def action(self, label, command):
        def run(*_):
            self.refresh(command)
        button = Gtk.Button(label=label)
        button.connect("clicked", run)
        self.actions.add(button)
        return button, self.menu_item(label, run)

    def invoke(self, command):
        def execute(flag):
            return subprocess.run([self.program, flag, str(self.state)], timeout=15,
                                  stdin=subprocess.DEVNULL, capture_output=True, text=True)
        error = ""
        status = "No recorded sync result"
        try:
            if command != "--sync-status" and execute(command).returncode:
                error = "Could not change pause state. Check the state directory permissions."
            result = execute("--sync-status")
            if result.returncode == 0:
                status = result.stdout.strip()
        except (OSError, subprocess.SubprocessError, UnicodeError) as exc:
            error = str(exc)
        GLib.idle_add(self.update, status, error)

    def refresh(self, command="--sync-status"):
        if not self.busy:
            self.busy = True
            self.actions.set_sensitive(False)
            self.menu.set_sensitive(False)
            self.worker.submit(self.invoke, command)
        return True

    def update(self, status, error):
        paused = os.path.lexists(self.state / "sync.paused")
        self.heading.set_markup("<big><b>" + ("Sync paused" if paused else "Last sync result") + "</b></big>")
        self.status.set_text(status)
        self.message.set_text(error or "Closing this window leaves the watcher running.")
        for control in self.pause:
            control.set_sensitive(not paused)
        for control in self.resume:
            control.set_sensitive(paused)
        if self.indicator:
            icon = "media-playback-pause" if paused else "folder-sync"
            if error or any(word in status for word in ("Failed", "Conflict", "Queued")):
                icon = "dialog-warning"
            self.indicator.set_icon_full(icon, status)
        self.actions.set_sensitive(True)
        self.menu.set_sensitive(True)
        self.busy = False
        return False


class Portable(Settings):
    def __init__(self, program, state):
        self.program, self.state = program, state
        self.profile = state / "sync-desktop.json"
        self.worker = ThreadPoolExecutor(max_workers=1)
        self.running = False
        self.window = tk.Tk()
        self.window.title("Proton Drive sync")
        self.window.protocol("WM_DELETE_WINDOW", self.close)
        self.window.columnconfigure(0, weight=1)
        self.window.rowconfigure(0, weight=1)
        frame = ttk.Frame(self.window, padding=16)
        frame.grid(sticky="nsew")
        frame.columnconfigure(1, weight=1)
        frame.rowconfigure(9, weight=1)
        self.fields = {}
        for row, (key, title) in enumerate(FIELDS):
            value = self.fields[key] = tk.StringVar()
            ttk.Label(frame, text=title).grid(row=row, column=0, sticky="w")
            ttk.Entry(frame, textvariable=value, width=48).grid(row=row, column=1, sticky="ew", pady=4)
            if key != "remote":
                ttk.Button(frame, text="Browse…", command=lambda k=key: self.browse(k)).grid(row=row, column=2)
        self.options = {}
        for i, (flag, title) in enumerate(OPTIONS):
            value = self.options[flag] = tk.BooleanVar()
            check = ttk.Checkbutton(frame, text=title, variable=value)
            check.grid(row=4 + i // 3, column=i % 3, sticky="w", pady=4)
            if flag == "--propagate-deletes":
                self.deletes = check
        ttk.Label(frame, text="Conflicts").grid(row=6, column=0, sticky="w")
        self.policy = ttk.Combobox(frame, values=[label for _, label in POLICIES], state="readonly")
        self.policy.current(0)
        self.policy.grid(row=6, column=1, sticky="ew")
        self.policy.bind("<<ComboboxSelected>>", self.invalidate)
        ttk.Label(frame, text="Background sync").grid(row=7, column=0, sticky="w")
        for i, title in enumerate(("Preview service", "Install service")):
            ttk.Button(frame, text=title, command=lambda install=bool(i): self.service(install)).grid(
                row=7, column=i + 1, pady=8)
        self.save_button = ttk.Button(frame, text="Save settings", command=self.save)
        self.preview_button = ttk.Button(frame, text="Preview", command=lambda: self.start(True))
        self.apply_button = ttk.Button(frame, text="Sync once", command=lambda: self.start(False))
        for i, button in enumerate((self.save_button, self.preview_button, self.apply_button)):
            button.grid(row=8, column=i, pady=4)
        self.output = tk.Text(frame, width=80, height=14, wrap="word")
        self.output.grid(row=9, columnspan=3, sticky="nsew")
        for value in [*self.fields.values(), *self.options.values()]:
            value.trace_add("write", self.invalidate)
        self.options["--two-way"].trace_add("write", self.direction_changed)
        self.log("Preview changes before syncing. Credentials come from the backup environment.")
        self.load()
        self.direction_changed()
        self.invalidate()

    def confirm_service(self, detail):
        return messagebox.askokcancel("Install background sync?", detail)

    def close(self):
        if not self.running:
            self.window.destroy()

    def direction_changed(self, *_):
        enabled = self.options["--two-way"].get()
        if not enabled:
            self.options["--propagate-deletes"].set(False)
        self.deletes.configure(state="normal" if enabled else "disabled")

    def browse(self, key):
        path = filedialog.askdirectory() if key == "local" else filedialog.askopenfilename()
        if path:
            self.fields[key].set(path)

    def read_form(self):
        return ({key: value.get() for key, value in self.fields.items()},
                [flag for flag, option in self.options.items() if option.get()],
                POLICIES[self.policy.current()][0])

    def fill_form(self, values):
        for key, entry in self.fields.items():
            entry.set(values[key])
        for flag, option in self.options.items():
            option.set(flag in values["flags"])
        self.policy.current(list(dict(POLICIES)).index(values["policy"]))

    def invalidate(self, *_):
        self.service_review = None
        self.reviewed = None
        self.apply_button.configure(state="disabled")

    def log(self, text):
        self.output.configure(state="normal")
        self.output.delete("1.0", "end")
        self.output.insert("end", text)
        self.output.configure(state="disabled")

    def start(self, preview):
        if self.running:
            return
        try:
            args = self.arguments()
            if not preview:
                if args != self.reviewed or os.path.lexists(self.state / "sync.paused"):
                    raise ValueError("Resume sync and preview the current settings first.")
                detail = "Files may have changed since preview. Apply changes now?"
                if "--propagate-deletes" in args:
                    detail += " Deletion propagation is enabled. Confirm your local mount is connected."
                if not messagebox.askokcancel("Proton Drive sync", detail):
                    return
        except (ValueError, OSError) as exc:
            self.invalidate()
            self.log(str(exc))
            return
        self.invalidate()
        self.running = True
        self.save_button.configure(state="disabled")
        self.preview_button.configure(state="disabled")
        self.log("Checking both sides…" if preview else "Syncing…")
        future = self.worker.submit(run_command, args, preview)

        def finish():
            if not future.done():
                self.window.after(100, finish)
                return
            self.running = False
            self.save_button.configure(state="normal")
            self.preview_button.configure(state="normal")
            try:
                success, text = future.result()
                self.log(("Completed" if success else "Failed") + "\n" + text)
                if preview and success and args == self.arguments():
                    self.reviewed = args
                    self.apply_button.configure(state="normal")
            except (OSError, ValueError) as exc:
                self.log(str(exc))

        finish()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tk", action="store_true", help="Use the portable Tk settings window")
    parser.add_argument("state", type=Path)
    parser.add_argument("--program", default="backup")
    args = parser.parse_args()
    program = shutil.which(args.program)
    if not program or args.state.is_symlink() or not args.state.is_dir():
        parser.error("Provide an executable backup program and an existing state directory")
    if args.tk or os.name == "nt" or sys.platform == "darwin":
        import tkinter as tk
        from tkinter import filedialog, messagebox, ttk
        desktop = Portable(os.path.abspath(program), args.state.absolute())
        desktop.window.mainloop()
    else:
        import gi
        gi.require_version("Gtk", "3.0")
        from gi.repository import GLib, Gtk

        try:
            gi.require_version("AyatanaAppIndicator3", "0.1")
            from gi.repository import AyatanaAppIndicator3 as Indicator
        except (ValueError, ImportError):
            Indicator = None
        desktop = Desktop(os.path.abspath(program), args.state.absolute())
        Gtk.main()
    desktop.worker.shutdown()

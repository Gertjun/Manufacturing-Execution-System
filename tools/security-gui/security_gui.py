"""Afzonderlijke native K3-bediening voor een geïsoleerde proefwerkplek."""
import ctypes
import json
import sys
import time
import tkinter as tk
import uuid
from pathlib import Path
from tkinter import messagebox, simpledialog, ttk

import psycopg
from psycopg.types.json import Jsonb


IDLE_SECONDS = 300
MAX_SESSION_SECONDS = 1800

# Veilige opdrachtvormen. Lege facultatieve velden worden JSON null.
COMMANDS = {
    "Rolversie indienen": ("role_submit", (
        ("label", "Rolnaam"), ("domain", "Domein"), ("permissions", "Permissions, komma-gescheiden"),
        ("family_id", "Rolfamilie bij opvolger"), ("previous_id", "Vorige versie bij opvolger"))),
    "Rolversie beoordelen": ("role_decide", (("version_id", "Rolversie-ID"), ("approve", "Besluit (ja/nee)"))),
    "Rolversie uitfaseren": ("role_retire", (("version_id", "Rolversie-ID"),)),
    "Toekenning aanvragen": ("grant_submit", (
        ("version_id", "Rolversie-ID"), ("user_id", "Persoons-ID"), ("area", "Gebied"),
        ("product_id", "Product-ID"), ("equipment", "Middelcode"), ("valid_from", "Geldig vanaf (ISO 8601)"),
        ("valid_until", "Geldig tot (ISO 8601)"), ("replaces", "Te vervangen grant-ID"))),
    "Toekenning beoordelen": ("grant_decide", (("request_id", "Aanvraag-ID"), ("approve", "Besluit (ja/nee)"))),
    "Toekenning intrekken": ("grant_revoke", (("grant_id", "Grant-ID"),)),
}
VIEWS = {
    "Rollen": "versions", "Versieverschillen": "differences", "Permissions": "permissions", "Aanvragen": "requests",
    "Persoonsgrants": "grants", "Audit": "audit",
}


def desktop_available():
    if sys.platform != "win32":
        return False
    user32 = ctypes.windll.user32
    user32.OpenInputDesktop.argtypes = [ctypes.c_uint, ctypes.c_int, ctypes.c_uint]
    user32.OpenInputDesktop.restype = ctypes.c_void_p
    user32.CloseDesktop.argtypes = [ctypes.c_void_p]
    handle = user32.OpenInputDesktop(0, False, 0x0001)
    if not handle:
        return False
    try:
        user32.GetUserObjectInformationW.argtypes = [
            ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p, ctypes.c_uint, ctypes.POINTER(ctypes.c_uint),
        ]
        name = ctypes.create_unicode_buffer(256)
        needed = ctypes.c_uint()
        return bool(user32.GetUserObjectInformationW(handle, 2, name, ctypes.sizeof(name), ctypes.byref(needed))
                    and name.value.casefold() == "default")
    finally:
        user32.CloseDesktop(handle)


def session_expired(now, started, activity):
    return now - started >= MAX_SESSION_SECONDS or now - activity >= IDLE_SECONDS


def connect(settings, username, password):
    host = settings["host"]
    root = Path(settings["ca_file"]).resolve(strict=True)
    if not host or host.startswith("/") or "," in host or not root.is_file():
        raise ValueError("Ongeldig vast beheerendpoint")
    connection = psycopg.connect(
        host=host, port=int(settings["port"]), dbname=settings["database"],
        user=username, password=password, sslmode="verify-full", sslrootcert=str(root),
        gssencmode="disable", connect_timeout=5,
        options="-c statement_timeout=8000 -c lock_timeout=4000",
        autocommit=True,
    )
    try:
        logging_safe = connection.execute(
            "SELECT current_setting('log_parameter_max_length')='0' "
            "AND current_setting('log_parameter_max_length_on_error')='0'"
        ).fetchone()[0]
        if not logging_safe:
            raise ValueError("Database is niet ingericht zonder parameterlogging")
    except (ValueError, psycopg.Error):
        connection.close()
        raise
    return connection



def command_payload(fields):
    payload = {key: value.strip() or None for key, value in fields.items()}
    if "permissions" in payload:
        payload["permissions"] = sorted({item.strip() for item in fields["permissions"].split(",") if item.strip()})
    if "approve" in payload:
        if payload["approve"] not in ("ja", "nee"):
            raise ValueError("Kies ja of nee voor het besluit.")
        payload["approve"] = payload["approve"] == "ja"
    return payload


def version_differences(versions):
    by_id = {row["id"]: row for row in versions}
    differences = []
    for row in versions:
        previous = by_id.get(row["previous_id"])
        old = set(previous["permissions"]) if previous else set()
        current = set(row["permissions"])
        differences.append({
            "Rolversie": row["id"], "Naam": row["label"], "Status": row["state"],
            "Vergeleken met": previous["id"] if previous else "Eerste versie",
            "Toegevoegd": ", ".join(sorted(current - old)) or "—",
            "Verwijderd": ", ".join(sorted(old - current)) or "—",
        })
    return differences


class SecurityWindow:
    def __init__(self, window, settings):
        self.window = window
        self.settings = settings
        self.connection = None
        self.started = self.activity = 0.0
        self.uncertain = None
        self.snapshot = {}
        window.title("MES — Beveiligd rollenbeheer")
        window.geometry("960x680")
        window.minsize(360, 420)
        step = ttk.Frame(window, padding=16)
        step.pack(fill="both", expand=True)
        ttk.Label(step, text="Beveiligd rollenbeheer", font=("TkDefaultFont", 18, "bold")).pack(anchor="w")
        self.status = tk.StringVar(value="Geen persoonlijke verbinding")
        ttk.Label(step, textvariable=self.status, wraplength=680).pack(anchor="w", pady=8)
        controls = ttk.Frame(step)
        controls.pack(anchor="w")
        ttk.Button(controls, text="Aanmelden", command=self.login).grid(row=0, column=0, padx=(0, 8))
        ttk.Button(controls, text="Afmelden", command=self.logout).grid(row=0, column=1, padx=(0, 8))
        ttk.Button(controls, text="Vernieuwen", command=self.refresh).grid(row=0, column=2)
        self.tabs = ttk.Notebook(step)
        self.tabs.pack(fill="both", expand=True, pady=12)
        self.views = {}
        for label, key in VIEWS.items():
            tab = ttk.Frame(self.tabs)
            self.tabs.add(tab, text=label)
            text = tk.Text(tab, wrap="word", state="disabled", padx=12, pady=12)
            bar = ttk.Scrollbar(tab, command=text.yview)
            text.configure(yscrollcommand=bar.set)
            bar.pack(side="right", fill="y")
            text.pack(fill="both", expand=True)
            self.views[key] = text
        self.action = ttk.Combobox(step, state="readonly", values=list(COMMANDS), width=34)
        self.action.current(0)
        self.action.pack(anchor="w")
        ttk.Button(step, text="Opdracht voorbereiden", command=self.prepare).pack(anchor="w", pady=(8, 0))
        window.protocol("WM_DELETE_WINDOW", self.close)
        window.bind_all("<KeyPress>", self.touch, add="+")
        window.bind_all("<ButtonPress>", self.touch, add="+")
        self.tick()

    def touch(self, _event):
        if self.connection is not None:
            now = time.monotonic()
            if session_expired(now, self.started, self.activity) or not desktop_available():
                self.logout()
            else:
                self.activity = now

    def tick(self):
        if self.connection is not None and (
            self.connection.closed or not desktop_available()
            or session_expired(time.monotonic(), self.started, self.activity)
        ):
            self.logout()
        self.window.after(500, self.tick)

    def connected(self):
        if self.connection is not None and not self.connection.closed and desktop_available() and not session_expired(
            time.monotonic(), self.started, self.activity
        ):
            return True
        self.logout()
        return False

    def login(self):
        self.logout()
        if not desktop_available():
            self.status.set("Persoonlijke bediening vereist een ontgrendelde Windows-beheerwerkplek.")
            return
        username = simpledialog.askstring("Aanmelden", "Persoonlijke database-login", parent=self.window)
        if not username:
            return
        password = simpledialog.askstring("Aanmelden", "Persoonlijk databasewachtwoord", show="•", parent=self.window)
        if not password:
            return
        try:
            self.connection = connect(self.settings, username.strip(), password)
            self.started = self.activity = time.monotonic()
            self.refresh()
        except (psycopg.Error, ValueError, OSError):
            self.logout()
            self.status.set("Aanmelding geweigerd. Controleer de persoonlijke verbinding en het certificaat.")
        finally:
            del password

    def render(self):
        for key, widget in self.views.items():
            widget.configure(state="normal")
            widget.delete("1.0", "end")
            rows = version_differences(self.snapshot.get("versions", [])) if key == "differences" else self.snapshot.get(key, [])
            for row in rows:
                widget.insert("end", "\n".join(f"{name}  {value}" for name, value in row.items()) + "\n\n")
            widget.configure(state="disabled")

    def refresh(self):
        if not self.connected():
            return
        try:
            self.snapshot = self.connection.execute("SELECT fabriek.custom_role_channel_overview()").fetchone()[0]
        except psycopg.Error:
            self.logout()
            self.status.set("Persoonlijke gegevens zijn niet beschikbaar.")
            return
        if not self.connected():
            return
        self.render()
        actor = self.snapshot["actor"]
        if self.uncertain is not None:
            previous_actor, command_id = self.uncertain
            if actor != previous_actor:
                self.status.set("Een onbevestigde opdracht vereist de oorspronkelijke persoonlijke sessie.")
                return
            proven = any(item["id"] == command_id for item in self.snapshot["audit"])
            if proven:
                self.uncertain = None
            else:
                self.status.set(f"Verzoek {command_id} onbevestigd. Controleer de audit met Security-beheer.")
                return
        self.status.set(f"Persoonlijk verbonden als {actor}")

    def prepare(self):
        if not self.connected() or self.uncertain is not None:
            return
        operation, fields = COMMANDS[self.action.get()]
        values = {}
        for key, label in (*fields, ("reason", "Reden en referentie")):
            value = simpledialog.askstring(self.action.get(), label, parent=self.window)
            if value is None or not self.connected():
                return
            values[key] = value
        try:
            payload = command_payload(values)
        except ValueError as error:
            messagebox.showwarning("Controleer het besluit", str(error), parent=self.window)
            return
        summary = "\n".join(f"{label}  {values[key] or '—'}" for key, label in (*fields, ("reason", "Reden")))
        if not messagebox.askokcancel("Controleer de opdracht", summary, parent=self.window):
            return
        password = simpledialog.askstring("Persoonlijk bevestigen", "MES-wachtwoord", show="•", parent=self.window)
        if not password or not self.connected():
            return
        command_id = uuid.uuid4()
        try:
            result = self.connection.execute(
                "SELECT fabriek.custom_role_channel_command(%s,%s,%s,%s)",
                (command_id, operation, Jsonb(payload), password),
            ).fetchone()[0]
        except psycopg.Error as error:
            if not error.sqlstate or error.sqlstate.startswith("08"):
                self.uncertain = (self.snapshot["actor"], str(command_id))
                self.logout()
                self.status.set(f"Opdracht {command_id} onbevestigd. Heropen uitsluitend de audit.")
            else:
                self.status.set("Opdracht geweigerd. Controleer de gekozen versie, bevoegdheden en invoer.")
            return
        finally:
            del password
        self.refresh()
        text = {
            "submitted": "Ingediend voor onafhankelijke beoordeling.", "active": "Rolversie geactiveerd.",
            "rejected": "Rolversie afgewezen.", "retired": "Rolversie uitgefaseerd.",
            "decided": "Toekenningsbesluit opgeslagen.", "revoked": "Toekenning ingetrokken.",
            "locked": "Persoonlijke bevestiging tijdelijk geblokkeerd.", "denied": "Persoonlijke bevestiging geweigerd.",
        }
        if self.connection is not None:
            self.status.set(text[result["status"]])

    def logout(self):
        if self.connection is not None:
            self.connection.close()
        self.connection = None
        self.snapshot = {}
        self.render()
        self.status.set("Geen persoonlijke verbinding")

    def close(self):
        self.logout()
        self.window.destroy()


def main():
    if len(sys.argv) != 2:
        raise SystemExit("Gebruik: python security_gui.py <vast beheerendpoint.json>")
    settings = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    window = tk.Tk()
    SecurityWindow(window, settings)
    window.mainloop()


if __name__ == "__main__":
    main()

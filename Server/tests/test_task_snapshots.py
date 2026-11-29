"""Datei-Diffs und Rückgängig (task_snapshots.py, v1.5): Snapshot liegt außerhalb des Arbeitsordners, Rückgängig
schreibt nie aus dem Arbeitsordner hinaus (Symlink-Angriff, manipuliertes Manifest, Altlast `.scoops-snapshot/`).

Nur Temp-Ordner, nie echte Serverdaten.

    cd Server && uv run python tests/test_task_snapshots.py
"""

from __future__ import annotations

import json
import os
import sys
import tempfile
from pathlib import Path

TMP = Path(tempfile.mkdtemp(prefix="aisbot-snap-"))
for k in ("AISBOT_CONFIG", "AISBOT_DATA"):
    os.environ.pop(k, None)
os.environ.update(AISBOT_HOME=str(TMP), AISBOT_OFFLINE="1")
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from aisbot import task_snapshots as ts  # noqa: E402

assert str(ts.SNAP_ROOT).startswith(str(TMP)), "Test darf nie die echten Serverdaten benutzen"
passed = 0


def ok(cond, msg: str) -> None:
    global passed
    if not cond:
        raise AssertionError(msg)
    passed += 1
    print(f"  ✓ {msg}")


def workdir(name: str) -> Path:
    wd = TMP / "tasks" / name
    wd.mkdir(parents=True)
    return wd


print("Ablage und normales Rückgängig")
wd = workdir("t_normal")
(wd / "alt.txt").write_text("eins\n")
(wd / "sub").mkdir()
(wd / "sub" / "b.txt").write_text("b\n")
ts.capture_baseline(wd)
snap = ts._snap_dir(wd)
ok((snap / ts.MANIFEST).exists() and not (wd / ts.SNAP_DIR).exists(), "Snapshot im Datenordner, nicht im Arbeitsordner")
ok(wd.resolve() not in snap.resolve().parents, "Snapshot liegt außerhalb des Arbeitsordners")
(wd / "alt.txt").write_text("zwei\n")
(wd / "sub" / "b.txt").unlink()
(wd / "neu.txt").write_text("neu\n")
ch = ts.compute_changes(wd)
ok(ch["summary"] == {"added": 1, "modified": 1, "deleted": 1}, "Änderungen erkannt")
res = ts.rollback(wd)
ok((wd / "alt.txt").read_text() == "eins\n" and (wd / "sub" / "b.txt").read_text() == "b\n" and not (wd / "neu.txt").exists(),
   "Rückgängig stellt den Ausgangsstand her")
ok(res["restored"] == 2 and res["removed"] == 1 and res["skipped"] == 0, "Zähler stimmen")

print("Symlink-Angriff")
outside = TMP / "aussen"
outside.mkdir()
victim = outside / "opfer.plist"
victim.write_text("original")
wd = workdir("t_symlink")
(wd / "conf.plist").write_text("aus der Aufgabe")
(wd / "dir").mkdir()
(wd / "dir" / "x.txt").write_text("x")
ts.capture_baseline(wd)
# Die (sandboxte) Aufgabe ersetzt die Datei durch einen Symlink nach außen und den Ordner durch einen Ordner-Link
(wd / "conf.plist").unlink()
os.symlink(victim, wd / "conf.plist")
(wd / "dir" / "x.txt").unlink()
(wd / "dir").rmdir()
os.symlink(outside, wd / "dir")
ts.rollback(wd)
ok(victim.read_text() == "original", "Symlink am Ziel wird nicht verfolgt: Datei außerhalb unverändert")
ok(not (wd / "conf.plist").is_symlink() and (wd / "conf.plist").read_text() == "aus der Aufgabe",
   "Symlink durch die gesicherte Datei ersetzt")
ok(not (outside / "x.txt").exists(), "Ordner-Symlink nach außen: nichts außerhalb geschrieben")

print("Manipuliertes Manifest und Altlast im Arbeitsordner")
wd = workdir("t_manifest")
(wd / "a.txt").write_text("a")
ts.capture_baseline(wd)
snap = ts._snap_dir(wd)
evil = TMP / "evil.txt"
(snap / ts.FILES_SUB / "boese").mkdir(parents=True)
(snap / ts.FILES_SUB / "boese" / "x").write_text("pwned")
m = json.loads((snap / ts.MANIFEST).read_text())
m["files"]["../../evil.txt"] = {"size": 5, "sha256": "x", "backed_up": True}
m["files"][str(evil)] = {"size": 5, "sha256": "x", "backed_up": True}
(snap / ts.MANIFEST).write_text(json.dumps(m))
res = ts.rollback(wd)
ok(not evil.exists() and res["skipped"] == 2, "absolute Pfade und `..` im Manifest werden abgelehnt")
ok(ts._safe_rel("a/../b") is None and ts._safe_rel("/etc/x") is None and ts._safe_rel("ok/dat.txt") == "ok/dat.txt",
   "_safe_rel prüft Pfade")
# Eine alte 1.5-Vorabversion legte den Snapshot in den Arbeitsordner – den liest der Server nie mehr
wd = workdir("t_alt")
old = wd / ts.SNAP_DIR
(old / "files").mkdir(parents=True)
(old / "manifest.json").write_text(json.dumps({"files": {"../../evil2.txt": {"backed_up": True}}}))
(old / "files" / "x").write_text("pwned")
ok(ts.compute_changes(wd)["available"] is False, "Manifest im Arbeitsordner wird ignoriert")
try:
    ts.rollback(wd)
    ok(False, "Rückgängig ohne Server-Snapshot muss abbrechen")
except ValueError:
    ok(not (TMP / "evil2.txt").exists(), "Rückgängig ohne Server-Snapshot bricht ab")

print("Aufräumen")
ts.discard(TMP / "tasks" / "t_normal")
ok(not ts._snap_dir(TMP / "tasks" / "t_normal").exists(), "discard löscht den Snapshot")

print(f"\n{passed} Prüfungen bestanden.")

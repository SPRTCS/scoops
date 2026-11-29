"""Datei-Snapshots, Unified-Diffs und Rückgängig für Hintergrund-Aufgaben (v1.5).

Vor dem Start einer Aufgabe sichert `capture_baseline` alle vorhandenen Dateien im Arbeitsordner
(Manifest + Kopien bis 2 MB pro Datei). Nach Abschluss berechnet `compute_changes` alle neu angelegten,
geänderten und gelöschten Dateien samt Unified-Diff. `rollback` stellt den Ausgangszustand sicher wieder her.

Sicherheit: Die Aufgabe läuft in der Sandbox und darf in ihrem Arbeitsordner alles schreiben, der Server nicht.
Darum liegt der Snapshot **außerhalb** des Arbeitsordners im Datenordner des Servers
(`<DATA_DIR>/task-snapshots/<Schlüssel des Arbeitsordners>/`), und `rollback` schreibt nur auf geprüfte relative Pfade
innerhalb des Arbeitsordners: keine absoluten Pfade, kein `..`, kein Ziel oder Elternordner, der per Symlink
hinausführt, Symlinks am Ziel werden nie verfolgt.
"""

from __future__ import annotations

import difflib
import hashlib
import json
import os
import shutil
from pathlib import Path

from fastapi import Depends, HTTPException

from .db import now_iso
from .i18n import tx
from .profile import DATA_DIR

SNAP_ROOT = DATA_DIR / "task-snapshots"
SNAP_DIR = ".scoops-snapshot"  # frühere Ablage im Arbeitsordner (1.5-Vorabversion): nie mehr lesen, nur überspringen
MANIFEST = "manifest.json"
FILES_SUB = "files"
MAX_FILE_BYTES = 2 * 1024 * 1024
MAX_FILES = 500
MAX_DIFF_CHARS = 24_000
SKIP_NAMES = {SNAP_DIR, "AUFTRAG.md", ".DS_Store"}


def _sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _is_text(data: bytes) -> bool:
    if b"\x00" in data[:8192]:
        return False
    try:
        data[:8192].decode("utf-8")
        return True
    except UnicodeDecodeError:
        return False


def _snap_dir(workdir: Path) -> Path:
    """Snapshot-Ordner eines Arbeitsordners im Datenordner des Servers (nicht von der Aufgabe beschreibbar)."""
    key = hashlib.sha256(os.path.realpath(workdir).encode()).hexdigest()[:32]
    return SNAP_ROOT / key


def discard(workdir: Path) -> None:
    """Snapshot löschen (Aufgabe entfernt)."""
    shutil.rmtree(_snap_dir(Path(workdir)), ignore_errors=True)


def _safe_rel(rel: str) -> str | None:
    """Relativer POSIX-Pfad ohne absolute Anteile, `..` oder leere Teile, sonst None."""
    if not isinstance(rel, str) or not rel or "\x00" in rel or rel.startswith("/") or "\\" in rel:
        return None
    parts = rel.split("/")
    if any(x in ("", ".", "..") for x in parts) or parts[0] == SNAP_DIR:
        return None
    return rel


def _inside(base: Path, rel: str) -> Path | None:
    """Ziel `base/rel`, wenn es (aufgelöst, inkl. Symlinks in den Elternordnern) in `base` bleibt, sonst None."""
    base_r = base.resolve()
    dst = base / rel
    parent = dst.parent.resolve()
    if parent != base_r and base_r not in parent.parents:
        return None
    return parent / dst.name


def _write_nofollow(dst: Path, data: bytes) -> None:
    """Schreibt eine reguläre Datei, ohne einem Symlink am Ziel zu folgen (O_NOFOLLOW)."""
    if dst.is_symlink():
        dst.unlink()  # entfernt nur den Link, nie sein Ziel
    fd = os.open(dst, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | getattr(os, "O_NOFOLLOW", 0), 0o644)
    with os.fdopen(fd, "wb") as f:
        f.write(data)


def _iter_files(workdir: Path) -> list[Path]:
    out: list[Path] = []
    if not workdir.is_dir():
        return out
    for root, dirs, files in os.walk(workdir):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_NAMES and not d.startswith(".git"))
        for fname in sorted(files):
            if fname in SKIP_NAMES:
                continue
            p = Path(root) / fname
            if p.is_symlink() or not p.is_file():
                continue
            out.append(p)
            if len(out) >= MAX_FILES:
                return out
    return out


def capture_baseline(workdir: Path) -> dict:
    """Sichert den aktuellen Stand des Arbeitsordners vor dem Start einer Aufgabe."""
    snap = _snap_dir(workdir)
    fdir = snap / FILES_SUB
    if (snap / MANIFEST).exists():
        # Bereits erfasst (z. B. bei Fortsetzen / Nacharbeiten: ursprünglichen Ausgangszustand behalten)
        try:
            return json.loads((snap / MANIFEST).read_text())
        except ValueError:
            pass
    fdir.mkdir(parents=True, exist_ok=True)
    entries: dict[str, dict] = {}
    for p in _iter_files(workdir):
        rel = p.relative_to(workdir).as_posix()
        try:
            size = p.stat().st_size
            if size > MAX_FILE_BYTES:
                entries[rel] = {"size": size, "sha256": None, "backed_up": False}
                continue
            data = p.read_bytes()
            digest = _sha256_bytes(data)
            target = fdir / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            entries[rel] = {"size": size, "sha256": digest, "backed_up": True}
        except OSError:
            continue
    manifest = {"captured_at": now_iso(), "rolled_back_at": None, "files": entries}
    (snap / MANIFEST).write_text(json.dumps(manifest, ensure_ascii=False, indent=2))
    return manifest


def _load_manifest(workdir: Path) -> dict | None:
    mp = _snap_dir(workdir) / MANIFEST
    if not mp.exists():
        return None
    try:
        return json.loads(mp.read_text())
    except (OSError, ValueError):
        return None


def compute_changes(workdir: Path) -> dict:
    """Berechnet alle Dateiänderungen seit `capture_baseline` samt Unified-Diff."""
    manifest = _load_manifest(workdir)
    if manifest is None:
        return {"available": False, "rolled_back_at": None, "changes": [], "summary": {"added": 0, "modified": 0, "deleted": 0}}
    base_files: dict[str, dict] = {r: v for r, v in (manifest.get("files") or {}).items() if _safe_rel(r)}
    fdir = _snap_dir(workdir) / FILES_SUB
    current_paths = {p.relative_to(workdir).as_posix(): p for p in _iter_files(workdir)}

    changes: list[dict] = []
    counts = {"added": 0, "modified": 0, "deleted": 0}

    # Hinzugefügte & geänderte Dateien
    for rel, p in sorted(current_paths.items()):
        try:
            size = p.stat().st_size
            cur_bytes = p.read_bytes() if size <= MAX_FILE_BYTES else None
        except OSError:
            continue
        if rel not in base_files:
            counts["added"] += 1
            diff_text = None
            binary = cur_bytes is None or not _is_text(cur_bytes)
            if cur_bytes is not None and not binary:
                lines = cur_bytes.decode("utf-8", errors="replace").splitlines(keepends=True)
                diff_text = "".join(difflib.unified_diff([], lines, fromfile="/dev/null", tofile=f"b/{rel}"))[:MAX_DIFF_CHARS]
            changes.append({"path": rel, "status": "added", "size": size, "binary": binary, "diff": diff_text})
        else:
            binfo = base_files[rel]
            cur_hash = _sha256_bytes(cur_bytes) if cur_bytes is not None else None
            if cur_hash != binfo.get("sha256") or size != binfo.get("size"):
                counts["modified"] += 1
                diff_text = None
                bp = fdir / rel
                old_bytes = bp.read_bytes() if binfo.get("backed_up") and bp.exists() else None
                binary = (cur_bytes is None or old_bytes is None or not _is_text(cur_bytes) or not _is_text(old_bytes))
                if not binary and old_bytes is not None and cur_bytes is not None:
                    old_lines = old_bytes.decode("utf-8", errors="replace").splitlines(keepends=True)
                    new_lines = cur_bytes.decode("utf-8", errors="replace").splitlines(keepends=True)
                    diff_text = "".join(difflib.unified_diff(old_lines, new_lines, fromfile=f"a/{rel}", tofile=f"b/{rel}"))[:MAX_DIFF_CHARS]
                changes.append({"path": rel, "status": "modified", "size": size, "binary": binary, "diff": diff_text})

    # Gelöschte Dateien
    for rel, binfo in sorted(base_files.items()):
        if rel in current_paths:
            continue
        counts["deleted"] += 1
        bp = fdir / rel
        old_bytes = bp.read_bytes() if binfo.get("backed_up") and bp.exists() else None
        binary = old_bytes is None or not _is_text(old_bytes)
        diff_text = None
        if not binary and old_bytes is not None:
            old_lines = old_bytes.decode("utf-8", errors="replace").splitlines(keepends=True)
            diff_text = "".join(difflib.unified_diff(old_lines, [], fromfile=f"a/{rel}", tofile="/dev/null"))[:MAX_DIFF_CHARS]
        changes.append({"path": rel, "status": "deleted", "size": int(binfo.get("size") or 0), "binary": binary, "diff": diff_text})

    return {
        "available": True,
        "captured_at": manifest.get("captured_at"),
        "rolled_back_at": manifest.get("rolled_back_at"),
        "can_rollback": bool(changes) and not manifest.get("rolled_back_at"),
        "summary": counts,
        "changes": changes,
    }


def rollback(workdir: Path) -> dict:
    """Stellt den gesicherten Ausgangszustand des Arbeitsordners wieder her."""
    manifest = _load_manifest(workdir)
    if manifest is None:
        raise ValueError(tx("Für diese Aufgabe liegt kein Ausgangsstand vor."))
    base_files: dict[str, dict] = manifest.get("files") or {}
    fdir = _snap_dir(workdir) / FILES_SUB
    current_paths = {p.relative_to(workdir).as_posix(): p for p in _iter_files(workdir)}
    removed, restored, skipped = 0, 0, 0

    # Neu angelegte Dateien entfernen
    for rel, p in current_paths.items():
        if rel not in base_files and _inside(workdir, rel) is not None:
            try:
                p.unlink()
                removed += 1
            except OSError:
                pass

    # Geänderte & gelöschte Dateien wiederherstellen
    for rel, binfo in base_files.items():
        if not binfo.get("backed_up"):
            continue
        safe = _safe_rel(rel)
        src = fdir / safe if safe else None
        if not src or src.is_symlink() or not src.is_file():
            skipped += bool(safe is None)
            continue
        dst = _inside(workdir, safe)
        if dst is None:
            skipped += 1
            continue
        try:
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst = _inside(workdir, safe)  # nach mkdir erneut prüfen (Elternordner könnte ein Symlink geworden sein)
            if dst is None or dst.is_dir():
                skipped += 1
                continue
            _write_nofollow(dst, src.read_bytes())
            restored += 1
        except OSError:
            skipped += 1

    manifest["rolled_back_at"] = now_iso()
    (_snap_dir(workdir) / MANIFEST).write_text(json.dumps(manifest, ensure_ascii=False, indent=2))
    return {"ok": True, "removed": removed, "restored": restored, "skipped": skipped,
            "rolled_back_at": manifest["rolled_back_at"]}


def register(app, *, auth, tasks) -> None:
    @app.get("/api/tasks/{task_id}/changes", dependencies=[Depends(auth)])
    def task_changes(task_id: str):
        t = tasks.row(task_id)
        if not t:
            raise HTTPException(404, tx("Aufgabe nicht gefunden"))
        return compute_changes(Path(t["workdir"]))

    @app.post("/api/tasks/{task_id}/rollback", dependencies=[Depends(auth)])
    def task_rollback(task_id: str):
        t = tasks.row(task_id)
        if not t:
            raise HTTPException(404, tx("Aufgabe nicht gefunden"))
        if t["state"] in ("queued", "running", "waiting"):
            raise HTTPException(409, tx("Bitte die laufende Aufgabe zuerst anhalten."))
        try:
            res = rollback(Path(t["workdir"]))
            tasks._emit(task_id)
            return res
        except ValueError as e:
            raise HTTPException(400, str(e)) from None

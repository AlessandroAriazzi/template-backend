#!/usr/bin/env python3
"""Eject: specializza il template a UN cloud provider e rimuove gli altri.

Uso:
    uv run python scripts/select_cloud.py <gcp|aws|azure|local> [--dry-run] [--yes]

Operazione ONE-WAY e distruttiva. `local` viene sempre mantenuto come modalità
dev offline (a meno che il target stesso non sia un cloud diverso: si tiene
target + local). Con target=local si rimuovono i tre cloud.

Come funziona: i blocchi provider-specifici nei file condivisi sono delimitati da
marker sentinella:

    # >>> provider:aws
    ...righe solo-aws...
    # <<< provider:aws

Lo script rimuove i blocchi dei provider non tenuti, poi elimina i marker rimasti
(unwrap) così il codice finale è pulito. File/dir interamente provider-specifici
vengono cancellati per intero. Vedi documentation/README.md.
"""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
from pathlib import Path

ALL_PROVIDERS = ["gcp", "aws", "azure", "local"]
ROOT = Path(__file__).resolve().parent.parent

# File condivisi con marker `>>> provider:X` da strippare/unwrappare.
MARKED_FILES = [
    "src/config/settings.py",
    "src/core/auth/factory.py",
    "src/config/database.py",
    "migrations/env.py",
    "pyproject.toml",
    ".env.example",
    "bitbucket-pipelines.yml",
]

# Moduli auth provider-specifici: provider -> file (cancellato se il provider è strippato).
AUTH_MODULES = {
    "gcp": "src/core/auth/firebase.py",
    "aws": "src/core/auth/cognito.py",
    "azure": "src/core/auth/entra.py",
    "local": "src/core/auth/local.py",
}

# Test provider-specifici (file separati, cancellati per intero).
PROVIDER_TESTS = {
    "aws": "tests/core/auth/test_cognito.py",
    "azure": "tests/core/auth/test_entra.py",
}

# Documenti con tabelle multi-provider: le righe del provider strippato sono rimosse
# per regex (i marker romperebbero il rendering delle tabelle markdown).
DOC_FILES = ["README.md", "CLAUDE.md", "documentation/README.md"]

# Token che identificano una riga-tabella come appartenente a un provider.
DOC_ROW_TOKENS = {
    "gcp": ["`gcp`", "**GCP**", "**Google Cloud**"],
    "aws": ["`aws`", "**AWS**"],
    "azure": ["`azure`", "**Azure**"],
    "local": ["`local`", "**Locale", "**local**"],
}

MARKER_RE = re.compile(r"(>>>|<<<)\s*provider:(\w+)")


def strip_markers(text: str, strip: set[str]) -> str:
    """Rimuove i blocchi dei provider in `strip` e tutti i marker rimasti."""
    out: list[str] = []
    skip_until: str | None = None
    for line in text.splitlines(keepends=True):
        m = MARKER_RE.search(line)
        if skip_until is not None:
            if m and m.group(1) == "<<<" and m.group(2) == skip_until:
                skip_until = None
            continue  # scarta il contenuto del blocco + il marker di chiusura
        if m:
            if m.group(1) == ">>>" and m.group(2) in strip:
                skip_until = m.group(2)  # inizia a scartare il blocco
            # in ogni caso il marker non finisce nell'output (unwrap)
            continue
        out.append(line)
    return "".join(out)


def rewrite_settings(text: str, target: str, kept: list[str]) -> str:
    members = ", ".join(f'"{p}"' for p in ALL_PROVIDERS if p in kept)
    text = re.sub(
        r"CloudProvider\s*=\s*Literal\[[^\]]*\]",
        f"CloudProvider = Literal[{members}]",
        text,
    )
    text = re.sub(
        r'(CLOUD_PROVIDER:\s*CloudProvider\s*=\s*)"[^"]*"',
        rf'\g<1>"{target}"',
        text,
    )
    return text


def rewrite_env_example(text: str, target: str) -> str:
    return re.sub(r"(?m)^CLOUD_PROVIDER=.*$", f"CLOUD_PROVIDER={target}", text)


def strip_doc_rows(text: str, strip: set[str]) -> str:
    tokens = [t for p in strip for t in DOC_ROW_TOKENS[p]]
    out = []
    for line in text.splitlines(keepends=True):
        stripped = line.lstrip()
        if stripped.startswith("|") and any(tok in line for tok in tokens):
            continue  # riga-tabella di un provider strippato
        out.append(line)
    return "".join(out)


def strip_pipeline_cp_comments(text: str, strip: set[str]) -> str:
    out = []
    for line in text.splitlines(keepends=True):
        if any(f"configurations/{p}/bitbucket-pipelines" in line for p in strip):
            continue
        out.append(line)
    return "".join(out)


def main() -> int:
    ap = argparse.ArgumentParser(description="Specializza il template a un cloud provider.")
    ap.add_argument("provider", choices=ALL_PROVIDERS)
    ap.add_argument("--dry-run", action="store_true", help="Stampa il piano senza modificare.")
    ap.add_argument("--yes", action="store_true", help="Non chiedere conferma.")
    args = ap.parse_args()

    target = args.provider
    kept = [target] if target == "local" else [target, "local"]
    strip = set(ALL_PROVIDERS) - set(kept)

    # ── Piano ────────────────────────────────────────────────────────────────
    dirs_to_delete = []
    files_to_delete = []
    for p in sorted(strip):
        dirs_to_delete.append(f"configurations/{p}")
        dirs_to_delete.append(f"documentation/{p}")
        if p in AUTH_MODULES:
            files_to_delete.append(AUTH_MODULES[p])
        if p in PROVIDER_TESTS:
            files_to_delete.append(PROVIDER_TESTS[p])
    # jwks.py serve solo a cognito(aws)+entra(azure): via se nessuno dei due è tenuto.
    if target not in ("aws", "azure"):
        files_to_delete.append("src/core/auth/jwks.py")
    # .gitattributes (export-ignore) è il meccanismo AWS: via se target != aws.
    if target != "aws" and (ROOT / ".gitattributes").exists():
        files_to_delete.append(".gitattributes")

    print(f"== Eject → provider '{target}' (tenuti: {', '.join(kept)}) ==")
    print("\nCartelle da eliminare:")
    for d in dirs_to_delete:
        print(f"  - {d}/")
    print("\nFile da eliminare:")
    for f in files_to_delete:
        print(f"  - {f}")
    print("\nFile da editare (strip blocchi + tabelle):")
    for f in MARKED_FILES + DOC_FILES:
        print(f"  - {f}")
    if target != "local":
        print(f"\nDeploy: configurations/{target}/bitbucket-pipelines.example.yml → bitbucket-pipelines.yml")
    if target == "gcp":
        print("Ignore:  configurations/gcp/.gcloudignore → .gcloudignore")

    if args.dry_run:
        print("\n[dry-run] nessuna modifica applicata.")
        return 0

    if not args.yes:
        print("\nOperazione DISTRUTTIVA e IRREVERSIBILE. Committa prima ciò che vuoi tenere.")
        if input("Procedere? [y/N] ").strip().lower() != "y":
            print("Annullato.")
            return 1

    # ── Esecuzione ───────────────────────────────────────────────────────────
    for d in dirs_to_delete:
        shutil.rmtree(ROOT / d, ignore_errors=True)
    for f in files_to_delete:
        (ROOT / f).unlink(missing_ok=True)

    for rel in MARKED_FILES:
        path = ROOT / rel
        if not path.exists():
            continue
        text = strip_markers(path.read_text(), strip)
        if rel == "src/config/settings.py":
            text = rewrite_settings(text, target, kept)
        elif rel == ".env.example":
            text = rewrite_env_example(text, target)
        elif rel == "bitbucket-pipelines.yml":
            text = strip_pipeline_cp_comments(text, strip)
        path.write_text(text)

    for rel in DOC_FILES:
        path = ROOT / rel
        if path.exists():
            path.write_text(strip_doc_rows(path.read_text(), strip))

    # Deploy pipeline + ignore file
    if target != "local":
        example = ROOT / f"configurations/{target}/bitbucket-pipelines.example.yml"
        if example.exists():
            shutil.copyfile(example, ROOT / "bitbucket-pipelines.yml")
    if target == "gcp":
        gi = ROOT / "configurations/gcp/.gcloudignore"
        if gi.exists():
            shutil.copyfile(gi, ROOT / ".gcloudignore")

    # Normalizza formattazione + rigenera lock (best-effort)
    _run(["uv", "run", "ruff", "format", "src/", "tests/"])
    _run(["uv", "lock"])

    print("\n✓ Eject completato.")
    print("  Rivedi a mano le prose multi-provider in:", ", ".join(DOC_FILES))
    print("  Poi: uv sync  &&  uv run ruff check src/ tests/  &&  uv run mypy src/  &&  uv run pytest")
    return 0


def _run(cmd: list[str]) -> None:
    try:
        subprocess.run(cmd, cwd=ROOT, check=True)
    except (subprocess.CalledProcessError, FileNotFoundError) as e:
        print(f"  (skip: `{' '.join(cmd)}` non eseguito: {e})")


if __name__ == "__main__":
    sys.exit(main())

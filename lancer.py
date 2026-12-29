"""Reproduction des résultats du projet de Rabat et Salé."""

import argparse
import hashlib
import os
import shutil
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

racine = Path(__file__).resolve().parent
scripts = racine / "scripts"
resultats = racine / "results"


def verifier_donnees():
    # Les fichiers du groupe sont conservés avec leurs fins de ligne d'origine.
    lignes = (racine / "MANIFEST.sha256").read_text(encoding="utf-8").splitlines()
    fichiers = {}
    for ligne in lignes:
        empreinte, nom = ligne.split("  ", 1)
        if nom.startswith("data/"):
            fichiers[nom] = empreinte
    if len(fichiers) != 10:
        sys.exit("Vérifier le manifeste des dix fichiers de données.")
    for nom, empreinte in fichiers.items():
        fichier = racine / nom
        if not fichier.is_file() or hashlib.sha256(fichier.read_bytes()).hexdigest() != empreinte:
            sys.exit(f"Fichier absent ou modifié, vérifier {nom}.")


def lancer(source):
    if not shutil.which("Rscript"):
        sys.exit("Rscript est introuvable. Vérifier l'installation de R.")

    # 1. Pilote, archive nationale et points d'intérêt
    if not source:
        verifier_donnees()
    python = [sys.executable, "-B"]
    subprocess.run(python + [scripts / "01_extraction.py"], check=True)
    subprocess.run(python + [scripts / "01b_extraction_archive.py"] + source, check=True)
    if source:
        verifier_donnees()
    subprocess.run(python + [scripts / "01c_extraction_amenites.py"], check=True)

    # 2. On remplace les résultats seulement après vérification des nouveaux calculs.
    with TemporaryDirectory(prefix=".calcul-", dir=racine) as dossier:
        env = dict(os.environ, RS_RESULTATS=dossier)
        subprocess.run(["Rscript", "--vanilla", "scripts/00_lancer.R"],
                       cwd=racine, env=env, check=True)
        fichiers = list(Path(dossier).iterdir())
        n_csv = sum(f.suffix == ".csv" for f in fichiers)
        carte = Path(dossier) / "carte_1.png"
        if n_csv != 15 or len(fichiers) != 16 or not carte.is_file() or any(
                not f.is_file() or not f.stat().st_size for f in fichiers):
            sys.exit("Vérifier les 15 fichiers CSV et la carte.")
        resultats.mkdir(exist_ok=True)
        for f in fichiers:
            f.replace(resultats / f.name)
    print("Les tableaux et la carte sont dans results/.")


if __name__ == "__main__":
    options = argparse.ArgumentParser(description=__doc__)
    choix = options.add_mutually_exclusive_group()
    choix.add_argument("--archive", type=Path, help="Chemin du CSV national de 2024")
    choix.add_argument("--github", action="store_true", help="Relire le CSV archivé sur GitHub")
    args = options.parse_args()
    source = ["--github"] if args.github else []
    if args.archive:
        source = [args.archive.resolve()]
    try:
        lancer(source)
    except subprocess.CalledProcessError as erreur:
        sys.exit(erreur.returncode)
    except OSError as erreur:
        sys.exit(str(erreur))

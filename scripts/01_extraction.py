import csv
import re
import sys
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import urlopen

DATA = Path(__file__).resolve().parents[1] / "data"
URL = "https://www.avito.ma/fr/rabat/appartements-%C3%A0_vendre"


def texte(elements):
    return " ".join(elements[0].text_content().split()) if elements else ""


# Appartements à vendre sur la page de Rabat
def lire_page(contenu: str) -> list:
    from lxml import html

    page = html.fromstring(contenu)
    annonces = {}
    cartes = page.xpath('//a[starts-with(@data-testid,"ad-card-v2-") and contains(@href,"/appartements/")]')
    for carte in cartes:
        lien = re.search(r"_(\d+)\.htm", carte.get("href"))
        if not lien:
            continue

        prix = texte(carte.xpath('.//span[normalize-space(.)="DH"]/preceding-sibling::span[1]'))
        lieu = texte(carte.xpath('.//span[starts-with(normalize-space(.),"il y a ")]/preceding-sibling::span[1]'))
        surface = texte(carte.xpath('.//span[@title="Surface totale"]'))
        ville, _, secteur = lieu.partition(",")
        annonces[lien[1]] = [lien[1], ville.strip(), secteur.strip(),
                             re.sub(r"\D", "", prix), re.sub(r"[^0-9]", "", surface)]

    if not annonces:
        raise ValueError("Aucune annonce sur cette page.")
    return list(annonces.values())


# Les espaces du prix et l'unité m² figurent encore sur les cartes.
def verifier_pilote():
    from pilote_avito import lire_pilote

    cartes = lire_pilote()
    lignes = [[r["id_annonce"], r["ville_carte"], r["secteur_carte"],
               re.sub(r"\D", "", r["prix_carte_dh"]),
               re.sub(r"[^0-9]", "", r["surface_totale_carte"])] for r in cartes]
    with (DATA / "processed" / "pilote.csv").open(encoding="utf-8", newline="") as f:
        lecteur = csv.reader(f)
        next(lecteur)
        if lignes != list(lecteur) or len({r[0] for r in lignes}) != 36:
            raise ValueError("Les cartes et le fichier du pilote ne correspondent pas.")

    complets = [r for r in lignes if r[3] and r[4]]
    n = sum(r[2] not in ("", "Autre secteur") for r in complets)
    print(f"Sur les {len(lignes)} annonces du pilote hors estimation, "
          f"{len(complets)} ont un prix et une surface, dont {n} avec un secteur renseigné.")


if __name__ == "__main__":
    if len(sys.argv) == 1:
        verifier_pilote()
        sys.exit()
    if len(sys.argv) != 2:
        sys.exit("Indiquer une seule page HTML ou lancer le script sans argument.")
    if sys.argv[1] == "--web":
        try:
            with urlopen(URL, timeout=30) as page:
                contenu = page.read().decode("utf-8")
        except HTTPError as erreur:
            sys.exit(f"Avito a renvoyé le code {erreur.code}. La collecte pilote reste dans data/processed/pilote.csv.")
    else:
        contenu = Path(sys.argv[1]).read_text(encoding="utf-8-sig")

    lignes = lire_page(contenu)
    # On garde le pilote initial à part.
    with (DATA / "raw" / "nouvelle_page.csv").open("x", encoding="utf-8", newline="") as fichier:
        writer = csv.writer(fichier)
        writer.writerow(["id_annonce", "ville", "secteur", "prix_dh", "surface_carte_m2"])
        writer.writerows(lignes)
    print(f"Nombre d’annonces distinctes sur la page = {len(lignes)}")

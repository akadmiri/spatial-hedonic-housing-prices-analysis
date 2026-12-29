import csv
import hashlib
import re
import sys
from io import StringIO
from pathlib import Path
from urllib.request import urlopen

DATA = Path(__file__).resolve().parents[1] / "data" / "processed"
URL = (
    "https://raw.githubusercontent.com/itsachrafmansari/moroccan-real-estate-analysis/"
    "0a5eeabc98aab88e4f4548c3ef19510d553f1433/data/raw-fetched-data.csv"
)

EMPREINTE = "3a1a01b6f76e618f87dfda86afcbfb9b5e35babd2c7d200ec896593c4d1bf83f"

# Mentions dans les titres et les descriptions
MOTIFS = {
    "ascenseur": r"(?<!sans )(?<!pas d')(?<!pas d’)(?:assen[cs]eur|asc?en[cs]+eur)|(?<!بدون )مصعد",
    "parking": r"(?<!sans )(?:parking|garage|place de voiture)|مرآب|كراج|باركين",
    "terrasse": r"(?<!sans )(?:terras+e|balcon)|شرفة|بالكون|تيراس",
    "securite": r"s[ée]curi[ts]|gardien|concierge|حراسة",
    "climatisation": r"climatis|chauffage",
    "neuf": r"(?<![àa] )\bneu(?:f|fs|ve|ves)\b|jamais habit|(?<!سلا ال)جديد",
    "renove": r"r[ée]nov|refaite?s? [àa] neuf",
    "haut_standing": r"haut standing|haut de gamme|luxe|luxueu",
    "meuble": r"(?<!im)(?<!non )(?<!non-)meublé",
    "tramway": r"\btram|ترامواي|طرامواي",
}
MOTIFS = {nom: re.compile(motif, re.I) for nom, motif in MOTIFS.items()}

COLONNES = {
    "adId": "id", "listTime": "date", "locationCityName": "ville",
    "locationAreaName": "secteur", "price": "prix", "habitable_size": "surface",
    "rooms": "pieces", "bathrooms": "sdb", "floor": "etage", "sellerType": "vendeur",
}


# Le filtre sur l'année intervient sous R, après dédoublonnage.
def extraire(contenu: str):
    annonces, textes = [], {}
    lignes = csv.DictReader(StringIO(contenu, newline=""))
    n = 0
    for n, r in enumerate(lignes, start=1):
        if r["locationCityName"] not in ("Rabat", "Salé"):
            continue
        if r["categoryName"] != "Appartements" or r["typeKey"] != "SELL":
            continue
        annonces.append({nom: r[champ] for champ, nom in COLONNES.items()})
        textes[r["adId"]] = r["title"] + " " + r["description"]

    indicateurs = []
    for numero, texte in textes.items():
        mots = {nom: int(bool(motif.search(texte))) for nom, motif in MOTIFS.items()}
        indicateurs.append({"adId": numero, **mots})

    print(f"{n} lignes lues, {len(annonces)} annonces, {len(textes)} identifiants distincts.")
    if n != 45035 or len(annonces) != 2552 or len(textes) != 2141:
        raise ValueError("Vérifier la version de l'archive Avito.")
    return annonces, indicateurs


def enregistrer(nom, lignes):
    sortie = StringIO(newline="")
    writer = csv.DictWriter(sortie, fieldnames=lignes[0].keys())
    writer.writeheader()
    writer.writerows(lignes)
    contenu = sortie.getvalue().encode("utf-8")

    # Si l'extrait du groupe est présent, on le compare sans le remplacer.
    fichier = DATA / nom
    if fichier.exists():
        if fichier.read_bytes() != contenu:
            raise ValueError(f"Écart avec l'extrait du groupe dans {nom}.")
    else:
        with fichier.open("xb") as f:
            f.write(contenu)


def verifier_extraits():
    with (DATA / "avito.csv").open(encoding="utf-8", newline="") as f:
        annonces = list(csv.DictReader(f))
    with (DATA / "indicateurs_texte.csv").open(encoding="utf-8", newline="") as f:
        textes = list(csv.DictReader(f))

    ids = {r["id"] for r in annonces}
    if len(annonces) != 2552 or len(ids) != 2141:
        raise ValueError("Vérifier les effectifs de l'extrait Rabat-Salé.")
    if len(textes) != len(ids) or ids != {r["adId"] for r in textes}:
        raise ValueError("Vérifier la jointure des annonces et des indicateurs.")
    if any(r[nom] not in ("0", "1") for r in textes for nom in MOTIFS):
        raise ValueError("Un des indicateurs de texte n'est pas binaire.")
    print(f"{len(annonces)} lignes dans l’extrait, {len(ids)} annonces distinctes "
          f"et {len(MOTIFS)} indicateurs de texte.")


if __name__ == "__main__":
    if len(sys.argv) > 2:
        sys.exit("Indiquer un seul CSV national ou utiliser --github.")
    if len(sys.argv) == 2:
        if sys.argv[1] == "--github":
            with urlopen(URL, timeout=120) as source:
                archive = source.read()
        else:
            archive = Path(sys.argv[1]).read_bytes()
        if hashlib.sha256(archive).hexdigest() != EMPREINTE:
            sys.exit("Le CSV national diffère de la version de 2024 utilisée par le groupe.")

        annonces, indicateurs = extraire(archive.decode("utf-8-sig"))
        DATA.mkdir(parents=True, exist_ok=True)
        enregistrer("avito.csv", annonces)
        enregistrer("indicateurs_texte.csv", indicateurs)
        print("Extraction de l'archive nationale vérifiée.")
    verifier_extraits()

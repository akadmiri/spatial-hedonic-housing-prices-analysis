import csv
import hashlib
import math
import re
import sys
from io import StringIO
from pathlib import Path

DATA = Path(__file__).resolve().parent / "data"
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


def lire(nom):
    with (DATA / nom).open(encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))


# Les repères de secteur sont exprimés en degrés.
def en_km(lon, lat):
    return lon * 111.32 * math.cos(math.radians(34.02)), lat * 110.92


def verifier_amenites():
    points = lire("points.csv")
    if len(points) != 3364 or len({p["id_overture"] for p in points}) != 3364:
        raise ValueError("Vérifier les points Overture.")
    lieux = {}
    for p in points:
        xy = en_km(float(p["lon"]), float(p["lat"]))
        lieux.setdefault(p["genre"], []).append(xy)

    ref = {(r["ville"], r["secteur"]): r for r in lire("amenites.csv")}
    for s in lire("secteurs.csv"):
        xy = en_km(float(s["lon"]), float(s["lat"]))
        d = {g: [math.dist(xy, q) for q in points_genre] for g, points_genre in lieux.items()}
        r = ref[s["ville"], s["secteur"]]
        # Les coordonnées des points sont arrondies à six décimales.
        for g in ("tramway", "centre"):
            champ = "dist_tram_km" if g == "tramway" else "dist_centre_km"
            if round(abs(round(min(d[g]), 3) - float(r[champ])), 3) > .001:
                raise ValueError(f"Distance à vérifier pour {s['secteur']}.")
        for g in ("ecole", "commerce"):
            if sum(v <= 1 for v in d[g]) != int(r[g + "s_1km"]):
                raise ValueError(f"Comptage à vérifier pour {s['secteur']}.")


# Le pilote de Rabat reste hors estimation.
pilote = lire("pilote.csv")
complets = [r for r in pilote if r["prix_dh"] and r["surface_carte_m2"]]
n = sum(r["secteur"] not in ("", "Autre secteur") for r in complets)
print(f"Pilote exclu, {len(pilote)} annonces dont {n} avec prix, surface et secteur.")

# Par défaut, on utilise les deux extraits du groupe.
annonces = lire("avito.csv")
textes = lire("indicateurs_texte.csv")
if len(sys.argv) == 2:
    archive = Path(sys.argv[1]).read_bytes()
    if hashlib.sha256(archive).hexdigest() != EMPREINTE:
        sys.exit("Vérifier la version du CSV national.")
    annonces, indicateurs = extraire(archive.decode("utf-8-sig"))
    textes = [{k: str(v) for k, v in r.items()} for r in indicateurs]
    if annonces != lire("avito.csv") or textes != lire("indicateurs_texte.csv"):
        sys.exit("Les extraits diffèrent de ceux du groupe.")
elif len(sys.argv) > 2:
    sys.exit("Indiquer un seul CSV national.")

verifier_amenites()
par_id = {r["adId"]: r for r in textes}
if len(annonces) != 2552 or len(textes) != len(par_id) or len(par_id) != 2141:
    sys.exit("Vérifier les effectifs de l'archive.")
if {r["id"] for r in annonces} != set(par_id):
    sys.exit("Vérifier la jointure des annonces et des indicateurs.")

travail = DATA.parent / "travail"
travail.mkdir(exist_ok=True)
with (travail / "annonces.csv").open("w", encoding="utf-8", newline="") as f:
    table = csv.DictWriter(f, fieldnames=[*annonces[0], *MOTIFS])
    table.writeheader()
    for ligne in annonces:
        t = par_id[ligne["id"]]
        table.writerow({**ligne, **{nom: t[nom] for nom in MOTIFS}})
print(f"{len(annonces)} lignes, {len(par_id)} annonces distinctes et {len(MOTIFS)} indicateurs.")

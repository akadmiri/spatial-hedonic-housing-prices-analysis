import csv
import math
import os
import sys
from pathlib import Path

DATA = Path(__file__).resolve().parents[1] / "data" / "processed"
SOURCE = "overturemaps-us-west-2/release/2026-12-16.0"
ZONE = (-6.95, 33.93, -6.71, 34.11)


def lire(nom):
    with (DATA / nom).open(encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))


def enregistrer(nom, lignes):
    # La nouvelle extraction reste séparée des données de 2026 du groupe.
    dossier = DATA.parent / "raw" / "overture"
    dossier.mkdir(exist_ok=True, parents=True)
    with (dossier / nom).open("x", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=lignes[0].keys())
        writer.writeheader()
        writer.writerows(lignes)


def en_km(lon, lat):
    return lon * 111.32 * math.cos(math.radians(34.02)), lat * 110.92


# Emprise de Rabat et Salé dans la version du 16 décembre 2026
def extraire():
    import numpy as np
    import pyarrow.dataset as ds
    import pyarrow.fs as fs
    from shapely import from_wkb, transform, unary_union

    options = dict(anonymous=True, region="us-west-2")
    if os.getenv("HTTPS_PROXY"):
        options["proxy_options"] = os.environ["HTTPS_PROXY"]
    if os.getenv("SSL_CERT_FILE"):
        options["tls_ca_file_path"] = os.environ["SSL_CERT_FILE"]
    s3 = fs.S3FileSystem(**options)

    def requete(theme, genre, colonnes):
        source = ds.dataset(f"{SOURCE}/theme={theme}/type={genre}", filesystem=s3)
        ouest, sud, est, nord = ZONE
        zone = ((ds.field("bbox", "xmin") < est) & (ds.field("bbox", "xmax") > ouest)
                & (ds.field("bbox", "ymin") < nord) & (ds.field("bbox", "ymax") > sud))
        return source.to_table(columns=colonnes, filter=zone).to_pylist()

    infra = requete("base", "infrastructure", ["id", "geometry", "names", "class", "source_tags"])
    eau = requete("base", "water", ["geometry", "subtype"])
    lieux = requete("places", "place", ["id", "geometry", "confidence", "taxonomy"])
    points = []
    for x in infra:
        tags = dict(x["source_tags"] or [])
        nom = (x["names"] or {}).get("primary") or ""
        if tags.get("railway") == "tram_stop":
            genre = "tramway"
        elif x["class"] == "railway_station" and nom.startswith("Gare Rabat Ville"):
            genre = "centre"
        else:
            continue
        p = from_wkb(x["geometry"]).centroid
        points.append((genre, x["id"], p.x, p.y))

    categories = {"education": "ecole", "shopping": "commerce", "food_and_drink": "commerce"}
    for x in lieux:
        rubrique = ((x["taxonomy"] or {}).get("hierarchy") or [""])[0]
        if rubrique in categories and (x["confidence"] or 0) >= .5:
            p = from_wkb(x["geometry"])
            points.append((categories[rubrique], x["id"], p.x, p.y))

    mer = unary_union([from_wkb(x["geometry"]) for x in eau if x["subtype"] == "ocean"])
    if mer.is_empty:
        raise ValueError("Géométrie de l'océan absente.")
    mer = transform(mer, lambda xy: np.column_stack(en_km(xy[:, 0], xy[:, 1])))
    return [dict(genre=g, id_overture=i, lon=x, lat=y) for g, i, x, y in sorted(points)], mer


# Distances au repère du secteur et comptages dans un rayon de 1 km
def calculer(points, mer=None):
    par_genre = {}
    for p in points:
        xy = en_km(float(p["lon"]), float(p["lat"]))
        par_genre.setdefault(p["genre"], []).append(xy)

    lignes = []
    for s in lire("secteurs.csv"):
        xy = en_km(float(s["lon"]), float(s["lat"]))
        d = {g: [math.dist(xy, q) for q in lieux] for g, lieux in par_genre.items()}
        ligne = dict(ville=s["ville"], secteur=s["secteur"], dist_tram_km=round(min(d["tramway"]), 3))
        if mer is not None:
            from shapely import Point
            ligne["dist_mer_km"] = round(Point(xy).distance(mer), 3)
        ligne["dist_centre_km"] = round(min(d["centre"]), 3)
        ligne["ecoles_1km"] = sum(v <= 1 for v in d["ecole"])
        ligne["commerces_1km"] = sum(v <= 1 for v in d["commerce"])
        lignes.append(ligne)
    return lignes


if __name__ == "__main__":
    if sys.argv[1:] not in ([], ["--web"]):
        sys.exit("Lancer sans option pour vérifier les points archivés.")
    if "--web" in sys.argv:
        points, mer = extraire()
        lignes = calculer(points, mer)
        if len(points) != 3364:
            sys.exit("Vérifier la version des données Overture.")
        for p in points:
            p["lon"], p["lat"] = round(p["lon"], 6), round(p["lat"], 6)
        enregistrer("points.csv", points)
        enregistrer("amenites.csv", lignes)
    else:
        points = lire("points.csv")
        lignes = calculer(points)
        # Les coordonnées archivées sont arrondies à six décimales.
        original = {(s["ville"], s["secteur"]): s for s in lire("amenites.csv")}
        if len({p["id_overture"] for p in points}) != 3364 or len(points) != 3364:
            sys.exit("Vérifier les identifiants des points Overture.")
        if len(lignes) != 33 or len(original) != 33:
            sys.exit("Vérifier les 33 secteurs avant le seuil de cinq annonces.")
        # La géométrie de l'océan n'est pas dans le fichier des points.
        for r in lignes:
            ref = original[r["ville"], r["secteur"]]
            for nom in ("dist_tram_km", "dist_centre_km", "ecoles_1km", "commerces_1km"):
                if round(abs(r[nom] - float(ref[nom])), 3) > .001:
                    sys.exit(f"Vérifier {nom} pour {r['secteur']}.")
        print("Distance à l’océan reprise dans amenites.csv.")
    print(f"{len(points)} points et {len(lignes)} secteurs avant sélection.")

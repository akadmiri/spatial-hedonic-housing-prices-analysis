"""Collecte pilote du 23 décembre à Rabat. Sans option, on relit les cartes sauvegardées."""

import argparse
import json
import time
import csv
import re
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import parse_qs, unquote, urljoin, urlsplit


# 1. Fichiers et sélecteurs

DOSSIER = Path(__file__).resolve().parents[1] / "data" / "raw"
VILLES = {"rabat": "Rabat", "sale": "Salé"}
PAGE = re.compile(r"(rabat|sale)_([1-9][0-9]*)\.html?", re.I)
CARTE = 'a[data-testid^="ad-card-v2-"]'
APPARTEMENT = CARTE + '[href*="/appartements/"]'
LIEN = re.compile(r"/fr/[^/]+/appartements/[^/]+_([0-9]+)\.htm$")

# Les colonnes de la fiche restent vides si on ne dispose que de la carte.
CHAMPS = {
    "Surface totale": "surface_totale_m2", "Surface habitable": "surface_habitable_m2",
    "Chambres": "chambres", "Salle de bain": "salles_bain", "Salons": "salons",
    "Étage": "etage", "Âge du bien": "age_bien", "Condition": "etat",
    "Standing": "standing", "Meublé / Non meublé": "meuble",
    "Type d'appartement": "type_appartement", "Frais de syndic / mois": "syndic_mensuel",
    "Disponibilité": "disponibilite",
}


def texte(element):
    # On uniformise les espaces, y compris ceux entre les milliers.
    return " ".join(element.get_text(" ", strip=True).split()) if element else ""


def ouvrir(fichier):
    from bs4 import BeautifulSoup

    doc = BeautifulSoup(fichier.read_text(encoding="utf-8-sig"), "html.parser")
    entete = texte(doc.title) + " " + texte(doc.h1)
    if re.search(r"just a moment|access denied|captcha|accès refusé|verify you are human", entete, re.I):
        raise ValueError(f"{fichier.name} contient une page de vérification.")
    return doc


def modification(fichier):
    # La date du fichier n'est pas la date de publication de l'annonce.
    return datetime.fromtimestamp(fichier.stat().st_mtime, timezone.utc).isoformat()


# 2. Informations visibles sur la carte

def lire_carte(carte):
    url = urlsplit(urljoin("https://www.avito.ma/", carte["href"]))
    identifiant = LIEN.fullmatch(url.path)
    if url.scheme != "https" or url.netloc != "www.avito.ma" or not identifiant:
        raise ValueError("Lien d'appartement à vérifier dans le fichier HTML.")

    # Le numéro à la fin du lien peut être différent du data-testid.
    numero = identifiant.group(1)
    titres = carte.select("h3[title]")
    if len(titres) != 1 or not titres[0]["title"].strip():
        raise ValueError(f"Titre absent ou ambigu pour l'annonce {numero}.")

    # La mensualité du crédit apparaît aussi sur certaines cartes.
    spans = carte.find_all("span")
    dh = next((s for s in spans if texte(s) == "DH"), None)
    prix = texte(dh.find_previous_sibling("span")) if dh else ""
    date = next((s for s in spans if texte(s).lower().startswith("il y a ")), None)
    lieu = texte(date.find_previous_sibling("span")) if date else ""
    ville, _, secteur = lieu.partition(",")

    return {
        "id_annonce": numero, "url": f"https://www.avito.ma{url.path}",
        "titre": titres[0]["title"].strip(), "ville_carte": ville.strip(),
        "secteur_carte": secteur.strip(), "publication_carte": texte(date),
        "prix_carte_dh": prix, "surface_totale_carte": texte(carte.select_one('span[title="Surface totale"]')),
        "chambres_carte": texte(carte.select_one('span[title="Chambres"]')),
        "sdb_carte": texte(carte.select_one('span[title="Salle de bain"]')),
        "etage_carte": texte(carte.select_one('span[title="Étage"]')),
    }


def analyser_page(doc, code, page, nom):
    ville = VILLES[code]
    titre = texte(doc.h1)
    cartes = doc.select(APPARTEMENT)
    if not cartes:
        raise ValueError(f"{nom} ne contient aucune carte. Vérifier les sélecteurs.")
    if not re.search(rf"appartements? à vendre à {ville}$", titre, re.I):
        raise ValueError(f"{nom} : vérifier le titre de la recherche ({titre or 'H1 absent'}).")

    lignes = []
    for rang, carte in enumerate(cartes, start=1):
        ligne = lire_carte(carte)
        ligne.update(ville_recherche=ville, page=page, rang=rang, fichier=nom)
        lignes.append(ligne)

    total = len(doc.select(CARTE))
    journal = {
        "fichier": nom,
        "ville": ville, "page": page, "titre": titre, "cartes": total,
        "appartements": len(lignes), "hors_selection": total - len(lignes),
    }
    return lignes, journal


# 3. Fiches individuelles

def fiche_vide():
    return dict.fromkeys(["fichier_fiche", "ville_fiche", "secteur_fiche", "prix_fiche",
                           *CHAMPS.values(), "equipements", "precision_lieu", "volet_replie"], "")


def analyser_fiche(doc, numero, nom):
    infos = fiche_vide()
    bloc = doc.find("main") or doc
    ref = re.search(r"Réf de l['’]annonce\s*:\s*#\s*([0-9]+)", texte(bloc), re.I)
    if not ref or ref.group(1) != numero:
        raise ValueError(f"{nom} : référence absente ou incohérente.")

    lieu = texte(bloc.select_one("h1 + div > span"))
    secteur, _, ville = lieu.rpartition(",")
    infos["fichier_fiche"] = nom
    infos["ville_fiche"] = ville.strip()
    infos["secteur_fiche"] = "" if secteur.strip() == "Toute la ville" else secteur.strip()
    infos["prix_fiche"] = texte(bloc.select_one('p[font-weight="bold"]'))
    infos["volet_replie"] = bool(bloc.select_one('button[aria-label="Voir plus"][aria-expanded="false"]'))

    # La valeur précède le libellé dans chaque bloc.
    for item in bloc.select("img[alt] + div"):
        spans = item.find_all("span", recursive=False)
        if len(spans) == 2 and texte(spans[1]) in CHAMPS:
            infos[CHAMPS[texte(spans[1])]] = texte(spans[0])

    if not any(infos[c] for c in CHAMPS.values()):
        raise ValueError(f"{nom} : aucune caractéristique reconnue.")

    for titre in bloc.select("h2"):
        if texte(titre) == "Équipements":
            infos["equipements"] = " | ".join(img["alt"] for img in titre.parent.select("img[alt]"))
        if texte(titre) == "Localisation":
            infos["precision_lieu"] = texte(titre.find_next_sibling("p"))
    return infos


# 4. Navigation avec Playwright

PAUSE = 5  # secondes entre deux visites, une page à la fois
PLUS = ('main div:has(> div > div > img[alt]) > '
        'button[aria-label="Voir plus"][aria-expanded="false"]')
BLOCAGE = re.compile(r"just a moment|access denied|captcha|accès refusé|verify you are human|too many requests", re.I)


def maintenant():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def navigateur(playwright):
    # Chromium de Playwright ou, à défaut, celui de Chromote.
    moteur = playwright.chromium
    chemin = Path(moteur.executable_path)
    if not chemin.is_file():
        cache = Path.home() / ".cache/R/chromote/chrome"
        versions = list(cache.glob("*/chrome-linux64/chrome"))
        if not versions:
            raise ValueError("Chromium introuvable. Vérifier l’installation de Playwright.")
        chemin = max(versions, key=lambda f: f.stat().st_mtime)

    print("Navigateur :", chemin)
    return moteur.launch(executable_path=str(chemin), headless=False, chromium_sandbox=True)


def etiquette(url):
    # Pour comparer deux liens, on ignore le suivi publicitaire mais pas le numéro de page.
    u = urlsplit(url)
    page = parse_qs(u.query).get("o", ["1"])
    return u.scheme, u.netloc, unquote(u.path), page


def verifier_acces(onglet, statut):
    titre = onglet.title()
    if statut in (401, 403, 429) or BLOCAGE.search(titre):
        raise ValueError(f"HTTP {statut} | {titre[:120]} | Accès limité. Arrêt sans nouvelle tentative.")


def charger(onglet, url, fiche=False):
    from bs4 import BeautifulSoup

    print("Ouverture :", url, flush=True)
    reponse = onglet.goto(url, wait_until="domcontentloaded", timeout=45000)
    if reponse is None:
        raise ValueError("Aucune réponse reçue.")
    statut = reponse.status
    verifier_acces(onglet, statut)
    if fiche and statut in (404, 410):
        return None, statut
    if statut != 200:
        raise ValueError(f"HTTP {statut}. Collecte interrompue.")
    if etiquette(onglet.url) != etiquette(url):
        raise ValueError("Redirection vers une autre page. Vérifier le périmètre.")

    # Les données s'affichent parfois après le titre de la page.
    cible = "main img[alt] + div > span:nth-of-type(2)" if fiche else APPARTEMENT + " h3[title]"
    try:
        onglet.locator(cible).first.wait_for(state="attached", timeout=20000)
        onglet.wait_for_load_state("load", timeout=30000)
        if fiche:
            # Sur les fiches, il peut y avoir un bouton pour les caractéristiques et un pour les équipements.
            boutons = onglet.locator(PLUS)
            for _ in range(2):
                if not boutons.count():
                    break
                boutons.first.click(timeout=5000)
            if boutons.count():
                raise ValueError("Une rubrique est encore repliée.")
    except Exception:
        verifier_acces(onglet, statut)
        raise

    verifier_acces(onglet, statut)
    if etiquette(onglet.url) != etiquette(url):
        raise ValueError("L'adresse a changé pendant le chargement.")
    doc = BeautifulSoup(onglet.content(), "html.parser")
    if BLOCAGE.search(texte(doc.h1)):
        raise ValueError("Page de vérification. Collecte interrompue.")
    return doc, statut


def chercher_page(onglet, code, n, nom):
    base = f"https://www.avito.ma/fr/{code}/appartements-%C3%A0_vendre"
    url = base if n == 1 else f"{base}?o={n}"
    doc, statut = charger(onglet, url)
    lignes, bilan = analyser_page(doc, code, n, nom)

    # On avance seulement si Avito affiche un lien vers la page suivante de la même ville.
    cible = etiquette(f"{base}?o={n + 1}")
    liens = doc.select('a[href*="?o="], a[href*="&o="]')
    suite = any(etiquette(urljoin(url, a["href"])) == cible for a in liens)
    bilan.update(url=url, http=statut, collecte_utc=maintenant(), suite=suite)
    return {"cartes": lignes, "bilan": bilan}


def chercher_fiche(onglet, carte, nom):
    numero = carte["id_annonce"]
    doc, statut = charger(onglet, carte["url"], fiche=True)
    infos = fiche_vide() if doc is None else analyser_fiche(doc, numero, nom)
    infos.update(id_annonce=numero, http_fiche=statut, fiche_utc=maintenant())
    return infos


# 5. Sauvegarde de chaque page et reprise après interruption

def en_cache(cache, nom, fonction, *args):
    chemin = cache / nom
    if chemin.exists():
        return json.loads(chemin.read_text(encoding="utf-8"))

    # Seuls les champs utiles sont enregistrés, sans HTML complet ni données du vendeur.
    if any(cache.glob("*.json")):
        time.sleep(PAUSE)
    resultat = fonction(*args, nom)
    temporaire = chemin.with_suffix(".tmp")
    temporaire.write_text(json.dumps(resultat, ensure_ascii=False), encoding="utf-8")
    temporaire.replace(chemin)
    return resultat


def parcourir(onglet, dossier, mode):
    cache = dossier / "cache"
    cartes, journal, fiches = [], [], {}
    try:
        for code in VILLES:
            n = 1
            vus = set()
            while True:
                page = en_cache(cache, f"{code}_{n}.json", chercher_page, onglet, code, n)
                bilan = page["bilan"]
                ids = {x["id_annonce"] for x in page["cartes"]}
                if not ids - vus:
                    raise ValueError(f"Page entièrement répétée : {code} {n}.")
                vus.update(ids)
                cartes.extend(page["cartes"])
                journal.append(bilan)
                print(f"{bilan['ville']} | Page {n} | {len(ids)} identifiants distincts", flush=True)
                if mode == "test" or not bilan["suite"]:
                    break
                n += 1

        # Toutes les cartes sont déjà sauvegardées avant d'ouvrir la première fiche.
        if mode == "cartes":
            return
        compte = Counter()
        for carte in cartes:
            numero, ville = carte["id_annonce"], carte["ville_recherche"]
            if numero in fiches or (mode == "test" and compte[ville] >= 3):
                continue
            detail = en_cache(cache, f"fiche_{numero}.json", chercher_fiche, onglet, carte)
            if detail["id_annonce"] != numero:
                raise ValueError(f"Fiche non concordante : {numero}.")
            fiches[numero] = detail
            compte[ville] += 1
            print(f"{ville} | Fiche {compte[ville]} | {numero} | HTTP {detail['http_fiche']}", flush=True)
    finally:
        # Même si la collecte s'arrête, on exporte les résultats déjà obtenus.
        if cartes:
            bilan_csv(dossier, journal, cartes, fiches)


def collecter(mode, reprise):
    from playwright.sync_api import Error, sync_playwright

    if not DOSSIER.is_dir():
        raise ValueError("Le dossier data/raw est introuvable.")
    if reprise:
        dossier = reprise
        if not (dossier / "cache").is_dir() or not dossier.name.startswith("avito_pw_"):
            raise ValueError("Sélectionner un dossier avito_pw_... créé par ce script.")
    else:
        dossier = DOSSIER / datetime.now(timezone.utc).strftime("avito_pw_%Y%m%d_%H%M%S_%f")
        (dossier / "cache").mkdir(parents=True)

    print("Dossier de collecte :", dossier, flush=True)
    try:
        with sync_playwright() as pw:
            chrome = navigateur(pw)
            try:
                onglet = chrome.new_page(viewport={"width": 1366, "height": 900})
                parcourir(onglet, dossier, mode)
            finally:
                chrome.close()
    except (Error, ValueError, KeyboardInterrupt) as erreur:
        message = str(erreur) or "Interruption au clavier."
        with (dossier / "diagnostic.txt").open("a", encoding="utf-8") as journal:
            journal.write(f"{maintenant()} | {mode} | {message}\n")
        raise ValueError(message) from erreur
    print("Collecte terminée. Mode :", mode)


# 6. Contrôles et export des fichiers CSV


def exporter(fichier, lignes):
    with fichier.open("x", encoding="utf-8", newline="") as sortie:
        table = csv.DictWriter(sortie, fieldnames=list(lignes[0]))
        table.writeheader()
        table.writerows(lignes)


def extraire():
    pages = []
    for fichier in DOSSIER.glob("*"):
        nom = PAGE.fullmatch(fichier.name)
        if nom and fichier.is_file():
            pages.append((nom[1].lower(), int(nom[2]), fichier))
    if not pages:
        raise ValueError("Enregistrer une première page dans data/raw/rabat_1.html.")
    if len({(code, n) for code, n, _ in pages}) != len(pages):
        raise ValueError("Deux fichiers portent le même numéro de page pour la même ville.")

    cartes, journal = [], []
    for code, n, fichier in sorted(pages):
        lignes, bilan = analyser_page(ouvrir(fichier), code, n, fichier.name)
        bilan["modification_utc"] = modification(fichier)
        cartes.extend(lignes)
        journal.append(bilan)
        print(f"{fichier.name} | Cartes retenues : {len(lignes)} sur {bilan['cartes']}")

    fiches = {}
    for numero in {c["id_annonce"] for c in cartes}:
        fichier = DOSSIER / f"fiche_{numero}.html"
        if fichier.is_file():
            fiches[numero] = analyser_fiche(ouvrir(fichier), numero, fichier.name)
    return bilan_csv(DOSSIER, journal, cartes, fiches)


def bilan_csv(dossier, journal, cartes, fiches):
    # Toutes les apparitions restent dans cartes.csv. Une ligne par annonce dans annonces.csv.
    occurrences = Counter(c["id_annonce"] for c in cartes)
    annonces = {}
    for carte in cartes:
        numero = carte["id_annonce"]
        if numero in annonces:
            if carte["ville_recherche"] != annonces[numero]["ville_recherche"]:
                annonces[numero]["ville_a_verifier"] = True
            continue
        fiche = {"http_fiche": "", "fiche_utc": "", **fiche_vide(), **fiches.get(numero, {})}
        ville = carte["ville_recherche"]
        a_verifier = carte["ville_carte"] != ville or bool(fiche["fichier_fiche"] and fiche["ville_fiche"] != ville)
        annonces[numero] = {**carte, **fiche, "occurrences": occurrences[numero], "ville_a_verifier": a_verifier}

    prefixe = "avito_html" if dossier == DOSSIER else "export"
    sortie = dossier / datetime.now(timezone.utc).strftime(prefixe + "_%Y%m%d_%H%M%S_%f")
    sortie.mkdir()
    lignes = list(annonces.values())
    exporter(sortie / "pages.csv", journal)
    exporter(sortie / "cartes.csv", cartes)
    exporter(sortie / "annonces.csv", lignes)

    print(f"Annonces distinctes : {len(lignes)} | Répétitions : {len(cartes) - len(lignes)}")
    print("Fiches jointes :", sum(bool(x["fichier_fiche"]) for x in lignes))
    print("Fiches indisponibles :", sum(x["http_fiche"] in (404, 410) for x in lignes))
    print("Fiches non consultées :", sum(x["http_fiche"] == "" and not x["fichier_fiche"] for x in lignes))
    print("Villes à vérifier :", sum(x["ville_a_verifier"] for x in lignes))
    print("Prix manquants sur les cartes :", sum(not x["prix_carte_dh"] for x in lignes))
    print("Surfaces totales manquantes :", sum(not x["surface_totale_carte"] for x in lignes))
    print("Secteurs manquants :", sum(not x["secteur_carte"] for x in lignes))
    print("Dossier :", sortie)
    return lignes


# 7. Cartes de la première page conservées avant l'arrêt de la collecte
def lire_pilote():
    with (DOSSIER / "rabat_1.json").open(encoding="utf-8") as f:
        page = json.load(f)
    cartes = page["cartes"]
    if page["bilan"]["appartements"] != len(cartes) or len(cartes) != 36:
        raise ValueError("Vérifier le nombre de cartes du pilote.")
    return cartes


if __name__ == "__main__":
    options = argparse.ArgumentParser(description="Appartements à vendre à Rabat et Salé")
    modes = options.add_mutually_exclusive_group()
    modes.add_argument("--html", action="store_true", help="Lire les pages HTML locales")
    modes.add_argument("--test", action="store_true", help="Une page et jusqu'à trois fiches par ville")
    modes.add_argument("--cartes", action="store_true", help="Toutes les pages de recherche")
    modes.add_argument("--complet", action="store_true", help="Toutes les pages et les fiches")
    options.add_argument("--reprendre", type=Path, help="Dossier de collecte avito_pw_...")
    args = options.parse_args()
    try:
        if args.test or args.cartes or args.complet:
            mode = "test" if args.test else "cartes" if args.cartes else "complet"
            collecter(mode, args.reprendre)
        elif args.reprendre:
            options.error("Indiquer le mode de collecte pour la reprise.")
        elif args.html:
            extraire()
        else:
            print(f"Pilote de Rabat, {len(lire_pilote())} cartes enregistrées.")
    except (ImportError, OSError, ValueError) as erreur:
        raise SystemExit(f"Erreur : {erreur}")

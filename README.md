# Prix affichés des appartements à Rabat et à Salé

À caractéristiques comparables, comment les prix affichés varient-ils d’un secteur à l’autre ? Les secteurs voisins présentent-ils des primes de localisation similaires ?

## Reproduire les résultats

Ce dépôt contient le code du projet collectif d’économétrie spatiale de l’INSEA de décembre 2026. Les données et les résultats sont conservés dans l’archive privée.

Après clonage, copier le dossier `data/` et le fichier `MANIFEST.sha256` de l’archive reproductible à la racine du dépôt. Depuis ce dossier, exécuter

```sh
python3 lancer.py
```

Le calcul fonctionne hors ligne avec Python et R de base. La version testée sous Linux utilise Python 3.14.10 et R 4.6.2 avec sortie PNG et encodage UTF-8. La commande `Rscript` doit être disponible dans le terminal.

Python vérifie les données. R refait les calculs dans un dossier vide. Une fois les contrôles terminés, les 15 CSV et la carte remplacent les fichiers de même nom dans `results/`. Pour relancer uniquement l’analyse sous R, utiliser `Rscript --vanilla scripts/00_lancer.R` à la racine du projet.

## Données et extraction

**Pilote du 23 décembre 2026.** La première page de Rabat a donné 36 annonces. La collecte s’est arrêtée sur une réponse HTTP 403. Sur ces 36 annonces, 17 ont un prix et une surface, dont 15 avec un secteur renseigné. Les 36 restent hors estimation.

Le code de la tentative initiale figure dans `scripts/pilote_avito.py`. Le fichier `data/raw/rabat_1.json` reprend les cinq champs utiles par carte et le bilan de la page. Après nettoyage, `01_extraction.py` les compare à `pilote.csv`.

**Archive Avito.** Sur 45 035 lignes, 2 552 concernent les appartements à vendre à Rabat et à Salé. Après dédoublonnage, 2 008 des 2 141 annonces distinctes datent de 2024. Nous en retenons 1 956 avec un prix et une surface strictement positifs, puis 1 760 après application des bornes. Nous écartons 31 annonces de Guich Oudaya et 42 annonces incomplètes ou incohérentes.

Pour refaire l’extraction depuis le CSV national, choisir l’une des deux commandes.

```sh
python3 lancer.py --archive chemin/vers/raw-fetched-data.csv
python3 lancer.py --github
```

La seconde lit la version du CSV utilisée par le groupe. Dans les deux cas, `01b_extraction_archive.py` vérifie son empreinte et compare les deux extraits ou les recrée s’ils manquent. Seuls les dix indicateurs tirés des titres et descriptions sont conservés avec les caractéristiques des annonces.

**Aménités.** À partir des 3 364 points Overture, `01c_extraction_amenites.py` recalcule les distances au tramway et à la gare ainsi que les nombres d’écoles et de commerces dans un rayon de 1 km. La distance à l’océan est reprise de `amenites.csv`. Le tracé du littoral ne figure pas dans les points archivés.

Aucune de ces commandes ne relance la collecte Avito ou la lecture d’Overture sur S3. Le fichier `requirements-collecte.txt` concerne uniquement les modes facultatifs. Le mode navigateur suppose aussi Chromium.

## Analyse sous R

| Script | Calcul |
|---|---|
| `02_modeles.R` | Nettoyage, médianes par ville, modèles A à D et tests de Fisher et de Hausman. |
| `03_secteurs.R` | Primes du modèle C, trois voisins par secteur, indices de Moran et de Getis-Ord, carte 1. |
| `04_commerces.R` | Cinq aménités, correction de Holm, tests LM, MCO, SAR, SEM, SLX et SDM. Huit variantes du SLX. |
| `05_post_echantillonnage.R` | SAR avec la surface seule et SAR complet avec les variables de B. |
| `06_verification.R` | Comparaison des calculs aux 165 valeurs du rapport après arrondi. |

Les médianes par ville portent sur 1 687 annonces. Les modèles B, C et D portent sur les mêmes 1 333 annonces dans 28 secteurs comptant au moins cinq annonces chacun. Les coordonnées situent les secteurs. Les prix de transaction restent inconnus.

La graine est fixée à `24122026`. Les deux tests de Moran utilisent chacun 9 999 permutations. Pour le post-échantillonnage, nous faisons un calcul à ζ = 0 et 300 tirages par valeur positive de ζ. Les deux SAR utilisent les mêmes tirages. La variante sans liens internes est estimée séparément.

## Vérification et conservation

Les six CSV numérotés suivent l’ordre des tableaux du rapport collectif `Analyse_spatiale_Rabat_Sale.pdf`. Les 165 lignes de `results/verification.csv` sont conformes. Sur la même machine, les 16 sorties sont identiques à celles des scripts d’origine relancés à partir de zéro. Par rapport aux sorties du 24 décembre, le plus grand écart avant arrondi porte sur la statistique de Hausman (environ 0,00000168). Les pixels de la carte sont identiques.

Le dossier `data/processed/` reprend les neuf CSV de `Projet_Rabat_Sale_Final.zip` sans modification. La commande `sha256sum -c MANIFEST.sha256` vérifie l’archive privée complète sous Linux. Dans ce dépôt, `lancer.py` vérifie uniquement les empreintes des données d’entrée.

Les identifiants des annonces figurent dans les données et dans `annonces_retenues.csv`. Le fichier `.gitignore` écarte `data/`, `results/`, le manifeste local et les archives. L’option `--github` reconstitue uniquement les deux extraits Avito.

## Références

- Arbia et Nardelli (2024), [Using Web-Data to Estimate Spatial Regression Models](https://doi.org/10.1177/01600176231173438). Application à Milan, [section 5 et tableau 3](https://arxiv.org/pdf/2010.05287#page=12).
- INSEA, [cours d’économétrie spatiale](https://sites.google.com/site/ilyesboumahdi/home) et [support de cours](https://drive.google.com/file/d/1b7D6558MzkyemQeJmfa5s1rMtys2Hhc4/view?usp=sharing). D’après la consigne orale rapportée le 23 décembre, le projet associe extraction de données et analyse spatiale.
- itsachrafmansari, [archive Avito 2024](https://github.com/itsachrafmansari/moroccan-real-estate-analysis/tree/0a5eeabc98aab88e4f4548c3ef19510d553f1433), extrait filtré et enrichi, [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/).
- HCP, [RGPH 2024](https://www.hcp.ma/file/242342/), ménages par arrondissement. Leur répartition sert de référence et ne mesure pas le parc d’appartements à vendre.
- [Overture Maps](https://docs.overturemaps.org/attribution/), version 2026-12-16.0. Écoles et commerces sous CDLA-Permissive-2.0, transports et océan sous ODbL.
- [Contours des arrondissements](https://github.com/zkousama/morocco-communes/tree/4ec363333fea43e712820e20f59532bac5df0b07/data/v1/geometry) © [contributeurs OpenStreetMap](https://www.openstreetmap.org/copyright), ODbL 1.0. Repères de secteur issus de Mapcarta, GeoNames et OpenStreetMap. Liens dans `secteurs.csv`.

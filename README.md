# Prix affichés des appartements à Rabat et à Salé

Projet collectif d’économétrie spatiale, INSEA.

## Exécution

Le dépôt contient uniquement le code. Avec l’autorisation du groupe, récupérer le dossier `data/` de l’archive privée `Projet_Rabat_Sale_Remise_Simple.zip` et le copier à la racine du dépôt. Les huit CSV doivent se trouver directement dans `data/`.

Depuis la racine du dépôt, exécuter dans l’ordre

```sh
python3 01_extraction.py
Rscript --vanilla 02_nettoyage.R
Rscript --vanilla 03_analyse.R
```

Le calcul fonctionne hors ligne avec la bibliothèque standard de Python et R de base avec sortie PNG. Versions testées sous Linux en UTF-8, Python 3.14.10 et R 4.6.2.

1. Python joint les dix indicateurs de texte aux 2 552 lignes de l’extrait Avito et vérifie les aménités à partir de 3 364 points. La distance à l’océan est reprise du fichier du groupe.
2. R dédoublonne les annonces, sélectionne celles de 2024 et applique les filtres. Sur 1 687 annonces retenues, 1 333 se répartissent entre 28 secteurs comptant au moins cinq annonces.
3. R estime les modèles hédoniques et spatiaux, puis refait le post-échantillonnage. Les coordonnées localisent les secteurs. Les prix sont ceux affichés dans les annonces.

Les fichiers intermédiaires vont dans `travail/`. Les six tableaux numérotés, la carte et les résultats détaillés vont dans `results/`.

## Collecte et données

Le 23 décembre 2026, la collecte directe sur Avito s’est arrêtée après une page de Rabat (HTTP 403). Les 36 annonces du pilote restent hors estimation. Pour les deux villes, nous avons extrait les annonces de l’archive nationale de 45 035 lignes. Pour refaire cette extraction avec le CSV national d’origine, remplacer la première commande par `python3 01_extraction.py chemin/vers/raw-fetched-data.csv`.

**Diffusion restreinte.** Les extraits et les fichiers produits contiennent des identifiants d’annonces. Vérifier les droits de transmission avant toute remise. Les titres et les descriptions ne sont pas inclus.

## Sources

- [Archive Avito 2024, itsachrafmansari](https://github.com/itsachrafmansari/moroccan-real-estate-analysis/tree/0a5eeabc98aab88e4f4548c3ef19510d553f1433), extrait filtré et enrichi, [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/).
- [HCP, RGPH 2024](https://www.hcp.ma/file/242342/), ménages par arrondissement.
- [Overture Maps](https://docs.overturemaps.org/attribution/), 16 décembre 2026. Écoles et commerces sous CDLA-Permissive-2.0, transports et océan sous ODbL.
- [Contours](https://github.com/zkousama/morocco-communes/tree/4ec363333fea43e712820e20f59532bac5df0b07/data/v1/geometry) © [contributeurs OpenStreetMap](https://www.openstreetmap.org/copyright), ODbL 1.0. Repères de secteur dans `secteurs.csv` (Mapcarta, GeoNames, OpenStreetMap).
- Arbia et Nardelli (2024), [Using Web-Data to Estimate Spatial Regression Models](https://doi.org/10.1177/01600176231173438).

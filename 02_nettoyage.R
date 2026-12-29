options(stringsAsFactors = FALSE, warn = 1)
donnees <- "data"
sortie <- "results"
dir.create(sortie, showWarnings = FALSE)

lire <- function(nom) {
  read.csv(file.path(donnees, paste0(nom, ".csv")), na.strings = c("", "NA"),
           fileEncoding = "UTF-8")
}

exporter <- function(df, nom) {
  write.csv(df, file.path(sortie, paste0(nom, ".csv")), row.names = FALSE,
            na = "", fileEncoding = "UTF-8")
}

# 1. Sélection des annonces
df <- read.csv("travail/annonces.csv", na.strings = c("", "NA"), fileEncoding = "UTF-8")
geo <- lire("secteurs")
pilote <- lire("pilote")
lieux <- lire("points")
mentions <- names(df)[11:20]
stopifnot(ncol(df) == 20, all(as.matrix(df[mentions]) %in% 0:1))
stopifnot(!anyDuplicated(pilote$id_annonce), !anyDuplicated(geo[c("ville", "secteur")]))

# Les 36 annonces du pilote restent à part.
stopifnot(!any(pilote$id_annonce %in% df$id))
effectifs <- c(pilote_exclu = nrow(pilote), extrait = nrow(df))
df <- df[!duplicated(df$id), ]
effectifs["identifiants"] <- nrow(df)

# Année de publication, surface habitable et prix au m²
df <- subset(df, substr(date, 1, 4) == "2024" & prix > 0 & surface > 0)
df$prix_m2 <- df$prix / df$surface
df <- subset(df, surface >= 40 & surface <= 300 & prix_m2 >= 1500 & prix_m2 <= 70000)
effectifs["apres_bornes"] <- nrow(df)

# Rattachement incertain des annonces de Guich Oudaya
effectifs["hors_perimetre"] <- sum(df$secteur == "Guich Oudaya")
df <- subset(df, secteur != "Guich Oudaya")

# 2. Regroupement des dernières modalités
regrouper <- function(x, limite) {
  n <- as.numeric(sub("[+]$", "", x))
  factor(ifelse(n >= limite, paste0(limite, "+"), n))
}

df$pieces <- regrouper(df$pieces, 4)
df$sdb <- regrouper(df$sdb, 3)
df$etage[df$etage == "Rez de chaussée"] <- "0"
df$etage <- regrouper(df$etage, 4)
df$mois <- factor(substr(df$date, 6, 7))
df$cle <- paste(df$ville, df$secteur, sep = " | ")
df$log_prix <- log(df$prix)
df$log_surface <- log(df$surface)

valide <- complete.cases(df[c("pieces", "sdb", "etage", "vendeur", "mois")]) & df$sdb != "0"
effectifs["incompletes_ou_invalides"] <- sum(!valide)
df <- droplevels(df[valide, ])

# Secteurs localisés avec au moins cinq annonces
geo$cle <- paste(geo$ville, geo$secteur, sep = " | ")
geo$n <- tabulate(match(df$cle, geo$cle), nrow(geo))
secteurs <- subset(geo, n >= 5)
secteurs <- secteurs[order(secteurs$cle, method = "radix"), ]
df$localisee <- df$cle %in% secteurs$cle
local <- droplevels(subset(df, localisee))
exporter(df, "annonces_retenues")
id <- match(local$cle, secteurs$cle)
stopifnot(!anyDuplicated(df$id), all(tabulate(id) == secteurs$n))
effectifs <- c(effectifs, retenues = nrow(df), localisees = nrow(local), secteurs = nrow(secteurs))
effectifs <- c(effectifs, indicateurs = length(mentions), points = nrow(lieux))
exporter(data.frame(etape = names(effectifs), nombre = unname(effectifs)), "01_effectifs")

# 3. Statistiques par ville sur toutes les annonces retenues
resume_ville <- function(v) {
  d <- subset(df, ville == v)
  n <- sum(local$ville == v)
  data.frame(ville = v, annonces = nrow(d), prix_median = median(d$prix),
             surface_mediane = median(d$surface), prix_m2_median = round(median(d$prix_m2)),
             secteurs = sum(secteurs$ville == v), localisees = n, part_pct = round(100*n/nrow(d)))
}
villes <- rbind(resume_ville("Rabat"), resume_ville("Salé"))
exporter(villes, "02_villes")


# On garde les facteurs et l'ordre des secteurs pour les estimations.
save(df, local, secteurs, lieux, mentions, id, effectifs, villes,
     file = "travail/echantillon.RData")
cat(nrow(df), "annonces retenues dont", nrow(local), "dans", nrow(secteurs), "secteurs.\n")

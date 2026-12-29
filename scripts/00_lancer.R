# Économétrie spatiale, Rabat et Salé
options(stringsAsFactors = FALSE, warn = 1)
donnees <- file.path("data", "processed")
sortie <- Sys.getenv("RS_RESULTATS", unset = "results")
dir.create(sortie, showWarnings = FALSE)

lire <- function(nom) {
  read.csv(file.path(donnees, paste0(nom, ".csv")), na.strings = c("", "NA"),
           fileEncoding = "UTF-8")
}

exporter <- function(df, nom) {
  write.csv(df, file.path(sortie, paste0(nom, ".csv")), row.names = FALSE,
            na = "", fileEncoding = "UTF-8")
}

# Graine commune aux permutations et au post-échantillonnage
graine <- 24122026
RNGkind("Mersenne-Twister", "Inversion", "Rejection")

source("scripts/02_modeles.R", encoding = "UTF-8")
source("scripts/03_secteurs.R", encoding = "UTF-8")
source("scripts/04_commerces.R", encoding = "UTF-8")
source("scripts/05_post_echantillonnage.R", encoding = "UTF-8")
source("scripts/06_verification.R", encoding = "UTF-8")

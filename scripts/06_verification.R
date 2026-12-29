# 1. Comparaison avec les valeurs du rapport, après les estimations
ref <- read.csv(file.path(donnees, "valeurs_rapport.csv"), colClasses = "character",
                fileEncoding = "UTF-8")
stopifnot(nrow(ref) == 165, !anyDuplicated(ref[c("bloc", "indicateur")]))
ligne <- function(bloc, x) setNames(as.character(x), paste(bloc, names(x)))

obs <- ligne("Sélection", effectifs)
for (i in 1:2) obs <- c(obs, ligne(villes$ville[i], unlist(villes[i, -1])))
for (i in 1:4) {
  x <- setNames(tableau3[[i+1]], tableau3$variable)
  obs <- c(obs, ligne(paste("Modèle", LETTERS[i]), x))
}

m <- unname(global)
indices <- c(I_brut = m[1,1], p_brut = m[1,2], I_centre = m[2,1], p_centre = m[2,2],
             secteurs_significatifs_I = sum(loc$p_I_BH < .05),
             secteurs_significatifs_Gi = sum(loc$p_Gi_BH < .05))
obs <- c(obs, ligne("Tests", tests), ligne("Carte 1 (%)", setNames(s$prime_pct, s$secteur)),
         ligne("Moran", indices))

p <- effets[effets$variable == "log_commerces", c("p", "p_Holm")]
obs <- c(obs, ligne("Commerces", unlist(p)))
for (i in 1:3) obs <- c(obs, ligne(paste("LM", i), c(lm_stats[i, ], p_lm[i, ])))
for (i in 1:nrow(t5)) obs <- c(obs, ligne(t5$modele[i], unlist(t5[i, -1])))
base <- sens[1, c("p_direct", "p_indirect", "p_total")]
base$variantes_direct_significatif <- sum(sens$p_direct < .05)
obs <- c(obs, ligne("SLX", unlist(base)))

effectifs_hcp <- c(setNames(hcp$n, hcp$arrondissement),
                   setNames(hcp$attendu, paste(hcp$arrondissement, "attendu")))
obs <- c(obs, ligne("Arrondissements", effectifs_hcp))
for (i in seq_along(zeta)) {
  obs <- c(obs, ligne(sprintf("zeta %.1f", zeta[i]), unlist(t6[i, 3:7])))
}
obs <- c(obs, ligne("SAR", c(minimum_surface = zeta[which.min(t6$EQM_1000)],
                            minimum_complet = zeta[which.min(t6_complet$EQM_1000)],
                            rho_sans_liens_internes = rho_externe)))

# 2. Même nombre de décimales que dans le rapport
arrondir <- function(x, cible) {
  if (is.na(x) || grepl("(", cible, fixed = TRUE)) return(x)
  if (startsWith(cible, "<")) {
    if (as.numeric(x) < as.numeric(sub("<", "", cible))) return(cible)
    return(x)
  }
  dec <- if (grepl(".", cible, fixed = TRUE)) nchar(sub(".*[.]", "", cible)) else 0
  sprintf("%.*f", dec, as.numeric(x))
}
stopifnot(!anyDuplicated(names(obs)))
calcul <- obs[paste(ref$bloc, ref$indicateur)]
ref$calcul <- mapply(arrondir, calcul, ref$rapport, USE.NAMES = FALSE)
ref$etat <- ifelse(is.na(ref$calcul), "Non calculé",
                   ifelse(ref$calcul == ref$rapport, "Conforme", "Écart"))
exporter(ref, "verification")
if (any(ref$etat != "Conforme")) {
  print(ref[ref$etat != "Conforme", ], row.names = FALSE)
  stop("Certains résultats diffèrent du rapport.")
}
message(nrow(ref), " valeurs conformes au rapport après arrondi.")

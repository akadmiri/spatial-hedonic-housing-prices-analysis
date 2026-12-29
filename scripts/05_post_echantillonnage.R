# 1. Ménages du RGPH 2024 et annonces par arrondissement
hcp <- lire("menages")
groupes <- split(seq_len(nrow(local)), s$code_hcp[id])
hcp <- hcp[match(names(groupes), hcp$code_hcp), ]
stopifnot(!anyNA(hcp), !anyDuplicated(hcp$code_hcp), nrow(hcp) == 10)
hcp$n <- lengths(groupes)
hcp$attendu <- nrow(local) * prop.table(hcp$menages_2024)
# L'arrondissement le moins représenté par ménage fixe la taille de l'échantillon.
ratio <- min(hcp$n / hcp$menages_2024)
hcp$cible <- floor(ratio * hcp$menages_2024 + 1e-9)
exporter(hcp, "arrondissements")

# 2. Voisinage des annonces
# Même secteur et trois secteurs voisins, sans l'annonce elle-même.
voisinage <- function(y, secteur, interne = TRUE) {
  n <- tabulate(secteur, nrow(W))
  present <- n > 0
  n <- n[present]
  adj <- 1 * (W[present, present] > 0)
  diag(adj) <- as.numeric(interne)
  g <- match(secteur, which(present))
  total <- rowsum(y, g)
  nb <- pmax(drop(adj %*% n) - interne, 1)
  wy <- (drop(adj %*% total)[g] - interne*y) / nb[g]

  # Calcul du déterminant par blocs de secteurs
  M <- (sweep(adj, 2, n, "*") - diag(as.numeric(interne), length(n))) / nb
  valeurs <- eigen(M, only.values = TRUE)$values
  logdet <- function(rho) {
    sum(log(Mod(1 - rho*valeurs))) + sum((n-1) * log1p(rho*interne/nb))
  }
  list(wy = wy, logdet = logdet)
}

# 3. Estimation du SAR
sar <- function(y, X, voisin) {
  m <- lm.fit(X, cbind(y, voisin$wy))
  rss <- crossprod(m$residuals) / length(y)
  variance <- function(r) rss[1,1] - 2*r*rss[1,2] + r^2*rss[2,2]
  critere <- function(r) length(y)/2 * log(variance(r)) - voisin$logdet(r)
  rho <- optimize(critere, c(-.9, .99), tol = 1e-8)$minimum
  b <- m$coefficients["log_surface", ]
  beta <- b[1] - rho*b[2]

  # Variance du coefficient en tenant compte de l'estimation de rho
  h <- 1e-3
  var_rho <- h^2 / (critere(rho+h) + critere(rho-h) - 2*critere(rho))
  cols <- m$qr$pivot[seq_len(m$rank)]
  V <- solve(crossprod(X[, cols]))
  var_beta <- variance(rho) * V["log_surface", "log_surface"] + b[2]^2 * var_rho
  unname(c(rho, beta, var_beta))
}

y <- local$log_prix
simple <- model.matrix(~ log_surface, local)
complet <- model.matrix(B)

# Les deux modèles portent sur le même tirage.
estimer <- function(k) {
  v <- voisinage(y[k], id[k])
  c(sar(y[k], simple[k, ], v), sar(y[k], complet[k, ], v))
}

# 4. Un calcul sans retrait, puis 300 tirages par valeur positive de zeta
tirages <- function(zeta) {
  garder <- round(hcp$n - zeta * (hcp$n - hcp$cible))
  valeurs <- replicate(if (zeta == 0) 1 else 300, {
    k <- unlist(Map(function(g, n) sort(g[sample.int(length(g), n)]), groupes, garder))
    estimer(k)
  })
  rowMeans(valeurs)
}

set.seed(graine)
zeta <- c(0, .2, .4, .6, .8, 1)
estimations <- t(sapply(zeta, tirages))
effectif <- sapply(zeta, function(z) sum(round(hcp$n - z*(hcp$n - hcp$cible))))

# 5. EQM du coefficient de la surface
# Pour chaque modèle, la référence est le coefficient moyen obtenu à zeta = 1.
bilan <- function(m, modele) {
  reference <- m[zeta == 1, 2]
  ecart <- m[,2] - reference
  data.frame(modele, zeta, annonces = effectif, rho = m[,1], beta = m[,2],
             ecart_pct = 100*abs(ecart / reference), EQM_1000 = 1000*(m[,3] + ecart^2))
}
t6 <- bilan(estimations[, 1:3], "Surface")
t6_complet <- bilan(estimations[, 4:6], "Complet")
exporter(rbind(t6, t6_complet), "06_post_echantillonnage")

# Variante du modèle complet sans liens entre annonces du même secteur
rho_externe <- sar(y, complet, voisinage(y, id, interne = FALSE))[1]

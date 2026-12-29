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

load("travail/echantillon.RData")
graine <- 24122026
RNGkind("Mersenne-Twister", "Inversion", "Rejection")

# 1. Modèles hédoniques ----

f <- log_prix ~ log_surface + pieces + sdb + etage + vendeur + ville + mois
A <- lm(f, data = df)

# Même échantillon pour comparer les modèles B, C et D
B <- lm(f, data = local)
C <- lm(update(f, . ~ . - ville + cle), data = local)
f_texte <- reformulate(c(attr(terms(C), "term.labels"), mentions), "log_prix")
D <- lm(f_texte, data = local)
stopifnot(nobs(A) == nrow(df), nobs(B) == nrow(local),
          identical(rownames(B$model), rownames(C$model)),
          identical(rownames(C$model), rownames(D$model)))

# Erreurs-types groupées par secteur (CR1)
estimation <- function(modele, groupe) {
  X <- model.matrix(modele)
  n <- nrow(X)
  U <- rowsum(X * residuals(modele), groupe)
  g <- nrow(U)
  correction <- g/(g-1) * (n-1)/df.residual(modele)
  V <- solve(crossprod(X))
  et <- sqrt(correction * diag(V %*% crossprod(U) %*% V))
  beta <- coef(modele)
  p <- 2 * pt(-abs(beta / et), g-1)
  etoiles <- ifelse(p < .01, "***", ifelse(p < .05, "**", ifelse(p < .1, "*", "")))
  chiffre <- sprintf("%.3f%s (%.3f)", beta, etoiles, et)
  noms <- c("log_surface", "sdb2", "sdb3+", "vendeurSTORE", "villeSalé", "haut_standing", "neuf")
  c(chiffre[match(noms, names(beta))], n, sprintf("%.3f", summary(modele)$adj.r.squared))
}

tableau3 <- data.frame(
  variable = c("Log de la surface", "2 salles de bains", "3 salles de bains ou plus",
               "Vendeur professionnel", "Salé", "Haut standing", "Neuf", "Annonces", "R² ajusté"),
  A = estimation(A, df$cle), B = estimation(B, local$cle), C = estimation(C, local$cle),
  D = estimation(D, local$cle)
)
exporter(tableau3, "03_modeles")

# Test de Hausman
# Effets aléatoires par secteur et indicatrice de ville
hausman <- function() {
  X <- model.matrix(B)
  y <- local$log_prix
  n <- secteurs$n
  xm <- rowsum(X, id) / n
  ym <- drop(rowsum(y, id) / n)

  ajuster <- function(ratio) {
    poids <- 1 - 1/sqrt(1 + n * ratio)
    xr <- X - poids[id] * xm[id, ]
    yr <- y - poids[id] * ym[id]
    m <- lm.fit(xr, yr)
    ddl <- m$df.residual
    critere <- ddl * log(sum(m$residuals^2)/ddl) + sum(log1p(n*ratio)) +
      as.numeric(determinant(crossprod(xr))$modulus)
    list(critere = critere, beta = m$coefficients, V = solve(crossprod(xr)),
         sigma2 = sum(m$residuals^2)/ddl)
  }

  # REML et variance résiduelle commune pour le test
  opt <- optimize(function(r) ajuster(r)$critere, c(0, 100), tol = 1e-8)
  re <- ajuster(opt$minimum)
  noms <- setdiff(intersect(names(coef(B)), names(coef(C))), "(Intercept)")
  ecart <- coef(C)[noms] - re$beta[noms]
  V <- re$sigma2 * (vcov(C)[noms, noms] / sigma(C)^2 - re$V[noms, noms])
  H <- drop(crossprod(ecart, solve(V, ecart)))
  c(elasticite_aleatoire = unname(re$beta["log_surface"]), Hausman = H,
    p_Hausman = pchisq(H, length(noms), lower.tail = FALSE))
}

# Gain d'ajustement en remplaçant la ville par les effets fixes de secteur
fisher <- anova(B, C)
tests <- c(baisse_SCR_pct = 100*(1-deviance(C)/deviance(B)),
           Fisher = fisher$F[2], p_Fisher = fisher[["Pr(>F)"]][2], hausman())
exporter(as.data.frame(t(tests)), "tests_secteur")

# 2. Primes de localisation et autocorrélation spatiale ----

# Primes de localisation du modèle C
s <- secteurs
s$prix_m2 <- as.numeric(tapply(local$prix_m2, id, median))
s$prime <- coef(C)[match(paste0("cle", s$cle), names(coef(C)))]
s$prime[s$cle == C$xlevels$cle[1]] <- 0
s$prime <- s$prime + unname(coef(C)[1])

# Écart à la moyenne des primes de chaque ville
s$centree <- s$prime - ave(s$prime, s$ville)
s$prime_pct <- 100 * expm1(s$centree)
stopifnot(!anyNA(s$prime))

# Trois voisins par secteur, à partir des repères géographiques
voisins <- function(d, k = 3) {
  lat <- d$lat * pi/180
  lon <- d$lon * pi/180
  h <- sin(outer(lat, lat, "-")/2)^2 +
       outer(cos(lat), cos(lat)) * sin(outer(lon, lon, "-")/2)^2
  diag(h) <- Inf
  W <- matrix(0, nrow(d), nrow(d))
  for (i in seq_len(nrow(d))) W[i, order(h[i, ])[1:k]] <- 1/k
  W
}

W <- voisins(s)
stopifnot(all(rowSums(W) == 1), all(diag(W) == 0), all(rowSums(W > 0) == 3))
exporter(data.frame(cle = s$cle, setNames(as.data.frame(W), s$cle), check.names = FALSE), "W")
s$voisins <- apply(W, 1, function(w) paste(s$secteur[w > 0], collapse = ", "))

# Indice global de Moran
moran <- function(x, groupe, B = 9999) {
  z <- x - mean(x)
  indice <- function(t) sum(t * (W %*% t)) / sum(t^2)
  obs <- indice(z)
  groupes <- split(seq_along(z), groupe)
  set.seed(graine)
  sim <- replicate(B, {
    p <- z
    for (j in groupes) p[j] <- sample(z[j])
    indice(p)
  })
  c(I = obs, p = (1 + sum(sim >= obs-1e-12))/(B+1))
}

# On permute les primes sur les 28 secteurs, puis dans chaque ville après centrage.
global <- rbind(moran(s$prime, rep(1, nrow(s))), moran(s$centree, s$ville))
exporter(data.frame(primes = c("Brutes", "Centrées par ville"), global), "moran")

# Moran local et Gi de Getis-Ord, sans le secteur lui-même
localiser <- function(i) {
  x <- s$centree
  w <- W[i, -i]
  lag <- sum(w * x[-i])
  et <- sqrt(var(x[-i]) * sum((w - mean(w))^2))
  moyenne <- mean(x[-i])
  gi <- (lag - moyenne) / et
  facteur <- x[i] / mean(x^2)
  Ii <- facteur * lag
  zi <- (Ii - facteur * moyenne) / (abs(facteur) * et)
  c(I_local = Ii, p_I = 2*pnorm(-abs(zi)), Gi_standardise = gi, p_Gi = 2*pnorm(-abs(gi)))
}

loc <- as.data.frame(t(sapply(seq_len(nrow(s)), localiser)))
loc$p_I_BH <- p.adjust(loc$p_I, "BH")
loc$p_Gi_BH <- p.adjust(loc$p_Gi, "BH")
exporter(cbind(s[c("ville", "secteur", "n", "prix_m2", "prime", "centree", "prime_pct", "voisins")],
               loc), "primes_secteurs")

# Prix médians et primes par rapport à la ville
fond <- lire("contours")
polygones <- split(fond, interaction(fond$code_hcp, fond$partie, drop = TRUE))
carte <- function(classe, palette, titre, unite) {
  plot(range(s$lon) + c(-.012, .012), range(s$lat) + c(-.004, .006),
       asp = 1/cos(mean(s$lat) * pi/180), axes = FALSE, xlab = "", ylab = "", type = "n")
  for (p in polygones) polygon(p$lon, p$lat, col = "#F4F4F2", border = "#C3C7C5", lwd = .7)
  points(s$lon, s$lat, pch = 21, bg = palette[classe], col = "white",
         lwd = 1.2, cex = 1.5 + sqrt(s$n)/6)
  points(s$lon, s$lat, pch = 21, col = "#6B7775", lwd = .5, cex = 1.62 + sqrt(s$n)/6)
  noms <- c("Souissi", "Hay Riad", "Agdal", "Hay Nahda", "Yacoub El Mansour",
            "Hay Oued Dahab", "Bettana", "Sala El Jadida")
  i <- match(noms, s$secteur)
  text(s$lon[i], s$lat[i], noms, pos = c(4,4,4,4,2,4,4,2), offset = .85,
       cex = .78, col = "#253B3B")
  title(main = titre, adj = 0, line = .6, cex.main = 1.02, col.main = "#253B3B")
  legend("topleft", levels(classe), pt.bg = palette, col = "#6B7775", pch = 21, pt.cex = 1.6,
         title = unite, title.adj = 0, bty = "n", cex = .82, text.col = "#253B3B")
}

prix <- cut(s$prix_m2, c(-Inf, 8000, 12000, 18000, Inf),
            c("moins de 8 000", "8 000 à 12 000", "12 000 à 18 000", "plus de 18 000"))
primes <- cut(s$prime_pct, c(-Inf, -20, -5, 5, 20, Inf),
              c("moins de −20 %", "−20 à −5 %", "−5 à +5 %", "+5 à +20 %", "plus de +20 %"))

png(file.path(sortie, "carte_1.png"), width = 2400, height = 900, res = 220)
par(mfrow = c(1, 2), mar = c(.3, .3, 2, .3))
carte(prix, c("#D4E8E3", "#8DB9B3", "#548985", "#215F65"),
      "a. Prix médian affiché", "DH par m²")
carte(primes, c("#B65F3D", "#E3B59F", "#DEDEDA", "#8DB9B3", "#215F65"),
      "b. Prime du secteur, à caractéristiques égales", "Par rapport à sa ville")
invisible(dev.off())

# 3. Densité commerciale et modèles spatiaux ----

# Jointure des aménités par ville et secteur
a <- lire("amenites")
cle <- paste(a$ville, a$secteur, sep = " | ")
stopifnot(!anyDuplicated(cle), all(s$cle %in% cle))
a <- a[match(s$cle, cle), ]
stopifnot(!anyDuplicated(lieux$id_overture))
stopifnot(!anyNA(a), all(a$commerces_1km > 0), all(a$ecoles_1km > 0))
a$log_ecoles <- log(a$ecoles_1km)
a$log_commerces <- log(a$commerces_1km)

# Une régression par aménité avec une indicatrice pour Salé
variables <- c("dist_tram_km", "dist_mer_km", "dist_centre_km", "log_ecoles", "log_commerces")
essais <- lapply(variables, function(nom) {
  x <- a[[nom]]
  test <- summary(lm(prime ~ ville + x, data = s))
  data.frame(variable = nom, beta = test$coef["x", 1], p = test$coef["x", 4])
})
effets <- do.call(rbind, essais)
# Correction de Holm sur les cinq tests
effets$p_Holm <- p.adjust(effets$p, "holm")
exporter(effets, "tests_amenites")

# Tests LM avant et après ajout de la ville et des commerces voisins
prime <- s$prime
x <- a$log_commerces
wx <- drop(W %*% x)
m1 <- lm(prime ~ x)
m2 <- lm(prime ~ ville + x, data = s)
m3 <- lm(prime ~ ville + x + wx, data = s)

tests_lm <- function(m) {
  u <- residuals(m)
  v <- mean(u^2)
  tr <- sum(W^2 + W*t(W))
  r <- qr.resid(m$qr, drop(W %*% fitted(m)))
  J <- tr + sum(r^2)/v
  lag <- sum(u * (W %*% prime))/v
  err <- sum(u * (W %*% u))/v
  c(LMlag = lag^2/J, LMerr = err^2/tr, RLMlag = (lag-err)^2/(J-tr),
    RLMerr = (err-tr*lag/J)^2 / (tr*(1-tr/J)))
}

lm_stats <- rbind(commerces = tests_lm(m1), commerces_ville = tests_lm(m2),
                  commerces_ville_voisins = tests_lm(m3))
p_lm <- pchisq(lm_stats, 1, lower.tail = FALSE)
colnames(p_lm) <- paste0("p_", colnames(p_lm))
exporter(data.frame(etape = rownames(lm_stats), lm_stats, p_lm), "04_tests_LM")

# Vraisemblance concentrée et effets de la densité commerciale
spatial <- function(type) {
  retard <- type %in% c("SAR", "SDM")
  erreur <- type == "SEM"
  voisin <- type %in% c("SLX", "SDM")
  X <- model.matrix(if (voisin) m3 else m2)
  n <- nrow(X)
  I <- diag(n)

  ajuster <- function(r) {
    M <- I - r*W
    m <- lm.fit(if (erreur) M %*% X else X, drop(M %*% prime))
    ll <- as.numeric(determinant(M)$modulus) -
          n/2 * (log(2*pi) + 1 + log(mean(m$residuals^2)))
    list(ll = ll, b = m$coefficients)
  }

  r <- 0
  if (retard || erreur) {
    r <- optimize(function(r) -ajuster(r)$ll, c(-.99, .99), tol = 1e-9)$minimum
  }
  m <- ajuster(r)
  rho <- if (retard) r else 0
  theta <- if (voisin) m$b["wx"] else 0
  # L'effet direct moyen correspond à la moyenne de la diagonale.
  impact <- solve(I - rho*W, m$b["x"]*I + theta*W)
  direct <- mean(diag(impact))
  total <- mean(rowSums(impact))
  k <- ncol(X) + 1 + as.integer(retard || erreur)
  # Le test LR compare chaque modèle aux MCO avec ville et commerces.
  lr <- 2 * (m$ll - as.numeric(logLik(m2)))
  ddl <- k - attr(logLik(m2), "df")
  data.frame(modele = type, rho = if (retard) rho else NA, lambda = if (erreur) r else NA,
             theta = if (voisin) theta else NA, direct, indirect = total - direct, total,
             AIC = 2*k - 2*m$ll, p_LR = if (ddl > 0) pchisq(lr, ddl, lower.tail = FALSE) else NA,
             row.names = NULL)
}

modeles <- c("MCO", "SAR", "SEM", "SLX", "SDM")
t5 <- do.call(rbind, lapply(modeles, spatial))
exporter(t5, "05_modeles_spatiaux")

# Sensibilité du SLX au rayon, au nombre de voisins et à Souissi
en_km <- function(d) cbind(d$lon * 111.32 * cos(34.02*pi/180), d$lat * 110.92)
S <- en_km(s)
Q <- en_km(subset(lieux, genre == "commerce"))
distances <- sqrt(outer(S[,1], Q[,1], "-")^2 + outer(S[,2], Q[,2], "-")^2)
stopifnot(all(rowSums(distances <= 1) == a$commerces_1km))

slx <- function(k, rayon = 1, sans_souissi = FALSE) {
  d <- s
  d$x <- log(rowSums(distances <= rayon))
  d$wx <- drop(voisins(d, k) %*% d$x)
  # Pour cette variante, on retire Souissi après le calcul de Wx.
  if (sans_souissi) d <- subset(d, secteur != "Souissi")
  m <- lm(prime ~ ville + x + wx, data = d)
  t <- summary(m)$coef
  total <- sum(t[c("x", "wx"), 1])
  et <- sqrt(sum(vcov(m)[c("x", "wx"), c("x", "wx")]))
  data.frame(k, rayon_km = rayon, sans_souissi, direct = t["x", 1], p_direct = t["x", 4],
             indirect = t["wx", 1], p_indirect = t["wx", 4], total,
             p_total = 2*pt(-abs(total/et), df.residual(m)))
}

sens <- rbind(slx(3), slx(2), slx(4), slx(5), slx(6), slx(3, .75), slx(3, 1.5),
              slx(3, sans_souissi = TRUE))
exporter(sens, "sensibilite_SLX")

# 4. Post-échantillonnage ----

# Ménages du RGPH 2024 et annonces par arrondissement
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

# Voisinage des annonces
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

# Estimation du SAR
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

# Un calcul sans retrait, puis 300 tirages par valeur positive de zeta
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

# EQM du coefficient de la surface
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

cat("Tableaux et carte disponibles dans results/.\n")

# 1. Jointure des aménités par ville et secteur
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

# 2. Tests LM avant et après ajout de la ville et des commerces voisins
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

# 3. Vraisemblance concentrée et effets de la densité commerciale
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

# 4. Sensibilité du SLX au rayon, au nombre de voisins et à Souissi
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

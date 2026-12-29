# 1. Primes de localisation du modèle C
s <- secteurs
s$prix_m2 <- as.numeric(tapply(local$prix_m2, id, median))
s$prime <- coef(C)[match(paste0("cle", s$cle), names(coef(C)))]
s$prime[s$cle == C$xlevels$cle[1]] <- 0
s$prime <- s$prime + unname(coef(C)[1])

# Écart à la moyenne des primes de chaque ville
s$centree <- s$prime - ave(s$prime, s$ville)
s$prime_pct <- 100 * expm1(s$centree)
stopifnot(!anyNA(s$prime))

# 2. Trois voisins par secteur, à partir des repères géographiques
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

# 3. Indice global de Moran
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

# 4. Moran local et Gi de Getis-Ord, sans le secteur lui-même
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

# 5. Prix médians et primes par rapport à la ville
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

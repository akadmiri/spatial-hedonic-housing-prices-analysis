# 1. Sélection des annonces
df <- lire("avito")
geo <- lire("secteurs")
pilote <- lire("pilote")
lieux <- lire("points")
textes <- lire("indicateurs_texte")
mentions <- setdiff(names(textes), "adId")
stopifnot(!anyDuplicated(textes$adId), all(as.matrix(textes[mentions]) %in% 0:1))
stopifnot(!anyDuplicated(pilote$id_annonce), !anyDuplicated(geo[c("ville", "secteur")]))

# Les 36 annonces du pilote restent à part.
stopifnot(!any(pilote$id_annonce %in% df$id))
effectifs <- c(pilote_exclu = nrow(pilote), extrait = nrow(df))
df <- df[!duplicated(df$id), ]
effectifs["identifiants"] <- nrow(df)
stopifnot(setequal(df$id, textes$adId))
df[mentions] <- textes[match(df$id, textes$adId), mentions]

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

# 4. Modèles hédoniques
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

# 5. Test de Hausman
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
cat(nrow(df), "annonces retenues dont", nrow(local), "dans", nrow(secteurs), "secteurs.\n")

## ----setup, include=FALSE-----------------------------------------------------
knitr::opts_chunk$set(
  echo       = TRUE,
  warning    = FALSE,
  message    = FALSE,
  fig.align  = "center",
  fig.width  = 8.5,
  fig.height = 5.0,
  dpi        = 300
)

suppressPackageStartupMessages({
  library(tidyverse)
  library(scales)
  library(knitr)
  library(patchwork)
  library(broom)
})

# Resolucao explicita de conflitos de namespace (DSBOX Unit 2)
filter <- dplyr::filter
select <- dplyr::select
lag    <- dplyr::lag

# Evita gerar Rplots.pdf quando o script .R extraido (tangle) roda via Rscript no terminal
if (!interactive() && is.null(knitr::current_input())) {
  grDevices::pdf(NULL)
}

# Caminhos relativos robustos (funciona rodando na raiz etapa3/ ou dentro de etapa3/notebook/)
root_dir <- if (dir.exists("data")) "." else ".."
dir_data <- file.path(root_dir, "data")
dir_doe  <- file.path(root_dir, "doe")
dir_proc <- file.path(root_dir, "data", "processed")
dir_gfx  <- file.path(root_dir, "graphics")
dir.create(dir_proc, recursive = TRUE, showWarnings = FALSE)
dir.create(dir_gfx,  recursive = TRUE, showWarnings = FALSE)

# Paleta colorblind-safe Okabe-Ito sem verde puro (Checklist Tableau / ERAD 2020)
paleta_layout <- c(
  "AoS" = "#D55E00",  # Vermelho-laranja
  "SoA" = "#0072B2"   # Azul profundo
)
formas_layout <- c(
  "AoS" = 17,         # Triangulo solido (legivel em P&B)
  "SoA" = 16          # Circulo solido   (legivel em P&B)
)

paleta_estrutura <- c(
  "Spatial Hash" = "#0072B2",
  "BVH"          = "#CC79A7",
  "QuadTree"     = "#D55E00"
)
formas_estrutura <- c(
  "Spatial Hash" = 16,
  "BVH"          = 15,
  "QuadTree"     = 17
)

theme_artigo <- function(base_size = 11) {
  theme_bw(base_size = base_size, base_family = "sans") %+replace%
    theme(
      plot.title       = element_text(size = base_size + 1.5, face = "bold", hjust = 0, margin = margin(b = 4)),
      plot.subtitle    = element_text(size = base_size - 0.5, color = "grey30", hjust = 0, margin = margin(b = 8)),
      plot.title.position = "plot",
      axis.title       = element_text(size = base_size, face = "bold"),
      axis.text        = element_text(size = base_size - 1, color = "black"),
      legend.title     = element_text(size = base_size - 0.5, face = "bold"),
      legend.text      = element_text(size = base_size - 0.5),
      legend.position  = "bottom",
      panel.grid.minor = element_blank(),
      panel.grid.major = element_line(color = "grey88", linewidth = 0.3),
      strip.background = element_rect(fill = "grey93", color = "grey40", linewidth = 0.4),
      strip.text       = element_text(size = base_size - 0.5, face = "bold")
    )
}

salvar_fig <- function(plot_obj, nome_base, width = 7.5, height = 4.4) {
  ggsave(file.path(dir_gfx, paste0(nome_base, ".png")), plot_obj, width = width, height = height, dpi = 600)
  ggsave(file.path(dir_gfx, paste0(nome_base, ".pdf")), plot_obj, width = width, height = height, device = cairo_pdf)
}


## ----metadados----------------------------------------------------------------
meta_path <- file.path(dir_data, "campanha1_raw_metadata.txt")
if (file.exists(meta_path)) {
  meta_lines <- readLines(meta_path)
  cat(paste(meta_lines[1:min(38, length(meta_lines))], collapse = "\n"))
} else {
  cat("Arquivo de metadados nao encontrado.")
}


## ----carga-dados--------------------------------------------------------------
formatar_fatores <- function(df) {
  df %>%
    mutate(
      estrutura_raw = estrutura,
      estrutura = factor(
        estrutura,
        levels = c("spatial_hash", "bvh", "quadtree"),
        labels = c("Spatial Hash", "BVH", "QuadTree")
      ),
      layout = factor(
        layout,
        levels = c("aos", "soa"),
        labels = c("AoS", "SoA")
      ),
      dist = factor(
        dist,
        levels = c("uniform", "clustered"),
        labels = c("Uniforme", "Agrupada (Clustered)")
      ),
      ipc            = instructions / cycles,
      ins_per_query  = instructions / total_queries,
      cyc_per_query  = cycles / total_queries,
      l1d_m_per_q    = l1d_misses / total_queries,
      llc_m_per_q    = llc_misses / total_queries,
      br_m_per_q     = branch_misses / total_queries,
      l1d_miss_pct   = 100 * l1d_misses / pmax(1, l1d_loads),
      llc_miss_pct   = 100 * llc_misses / pmax(1, llc_loads),
      mpki_l1d       = 1000 * l1d_misses / pmax(1, instructions),
      mpki_llc       = 1000 * llc_misses / pmax(1, instructions),
      build_ms       = build_us / 1000.0,
      # Tempo estimado de 1 quadro completo (Build + 5.000 queries) em ms (orcamento 60 FPS = 16.67 ms)
      frame_5k_ms    = (build_us + 5000 * query_lat_us) / 1000.0
    )
}

df_piloto <- read_csv(file.path(dir_data, "piloto_raw.csv"),    show_col_types = FALSE) %>% formatar_fatores()
df_c1     <- read_csv(file.path(dir_data, "campanha1_raw.csv"), show_col_types = FALSE) %>% formatar_fatores()

auditar <- function(df, nome) {
  mcheck <- df %>%
    group_by(densidade, dist, raio, replicacao) %>%
    summarise(n_uniq_matches = n_distinct(matches), .groups = "drop")

  tibble(
    Campanha                 = nome,
    Execucoes                = nrow(df),
    Perf_Enabled_Min_Pct     = min(df$perf_enabled_pct),
    Zeros_Instructions       = sum(df$instructions == 0),
    Zeros_L1d_Misses         = sum(df$l1d_misses == 0),
    Divergencias_Matches     = sum(mcheck$n_uniq_matches > 1),
    Freq_Mediana_MHz         = round(median(df$cpu_freq_khz) / 1000, 1),
    Pct_Runs_Acima_4500MHz   = round(100 * mean(df$cpu_freq_khz >= 4500000), 2)
  )
}

tab_auditoria <- bind_rows(
  auditar(df_piloto, "Piloto (3x2x5 x 10)"),
  auditar(df_c1,     "Campanha Principal (3x2x5 x 31)")
)
kable(tab_auditoria, caption = "Auditoria de integridade, corretude e qualidade do perf stat nos logs brutos.")


## ----piloto-dimensionamento---------------------------------------------------
res_piloto <- df_piloto %>%
  group_by(estrutura, layout, densidade) %>%
  summarise(
    n_obs      = n(),
    lat_mean   = mean(query_lat_us),
    lat_sd     = sd(query_lat_us),
    cv_pct     = 100 * lat_sd / lat_mean,
    n_req_5pct = ceiling((1.96 * lat_sd / (0.05 * lat_mean))^2),
    .groups    = "drop"
  )

cat(sprintf("Piloto — CV%%: mediana = %.2f%%, max = %.2f%%\n",
            median(res_piloto$cv_pct), max(res_piloto$cv_pct)))
cat(sprintf("Piloto — n requerido (±5%%, IC 95%%): mediana = %d, p90 = %.1f, max = %d\n",
            median(res_piloto$n_req_5pct), quantile(res_piloto$n_req_5pct, 0.90), max(res_piloto$n_req_5pct)))

kable(res_piloto %>% arrange(desc(n_req_5pct)) %>% head(10),
      digits = 4,
      caption = "Top 10 cenarios de maior variabilidade no Piloto e numero de replicas requeridas (precisao +-5%, IC 95%).")


## ----funcao-4plot-------------------------------------------------------------
gerar_4plot <- function(vetor_x, ordem, titulo_geral) {
  d <- tibble(ordem = ordem, val = vetor_x) %>% arrange(ordem)
  d_lag <- tibble(x_i = d$val[-nrow(d)], x_next = d$val[-1])
  r_lag1 <- cor(d_lag$x_i, d_lag$x_next, use = "complete.obs")

  p_seq <- ggplot(d, aes(x = ordem, y = val)) +
    geom_line(color = "#0072B2", alpha = 0.6, linewidth = 0.35) +
    geom_point(color = "#0072B2", size = 0.9, alpha = 0.6) +
    geom_hline(yintercept = mean(d$val), linetype = "dashed", color = "#D55E00") +
    labs(title = "1. Sequência", x = "Ordem de execução", y = "Valor / Resíduo padronizado") +
    theme_artigo(base_size = 9.5)

  p_lag <- ggplot(d_lag, aes(x = x_i, y = x_next)) +
    geom_point(color = "#0072B2", alpha = 0.5, size = 1.2) +
    labs(title = sprintf("2. Defasagem Lag 1 (r = %.3f)", r_lag1),
         x = expression(x[i]), y = expression(x[i+1])) +
    theme_artigo(base_size = 9.5)

  p_hist <- ggplot(d, aes(x = val)) +
    geom_histogram(aes(y = after_stat(density)), bins = 25, fill = "#56B4E9", color = "grey25", alpha = 0.75) +
    geom_density(color = "#D55E00", linewidth = 0.8) +
    labs(title = "3. Histograma + Densidade", x = "Valor / Resíduo padronizado", y = "Densidade") +
    theme_artigo(base_size = 9.5)

  p_qq <- ggplot(d, aes(sample = val)) +
    stat_qq(color = "#0072B2", alpha = 0.6, size = 1.1) +
    stat_qq_line(color = "#D55E00", linewidth = 0.7) +
    labs(title = "4. QQ-plot Normal", x = "Quantis teóricos", y = "Quantis amostrais") +
    theme_artigo(base_size = 9.5)

  (p_seq | p_lag) / (p_hist | p_qq) +
    plot_annotation(title = titulo_geral,
                    theme = theme(plot.title = element_text(size = 12, face = "bold")))
}


## ----4plot-piloto, fig.height=5.8---------------------------------------------
piloto_z <- df_piloto %>%
  group_by(estrutura, layout, densidade) %>%
  mutate(z_lat = (query_lat_us - mean(query_lat_us)) / sd(query_lat_us)) %>%
  ungroup()

gerar_4plot(piloto_z$z_lat, piloto_z$ordem_execucao,
            "4-Plot (NIST) — Estudo Piloto (resíduos intra-tratamento padronizados)")


## ----4plot-campanha1, fig.height=5.8------------------------------------------
c1_z <- df_c1 %>%
  group_by(estrutura, layout, densidade) %>%
  mutate(z_lat = (query_lat_us - mean(query_lat_us)) / sd(query_lat_us)) %>%
  ungroup()

gerar_4plot(c1_z$z_lat, c1_z$ordem_execucao,
            "4-Plot (NIST) — Campanha 1 (930 execuções aleatorizadas, z-score intra-tratamento)")


## ----freq-campanha1, fig.height=3.4-------------------------------------------
ggplot(df_c1, aes(x = ordem_execucao, y = cpu_freq_khz / 1000)) +
  geom_point(alpha = 0.55, size = 1.0, color = "#0072B2") +
  labs(title = "Monitoramento da Frequência Instantânea do P-core 0 — Campanha 1",
       subtitle = "Verificação de estabilidade térmica / throttling ao longo das 930 execuções",
       x = "Ordem cronológica de execução", y = "Frequência da CPU 0 (MHz)") +
  theme_artigo(base_size = 10)


## ----4plot-individual, fig.height=5.8-----------------------------------------
sub_sh <- df_c1 %>% filter(estrutura == "Spatial Hash", layout == "SoA", densidade == 100000)
gerar_4plot(sub_sh$query_lat_us, sub_sh$ordem_execucao,
            "4-Plot Individual — Campanha 1: Spatial Hash (SoA), N = 100.000 (n = 31)")


## ----resumo-campanha1---------------------------------------------------------
res_c1 <- df_c1 %>%
  group_by(estrutura, layout, densidade) %>%
  summarise(
    n             = n(),
    lat_mean      = mean(query_lat_us),
    lat_sd        = sd(query_lat_us),
    lat_ci95      = qt(0.975, df = n - 1) * lat_sd / sqrt(n),
    lat_median    = median(query_lat_us),
    lat_siqr      = IQR(query_lat_us) / 2,
    cv_pct        = 100 * lat_sd / lat_mean,
    build_mean_ms = mean(build_ms),
    build_ci95_ms = qt(0.975, df = n - 1) * sd(build_ms) / sqrt(n),
    ipc_mean      = mean(ipc),
    ipc_ci95      = qt(0.975, df = n - 1) * sd(ipc) / sqrt(n),
    ins_q_mean    = mean(ins_per_query),
    l1m_q_mean    = mean(l1d_m_per_q),
    l1m_q_ci95    = qt(0.975, df = n - 1) * sd(l1d_m_per_q) / sqrt(n),
    llcm_q_mean   = mean(llc_m_per_q),
    mpki_l1d_mean = mean(mpki_l1d),
    frame_5k_ms   = mean(frame_5k_ms),
    .groups       = "drop"
  )

write_csv(res_c1, file.path(dir_proc, "tabela_campanha1.csv"))

kable(
  res_c1 %>%
    filter(densidade %in% c(1000, 10000, 100000)) %>%
    select(estrutura, layout, densidade, lat_mean, lat_ci95, lat_median, lat_siqr,
           build_mean_ms, ipc_mean, l1m_q_mean, ins_q_mean),
  digits = 3,
  caption = "Sumário estatístico da Campanha 1 (N = 1k, 10k e 100k; n = 31 réplicas por cenário)."
)


## ----speedup-test-campanha1---------------------------------------------------
executar_speedup_test <- function(x_aos, y_soa, alpha = 0.05) {
  # 1. Protocolo da Media (Fig. 1 Touati et al., 2012)
  p_shap_x <- shapiro.test(x_aos)$p.value
  p_shap_y <- shapiro.test(y_soa)$p.value
  ambos_normais <- (p_shap_x > alpha) && (p_shap_y > alpha)

  p_var <- var.test(x_aos, y_soa)$p.value
  var_igual <- (p_var > alpha)
  tt_unpaired <- t.test(x_aos, y_soa, alternative = "greater", var.equal = var_igual)

  # 2. Protocolo da Mediana e P[X > Y] > 1/2 (Fig. 2 Touati et al., 2012)
  p_ks <- suppressWarnings(ks.test(x_aos - median(x_aos), y_soa - median(y_soa))$p.value)
  wt <- suppressWarnings(wilcox.test(x_aos, y_soa, alternative = "greater"))
  prob_x_gt_y <- mean(outer(x_aos, y_soa, ">"))

  # 3. Blocking pareado multiplicativo (Aula 22): log(AoS / SoA)
  log_ratio <- log(x_aos / y_soa)
  tt_paired <- t.test(log_ratio, conf.level = 1 - alpha)
  sp_geom   <- exp(mean(log_ratio))
  sp_ci_low <- exp(tt_paired$conf.int[1])
  sp_ci_hi  <- exp(tt_paired$conf.int[2])

  tibble(
    sp_mean         = mean(x_aos) / mean(y_soa),
    sp_median       = median(x_aos) / median(y_soa),
    sp_paired_geom  = sp_geom,
    sp_ci95_low     = sp_ci_low,
    sp_ci95_high    = sp_ci_hi,
    cor_pareada     = cor(x_aos, y_soa),
    ambos_normais   = ambos_normais,
    teste_media     = if (var_igual) "Student" else "Welch",
    p_media         = tt_unpaired$p.value,
    sig_media       = tt_unpaired$p.value <= alpha,
    ks_loc_model    = p_ks > alpha,
    p_wilcoxon      = wt$p.value,
    sig_mediana     = wt$p.value <= alpha,
    prob_aos_gt_soa = prob_x_gt_y
  )
}

df_pareado_c1 <- df_c1 %>%
  select(estrutura, densidade, replicacao, layout, query_lat_us) %>%
  pivot_wider(names_from = layout, values_from = query_lat_us)

tab_speedup_c1 <- df_pareado_c1 %>%
  group_by(estrutura, densidade) %>%
  summarise(executar_speedup_test(AoS, SoA), .groups = "drop")

write_csv(tab_speedup_c1, file.path(dir_proc, "tabela_speedup_test_c1.csv"))

kable(
  tab_speedup_c1 %>%
    select(estrutura, densidade, sp_paired_geom, sp_ci95_low, sp_ci95_high,
           sp_median, teste_media, sig_media, sig_mediana, prob_aos_gt_soa),
  digits = 3,
  caption = "Speedup puro de Layout (AoS / SoA) por Estrutura e Densidade — Blocking pareado e Speedup-Test (alpha = 0.05)."
)

# Media Geometrica global por estrutura (Fleming & Wallace, 1986 — regra obrigatoria para razoes!)
tab_gmean_c1 <- tab_speedup_c1 %>%
  group_by(estrutura) %>%
  summarise(
    speedup_geom_global = exp(mean(log(sp_paired_geom))),
    speedup_min         = min(sp_paired_geom),
    speedup_max         = max(sp_paired_geom),
    cenarios_sig_med    = paste0(sum(sig_mediana), "/", n()),
    .groups             = "drop"
  )

write_csv(tab_gmean_c1, file.path(dir_proc, "tabela_gmean_layout_c1.csv"))
kable(tab_gmean_c1, digits = 3,
      caption = "Resumo agregado do ganho de Layout (AoS -> SoA) via Média Geométrica (Fleming & Wallace, 1986) e bounds [min, max].")


## ----modelos-lineares---------------------------------------------------------
m1 <- lm(log(query_lat_us) ~ estrutura + layout + log(densidade), data = df_c1)
m2 <- lm(log(query_lat_us) ~ (estrutura + layout + log(densidade))^2, data = df_c1)
m3 <- lm(log(query_lat_us) ~ estrutura * layout * log(densidade), data = df_c1)
m4 <- lm(log(query_lat_us) ~ estrutura * layout * factor(densidade), data = df_c1)

comp_modelos <- tibble(
  Modelo   = c("m1: Aditivo log(N)", "m2: Interacoes duplas log(N)",
               "m3: Interacao tripla log(N)", "m4: Fatorial saturado factor(N)"),
  Params   = c(length(coef(m1)), length(coef(m2)), length(coef(m3)), length(coef(m4))),
  R2       = c(summary(m1)$r.squared, summary(m2)$r.squared, summary(m3)$r.squared, summary(m4)$r.squared),
  R2_adj   = c(summary(m1)$adj.r.squared, summary(m2)$adj.r.squared, summary(m3)$adj.r.squared, summary(m4)$adj.r.squared),
  RSE      = c(summary(m1)$sigma, summary(m2)$sigma, summary(m3)$sigma, summary(m4)$sigma),
  AIC      = c(AIC(m1), AIC(m2), AIC(m3), AIC(m4))
)
write_csv(comp_modelos, file.path(dir_proc, "tabela_comparacao_modelos.csv"))
kable(comp_modelos, digits = 4, caption = "Seleção de modelos por parcimônia (R², R² ajustado, RSE e AIC).")

cat("\n=== Teste F entre modelos aninhados ===\n")
print(anova(m1, m2, m3, m4))


## ----alocacao-variacao--------------------------------------------------------
anova_m4 <- anova(m4) %>%
  rownames_to_column("Termo") %>%
  as_tibble() %>%
  mutate(
    Pct_Variacao = 100 * `Sum Sq` / sum(`Sum Sq`)
  )
write_csv(anova_m4, file.path(dir_proc, "tabela_anova_c1.csv"))
kable(anova_m4, digits = 4,
      caption = "Alocação de variação (ANOVA) de log(latência) na Campanha 1 (Modelo Fatorial 3 x 2 x 5).")


## ----expoentes-complexidade---------------------------------------------------
tab_expoentes <- df_c1 %>%
  group_by(estrutura, layout) %>%
  group_modify(~ {
    mod <- lm(log(query_lat_us) ~ log(densidade), data = .x)
    ci  <- confint(mod, "log(densidade)", level = 0.95)
    tibble(
      expoente_k = coef(mod)[["log(densidade)"]],
      k_ci95_low = ci[1],
      k_ci95_hi  = ci[2],
      r2_loglog  = summary(mod)$r.squared,
      rse_log    = summary(mod)$sigma
    )
  }) %>%
  ungroup()

write_csv(tab_expoentes, file.path(dir_proc, "tabela_expoentes_c1.csv"))
kable(tab_expoentes, digits = 4,
      caption = "Expoente empírico de escalabilidade k (t ~ a * N^k) por Estrutura e Layout com IC 95%.")


## ----diagnostico-residuos, fig.height=6.2-------------------------------------
diag_plot <- function(mod, ordem, titulo) {
  dd <- tibble(
    fitted  = fitted(mod),
    resid   = residuals(mod),
    std_res = rstandard(mod),
    ordem   = ordem
  )

  g1 <- ggplot(dd, aes(x = fitted, y = resid)) +
    geom_point(alpha = 0.35, size = 1.0, color = "#0072B2") +
    geom_hline(yintercept = 0, linetype = "dashed", color = "#D55E00") +
    geom_smooth(method = "loess", se = FALSE, color = "#D55E00", linewidth = 0.7) +
    labs(title = "1. Resíduos vs. Ajustados", x = "Ajustado log(lat)", y = "Resíduo") +
    theme_artigo(9.5)

  g2 <- ggplot(dd, aes(sample = std_res)) +
    stat_qq(alpha = 0.4, size = 1.0, color = "#0072B2") +
    stat_qq_line(color = "#D55E00", linewidth = 0.7) +
    labs(title = "2. Q-Q Normal dos Resíduos", x = "Quantis teóricos", y = "Resíduos padronizados") +
    theme_artigo(9.5)

  g3 <- ggplot(dd, aes(x = fitted, y = sqrt(abs(std_res)))) +
    geom_point(alpha = 0.35, size = 1.0, color = "#0072B2") +
    geom_smooth(method = "loess", se = FALSE, color = "#D55E00", linewidth = 0.7) +
    labs(title = "3. Scale-Location (Homocedasticidade)", x = "Ajustado log(lat)",
         y = expression(sqrt("|Resíduo pad.|"))) +
    theme_artigo(9.5)

  g4 <- ggplot(dd, aes(x = ordem, y = resid)) +
    geom_point(alpha = 0.35, size = 0.9, color = "#0072B2") +
    geom_hline(yintercept = 0, linetype = "dashed", color = "#D55E00") +
    labs(title = "4. Resíduos vs. Ordem de Execução", x = "Ordem cronológica", y = "Resíduo") +
    theme_artigo(9.5)

  (g1 | g2) / (g3 | g4) +
    plot_annotation(title = titulo,
                    theme = theme(plot.title = element_text(size = 11.5, face = "bold")))
}

diag_plot(m3, df_c1$ordem_execucao, "Diagnóstico de Resíduos — Modelo Contínuo Log-Log (m3: estrutura * layout * log(N))")
diag_plot(m4, df_c1$ordem_execucao, "Diagnóstico de Resíduos — Modelo Fatorial Saturado (m4: estrutura * layout * factor(N))")


## ----predicao-n50k------------------------------------------------------------
novos <- expand_grid(
  estrutura = factor(c("Spatial Hash", "BVH", "QuadTree"), levels = levels(df_c1$estrutura)),
  layout    = factor(c("AoS", "SoA"), levels = levels(df_c1$layout)),
  densidade = 50000
)

pred_ci <- as_tibble(exp(predict(m3, newdata = novos, interval = "confidence"))) %>%
  rename(pred_us = fit, ic_low = lwr, ic_high = upr)
pred_pi <- as_tibble(exp(predict(m3, newdata = novos, interval = "prediction"))) %>%
  select(ip_low = lwr, ip_high = upr)

tab_pred <- bind_cols(novos, pred_ci, pred_pi)
write_csv(tab_pred, file.path(dir_proc, "tabela_predicao_50k.csv"))
kable(tab_pred, digits = 4,
      caption = "Predição de latência (µs) em N = 50.000 via modelo m3: IC 95% da média geométrica vs. Intervalo de Predição 95% de uma nova execução.")


## ----fig1-escalabilidade, fig.width=8.4, fig.height=4.0-----------------------
p_fig1 <- ggplot() +
  geom_jitter(
    data = df_c1,
    aes(x = densidade, y = query_lat_us, color = layout, shape = layout),
    width = 900, height = 0, alpha = 0.22, size = 1.1
  ) +
  geom_line(
    data = res_c1,
    aes(x = densidade, y = lat_mean, color = layout, linetype = layout),
    linewidth = 0.9
  ) +
  geom_errorbar(
    data = res_c1,
    aes(x = densidade, ymin = pmax(0, lat_mean - lat_ci95), ymax = lat_mean + lat_ci95, color = layout),
    width = 3200, linewidth = 0.6
  ) +
  geom_point(
    data = res_c1,
    aes(x = densidade, y = lat_mean, color = layout, shape = layout),
    size = 2.5
  ) +
  facet_wrap(~ estrutura, nrow = 1) +
  scale_x_continuous(
    limits = c(0, 105000),
    breaks = c(0, 25000, 50000, 75000, 100000),
    labels = c("0", "25k", "50k", "75k", "100k"),
    expand = expansion(mult = c(0.02, 0.03))
  ) +
  scale_y_continuous(
    limits = c(0, 1.52),
    breaks = seq(0, 1.6, by = 0.4),
    expand = expansion(mult = c(0, 0.03)),
    labels = label_number(accuracy = 0.1, decimal.mark = ",")
  ) +
  scale_color_manual(values = paleta_layout) +
  scale_shape_manual(values = formas_layout) +
  scale_linetype_manual(values = c("AoS" = "dashed", "SoA" = "solid")) +
  labs(
    title    = "Latência de Consulta por Estrutura Espacial e Layout de Memória",
    subtitle = "Fatorial cruzado 3 × 2 × 5 (Raio = 25, Uniforme, n = 31 réplicas); escala linear a partir de (0, 0) com pontos brutos + IC 95%",
    x        = "Densidade de Entidades (N)",
    y        = expression(paste("Latência média por consulta (", mu, "s)")),
    color    = "Layout de Memória:",
    shape    = "Layout de Memória:",
    linetype = "Layout de Memória:"
  ) +
  theme_artigo(10.5)

print(p_fig1)
salvar_fig(p_fig1, "fig1_escalabilidade_layout", width = 8.4, height = 4.0)


## ----fig2-speedup-layout, fig.width=7.6, fig.height=4.2-----------------------
# Anotacoes das medias geometricas por estrutura
ann_gmean <- tab_gmean_c1 %>%
  mutate(lbl = sprintf("%s (MG = %s)", estrutura, gsub("\\.", ",", sprintf("%.2fx", speedup_geom_global))))
map_lbl <- setNames(ann_gmean$lbl, ann_gmean$estrutura)

tab_sp_plot <- tab_speedup_c1 %>%
  mutate(estrutura_lbl = factor(map_lbl[as.character(estrutura)], levels = ann_gmean$lbl))

pal_lbl <- setNames(paleta_estrutura[as.character(ann_gmean$estrutura)], ann_gmean$lbl)
shp_lbl <- setNames(formas_estrutura[as.character(ann_gmean$estrutura)], ann_gmean$lbl)

p_fig2 <- ggplot(tab_sp_plot, aes(x = densidade, y = sp_paired_geom, color = estrutura_lbl, shape = estrutura_lbl)) +
  geom_hline(yintercept = 1.0, linetype = "dotted", color = "grey35", linewidth = 0.75) +
  annotate("text", x = 99000, y = 0.72, label = "Linha de referência: 1,0x (sem ganho)",
           color = "grey35", size = 3.0, hjust = 1) +
  geom_line(linewidth = 0.95) +
  geom_errorbar(aes(ymin = sp_ci95_low, ymax = sp_ci95_high), width = 2600, linewidth = 0.65) +
  geom_point(size = 2.8) +
  scale_x_continuous(
    limits = c(0, 105000),
    breaks = c(0, 25000, 50000, 75000, 100000),
    labels = c("0", "25k", "50k", "75k", "100k"),
    expand = expansion(mult = c(0.01, 0.03))
  ) +
  scale_y_continuous(
    limits = c(0, 6.4),
    breaks = seq(0, 6, by = 1),
    labels = function(x) paste0(x, "x"),
    expand = expansion(mult = c(0, 0.03))
  ) +
  scale_color_manual(values = pal_lbl) +
  scale_shape_manual(values = shp_lbl) +
  labs(
    title    = "Ganho Isolado do Layout SoA sobre AoS (Blocking Pareado por Instância)",
    subtitle = "Razão geométrica pareada com IC 95% em escala linear a partir de (0, 0); MG = Média Geométrica",
    x        = "Densidade de Entidades (N)",
    y        = "Speedup puro do Layout (AoS / SoA)",
    color    = "Estrutura:",
    shape    = "Estrutura:"
  ) +
  theme_artigo(10.5) +
  guides(color = guide_legend(nrow = 1))

print(p_fig2)
salvar_fig(p_fig2, "fig2_speedup_layout", width = 7.6, height = 4.2)


## ----fig3-hardware, fig.width=8.4, fig.height=5.6-----------------------------
p3_l1 <- ggplot(res_c1, aes(x = densidade, y = l1m_q_mean, color = layout, shape = layout, linetype = layout)) +
  geom_line(linewidth = 0.85) +
  geom_errorbar(aes(ymin = pmax(0, l1m_q_mean - l1m_q_ci95), ymax = l1m_q_mean + l1m_q_ci95),
                width = 3200, linewidth = 0.55) +
  geom_point(size = 2.3) +
  facet_wrap(~ estrutura, nrow = 1) +
  scale_x_continuous(
    limits = c(0, 105000),
    breaks = c(0, 50000, 100000),
    labels = c("0", "50k", "100k"),
    expand = expansion(mult = c(0.02, 0.03))
  ) +
  scale_y_continuous(
    limits = c(0, NA),
    expand = expansion(mult = c(0, 0.08)),
    labels = label_number(accuracy = 1)
  ) +
  scale_color_manual(values = paleta_layout) +
  scale_shape_manual(values = formas_layout) +
  scale_linetype_manual(values = c("AoS" = "dashed", "SoA" = "solid")) +
  labs(
    title = "(a) Faltas Absolutas na Cache L1d por Consulta (perf stat)",
    x     = "Densidade (N)",
    y     = "L1d misses / consulta",
    color = "Layout:", shape = "Layout:", linetype = "Layout:"
  ) +
  theme_artigo(9.8)

p3_ins <- ggplot(res_c1, aes(x = densidade, y = ins_q_mean, color = layout, shape = layout, linetype = layout)) +
  geom_line(linewidth = 0.85) +
  geom_point(size = 2.3) +
  facet_wrap(~ estrutura, nrow = 1) +
  scale_x_continuous(
    limits = c(0, 105000),
    breaks = c(0, 50000, 100000),
    labels = c("0", "50k", "100k"),
    expand = expansion(mult = c(0.02, 0.03))
  ) +
  scale_y_continuous(
    limits = c(0, NA),
    expand = expansion(mult = c(0, 0.08)),
    labels = label_number(big.mark = ".", decimal.mark = ",")
  ) +
  scale_color_manual(values = paleta_layout) +
  scale_shape_manual(values = formas_layout) +
  scale_linetype_manual(values = c("AoS" = "dashed", "SoA" = "solid")) +
  labs(
    title = "(b) Instruções Executadas por Consulta (efeito AVX2/SIMD)",
    x     = "Densidade (N)",
    y     = "Instruções / consulta",
    color = "Layout:", shape = "Layout:", linetype = "Layout:"
  ) +
  theme_artigo(9.8)

p_fig3 <- (p3_l1 + theme(legend.position = "none")) / (p3_ins + theme(legend.position = "bottom"))

print(p_fig3)
salvar_fig(p_fig3, "fig3_hardware_cache_ins", width = 8.4, height = 5.6)


## ----fig4-build-vs-query, fig.width=7.8, fig.height=4.3-----------------------
df_frame100k_raw <- df_c1 %>%
  filter(densidade == 100000) %>%
  mutate(
    cenario     = paste0(estrutura, " (", layout, ")"),
    build_ms    = build_us / 1000.0,
    query_5k_ms = (5000 * query_lat_us) / 1000.0,
    total_ms    = build_ms + query_5k_ms
  )

df_frame100k <- df_frame100k_raw %>%
  group_by(estrutura, layout, cenario) %>%
  summarise(
    build_mean = mean(build_ms),
    build_ci95 = qt(0.975, df = n() - 1) * sd(build_ms) / sqrt(n()),
    total_mean = mean(total_ms),
    total_ci95 = qt(0.975, df = n() - 1) * sd(total_ms) / sqrt(n()),
    .groups    = "drop"
  ) %>%
  arrange(desc(total_mean)) %>%
  mutate(cenario = factor(cenario, levels = cenario))

df_frame100k_raw <- df_frame100k_raw %>%
  mutate(cenario = factor(cenario, levels = levels(df_frame100k$cenario)))

df_pts_f4 <- bind_rows(
  df_frame100k %>% transmute(cenario, valor = build_mean, ci95 = build_ci95, Etapa = "Apenas Build"),
  df_frame100k %>% transmute(cenario, valor = total_mean, ci95 = total_ci95, Etapa = "Quadro total (Build + 5.000 consultas)")
) %>%
  mutate(Etapa = factor(Etapa, levels = c("Apenas Build", "Quadro total (Build + 5.000 consultas)")))

p_fig4 <- ggplot() +
  # Observacoes individuais brutas (n = 31) para Build e Total
  geom_jitter(
    data = df_frame100k_raw,
    aes(x = build_ms, y = cenario),
    color = "#56B4E9", shape = 15, alpha = 0.25, size = 1.2, height = 0.14, width = 0
  ) +
  geom_jitter(
    data = df_frame100k_raw,
    aes(x = total_ms, y = cenario),
    color = "#0072B2", shape = 16, alpha = 0.28, size = 1.2, height = 0.14, width = 0
  ) +
  # Segmento de 0 -> Build e de Build -> Total (sem barras cheias)
  geom_segment(
    data = df_frame100k,
    aes(x = 0, xend = build_mean, y = cenario, yend = cenario),
    color = "#56B4E9", linewidth = 1.6, alpha = 0.85
  ) +
  geom_segment(
    data = df_frame100k,
    aes(x = build_mean, xend = total_mean, y = cenario, yend = cenario),
    color = "#0072B2", linewidth = 2.0
  ) +
  # IC 95% e medias com formas distintas (legivel em P&B)
  geom_errorbar(
    data = df_pts_f4,
    aes(y = cenario, xmin = pmax(0, valor - ci95), xmax = valor + ci95, color = Etapa),
    width = 0.22, linewidth = 0.65, orientation = "y"
  ) +
  geom_point(
    data = df_pts_f4,
    aes(x = valor, y = cenario, color = Etapa, shape = Etapa),
    size = 3.2
  ) +
  geom_vline(xintercept = 16.67, linetype = "dashed", color = "#D55E00", linewidth = 0.8) +
  annotate("text", x = 16.35, y = "Spatial Hash (SoA)", label = "Orçamento 60 FPS\n(16,67 ms)",
           color = "#D55E00", fontface = "bold", size = 3.1, hjust = 1, vjust = 0.5) +
  geom_text(
    data = df_frame100k,
    aes(x = total_mean, y = cenario,
        label = gsub("\\.", ",", sprintf("%.2f ms", total_mean))),
    vjust = -1.05, hjust = 0.5, size = 3.05, fontface = "bold", color = "grey15"
  ) +
  scale_color_manual(values = c(
    "Apenas Build" = "#56B4E9",
    "Quadro total (Build + 5.000 consultas)" = "#0072B2"
  )) +
  scale_shape_manual(values = c(
    "Apenas Build" = 15,
    "Quadro total (Build + 5.000 consultas)" = 16
  )) +
  scale_x_continuous(limits = c(0, 20.5), expand = expansion(mult = c(0, 0.02))) +
  scale_y_discrete(expand = expansion(add = c(0.55, 0.75))) +
  labs(
    title    = "Decomposição de Custo por Quadro em N = 100.000 (Build vs. 5.000 Consultas)",
    subtitle = "Gráfico de pontos e segmentos (n = 31 observações brutas + média e IC 95%), ordenado do melhor ao pior",
    x        = "Tempo por quadro (ms)",
    y        = NULL,
    color    = "Etapa:",
    shape    = "Etapa:"
  ) +
  theme_artigo(10.5)

print(p_fig4)
salvar_fig(p_fig4, "fig4_build_vs_query", width = 7.8, height = 4.3)


## ----fig5-anova, fig.width=7.6, fig.height=3.9--------------------------------
nomes_bonitos <- c(
  "factor(densidade)"                    = "Densidade (N)",
  "estrutura"                            = "Estrutura Espacial",
  "layout"                               = "Layout (AoS vs. SoA)",
  "estrutura:factor(densidade)"          = "Interação Estrutura × N",
  "layout:factor(densidade)"             = "Interação Layout × N",
  "estrutura:layout"                     = "Interação Estrutura × Layout",
  "estrutura:layout:factor(densidade)"   = "Interação Tripla (Est. × Lay. × N)",
  "Residuals"                            = "Resíduos (Erro Experimental)"
)

anova_plot <- anova_m4 %>%
  mutate(
    Termo_lbl = recode(Termo, !!!nomes_bonitos),
    Termo_lbl = fct_reorder(Termo_lbl, Pct_Variacao),
    lbl_pct   = gsub("\\.", ",", sprintf("%.2f%%", Pct_Variacao))
  )

p_fig5 <- ggplot(anova_plot, aes(x = Pct_Variacao, y = Termo_lbl)) +
  geom_segment(aes(x = 0, xend = Pct_Variacao, y = Termo_lbl, yend = Termo_lbl),
               color = "#0072B2", linewidth = 0.9) +
  geom_point(color = "#0072B2", size = 3.4) +
  geom_text(aes(label = lbl_pct), hjust = -0.22, size = 3.2, fontface = "bold", color = "grey15") +
  scale_x_continuous(limits = c(0, max(anova_plot$Pct_Variacao) * 1.18),
                     expand = expansion(mult = c(0, 0.02)),
                     labels = function(x) paste0(x, "%")) +
  labs(
    title    = "Alocação de Variação de log(Latência) — Campanha 1 (Fatorial 3 × 2 × 5)",
    subtitle = "Gráfico de pontos de Cleveland: percentual da Soma de Quadrados Total explicada (ANOVA)",
    x        = "Fração da variação total explicada (%)",
    y        = NULL
  ) +
  theme_artigo(10.5)

print(p_fig5)
salvar_fig(p_fig5, "fig5_anova_variacao", width = 7.6, height = 3.9)


#!/usr/bin/env Rscript
# ==============================================================================
# Diagrama didatico comparando AoS (Array of Structures) vs. SoA (Structure of Arrays)
# Mostra o conceito (struct + disposicao na memoria com cores por atributo).
# Salva em graphics/fig0_layouts_aos_soa.{pdf,png}.
# ==============================================================================

suppressPackageStartupMessages({
  library(ggplot2)
  library(tibble)
})

args_all <- commandArgs(trailingOnly = FALSE)
file_arg <- grep("^--file=", args_all, value = TRUE)
script_dir <- if (length(file_arg) > 0) dirname(normalizePath(sub("^--file=", "", file_arg))) else getwd()
root_dir <- if (dir.exists(file.path(script_dir, "..", "graphics"))) normalizePath(file.path(script_dir, "..")) else getwd()
gfx_dir <- file.path(root_dir, "graphics")
dir.create(gfx_dir, recursive = TRUE, showWarnings = FALSE)

# Paleta Okabe-Ito por atributo (colorblind-safe, sem verde puro)
pal <- c(
  "x"    = "#0072B2",  # Azul escuro (quente - usado na consulta)
  "y"    = "#56B4E9",  # Azul claro  (quente - usado na consulta)
  "vx"   = "#E69F00",  # Amarelo-ambar (frio)
  "vy"   = "#D55E00",  # Laranja-avermelhado (frio)
  "vida" = "#CC79A7"   # Magenta suave (frio)
)

txt_col <- c(
  "x"    = "white",
  "y"    = "#0B2942",
  "vx"   = "#3B2400",
  "vy"   = "white",
  "vida" = "white"
)

# ======================== DADOS AoS (3 entidades completas lado a lado) ========================
# Cada entidade tem 5 blocos: x, y, vx, vy, vida (largura 0.92 cada, gap entre entidades 0.28)
attrs <- c("x", "y", "vx", "vy", "vida")
cw <- 0.92
ent_gap <- 0.28
aos_x0 <- 4.55

rows_aos <- list()
k <- 1
for (e in 0:2) {
  base_x <- aos_x0 + e * (5 * cw + ent_gap)
  for (a_idx in seq_along(attrs)) {
    at <- attrs[a_idx]
    xmin <- base_x + (a_idx - 1) * cw
    rows_aos[[k]] <- tibble(
      ent   = e,
      attr  = at,
      xmin  = xmin,
      xmax  = xmin + cw,
      ymin  = 6.90,
      ymax  = 7.85,
      label = paste0(at, e),
      fill  = pal[[at]],
      tcol  = txt_col[[at]]
    )
    k <- k + 1
  }
}
df_aos <- do.call(rbind, rows_aos)

df_aos_ent <- tibble(
  ent   = 0:2,
  xmin  = aos_x0 + (0:2) * (5 * cw + ent_gap),
  xmax  = aos_x0 + (0:2) * (5 * cw + ent_gap) + 5 * cw,
  xm    = aos_x0 + (0:2) * (5 * cw + ent_gap) + 2.5 * cw,
  label = paste0("Entidade ", 0:2, "  (64 B)")
)

# ======================== DADOS SoA (vetores paralelos por atributo) ========================
# 6 entidades contiguas (0..5) em cada vetor horizontal
soa_x0 <- 5.75
soa_cw <- 1.15
soa_ys <- c("x" = 3.70, "y" = 2.82, "vx" = 1.90, "vy" = 1.12, "vida" = 0.34)
soa_h  <- c("x" = 0.70, "y" = 0.70, "vx" = 0.60, "vy" = 0.60, "vida" = 0.60)
soa_al <- c("x" = 1.00, "y" = 1.00, "vx" = 0.45, "vy" = 0.45, "vida" = 0.45)

rows_soa <- list()
k <- 1
for (at in attrs) {
  y0 <- soa_ys[[at]]
  h  <- soa_h[[at]]
  for (e in 0:5) {
    xmin <- soa_x0 + e * soa_cw
    rows_soa[[k]] <- tibble(
      ent   = e,
      attr  = at,
      xmin  = xmin,
      xmax  = xmin + soa_cw,
      ymin  = y0,
      ymax  = y0 + h,
      label = paste0(at, e),
      fill  = pal[[at]],
      tcol  = txt_col[[at]],
      alpha = soa_al[[at]]
    )
    k <- k + 1
  }
}
df_soa <- do.call(rbind, rows_soa)

df_soa_lbl <- tibble(
  attr  = attrs,
  y     = unname(soa_ys + soa_h / 2),
  label = c("posX[]", "posY[]", "vx[]", "vy[]", "vida[]"),
  col   = c("#0072B2", "#0072B2", "grey45", "grey45", "grey45")
)

# ======================== MONTAGEM DO DIAGRAMA ========================
p <- ggplot() +
  # ---------- CABECALHO AoS ----------
  annotate("text", x = 0.25, y = 9.95, hjust = 0, vjust = 0.5,
           label = "AoS (Array of Structures): um vetor de entidades completas",
           fontface = "bold", size = 4.5, color = "#B84A00") +

  # Caixa de codigo conceitual AoS (esquerda)
  annotate("rect", xmin = 0.25, xmax = 4.15, ymin = 6.70, ymax = 9.05,
           fill = "#F8FAFC", color = "#CBD5E1", linewidth = 0.6) +
  annotate("text", x = 0.45, y = 8.78, hjust = 0, vjust = 1, family = "mono", size = 2.75,
           color = "#1F2933", lineheight = 1.18,
           label = "struct Entity {\n  float x, y;\n  float vx, vy;\n  float vida, ...;\n};\nEntity lista[N];") +

  # Seta da struct para a memoria AoS
  annotate("segment", x = 4.18, xend = 4.48, y = 7.38, yend = 7.38,
           color = "grey40", linewidth = 0.7,
           arrow = arrow(length = unit(0.14, "cm"), type = "closed")) +

  # Rotulos Entidade 0, 1, 2
  geom_text(data = df_aos_ent, aes(x = xm, y = 9.25, label = label),
            size = 3.1, fontface = "bold", color = "grey25") +

  # Blocos AoS
  geom_rect(data = df_aos, aes(xmin = xmin, xmax = xmax, ymin = ymin, ymax = ymax),
            fill = df_aos$fill, color = "white", linewidth = 0.65) +
  geom_text(data = df_aos, aes(x = (xmin + xmax) / 2, y = (ymin + ymax) / 2, label = label),
            color = df_aos$tcol, fontface = "bold", size = 2.95) +
  geom_rect(data = df_aos_ent, aes(xmin = xmin, xmax = xmax, ymin = 6.90, ymax = 7.85),
            fill = NA, color = "grey25", linewidth = 0.65) +

  # Reticencias a direita do AoS
  annotate("text", x = 19.15, y = 7.38, label = "...", size = 5.5, fontface = "bold", color = "grey45") +

  # Setas de "pulo" mostrando que a consulta salta campos frios entre (x0,y0) -> (x1,y1) -> (x2,y2)
  annotate("curve", x = aos_x0 + 1.0 * cw, y = 7.95, xend = aos_x0 + 5 * cw + ent_gap + 0.9 * cw, yend = 7.95,
           curvature = -0.24, color = "#D55E00", linewidth = 0.85,
           arrow = arrow(length = unit(0.16, "cm"), type = "closed")) +
  annotate("curve", x = aos_x0 + 5 * cw + ent_gap + 1.1 * cw, y = 7.95,
           xend = aos_x0 + 2 * (5 * cw + ent_gap) + 0.9 * cw, yend = 7.95,
           curvature = -0.24, color = "#D55E00", linewidth = 0.85,
           arrow = arrow(length = unit(0.16, "cm"), type = "closed")) +
  annotate("text", x = aos_x0 + 5 * cw + ent_gap + 1.0 * cw, y = 8.75,
           label = "Consulta espacial precisa pular vx, vy e vida a cada entidade",
           size = 2.95, fontface = "bold", color = "#B84A00") +

  # Resumo AoS
  annotate("text", x = 4.55, y = 6.38, hjust = 0,
           label = "Na memória, dados usados na consulta (x, y) ficam intercalados com campos frios (desperdiça cache).",
           size = 3.05, color = "#52606D") +

  # ---------- DIVISOR HORIZONTAL ----------
  geom_segment(aes(x = 0.25, xend = 19.45, y = 5.90, yend = 5.90), color = "grey82", linewidth = 0.7) +

  # ---------- CABECALHO SoA ----------
  annotate("text", x = 0.25, y = 5.45, hjust = 0, vjust = 0.5,
           label = "SoA (Structure of Arrays): um vetor separado para cada atributo",
           fontface = "bold", size = 4.5, color = "#005A8D") +

  # Caixa de codigo conceitual SoA (esquerda)
  annotate("rect", xmin = 0.25, xmax = 4.15, ymin = 1.50, ymax = 4.42,
           fill = "#F8FAFC", color = "#CBD5E1", linewidth = 0.6) +
  annotate("text", x = 0.45, y = 4.18, hjust = 0, vjust = 1, family = "mono", size = 2.75,
           color = "#1F2933", lineheight = 1.18,
           label = "struct Entities {\n  float posX[N];\n  float posY[N];\n  float vx[N];\n  float vy[N];\n  float vida[N];\n};") +

  # Seta da struct para a memoria SoA
  annotate("segment", x = 4.18, xend = 4.48, y = 3.15, yend = 3.15,
           color = "grey40", linewidth = 0.7,
           arrow = arrow(length = unit(0.14, "cm"), type = "closed")) +

  # Rotulos dos vetores SoA
  geom_text(data = df_soa_lbl, aes(x = 5.58, y = y, label = label),
            hjust = 1, fontface = "bold", size = 3.25, color = df_soa_lbl$col) +

  # Blocos SoA
  geom_rect(data = df_soa, aes(xmin = xmin, xmax = xmax, ymin = ymin, ymax = ymax),
            fill = df_soa$fill, alpha = df_soa$alpha, color = "white", linewidth = 0.65) +
  geom_text(data = df_soa, aes(x = (xmin + xmax) / 2, y = (ymin + ymax) / 2, label = label),
            color = df_soa$tcol, fontface = "bold", size = 2.95) +

  # Reticencias nos vetores SoA
  annotate("text", x = soa_x0 + 6 * soa_cw + 0.35, y = 4.05, label = "...", size = 4.8, fontface = "bold", color = "#0072B2") +
  annotate("text", x = soa_x0 + 6 * soa_cw + 0.35, y = 3.17, label = "...", size = 4.8, fontface = "bold", color = "#56B4E9") +
  annotate("text", x = soa_x0 + 6 * soa_cw + 0.35, y = 2.20, label = "...", size = 4.5, fontface = "bold", color = "grey55") +
  annotate("text", x = soa_x0 + 6 * soa_cw + 0.35, y = 1.42, label = "...", size = 4.5, fontface = "bold", color = "grey55") +
  annotate("text", x = soa_x0 + 6 * soa_cw + 0.35, y = 0.64, label = "...", size = 4.5, fontface = "bold", color = "grey55") +

  # Colchete lateral direito destacando "Usados na consulta (leitura continua)" vs "Nao acessados"
  annotate("segment", x = 13.55, xend = 13.75, y = 4.40, yend = 4.40, color = "#0072B2", linewidth = 0.7) +
  annotate("segment", x = 13.55, xend = 13.75, y = 2.82, yend = 2.82, color = "#0072B2", linewidth = 0.7) +
  annotate("segment", x = 13.75, xend = 13.75, y = 2.82, yend = 4.40, color = "#0072B2", linewidth = 0.7) +
  annotate("text", x = 13.95, y = 3.61, hjust = 0, vjust = 0.5, size = 3.05, fontface = "bold",
           color = "#005A8D", lineheight = 1.15,
           label = "Lidos na consulta espacial:\nacesso contínuo na cache\n+ vetorização SIMD (AVX2)") +

  annotate("segment", x = 13.55, xend = 13.75, y = 2.50, yend = 2.50, color = "grey55", linewidth = 0.6) +
  annotate("segment", x = 13.55, xend = 13.75, y = 0.34, yend = 0.34, color = "grey55", linewidth = 0.6) +
  annotate("segment", x = 13.75, xend = 13.75, y = 0.34, yend = 2.50, color = "grey55", linewidth = 0.6) +
  annotate("text", x = 13.95, y = 1.42, hjust = 0, vjust = 0.5, size = 2.95, fontface = "italic",
           color = "#52606D", lineheight = 1.15,
           label = "Campos frios separados:\nnem precisam entrar na\ncache L1d durante a busca") +

  # Seta reta de leitura continua acima de posX[] (bem abaixo do titulo SoA!)
  annotate("segment", x = soa_x0 + 0.15, xend = soa_x0 + 6 * soa_cw - 0.15, y = 4.62, yend = 4.62,
           color = "#0072B2", linewidth = 0.9,
           arrow = arrow(length = unit(0.16, "cm"), type = "closed")) +
  annotate("text", x = soa_x0 + 3 * soa_cw, y = 4.92,
           label = "Leitura sequencial direta (16 floats por linha de 64 B)",
           size = 2.9, fontface = "bold", color = "#005A8D") +

  coord_cartesian(xlim = c(0, 19.8), ylim = c(0.05, 10.35), expand = FALSE) +
  theme_void(base_family = "sans") +
  theme(
    plot.background = element_rect(fill = "white", color = NA),
    plot.margin     = margin(6, 6, 6, 6)
  )

ggsave(file.path(gfx_dir, "fig0_layouts_aos_soa.png"), p, width = 9.8, height = 5.3, dpi = 600)
ggsave(file.path(gfx_dir, "fig0_layouts_aos_soa.pdf"), p, width = 9.8, height = 5.3, device = cairo_pdf)
cat("[OK] Diagrama conceitual salvo em graphics/fig0_layouts_aos_soa.{pdf,png}\n")

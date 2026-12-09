#!/usr/bin/env Rscript
# ==============================================================================
# Gera diagrama vetorial comparando os layouts de memoria AoS vs. SoA
# na linha de cache de 64 bytes (PDF vetorial + PNG 600 DPI).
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

# Paleta Okabe-Ito consistente com fig1-fig5
col_hot_x   <- "#0072B2"
col_hot_y   <- "#2B8CBE"
col_cold_bg <- "#FDE4D0"
col_cold_bd <- "#D55E00"
col_cold_tx <- "#8C3B00"
col_muted   <- "#52606D"

# --- DADOS AoS (3 entidades consecutivas de 64 bytes cada) ---
aos_starts <- c(0.30, 6.50, 12.70)
aos_w_hot  <- 1.15   # 8 bytes uteis (x, y)
aos_w_cold <- 4.85   # 56 bytes frios

df_aos_hot <- tibble(
  xmin  = aos_starts,
  xmax  = aos_starts + aos_w_hot,
  ymin  = 6.60,
  ymax  = 7.80,
  label = paste0("x", 0:2, ", y", 0:2, "\n(8 B)")
)

df_aos_cold <- tibble(
  xmin  = aos_starts + aos_w_hot,
  xmax  = aos_starts + aos_w_hot + aos_w_cold,
  ymin  = 6.60,
  ymax  = 7.80,
  label = c(
    "vx, vy, massa, vida, estado, flags, padding\n(56 B frios: 87,5% da linha)",
    "Campos frios da Entidade 1\n(56 B carregados sem uso)",
    "Campos frios da Entidade 2\n(56 B carregados sem uso)"
  )
)

df_aos_br <- tibble(
  x1    = aos_starts,
  x2    = aos_starts + aos_w_hot + aos_w_cold,
  xm    = aos_starts + (aos_w_hot + aos_w_cold) / 2,
  label = c("Linha de cache 1 (64 B): só 12,5% úteis", "Linha de cache 2 (64 B)", "Linha de cache 3 (64 B)")
)

# --- DADOS SoA (16 floats contiguos = 64 bytes em posX[] e posY[]) ---
soa_x0 <- 1.90
soa_cw <- 1.05
idx <- 0:15

df_soa_x <- tibble(
  xmin  = soa_x0 + idx * soa_cw,
  xmax  = soa_x0 + (idx + 1) * soa_cw,
  ymin  = 3.05,
  ymax  = 3.92,
  label = paste0("x", idx)
)

df_soa_y <- tibble(
  xmin  = soa_x0 + idx * soa_cw,
  xmax  = soa_x0 + (idx + 1) * soa_cw,
  ymin  = 1.85,
  ymax  = 2.72,
  label = paste0("y", idx)
)

p <- ggplot() +
  # ======================== PAINEL SUPERIOR: AoS ========================
  annotate("text", x = 0.30, y = 9.35, hjust = 0, vjust = 0.5,
           label = "AoS (Array of Structures)  |  std::vector<EntityAoS>  (64 bytes por entidade)",
           fontface = "bold", size = 4.2, color = col_cold_bd) +

  # Colchetes das linhas de cache AoS
  geom_segment(data = df_aos_br, aes(x = x1, xend = x2, y = 8.15, yend = 8.15), color = "grey35", linewidth = 0.55) +
  geom_segment(data = df_aos_br, aes(x = x1, xend = x1, y = 7.95, yend = 8.15), color = "grey35", linewidth = 0.55) +
  geom_segment(data = df_aos_br, aes(x = x2, xend = x2, y = 7.95, yend = 8.15), color = "grey35", linewidth = 0.55) +
  geom_text(data = df_aos_br, aes(x = xm, y = 8.48, label = label),
            size = 3.0, fontface = "bold", color = "grey25") +

  # Blocos AoS (quentes e frios)
  geom_rect(data = df_aos_hot, aes(xmin = xmin, xmax = xmax, ymin = ymin, ymax = ymax),
            fill = col_hot_x, color = "white", linewidth = 0.6) +
  geom_text(data = df_aos_hot, aes(x = (xmin + xmax) / 2, y = (ymin + ymax) / 2, label = label),
            color = "white", fontface = "bold", size = 2.9, lineheight = 0.95) +

  geom_rect(data = df_aos_cold, aes(xmin = xmin, xmax = xmax, ymin = ymin, ymax = ymax),
            fill = col_cold_bg, color = col_cold_bd, linewidth = 0.65) +
  geom_text(data = df_aos_cold, aes(x = (xmin + xmax) / 2, y = (ymin + ymax) / 2, label = label),
            color = col_cold_tx, size = 2.65, lineheight = 1.08) +

  # Contorno externo de cada entidade AoS
  geom_rect(data = df_aos_br, aes(xmin = x1, xmax = x2, ymin = 6.60, ymax = 7.80),
            fill = NA, color = "grey25", linewidth = 0.6) +

  annotate("text", x = 0.30, y = 6.08, hjust = 0, vjust = 0.5,
           label = "Leitura de 16 entidades na consulta: 16 linhas de cache (1.024 bytes) trafegadas, com 87,5% de campos frios sem uso.",
           size = 3.15, fontface = "bold", color = col_cold_tx) +

  # Divisor horizontal limpo
  geom_segment(aes(x = 0.30, xend = 18.70, y = 5.45, yend = 5.45), color = "grey80", linewidth = 0.6) +

  # ======================== PAINEL INFERIOR: SoA ========================
  annotate("text", x = 0.30, y = 4.95, hjust = 0, vjust = 0.5,
           label = "SoA (Structure of Arrays)  |  vetores paralelos posX[], posY[]  (4 bytes por float)",
           fontface = "bold", size = 4.2, color = col_hot_x) +

  # Colchete da linha de cache SoA (16 floats = 64 B)
  annotate("segment", x = soa_x0, xend = soa_x0 + 16 * soa_cw, y = 4.18, yend = 4.18, color = col_hot_x, linewidth = 0.65) +
  annotate("segment", x = soa_x0, xend = soa_x0, y = 4.00, yend = 4.18, color = col_hot_x, linewidth = 0.65) +
  annotate("segment", x = soa_x0 + 16 * soa_cw, xend = soa_x0 + 16 * soa_cw, y = 4.00, yend = 4.18, color = col_hot_x, linewidth = 0.65) +
  annotate("text", x = soa_x0 + 8 * soa_cw, y = 4.48,
           label = "1 única linha de cache (64 B) = 16 coordenadas float úteis (100% aproveitada)",
           size = 3.1, fontface = "bold", color = col_hot_x) +

  # Rotulos dos vetores a esquerda
  annotate("text", x = 1.72, y = 3.48, hjust = 1, label = "posX[]", fontface = "bold", size = 3.5, color = col_hot_x) +
  annotate("text", x = 1.72, y = 2.28, hjust = 1, label = "posY[]", fontface = "bold", size = 3.5, color = col_hot_y) +
  annotate("text", x = 1.72, y = 1.15, hjust = 1, label = "vx[], vida[]...", fontface = "bold", size = 3.0, color = col_muted) +

  # Celulas posX[]
  geom_rect(data = df_soa_x, aes(xmin = xmin, xmax = xmax, ymin = ymin, ymax = ymax),
            fill = col_hot_x, color = "white", linewidth = 0.55) +
  geom_text(data = df_soa_x, aes(x = (xmin + xmax) / 2, y = (ymin + ymax) / 2, label = label),
            color = "white", fontface = "bold", size = 3.0) +

  # Celulas posY[]
  geom_rect(data = df_soa_y, aes(xmin = xmin, xmax = xmax, ymin = ymin, ymax = ymax),
            fill = col_hot_y, color = "white", linewidth = 0.55) +
  geom_text(data = df_soa_y, aes(x = (xmin + xmax) / 2, y = (ymin + ymax) / 2, label = label),
            color = "white", fontface = "bold", size = 3.0) +

  # Vetores frios (fora da cache)
  annotate("rect", xmin = soa_x0, xmax = soa_x0 + 16 * soa_cw, ymin = 0.85, ymax = 1.45,
           fill = "grey95", color = "grey65", linetype = "dashed", linewidth = 0.6) +
  annotate("text", x = soa_x0 + 8 * soa_cw, y = 1.15,
           label = "Campos frios em vetores separados: nem entram na cache L1d durante a consulta espacial",
           color = col_muted, size = 3.0, fontface = "italic") +

  annotate("text", x = 0.30, y = 0.30, hjust = 0, vjust = 0.5,
           label = "Leitura de 16 entidades na consulta: apenas 2 linhas de cache (128 bytes: posX + posY) \u2192 8\u00d7 menos tráfego + AVX2.",
           size = 3.15, fontface = "bold", color = "#004C78") +

  coord_cartesian(xlim = c(-0.1, 19.0), ylim = c(0, 9.8), expand = FALSE) +
  theme_void(base_family = "sans") +
  theme(
    plot.background = element_rect(fill = "white", color = NA),
    plot.margin     = margin(8, 8, 8, 8)
  )

ggsave(file.path(gfx_dir, "fig0_layouts_aos_soa.png"), p, width = 9.4, height = 4.8, dpi = 600)
ggsave(file.path(gfx_dir, "fig0_layouts_aos_soa.pdf"), p, width = 9.4, height = 4.8, device = cairo_pdf)
cat("[OK] Diagrama salvo em graphics/fig0_layouts_aos_soa.{pdf,png}\n")

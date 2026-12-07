#!/usr/bin/env Rscript
# ==============================================================================
# UFRGS - INF01146: Avaliacao de Desempenho de Sistemas Computacionais
# Passo 1 do Fluxo Experimental: Projeto Experimental (DoE) -> CSV Randomizado
# Autor: Guilherme Martins Mulazzani
#
# Gera projetos fatoriais completos cruzados, balanceados e aleatorizados:
#   1. Piloto       : 3 x 2 x 5 x 10 = 300 execucoes (para dimensionar n - Jain Cap. 13)
#   2. Campanha 1   : 3 x 2 x 5 x 31 = 930 execucoes (Escalabilidade & Layout AoS vs SoA)
#   3. Campanha 2   : 3 x 2 x 2 x 2 x 31 = 744 execucoes (Workload Uniforme vs Clustered & Raio)
# ==============================================================================

suppressPackageStartupMessages({
  library(tidyverse)
})

# Localiza a pasta etapa3/doe independentemente do diretorio de invocacao
args_all <- commandArgs(trailingOnly = FALSE)
file_arg <- grep("^--file=", args_all, value = TRUE)
script_dir <- if (length(file_arg) > 0) dirname(normalizePath(sub("^--file=", "", file_arg))) else getwd()
doe_dir <- normalizePath(file.path(script_dir, "..", "doe"), mustWork = FALSE)
dir.create(doe_dir, recursive = TRUE, showWarnings = FALSE)

gerar_projeto <- function(estruturas, layouts, densidades, dists, raios,
                          replicacoes, seed_doe, queries = 5000L, warmup = 500L,
                          cell_size = 25.0, passes_map = NULL) {
  set.seed(seed_doe)

  grid <- tidyr::expand_grid(
    estrutura  = estruturas,
    layout     = layouts,
    densidade  = as.integer(densidades),
    dist       = dists,
    raio       = as.numeric(raios),
    replicacao = seq_len(replicacoes)
  ) %>%
    mutate(
      std_order     = row_number(),
      seed_workload = 1000L + replicacao,
      queries       = as.integer(queries),
      warmup        = as.integer(warmup),
      cell_size     = as.numeric(cell_size),
      passes        = if (is.null(passes_map)) 3L else as.integer(passes_map[as.character(densidade)])
    )

  # Aleatorizacao global completa (previne vies temporal / deriva termica)
  grid_rand <- grid %>%
    slice_sample(prop = 1) %>%
    mutate(ordem_execucao = row_number()) %>%
    select(ordem_execucao, std_order, estrutura, layout, densidade, dist, raio,
           replicacao, seed_workload, queries, passes, warmup, cell_size)

  grid_rand
}

passes_camp1 <- c("1000" = 25L, "3000" = 15L, "10000" = 8L, "30000" = 4L, "100000" = 2L)

# 1. Projeto Piloto (r = 10 replicacoes)
piloto <- gerar_projeto(
  estruturas  = c("quadtree", "bvh", "spatial_hash"),
  layouts     = c("aos", "soa"),
  densidades  = c(1000, 3000, 10000, 30000, 100000),
  dists       = c("uniform"),
  raios       = c(25),
  replicacoes = 10L,
  seed_doe    = 202601L,
  passes_map  = passes_camp1
)
write_csv(piloto, file.path(doe_dir, "projeto_piloto.csv"))

# 2. Campanha 1 — Fatorial Completo Cruzado 3 x 2 x 5 (r = 31 replicacoes -> n > 30 p/ Speedup-Test)
camp1 <- gerar_projeto(
  estruturas  = c("quadtree", "bvh", "spatial_hash"),
  layouts     = c("aos", "soa"),
  densidades  = c(1000, 3000, 10000, 30000, 100000),
  dists       = c("uniform"),
  raios       = c(25),
  replicacoes = 31L,
  seed_doe    = 202602L,
  passes_map  = passes_camp1
)
write_csv(camp1, file.path(doe_dir, "projeto_campanha1.csv"))

# 3. Campanha 2 — Sensibilidade de Workload 3 x 2 x 2 x 2 em N = 30.000 (r = 31 replicacoes)
camp2 <- gerar_projeto(
  estruturas  = c("quadtree", "bvh", "spatial_hash"),
  layouts     = c("aos", "soa"),
  densidades  = c(30000),
  dists       = c("uniform", "clustered"),
  raios       = c(10, 50),
  replicacoes = 31L,
  seed_doe    = 202603L,
  passes_map  = c("30000" = 3L)
)
write_csv(camp2, file.path(doe_dir, "projeto_campanha2.csv"))

cat(sprintf("[OK] Projetos experimentais randomizados salvos em %s:\n", doe_dir))
cat(sprintf("  - projeto_piloto.csv    : %d execucoes (3 x 2 x 5 x 10)\n", nrow(piloto)))
cat(sprintf("  - projeto_campanha1.csv : %d execucoes (3 x 2 x 5 x 31)\n", nrow(camp1)))
cat(sprintf("  - projeto_campanha2.csv : %d execucoes (3 x 2 x 2 x 2 x 31)\n", nrow(camp2)))

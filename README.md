# INF01146: Avaliação de Desempenho de Sistemas Computacionais

Aluno: Guilherme Martins Mulazzani  
Professor: Lucas Mello Schnorr  
Instituição: Instituto de Informática, UFRGS  
Repositório Git (histórico completo): https://github.com/GuilhermeMulazzani/avaliacao-desempenho-tf-inf01146

## Visão geral

Arquivos do Trabalho Final de INF01146 sobre o impacto da localidade de cache e do layout de memória (AoS vs. SoA) no desempenho de estruturas espaciais 2D em C++.

O experimento cruza três estruturas espaciais (`Spatial Hash` em grade CSR contígua, `BVH` de AABBs em vetor linear e `QuadTree` com particionamento disjunto) com dois layouts (`AoS` de 64 B por entidade e `SoA` com vetores paralelos `posX[]`/`posY[]`) em cinco densidades (`1.000`, `3.000`, `10.000`, `30.000` e `100.000`, com raio 25 e distribuição uniforme).

O fluxo está dividido em três etapas:

1. Projeto experimental (`code/gerar_doe.R`, saída em `doe/*.csv`): gera o piloto ($3 \times 2 \times 5 \times 10 = 300$ execuções aleatorizadas para dimensionar $n$) e o fatorial completo ($3 \times 2 \times 5 \times 31 = 930$ execuções; 1.230 no total).
2. Execução controlada (`code/executar_experimentos.sh`, saída em `data/*_raw.csv`): fixa o processo no P-core 0 (`taskset -c 0`), grava metadados da máquina (`*_metadata.txt`) e frequência por execução (`cpu_freq_khz`), e coleta contadores `cpu_core/*` via `perf stat --delay=-1 --control=fifo` apenas no laço de consultas após o *warm-up* (100% ativo, sem multiplexação), medindo `build_us` e `query_lat_us` separadamente.
3. Análise e figuras (`notebook/caderno_laboratorio.Rmd`): confere corretude (*Done Correctly*), verifica independência com 4-Plots do NIST, calcula *blocking* pareado, *Speedup-Test* (Touati, Worms & Briais, 2013), média geométrica (Fleming & Wallace, 1986), regressão linear em escala log-log e gera as tabelas e figuras do relatório.

## Estrutura do diretório

```text
etapa3/
├── README.md                          # Instruções de reprodução
├── code/
│   ├── benchmark.cpp                  # Benchmark em C++17 (QuadTree, BVH, Spatial Hash, BruteForce; AoS e SoA)
│   ├── validar_corretude.sh           # Confere igualdade de matches contra Brute-Force
│   ├── gerar_doe.R                    # Geração dos projetos experimentais aleatorizados (CSV)
│   ├── executar_experimentos.sh       # Runner controlado com taskset, perf --control e metadados
│   ├── analise_desempenho.R           # Script R correspondente ao caderno
│   └── gerar_diagrama_layouts.R       # Geração do diagrama conceitual AoS vs. SoA (fig0)
├── doe/
│   ├── projeto_piloto.csv
│   └── projeto_experimental.csv
├── data/
│   ├── piloto_raw.csv                 # Logs brutos tidy (300 execuções) + *_metadata.txt
│   ├── experimento_raw.csv            # Logs brutos tidy (930 execuções) + *_metadata.txt
│   └── processed/                     # Tabelas estatísticas geradas pelo caderno .Rmd / .R
├── notebook/
│   ├── caderno_laboratorio.Rmd        # Caderno de laboratório em R Markdown
│   └── caderno_laboratorio.html       # Versão HTML renderizada
├── graphics/                          # Figuras do relatório e slides (PDF vetorial e PNG 600 DPI)
├── report/
│   ├── relatorio_final.tex            # Artigo final no template ACM (acmsmall)
│   ├── referencias.bib                # Base bibliográfica (BibTeX)
│   ├── acmart.cls                     # Classe ACM Primary Article Template v2.14
│   └── ACM-Reference-Format.bst       # Estilo bibliográfico da ACM
└── slides/
    └── apresentacao_final.tex         # Slides no tema Beamer do INF-UFRGS (\usetheme{Inf})
```

## Como reproduzir

### 1. Validar corretude do benchmark
```bash
./code/validar_corretude.sh
```

### 2. Gerar os projetos experimentais (DoE)
```bash
Rscript code/gerar_doe.R
```

### 3. Executar o experimento em Linux bare-metal
Configuração aplicada antes das coletas para travar o P-core 0 em 2.300 MHz (sem Turbo Boost) e liberar os contadores do `perf`:
```bash
sudo sysctl -w kernel.perf_event_paranoid=-1
sudo cpupower -c 0 frequency-set -g performance
echo 1 | sudo tee /sys/devices/system/cpu/intel_pstate/no_turbo
```

Execução do piloto e do experimento fatorial:
```bash
./code/executar_experimentos.sh doe/projeto_piloto.csv data/piloto_raw.csv 0
./code/executar_experimentos.sh doe/projeto_experimental.csv data/experimento_raw.csv 0
```

### 4. Rodar análises e gerar figuras em R
Via scripts R direto no terminal (sem depender de Pandoc / RStudio):
```bash
Rscript code/analise_desempenho.R
Rscript code/gerar_diagrama_layouts.R
```
Ou renderizando o caderno completo em HTML:
```bash
Rscript -e "rmarkdown::render('notebook/caderno_laboratorio.Rmd')"
```

### 5. Compilar o relatório ACM e os slides Beamer
No Overleaf, envie `report/` junto com `graphics/` para o relatório ACM (`pdfLaTeX`). Para os slides (`slides/apresentacao_final.tex`), utilize o modelo Beamer do INF-UFRGS (`\usetheme{Inf}`) no Overleaf com a pasta `graphics/` ao lado. Para compilar o relatório localmente no Ubuntu/Debian:
```bash
sudo apt install texlive-latex-recommended texlive-latex-extra texlive-fonts-extra texlive-lang-portuguese texlive-pictures

cd report && pdflatex relatorio_final.tex && bibtex relatorio_final && pdflatex relatorio_final.tex && pdflatex relatorio_final.tex && cd ..
```

### 6. Empacotar entrega (.tgz)
```bash
tar -czvf entrega_etapa3_guilhermeMulazzani.tgz etapa3/
```

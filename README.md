# INF01146 — Avaliação de Desempenho de Sistemas Computacionais (Etapa 3 — Final)

**Aluno:** Guilherme Martins Mulazzani  
**Professor:** Lucas Mello Schnorr  
**Instituição:** Instituto de Informática — UFRGS

---

## Visão Geral

Este repositório centraliza integralmente os artefatos reprodutíveis do Trabalho Final de INF01146: **Análise do Impacto da Localidade de Cache e do Layout de Memória (AoS vs. SoA) no Desempenho de Estruturas de Dados Espaciais 2D em C++ para Motores de Jogos**.

O estudo segue rigorosamente o fluxo metodológico da disciplina (Jain, SMPE, ERAD/RS 2020 e DSBOX):

1. **1º Projeto Experimental (`code/gerar_doe.R` $\rightarrow$ `doe/*.csv`):**
   - **Piloto:** fatorial completo cruzado $3 \times 2 \times 5 \times 10 = 300$ execuções aleatorizadas para dimensionar $n$ (Jain, Cap. 13).
   - **Campanha 1 (Principal — Escalabilidade e Isolamento de Layout):** fatorial completo cruzado $3 \times 2 \times 5 \times 31 = 930$ execuções aleatorizadas:
     - *Estrutura Espacial (3):* `Spatial Hash` (grade uniforme contígua CSR), `BVH` (árvore real de AABBs em vetor contíguo) e `QuadTree` (particionamento disjunto).
     - *Layout de Memória (2):* `AoS` (entidades de 64 B = 1 linha de cache) vs. `SoA` (vetores paralelos `posX[]`/`posY[]`), **cruzado em todas as 3 estruturas** com topologia idêntica.
     - *Densidade $N$ (5):* `1.000`, `3.000`, `10.000`, `30.000`, `100.000` (Raio = 25, distribuição Uniforme).
   - **Campanha 2 (Sensibilidade de Workload):** fatorial completo cruzado $3 \times 2 \times 2 \times 2 \times 31 = 744$ execuções aleatorizadas em $N = 30.000$ variando *Distribuição* (`Uniforme` vs. `Agrupada/Clustered`) e *Raio* (`10` vs. `50`).
2. **2º Execução Experimental Controlada (`code/executar_experimentos.sh` $\rightarrow$ `data/*_raw.csv`):**
   - Afinidade fixa em um único P-core (`taskset -c 0`), registro automático de metadados de HW/SW (`*_metadata.txt`) e frequência instantânea (`cpu_freq_khz`) por execução.
   - Contadores de hardware (`cpu_core/*`) capturados via `perf stat --delay=-1 --control=fifo` ativados **exclusivamente** no laço de consultas após *warm-up* descartado (100% ativo, zero multiplexação), separando `build_us` e `query_lat_us`.
3. **3º–5º Auditoria, 4-Plots i.i.d. e Análise Literária (`notebook/caderno_laboratorio.Rmd`):**
   - Caderno de laboratório em R Markdown contendo auditoria de corretude (*Done Correctly*), 4-Plots do NIST (*Sequência*, *Defasagem Lag-1*, *Histograma*, *QQ-plot*), *blocking* pareado, *Speedup-Test* (Touati et al., 2012), média geométrica (Fleming & Wallace, 1986), modelos lineares múltiplos em escala log-log, diagnóstico de resíduos, parcimônia e geração automática de todas as figuras e tabelas.

---

## Estrutura do Diretório

```text
etapa3/
├── README.md                          # Este guia de reprodutibilidade
├── code/
│   ├── benchmark.cpp                  # SUT em C++17 (QuadTree, BVH real, Spatial Hash, BruteForce; AoS e SoA)
│   ├── validar_corretude.sh           # Validação 100% exata de matches contra Brute-Force
│   ├── gerar_doe.R                    # Geração dos projetos experimentais aleatorizados (CSV)
│   └── executar_experimentos.sh       # Runner controlado com taskset, perf --control e metadados
├── doe/
│   ├── projeto_piloto.csv
│   ├── projeto_campanha1.csv
│   └── projeto_campanha2.csv
├── data/
│   ├── piloto_raw.csv                 # Logs brutos tidy (300 execuções) + *_metadata.txt
│   ├── campanha1_raw.csv              # Logs brutos tidy (930 execuções) + *_metadata.txt
│   ├── campanha2_raw.csv              # Logs brutos tidy (744 execuções) + *_metadata.txt
│   └── processed/                     # Tabelas estatísticas geradas pelo caderno .Rmd
├── notebook/
│   ├── caderno_laboratorio.Rmd        # Caderno de laboratório em Programação Literária
│   └── caderno_laboratorio.html       # Versão renderizada auditável
├── graphics/                          # Figuras finais (PDF vetorial + PNG 600 DPI)
├── report/
│   ├── relatorio_final.tex            # Artigo final no template ACM (acmsmall)
│   ├── referencias.bib                # Referências bibliográficas verificadas (BibTeX)
│   ├── acmart.cls                     # Classe oficial ACM Primary Article Template v2.14
│   └── ACM-Reference-Format.bst       # Estilo bibliográfico oficial da ACM
└── slides/
    └── apresentacao_final.tex         # Slides da apresentação no tema Beamer oficial do INF-UFRGS (\usetheme{Inf})
```

---

## Como Reproduzir Integralmente

### 1. Validar Corretude do Benchmark
```bash
./code/validar_corretude.sh
```

### 2. Gerar os Projetos Experimentais Randomizados (DoE)
```bash
Rscript code/gerar_doe.R
```

### 3. Executar as Campanhas Controladas em Linux Bare-Metal
*(Opcional com privilégios de superusuário para fixar governor e desativar Turbo Boost antes da execução:)*
```bash
sudo sysctl -w kernel.perf_event_paranoid=-1
sudo cpupower -c 0 frequency-set -g performance
echo 1 | sudo tee /sys/devices/system/cpu/intel_pstate/no_turbo
```

Execução das campanhas:
```bash
./code/executar_experimentos.sh doe/projeto_piloto.csv data/piloto_raw.csv 0
./code/executar_experimentos.sh doe/projeto_campanha1.csv data/campanha1_raw.csv 0
./code/executar_experimentos.sh doe/projeto_campanha2.csv data/campanha2_raw.csv 0
```

### 4. Renderizar o Caderno Literário e Regenerar Figuras/Tabelas
```bash
Rscript -e "rmarkdown::render('notebook/caderno_laboratorio.Rmd')"
```

### 5. Compilar o Relatório ACM e os Slides Beamer (LaTeX)
No Overleaf, envie `report/` junto com `graphics/` para o relatório ACM (`pdfLaTeX`). Para os slides (`slides/apresentacao_final.tex`), utilize o projeto modelo Beamer oficial do INF-UFRGS (`\usetheme{Inf}`) no Overleaf com a pasta `graphics/` ao lado. Para compilar o relatório localmente no Ubuntu/Debian:
```bash
sudo apt install texlive-latex-recommended texlive-latex-extra texlive-fonts-extra texlive-lang-portuguese texlive-pictures

# Relatório final (ACM acmsmall)
cd report && pdflatex relatorio_final.tex && bibtex relatorio_final && pdflatex relatorio_final.tex && pdflatex relatorio_final.tex && cd ..
```

### 6. Empacotar Entrega no Formato `.tgz` (Seção 6 de `Projeto.pdf`)
```bash
tar -czvf entrega_etapa3_guilhermeMulazzani.tgz etapa3/
```

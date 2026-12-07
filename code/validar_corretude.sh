#!/bin/bash
# ==============================================================================
# Validacao automatizada de corretude (Done Correctly - Jain Cap. 3)
# Verifica se TODAS as estruturas e layouts (AoS e SoA) retornam EXATAMENTE
# o mesmo numero de matches que o oraculo Brute-Force em cenarios variados.
# ==============================================================================
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

g++ -O2 -Wall -Wextra -std=c++17 -march=native "$SCRIPT_DIR/benchmark.cpp" -o "$SCRIPT_DIR/benchmark"

echo "Compilacao limpa OK! Iniciando validacao de corretude contra Brute-Force..."

FAIL=0
for dist in uniform clustered; do
  for n in 1000 10000; do
    for raio in 10 25 50; do
      for seed in 42 101; do
        ref=$( "$SCRIPT_DIR/benchmark" --estrutura bruteforce --layout aos --dist "$dist" --n "$n" --raio "$raio" --queries 1000 --passes 1 --warmup 100 --seed "$seed" | awk -F',' '{print $5}' )
        for est in bruteforce quadtree bvh spatial_hash; do
          for lay in aos soa; do
            got=$( "$SCRIPT_DIR/benchmark" --estrutura "$est" --layout "$lay" --dist "$dist" --n "$n" --raio "$raio" --queries 1000 --passes 1 --warmup 100 --seed "$seed" | awk -F',' '{print $5}' )
            if [ "$got" != "$ref" ]; then
              echo "[ERRO] dist=$dist n=$n raio=$raio seed=$seed $est/$lay: got=$got ref=$ref"
              FAIL=1
            fi
          done
        done
      done
    done
  done
done

if [ "$FAIL" -eq 0 ]; then
  echo "[OK] 100% de concordancia exata de matches em todos os cenarios (uniform & clustered, AoS & SoA)!"
else
  echo "[FALHA] Encontradas divergencias de corretude!"
  exit 1
fi

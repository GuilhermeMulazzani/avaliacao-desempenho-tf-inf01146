#!/bin/bash
# ==============================================================================
# UFRGS - INF01146: Avaliacao de Desempenho de Sistemas Computacionais
# Passo 2 do Fluxo Experimental: Execucao Controlada -> Logs CSV Tidy + Metadados
# Autor: Guilherme Martins Mulazzani
#
# Uso:
#   ./executar_experimentos.sh <projeto_doe.csv> <saida_raw.csv> [cpu_id]
# Exemplo:
#   ./executar_experimentos.sh ../doe/projeto_piloto.csv ../data/piloto_raw.csv 0
# ==============================================================================
set -euo pipefail

if [ "$#" -lt 2 ]; then
  echo "Uso: $0 <projeto_doe.csv> <saida_raw.csv> [cpu_id=0]"
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOE_CSV="$(realpath "$1")"
OUT_CSV="$2"
CPU_ID="${3:-0}"

OUT_DIR="$(dirname "$OUT_CSV")"
mkdir -p "$OUT_DIR"
OUT_CSV="$(realpath -m "$OUT_CSV")"
META_TXT="${OUT_CSV%.csv}_metadata.txt"

echo "=================================================================="
echo "  INF01146 - EXECUCAO CONTROLADA DE EXPERIMENTOS (ETAPA 3)"
echo "=================================================================="
echo "  Projeto DoE : $DOE_CSV"
echo "  Log CSV     : $OUT_CSV"
echo "  Metadados   : $META_TXT"
echo "  P-core fixo : CPU $CPU_ID (via taskset)"
echo "=================================================================="

# 1. Compilacao reproduzivel
echo "[1/4] Compilando benchmark.cpp com g++ -O2 -Wall -Wextra -std=c++17 -march=native..."
g++ -O2 -Wall -Wextra -std=c++17 -march=native "$SCRIPT_DIR/benchmark.cpp" -o "$SCRIPT_DIR/benchmark"

# 2. Tentativa nao-interativa de aplicar controles privilegiados (se sudo sem senha)
if command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
  sudo -n cpupower -c "$CPU_ID" frequency-set -g performance >/dev/null 2>&1 || true
  echo 1 | sudo -n tee /sys/devices/system/cpu/intel_pstate/no_turbo >/dev/null 2>&1 || true
  sudo -n sysctl -w kernel.perf_event_paranoid=-1 >/dev/null 2>&1 || true
fi

# 3. Registro automatico de metadados da plataforma (ERAD/RS 2020 Sec. 1.2.3)
echo "[2/4] Registrando metadados automaticos da plataforma em $META_TXT..."
{
  echo "=== METADADOS AUTOMATICOS DA PLATAFORMA (INICIO) ==="
  echo "timestamp_inicio: $(date -Iseconds)"
  echo "hostname: $(hostname)"
  echo "kernel: $(uname -a)"
  echo "uptime_inicio: $(uptime)"
  echo "cpu_fixada: $CPU_ID"
  echo "cpu_core_cpus: $(cat /sys/devices/cpu_core/cpus 2>/dev/null || echo N/A)"
  echo "cpu_atom_cpus: $(cat /sys/devices/cpu_atom/cpus 2>/dev/null || echo N/A)"
  echo "cpu_governor_cpu${CPU_ID}: $(cat /sys/devices/system/cpu/cpu${CPU_ID}/cpufreq/scaling_governor 2>/dev/null || echo N/A)"
  echo "cpu_min_freq_khz: $(cat /sys/devices/system/cpu/cpu${CPU_ID}/cpufreq/scaling_min_freq 2>/dev/null || echo N/A)"
  echo "cpu_max_freq_khz: $(cat /sys/devices/system/cpu/cpu${CPU_ID}/cpufreq/scaling_max_freq 2>/dev/null || echo N/A)"
  echo "intel_no_turbo: $(cat /sys/devices/system/cpu/intel_pstate/no_turbo 2>/dev/null || echo N/A)"
  echo "perf_event_paranoid: $(cat /proc/sys/kernel/perf_event_paranoid 2>/dev/null || echo N/A)"
  echo "compiler: $(g++ --version | head -n 1)"
  echo "perf_version: $(perf --version 2>&1 || echo N/A)"
  echo "binary_sha256: $(sha256sum "$SCRIPT_DIR/benchmark")"
  echo "doe_sha256: $(sha256sum "$DOE_CSV")"
  echo "git_commit: $(git -C "$SCRIPT_DIR/.." rev-parse --short HEAD 2>/dev/null || echo uncommitted)"
  echo ""
  echo "=== MEMORIA (free -h) ==="
  free -h
  echo ""
  echo "=== LSCPU ==="
  lscpu
  echo ""
  echo "=== LDD BENCHMARK ==="
  ldd "$SCRIPT_DIR/benchmark"
} > "$META_TXT"

# 4. Loop de execucao lendo o CSV do projeto experimental
echo "[3/4] Executando experimento controlado (perf stat --delay=-1 --control=fifo)..."
python3 - "$DOE_CSV" "$OUT_CSV" "$SCRIPT_DIR/benchmark" "$CPU_ID" << 'EOF'
import csv
import datetime
import os
import subprocess
import sys
import tempfile
import time

doe_csv, out_csv, bench_bin, cpu_id = sys.argv[1:5]

events = (
    "cpu_core/instructions/,"
    "cpu_core/cycles/,"
    "cpu_core/L1-dcache-loads/,"
    "cpu_core/L1-dcache-load-misses/,"
    "cpu_core/LLC-loads/,"
    "cpu_core/LLC-load-misses/,"
    "cpu_core/branch-misses/"
)

def read_cpu_freq_khz(cid):
    path = f"/sys/devices/system/cpu/cpu{cid}/cpufreq/scaling_cur_freq"
    try:
        with open(path) as fp:
            return int(fp.read().strip())
    except Exception:
        return -1

with open(doe_csv, newline="") as f:
    plan = list(csv.DictReader(f))

total = len(plan)
t_start_all = time.monotonic()

header = [
    "ordem_execucao", "std_order", "timestamp_iso", "cpu_id", "cpu_freq_khz",
    "estrutura", "layout", "densidade", "dist", "raio",
    "replicacao", "seed_workload", "queries", "passes", "warmup", "cell_size",
    "build_us", "query_total_us", "query_lat_us", "total_queries", "matches",
    "instructions", "cycles", "l1d_loads", "l1d_misses",
    "llc_loads", "llc_misses", "branch_misses", "perf_enabled_pct"
]

env = os.environ.copy()
env["LC_ALL"] = "C"

with tempfile.TemporaryDirectory() as td:
    ctl_fifo = os.path.join(td, "perf_ctl.fifo")
    ack_fifo = os.path.join(td, "perf_ack.fifo")
    os.mkfifo(ctl_fifo)
    os.mkfifo(ack_fifo)

    with open(out_csv, "w", newline="") as out_f:
        writer = csv.writer(out_f)
        writer.writerow(header)

        for idx, row in enumerate(plan, start=1):
            ts = datetime.datetime.now().isoformat(timespec="milliseconds")
            freq_khz = read_cpu_freq_khz(cpu_id)

            cmd = [
                "taskset", "-c", str(cpu_id),
                "perf", "stat", "-x", ",",
                "--delay=-1",
                f"--control=fifo:{ctl_fifo},{ack_fifo}",
                "-e", events,
                "--",
                bench_bin,
                "--estrutura", row["estrutura"],
                "--layout", row["layout"],
                "--dist", row["dist"],
                "--n", row["densidade"],
                "--raio", row["raio"],
                "--cell", row["cell_size"],
                "--queries", row["queries"],
                "--passes", row["passes"],
                "--warmup", row["warmup"],
                "--seed", row["seed_workload"],
                "--perf-ctl", ctl_fifo,
                "--perf-ack", ack_fifo,
            ]

            proc = subprocess.run(cmd, capture_output=True, text=True, env=env)
            if proc.returncode != 0:
                sys.stderr.write(f"[ERRO] Run {idx} falhou (rc={proc.returncode}): {proc.stderr}\n")
                sys.exit(1)

            stdout_parts = proc.stdout.strip().split(",")
            if len(stdout_parts) != 5:
                sys.stderr.write(f"[ERRO] Saida inesperada na run {idx}: {proc.stdout}\n")
                sys.exit(1)
            build_us, query_total_us, query_lat_us, total_queries, matches = stdout_parts

            ev = {}
            min_enabled = 100.0
            for line in proc.stderr.splitlines():
                parts = line.split(",")
                if len(parts) >= 5:
                    val_s = parts[0].strip()
                    name_s = parts[2].strip()
                    en_s = parts[4].strip()
                    try:
                        ev[name_s] = float(val_s)
                        min_enabled = min(min_enabled, float(en_s))
                    except ValueError:
                        pass

            writer.writerow([
                row["ordem_execucao"], row["std_order"], ts, cpu_id, freq_khz,
                row["estrutura"], row["layout"], row["densidade"], row["dist"], row["raio"],
                row["replicacao"], row["seed_workload"], row["queries"], row["passes"], row["warmup"], row["cell_size"],
                build_us, query_total_us, query_lat_us, total_queries, matches,
                int(ev.get("cpu_core/instructions/", 0)),
                int(ev.get("cpu_core/cycles/", 0)),
                int(ev.get("cpu_core/L1-dcache-loads/", 0)),
                int(ev.get("cpu_core/L1-dcache-load-misses/", 0)),
                int(ev.get("cpu_core/LLC-loads/", 0)),
                int(ev.get("cpu_core/LLC-load-misses/", 0)),
                int(ev.get("cpu_core/branch-misses/", 0)),
                f"{min_enabled:.2f}"
            ])

            if idx % 100 == 0 or idx == total:
                elapsed = time.monotonic() - t_start_all
                print(f"  Progresso: {idx}/{total} ({100.0*idx/total:.1f}%) — {elapsed:.1f}s decorridos", flush=True)
EOF

{
  echo ""
  echo "=== FIM DA EXECUCAO ==="
  echo "timestamp_fim: $(date -Iseconds)"
  echo "uptime_fim: $(uptime)"
} >> "$META_TXT"

echo "[4/4] Concluido! Logs brutos gravados em: $OUT_CSV"

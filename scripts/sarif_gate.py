#!/usr/bin/env python3
"""
sarif_gate.py: convierte un reporte SARIF en un gate (aprobar / rechazar).

Por qué existe
    CodeQL analiza y sube resultados, pero NO hace fallar el job aunque
    encuentre una vulnerabilidad grave: solo informa. Para que el SAST sea un
    gate real, este script lee el SARIF y termina con código 1 si hay algún
    hallazgo igual o peor que la severidad mínima indicada.

Reutiliza la lógica de severidad de report.py, para que el gate y la tabla
del resumen usen exactamente el mismo criterio.

Uso
    python3 scripts/sarif_gate.py <archivo-o-directorio> [--min-severity HIGH]
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import report

ORDEN = {s: i for i, s in enumerate(report.SEVERIDADES)}  # CRITICAL=0 ... LOW=3


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Falla si un SARIF tiene hallazgos graves.")
    parser.add_argument("ruta", type=Path, help="Archivo .sarif o carpeta con archivos .sarif")
    parser.add_argument("--min-severity", default="HIGH", choices=report.SEVERIDADES,
                        help="Severidad mínima que rompe el gate (por defecto HIGH)")
    args = parser.parse_args(argv)

    archivos = [args.ruta] if args.ruta.is_file() else sorted(args.ruta.rglob("*.sarif"))
    if not archivos:
        # Sin reporte no se puede afirmar que el código esté limpio: falla.
        print(f"ERROR: no se encontró ningún SARIF en {args.ruta}", file=sys.stderr)
        return 1

    bloqueantes = 0
    for archivo in archivos:
        datos = json.loads(archivo.read_text(encoding="utf-8"))
        for herramienta, conteo in report.leer_sarif(datos):
            graves = sum(n for s, n in conteo.items() if ORDEN[s] <= ORDEN[args.min_severity])
            print(f"{herramienta} ({archivo.name}): {conteo} -> {graves} bloqueante(s)")
            bloqueantes += graves

    if bloqueantes:
        print(f"GATE ROTO: {bloqueantes} hallazgo(s) {args.min_severity} o superior. "
              "Ver la pestaña Security > Code scanning o el artifact del SARIF.")
        return 1
    print(f"Gate OK: ningún hallazgo {args.min_severity} o superior.")
    return 0


if __name__ == "__main__":
    sys.exit(main())

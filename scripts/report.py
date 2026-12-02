#!/usr/bin/env python3
"""
report.py: consolida los resultados de seguridad del pipeline en una tabla.

Qué hace
    Recorre un directorio (los artifacts descargados por el job "report"),
    lee los reportes SARIF (CodeQL) y JSON de Trivy, cuenta los hallazgos por
    severidad y escribe una tabla Markdown en el resumen del job de GitHub
    Actions ($GITHUB_STEP_SUMMARY). Si esa variable no existe (ejecución
    local), imprime la tabla por pantalla.

Por qué existe
    Cada herramienta deja su reporte en un formato y lugar distintos. Sin este
    resumen habría que abrir cinco pantallas para saber cómo quedó un PR.
    Aquí se ve todo en una tabla, en la página del run.

Diseño
    - Solo biblioteca estándar: no hay que instalar nada en el runner.
    - Tolerante: un archivo ausente, vacío o corrupto se informa como aviso,
      nunca rompe el script. Este job es informativo, no es un gate: los
      gates son los jobs de cada herramienta.

Uso
    python3 scripts/report.py <directorio> [--job nombre=resultado ...]
    python3 scripts/report.py resultados --job test=success --job secrets=failure
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

# Orden en que se muestran las columnas de la tabla.
SEVERIDADES = ["CRITICAL", "HIGH", "MEDIUM", "LOW"]

# SARIF no define severidades de seguridad, solo "level". Cuando la regla no
# trae "security-severity" (puntuación CVSS), se usa esta equivalencia.
NIVEL_SARIF = {"error": "HIGH", "warning": "MEDIUM", "note": "LOW", "none": "LOW"}

# Iconos para el estado de cada job en el resumen.
ICONO_JOB = {"success": "✅", "failure": "❌", "cancelled": "⚪", "skipped": "⏭️"}


def contador_vacio() -> dict[str, int]:
    return {s: 0 for s in SEVERIDADES}


def severidad_desde_cvss(puntuacion: float) -> str:
    """Convierte una puntuación CVSS (0-10) en la escala usada por GitHub."""
    if puntuacion >= 9.0:
        return "CRITICAL"
    if puntuacion >= 7.0:
        return "HIGH"
    if puntuacion >= 4.0:
        return "MEDIUM"
    return "LOW"


def severidad_sarif(resultado: dict, reglas: dict[str, dict]) -> str:
    """Severidad de un resultado SARIF.

    Prioridad: 1) "security-severity" de la regla (CodeQL la incluye para
    reglas de seguridad), 2) "level" del resultado o de la regla.
    """
    regla = reglas.get(resultado.get("ruleId", ""), {})
    propiedades = regla.get("properties", {})
    cvss = propiedades.get("security-severity")
    if cvss is not None:
        try:
            return severidad_desde_cvss(float(cvss))
        except (TypeError, ValueError):
            pass  # valor raro: se usa "level"
    nivel = resultado.get("level") or regla.get("defaultConfiguration", {}).get("level", "warning")
    return NIVEL_SARIF.get(nivel, "MEDIUM")


def leer_sarif(datos: dict) -> list[tuple[str, dict[str, int]]]:
    """Devuelve [(herramienta, conteo)] por cada "run" del SARIF."""
    salida = []
    for run in datos.get("runs", []):
        driver = run.get("tool", {}).get("driver", {})
        # CodeQL publica las reglas en "extensions" (un paquete por conjunto
        # de consultas), no solo en "driver". Se juntan ambas fuentes.
        todas = list(driver.get("rules", []))
        for extension in run.get("tool", {}).get("extensions", []):
            todas += extension.get("rules", [])
        reglas = {r.get("id", ""): r for r in todas}
        conteo = contador_vacio()
        for resultado in run.get("results", []):
            conteo[severidad_sarif(resultado, reglas)] += 1
        salida.append((driver.get("name", "desconocida"), conteo))
    return salida


def leer_trivy(datos: dict) -> dict[str, int]:
    """Cuenta vulnerabilidades, malas configuraciones y secretos de Trivy."""
    conteo = contador_vacio()
    for resultado in datos.get("Results") or []:
        hallazgos = list(resultado.get("Vulnerabilities") or [])
        hallazgos += list(resultado.get("Secrets") or [])
        # En malas configuraciones Trivy también lista las que pasaron.
        hallazgos += [m for m in resultado.get("Misconfigurations") or [] if m.get("Status", "FAIL") == "FAIL"]
        for h in hallazgos:
            severidad = str(h.get("Severity", "")).upper()
            if severidad in conteo:
                conteo[severidad] += 1
    return conteo


def cargar_json(ruta: Path, avisos: list[str]) -> dict | None:
    try:
        texto = ruta.read_text(encoding="utf-8").strip()
        if not texto:
            avisos.append(f"`{ruta.name}` está vacío")
            return None
        return json.loads(texto)
    except (OSError, json.JSONDecodeError) as error:
        avisos.append(f"`{ruta.name}` no se pudo leer: {error}")
        return None


def recolectar(directorio: Path) -> tuple[list[tuple[str, dict[str, int]]], list[str]]:
    """Recorre el directorio y devuelve las filas de la tabla y los avisos."""
    filas: list[tuple[str, dict[str, int]]] = []
    avisos: list[str] = []
    if not directorio.is_dir():
        avisos.append(f"No existe el directorio `{directorio}`: no hay reportes que resumir")
        return filas, avisos

    reportes_trivy = sorted(directorio.rglob("trivy-*.json"))
    for ruta in reportes_trivy:
        datos = cargar_json(ruta, avisos)
        if datos is not None:
            # trivy-image.json -> "Trivy (image)"
            filas.append((f"Trivy ({ruta.stem.removeprefix('trivy-')})", leer_trivy(datos)))

    for ruta in sorted(directorio.rglob("*.sarif")):
        datos = cargar_json(ruta, avisos)
        if datos is None:
            continue
        for herramienta, conteo in leer_sarif(datos):
            # Si ya contamos Trivy desde su JSON, ignorar su SARIF para no
            # contar dos veces los mismos hallazgos.
            if reportes_trivy and herramienta.lower() == "trivy":
                continue
            filas.append((herramienta, conteo))

    if not filas:
        avisos.append("No se encontraron reportes SARIF ni JSON de Trivy")
    return filas, avisos


def generar_markdown(filas, avisos, jobs: dict[str, str]) -> str:
    lineas = ["## Resumen de seguridad", ""]

    if jobs:
        lineas += ["### Estado de los jobs", "", "| Job | Resultado |", "|---|---|"]
        for nombre, resultado in jobs.items():
            lineas.append(f"| {nombre} | {ICONO_JOB.get(resultado, '❔')} {resultado} |")
        lineas.append("")

    lineas += ["### Hallazgos por herramienta", ""]
    if filas:
        lineas.append("| Herramienta | " + " | ".join(SEVERIDADES) + " | Total |")
        lineas.append("|---" * (len(SEVERIDADES) + 2) + "|")
        totales = contador_vacio()
        for herramienta, conteo in filas:
            for s in SEVERIDADES:
                totales[s] += conteo[s]
            celdas = " | ".join(str(conteo[s]) for s in SEVERIDADES)
            lineas.append(f"| {herramienta} | {celdas} | {sum(conteo.values())} |")
        celdas = " | ".join(f"**{totales[s]}**" for s in SEVERIDADES)
        lineas.append(f"| **Total** | {celdas} | **{sum(totales.values())}** |")
    else:
        lineas.append("_Sin datos._")
    lineas.append("")
    lineas.append(
        "> Los gates del pipeline rompen con HIGH o CRITICAL en Trivy y con el quality gate "
        "de SonarQube. Esta tabla es informativa: incluye también severidades que no bloquean."
    )

    if avisos:
        lineas += ["", "### Avisos", ""] + [f"- {a}" for a in avisos]
    return "\n".join(lineas) + "\n"


def parsear_jobs(valores: list[str]) -> dict[str, str]:
    jobs = {}
    for valor in valores:
        nombre, _, resultado = valor.partition("=")
        jobs[nombre.strip()] = resultado.strip() or "desconocido"
    return jobs


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Resume reportes SARIF y Trivy en Markdown.")
    parser.add_argument("directorio", type=Path, help="Carpeta con los reportes (se busca recursivamente)")
    parser.add_argument("--job", action="append", default=[], metavar="NOMBRE=RESULTADO",
                        help="Estado de un job, p. ej. secrets=failure (repetible)")
    args = parser.parse_args(argv)

    filas, avisos = recolectar(args.directorio)
    markdown = generar_markdown(filas, avisos, parsear_jobs(args.job))

    destino = os.environ.get("GITHUB_STEP_SUMMARY")
    if destino:
        # "a" (append): otros pasos del mismo job pueden haber escrito antes.
        with open(destino, "a", encoding="utf-8") as archivo:
            archivo.write(markdown)
    # También a la salida estándar, para verlo en el log del job.
    sys.stdout.write(markdown)
    # Siempre 0: el reporte informa, no decide.
    return 0


if __name__ == "__main__":
    sys.exit(main())

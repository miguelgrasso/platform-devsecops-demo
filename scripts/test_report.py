"""Tests de report.py. Ejecutar con: python -m unittest discover -s scripts -p "test_*.py" -v"""

import json
import os
import tempfile
import unittest
from pathlib import Path

import report

# SARIF mínimo al estilo CodeQL: una regla con puntuación CVSS (CRITICAL)
# y un resultado sin puntuación que cae en "level" (warning -> MEDIUM).
SARIF_CODEQL = {
    "version": "2.1.0",
    "runs": [{
        "tool": {"driver": {"name": "CodeQL", "rules": [
            {"id": "java/sql-injection", "properties": {"security-severity": "9.8"}},
            {"id": "java/unused", "defaultConfiguration": {"level": "warning"}},
        ]}},
        "results": [
            {"ruleId": "java/sql-injection", "level": "error"},
            {"ruleId": "java/unused"},
        ],
    }],
}

# JSON de Trivy con una vulnerabilidad y dos malas configuraciones, de las
# cuales una pasó (no debe contarse).
TRIVY_JSON = {
    "Results": [
        {"Vulnerabilities": [{"Severity": "HIGH"}]},
        {"Misconfigurations": [
            {"Severity": "CRITICAL", "Status": "FAIL"},
            {"Severity": "LOW", "Status": "PASS"},
        ]},
    ]
}


class TestReport(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        # Que el test no escriba en el summary real si se ejecuta en CI.
        os.environ.pop("GITHUB_STEP_SUMMARY", None)

    def tearDown(self):
        self.tmp.cleanup()

    def escribir(self, nombre, contenido):
        ruta = self.dir / nombre
        ruta.parent.mkdir(parents=True, exist_ok=True)
        ruta.write_text(contenido if isinstance(contenido, str) else json.dumps(contenido), encoding="utf-8")

    def test_sarif_usa_cvss_y_luego_level(self):
        filas = report.leer_sarif(SARIF_CODEQL)
        self.assertEqual(filas[0][0], "CodeQL")
        self.assertEqual(filas[0][1], {"CRITICAL": 1, "HIGH": 0, "MEDIUM": 1, "LOW": 0})

    def test_sarif_lee_reglas_de_extensions(self):
        # Así publica CodeQL las reglas de sus paquetes de consultas.
        sarif = {"runs": [{
            "tool": {"driver": {"name": "CodeQL"},
                     "extensions": [{"rules": [{"id": "java/xss", "properties": {"security-severity": "7.5"}}]}]},
            "results": [{"ruleId": "java/xss", "level": "error"}],
        }]}
        self.assertEqual(report.leer_sarif(sarif)[0][1]["HIGH"], 1)

    def test_gate_falla_con_high_y_pasa_sin_hallazgos(self):
        import sarif_gate
        self.escribir("con.sarif", SARIF_CODEQL)
        self.escribir("limpio/sin.sarif", {"runs": [{"tool": {"driver": {"name": "CodeQL"}}, "results": []}]})
        self.assertEqual(sarif_gate.main([str(self.dir / "con.sarif")]), 1)
        self.assertEqual(sarif_gate.main([str(self.dir / "limpio")]), 0)
        # Sin SARIF no hay evidencia de que esté limpio: falla.
        self.assertEqual(sarif_gate.main([str(self.dir / "vacio-no-existe")]), 1)

    def test_trivy_ignora_misconfig_que_pasa(self):
        self.assertEqual(report.leer_trivy(TRIVY_JSON), {"CRITICAL": 1, "HIGH": 1, "MEDIUM": 0, "LOW": 0})

    def test_tabla_con_totales_y_jobs(self):
        self.escribir("codeql/java.sarif", SARIF_CODEQL)
        self.escribir("trivy/trivy-image.json", TRIVY_JSON)
        filas, avisos = report.recolectar(self.dir)
        md = report.generar_markdown(filas, avisos, {"secrets": "failure"})
        self.assertIn("| Trivy (image) | 1 | 1 | 0 | 0 | 2 |", md)
        self.assertIn("| CodeQL | 1 | 0 | 1 | 0 | 2 |", md)
        self.assertIn("| **Total** | **2** | **1** | **1** | **0** | **4** |", md)
        self.assertIn("❌ failure", md)

    def test_no_cuenta_dos_veces_trivy(self):
        self.escribir("trivy-image.json", TRIVY_JSON)
        self.escribir("trivy-image.sarif", {"runs": [{"tool": {"driver": {"name": "Trivy"}}, "results": [{"level": "error"}]}]})
        filas, _ = report.recolectar(self.dir)
        self.assertEqual([f[0] for f in filas], ["Trivy (image)"])

    def test_archivos_vacios_o_corruptos_no_rompen(self):
        self.escribir("vacio.sarif", "")
        self.escribir("trivy-roto.json", "{no es json")
        filas, avisos = report.recolectar(self.dir)
        self.assertEqual(filas, [])
        self.assertEqual(len(avisos), 3)  # vacío, corrupto y "sin reportes"

    def test_directorio_inexistente_devuelve_cero(self):
        self.assertEqual(report.main([str(self.dir / "no-existe")]), 0)

    def test_escribe_en_step_summary(self):
        self.escribir("trivy-config.json", TRIVY_JSON)
        resumen = self.dir / "summary.md"
        os.environ["GITHUB_STEP_SUMMARY"] = str(resumen)
        try:
            report.main([str(self.dir)])
        finally:
            del os.environ["GITHUB_STEP_SUMMARY"]
        self.assertIn("Trivy (config)", resumen.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
